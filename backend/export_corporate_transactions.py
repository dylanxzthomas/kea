"""Export verified transaction terms from the two issuers' original SEC filings.

Design: docs/design/company-research.md
"""

import argparse
from dataclasses import dataclass
from datetime import date
from decimal import Decimal
import json
import os
from pathlib import Path
import re

from .documents import DocumentClient, _normalize_snapshot
from .source_documents import ExhibitSelection, FilingIdentity, _stamp


@dataclass(frozen=True)
class Party:
    """One side of a transaction: listing symbol, company name and the SEC filing exhibit with its terms."""
    symbol: str
    company: str
    filing: FilingIdentity
    exhibit: ExhibitSelection


BUYER = Party("CRWD", "CrowdStrike", FilingIdentity("0001535527", "0001104659-26-130785", "8-K",
                                                     "tm2630454d1_8k.htm", "2026-11-23"),
              ExhibitSelection("tm2630454d1_ex99-1.htm", 5))
TARGET = Party("ZS", "Zscaler", FilingIdentity("0001713683", "0001193125-26-471211", "8-K",
                                                "d115803d8k.htm", "2026-11-23"),
               ExhibitSelection("d115803dex991.htm", 4))
TPL = Party("TPL", "Texas Pacific Land", FilingIdentity("0001811074", "0001193125-26-472518", "8-K",
                                                        "d166244d8k.htm", "2026-11-23"),
            ExhibitSelection("d166244dex991.htm", 4))
EROCK = Party("EROK", "EagleRock", FilingIdentity("0002104882", "0001193125-26-470902", "8-K",
                                                "d179845d8k.htm", "2026-11-23"),
              ExhibitSelection("d179845dex991.htm", 2))
SANOFI = Party("SNY", "Sanofi", FilingIdentity("0001121404", "0001193125-26-473314", "6-K",
                                              "d130092d6k.htm", "2026-11-24"),
               ExhibitSelection("d130092dex991.htm", 2))
INSMED = Party("INSM", "Insmed", FilingIdentity("0001104506", "0001140361-26-045364", "8-K",
                                                 "ef20086426_8-k.htm", "2026-11-24"),
               ExhibitSelection("ef20086426_ex99-1.htm", 3))

_LIMIT = 256_000
_DECIMAL = r"([0-9]{1,8}(?:\.[0-9]{1,6})?)"


def _one(pattern, text):
    matches = re.findall(pattern, text, flags=re.IGNORECASE | re.ASCII)
    if len(matches) != 1:
        raise ValueError("Transaction terms are missing or ambiguous in the original filing.")
    return matches[0]


def _terms(text):
    """Read the exact Transaction Details section of the joint exhibit."""
    text = " ".join(text.split())
    section = _one(r"Transaction Details (.+?) CrowdStrike Reports Fiscal Third Quarter", text)
    enterprise, base = _one(rf"all-stock transaction valued at an enterprise value of approximately \${_DECIMAL} billion, "
                            r"based on CrowdStrike.s closing share price as of (November 20, 2026)", section)
    ratio, implied, implied_base = _one(rf"each outstanding share of Zscaler common stock will be exchanged for {_DECIMAL} shares "
                                        rf"of CrowdStrike common stock, representing an implied value of approximately \${_DECIMAL} "
                                        r"per Zscaler share, based on CrowdStrike.s closing share price as of (November 20, 2026)", section)
    expected = _one(r"expected to close in the (second half of CrowdStrike.s fiscal year 2028), "
                    r"subject to approval by Zscaler shareholders, receipt of required regulatory approvals, "
                    r"and satisfaction of other customary closing conditions", section)
    if base != implied_base or any(Decimal(number) <= 0 for number in (enterprise, ratio, implied)) or not expected:
        raise ValueError("Published deal terms do not agree.")
    return enterprise, ratio, implied


def _agreement_ratio(text, _terms=None):
    text = " ".join(text.split())
    return _one(rf"right to receive {_DECIMAL} fully paid and non-assessable shares of Class A common stock of Parent", text)


def _land_terms(text):
    text = " ".join(text.split())
    equity = _one(rf"implied equity value of approximately \${_DECIMAL} billion", text)
    section = _one(r"TRANSACTION DETAILS (.+?) ADVISORS", text)
    ratio = _one(rf"fixed ratio of {_DECIMAL} shares of New TPL common stock for each EagleRock Class A share", section)
    value = _one(rf"TPL.s five-day VWAP as of November 20, 2026, the Exchange Ratio implies a value of approximately "
                 rf"\${_DECIMAL} per EagleRock Class A share", section)
    _one(r"expected to close in the (first half of 2027), subject to approval by EagleRock shareholders", section)
    _one(r"(each outstanding share of TPL common stock would convert automatically into one share of New TPL common stock)", section)
    if not all(Decimal(item) > 0 for item in (equity, ratio, value)):
        raise ValueError("The announced equity value, ratio and price basis must all be positive.")
    return equity, ratio, value


def _land_agreement_ratio(text, _terms):
    text = " ".join(text.split())
    return _one(rf"shares of (?:New TPL|Holdco) Common Stock equal to {_DECIMAL} \(the .Exchange Ratio.\)", text)


def _insmed_terms(text):
    text = " ".join(text.split())
    cash, equity = _one(rf"outstanding shares of Insmed for \${_DECIMAL} per share in cash, "
                        rf"reflecting a total equity value of approximately \${_DECIMAL} billion", text)
    premium = (_one(rf"premium of approximately {_DECIMAL}\s*% to Insmed.s unaffected closing share price on November 18, 2026", text)
               if "unaffected closing share price" in text.lower() else None)
    _one(r"expected to close in the (first half of 2027)", text)
    _one(r"subject to approval by Insmed shareholders, receipt of (U\.S\. and certain non-U\.S\. regulatory approvals)", text)
    values = tuple(Decimal(value) if value is not None else None for value in (equity, cash, premium))
    if any(value is not None and value <= 0 for value in values):
        raise ValueError("Published cash, equity value and premium must be positive.")
    return values


def _insmed_agreement_cash(text, _terms):
    return _one(rf"right to receive \${_DECIMAL} in cash, without interest", " ".join(text.split()))


def _sanofi_cover(text, terms):
    # This 6-K incorporates its indexed exhibit. Insmed's separate 8-K
    # independently specifies the cash consideration in its agreement summary.
    _one(r"On November 24, 2026, Sanofi issued the press release (attached hereto as Exhibit 99\.1 "
         r"which is incorporated herein by reference)", " ".join(text.split()))
    return terms[1]


def _read_original(documents, party, *, terms_parser=_terms, agreement_parser=_agreement_ratio):
    bound = documents.fetch_index(party.filing, party.exhibit)
    response, received = documents._acquire(bound.source_url, published_at=party.filing.published_at, max_bytes=_LIMIT)
    if response.final_url != bound.source_url or _stamp(received) < _stamp(bound.index_retrieved_at):
        raise ValueError("The SEC exhibit does not match its original index receipt.")
    text, digest = _normalize_snapshot(response.body, response.content_type)
    terms = terms_parser(text)
    primary_url = party.filing.document_url(party.filing.primary_filename)
    primary, primary_received = documents._acquire(primary_url, published_at=party.filing.published_at, max_bytes=_LIMIT)
    agreement, primary_digest = _normalize_snapshot(primary.body, primary.content_type)
    amount = agreement_parser(agreement, terms)
    if (primary.final_url != primary_url or _stamp(primary_received) < _stamp(received)
            or Decimal(amount) != Decimal(terms[1])):
        raise ValueError("The 8-K and joint exhibit do not establish the same original exchange terms.")
    return terms, {"symbol": party.symbol, "company": party.company, "cik": party.filing.cik,
                   "accession": party.filing.accession, "exhibit_url": bound.source_url, "index_url": bound.index_url,
                   "retrieved_at": received, "sha256": digest, "form_url": primary_url,
                   "form_retrieved_at": primary_received, "form_sha256": primary_digest, "form": party.filing.form}


def export(documents):
    """Read CrowdStrike-Zscaler terms from both issuers' filings; raise ValueError if they disagree."""
    buyer_terms, buyer = _read_original(documents, BUYER)
    target_terms, target = _read_original(documents, TARGET)
    if buyer_terms != target_terms:
        raise ValueError("The two issuers' filed transaction terms do not agree.")
    enterprise, ratio, implied = buyer_terms
    return {"schema_version": "sec-transaction-announcement-v1", "announced_on": BUYER.filing.published_at,
            "basis_day": date(2026, 11, 20).isoformat(), "buyer": buyer, "target": target,
            "reported_enterprise_billions_usd": enterprise, "buyer_shares_per_target_share": ratio,
            "reported_implied_target_share_usd": implied, "expected_close": "Second half of CrowdStrike fiscal 2028"}


def export_land(documents):
    """Read Texas Pacific Land-EagleRock terms from both issuers' filings; raise ValueError if they disagree."""
    buyer_terms, buyer = _read_original(documents, TPL, terms_parser=_land_terms, agreement_parser=_land_agreement_ratio)
    target_terms, target = _read_original(documents, EROCK, terms_parser=_land_terms, agreement_parser=_land_agreement_ratio)
    if buyer_terms != target_terms:
        raise ValueError("The two issuers' filed equity and exchange terms do not agree.")
    equity, ratio, implied = buyer_terms
    return {"schema_version": "sec-transaction-announcement-v1", "announced_on": TPL.filing.published_at,
            "basis_day": "2026-11-20", "buyer": buyer, "target": target,
            "reported_equity_billions_usd": equity, "buyer_shares_per_target_share": ratio,
            "reported_implied_target_share_usd": implied, "expected_close": "First half of 2027",
            "payment_security": "shares of New TPL common stock", "eligible_target_shares": "EagleRock Class A share",
            "reference_price": "five_day_vwap",
            "conditions": "EagleRock shareholder approval, the end of the U.S. antitrust waiting period and customary closing conditions.",
            "additional_terms": "Each existing Texas Pacific Land share would also convert into one share of the new holding company."}


def export_insmed(documents):
    """Read Sanofi-Insmed cash terms from both issuers' filings; raise ValueError if they disagree."""
    buyer_terms, buyer = _read_original(documents, SANOFI, terms_parser=_insmed_terms,
                                        agreement_parser=_sanofi_cover)
    target_terms, target = _read_original(documents, INSMED, terms_parser=_insmed_terms,
                                          agreement_parser=_insmed_agreement_cash)
    if buyer_terms[:2] != target_terms[:2] or target_terms[2] is None or buyer_terms[2] not in (None, target_terms[2]):
        raise ValueError("The two issuers' filed cash terms do not agree.")
    equity, cash, premium = (format(value.normalize(), "f") for value in target_terms)
    return {"schema_version": "sec-transaction-announcement-v1", "announced_on": INSMED.filing.published_at,
            "basis_day": "2026-11-18", "buyer": buyer, "target": target, "reported_equity_billions_usd": equity,
            "cash_per_target_share_usd": cash, "reported_target_premium_percent": premium,
            "eligible_target_shares": "Insmed common share", "reference_price": "unaffected_closing",
            "expected_close": "First half of 2027",
            "conditions": "Insmed shareholder approval, U.S. and certain non-U.S. regulatory approvals and customary closing conditions.",
            "additional_terms": "The filed terms specify cash without interest, subject to any tax withholding."}


def main():
    """CLI: export one transaction's verified terms (default crowdstrike-zscaler) to a JSON file."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    exports = {"crowdstrike-zscaler": export, "tpl-eaglerock": export_land, "sanofi-insmed": export_insmed}
    parser.add_argument("--transaction", choices=exports, default="crowdstrike-zscaler")
    args = parser.parse_args()
    read = exports[args.transaction]
    report = read(DocumentClient(os.environ.get("SEC_USER_AGENT", "")))
    args.output.write_text(json.dumps(report, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

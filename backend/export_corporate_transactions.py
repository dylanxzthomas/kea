"""Export verified transaction terms from the two issuers' original SEC filings."""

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


def _agreement_ratio(text):
    text = " ".join(text.split())
    return _one(rf"right to receive {_DECIMAL} fully paid and non-assessable shares of Class A common stock of Parent", text)


def _read_original(documents, party):
    bound = documents.fetch_index(party.filing, party.exhibit)
    response, received = documents._acquire(bound.source_url, published_at=party.filing.published_at, max_bytes=_LIMIT)
    if response.final_url != bound.source_url or _stamp(received) < _stamp(bound.index_retrieved_at):
        raise ValueError("The SEC exhibit does not match its original index receipt.")
    text, digest = _normalize_snapshot(response.body, response.content_type)
    terms = _terms(text)
    primary_url = party.filing.document_url(party.filing.primary_filename)
    primary, primary_received = documents._acquire(primary_url, published_at=party.filing.published_at, max_bytes=_LIMIT)
    agreement, primary_digest = _normalize_snapshot(primary.body, primary.content_type)
    if (primary.final_url != primary_url or _stamp(primary_received) < _stamp(received)
            or Decimal(_agreement_ratio(agreement)) != Decimal(terms[1])):
        raise ValueError("The 8-K and joint exhibit do not establish the same original exchange terms.")
    return terms, {"symbol": party.symbol, "company": party.company, "cik": party.filing.cik,
                   "accession": party.filing.accession, "exhibit_url": bound.source_url, "index_url": bound.index_url,
                   "retrieved_at": received, "sha256": digest, "form_url": primary_url,
                   "form_retrieved_at": primary_received, "form_sha256": primary_digest}


def export(documents):
    buyer_terms, buyer = _read_original(documents, BUYER)
    target_terms, target = _read_original(documents, TARGET)
    if buyer_terms != target_terms:
        raise ValueError("The two issuers' filed transaction terms do not agree.")
    enterprise, ratio, implied = buyer_terms
    return {"schema_version": "sec-transaction-announcement-v1", "announced_on": BUYER.filing.published_at,
            "basis_day": date(2026, 11, 20).isoformat(), "buyer": buyer, "target": target,
            "reported_enterprise_billions_usd": enterprise, "buyer_shares_per_target_share": ratio,
            "reported_implied_target_share_usd": implied, "expected_close": "Second half of CrowdStrike fiscal 2028"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    report = export(DocumentClient(os.environ.get("SEC_USER_AGENT", "")))
    args.output.write_text(json.dumps(report, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

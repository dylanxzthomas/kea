"""Project original SEC fund holdings and prospectus terms into Kea's offline ETF reader.

Design: docs/design/company-research.md
"""

import argparse
from datetime import date
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
from xml.etree import ElementTree

from .documents import _normalize_snapshot


CIK = "0001067839"
ACCESSION = "0001067839-26-000030"
FORM_ROOT = "https://www.sec.gov/Archives/edgar/data/1067839/000106783926000030/"
PROSPECTUS = "https://www.sec.gov/Archives/edgar/data/1067839/000110465925123275/tm2529177d5_497k.htm"
SUPPLEMENT = "https://www.sec.gov/Archives/edgar/data/1067839/000110465926052973/tm2612890d3_497k.htm"
_FUND = "Invesco QQQ Trust, Series 1"
_NPORT = {"n": "http://www.sec.gov/edgar/nport"}


def _find(node, name):
    return node.findtext(f"n:{name}", namespaces=_NPORT)


def export(receipts):
    """Build the offline ETF reader payload from retained SEC submissions and N-PORT holdings receipts.

    The newest NPORT-P must be the retained one, and the holdings XML must
    match its filing index, fund CIK and report date, or ValueError is raised.
    """
    submissions = json.loads((receipts / f"{CIK}.json").read_bytes())
    received = submissions["retrieved_at"]
    observed_day = date.fromisoformat(received[:10])
    feed = submissions["payload"]
    if int(feed["cik"]) != int(CIK) or feed["name"].casefold() != _FUND.casefold():
        raise ValueError("Submissions do not name the same fund.")
    columns = feed["filings"]["recent"]
    filed = list(zip(*(columns[key] for key in ("accessionNumber", "form", "filingDate", "reportDate", "primaryDocument")), strict=True))
    reports = [row for row in filed if row[1] == "NPORT-P"]
    if not reports or reports[0][0] != ACCESSION or reports[0][4] != "xslFormNPORT-P_X01/primary_doc.xml":
        raise ValueError("The latest original N-PORT does not match the retained fund report.")
    _, _, filed_at, report_date, _ = reports[0]
    if not date.fromisoformat(report_date) <= date.fromisoformat(filed_at) <= observed_day:
        raise ValueError("Fund source dates do not agree.")

    index = (receipts / "portfolio-index.htm").read_bytes()
    original = (receipts / "portfolio.xml").read_bytes()
    estimate = FORM_ROOT.removeprefix("https://www.sec.gov") + "xslFormNPORT-P_X01/primary_doc.xml"
    if not 0 < len(original) <= 1_600_000 or estimate.encode() not in index or b"Form NPORT-P" not in index:
        raise ValueError("The original fund report is outside its verified filing index.")
    if re.search(br"<!\s*(?:DOCTYPE|ENTITY)\b", original, flags=re.I):
        raise ValueError("Unexpected XML declaration.")
    document = ElementTree.fromstring(original)
    meta = document.find("n:formData/n:genInfo", _NPORT)
    if (_find(meta, "regCik") != CIK or _find(meta, "regName") != _FUND or _find(meta, "repPdDate") != report_date
            or document.findtext("n:headerData/n:isConfidential", namespaces=_NPORT) != "false"):
        raise ValueError("The published holdings do not match the reporting fund and date.")
    fund = document.find("n:formData/n:fundInfo", _NPORT)
    assets, liabilities, net = (Decimal(_find(fund, field)) for field in ("totAssets", "totLiabs", "netAssets"))
    if net <= 0 or abs(assets - liabilities - net) > Decimal("0.01"):
        raise ValueError("Fund net assets do not reconcile.")

    common = []
    for position in document.findall("n:formData/n:invstOrSecs/n:invstOrSec", _NPORT):
        if (_find(position, "assetCat"), _find(position, "payoffProfile")) != ("EC", "Long"):
            continue
        title = _find(position, "title")
        cusip = _find(position, "cusip")
        isin = position.find("n:identifiers/n:isin", _NPORT)
        identifier = cusip if re.fullmatch("[A-Z0-9]{9}", cusip or "") else isin.get("value", "") if isin is not None else ""
        amount, percent = (Decimal(_find(position, field)) for field in ("valUSD", "pctVal"))
        if (not title or len(title) > 100 or not re.fullmatch("(?:[A-Z0-9]{9}|[A-Z]{2}[A-Z0-9]{10})", identifier)
                or amount <= 0 or not 0 < percent <= 100 or abs(amount / net * 100 - percent) > Decimal("0.00000000001")):
            raise ValueError("A reported equity weight does not reconcile to its fund values.")
        common.append((percent, title, identifier, amount))
    if not 10 <= len(common) <= 250 or len({row[2] for row in common}) != len(common):
        raise ValueError("The holdings must establish unique equity positions.")
    largest = [{"name": title, "security_id": identifier, "weight_percent": str(weight), "value_usd": str(amount)}
               for weight, title, identifier, amount in sorted(common, reverse=True)[:10]]

    fees = (receipts / "prospectus-fees.htm").read_bytes()
    index_supplement = (receipts / "prospectus-index-supplement.htm").read_bytes()
    prospectus, fees_digest = _normalize_snapshot(fees, "text/html")
    supplement, supplement_digest = _normalize_snapshot(index_supplement, "text/html")
    fee = re.findall(r"Total Annual Fund Operating Expenses ([0-9]+\.[0-9]+) %", " ".join(prospectus.split()))
    if len(fee) != 1 or not Decimal(0) <= Decimal(fee[0]) <= Decimal(10) or "The Nasdaq Stock Market LLC" not in prospectus:
        raise ValueError("The prospectus did not establish the annual fee and listing.")
    if not all(term in supplement for term in ("100 of the largest", "non-financial companies", "modified market capitalization-weighted")):
        raise ValueError("The index supplement did not establish the benchmark's scope and weighting.")

    return {"schema_version": "sec-fund-profile-v1", "listing": {"symbol": "QQQ", "name": _FUND, "cik": CIK, "exchange": "Nasdaq"},
            "benchmark": "Nasdaq-100", "expense_percent": fee[0], "net_assets_usd": str(net), "holdings_as_of": report_date,
            "holdings_filed_at": filed_at, "holdings_accession": ACCESSION, "holdings_source_url": FORM_ROOT + ACCESSION + "-index.htm",
            "holdings_sha256": sha256(original).hexdigest(), "stocks_reported": len(common), "holdings": largest,
            "prospectus_url": PROSPECTUS, "prospectus_sha256": fees_digest, "index_supplement_url": SUPPLEMENT,
            "index_supplement_sha256": supplement_digest, "directory_retrieved_at": received}


def main():
    """CLI: write the fund export JSON from a receipts directory."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipts", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.write_text(json.dumps(export(args.receipts), sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

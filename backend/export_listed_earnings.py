"""Export verified SEC earnings releases for supported exchange listings.

Design: docs/design/company-research.md
"""

import argparse
import json
import os
from pathlib import Path

from .documents import DocumentClient, DocumentError
from .earnings_headline import EARNINGS_ARCHIVE_SYMBOLS, LISTED_EARNINGS_ISSUERS
from .owner_annual_report import _private_directory
from .owner_earnings_archive import RECENT_RELEASE_LIMIT, RESEARCH_RELEASE_LIMIT, OwnerEarningsArchive, _acquire
from .owner_listings import OwnerSECListings, _filed_records
from .research_api import COMPANY_BY_SYMBOL, MAX_LISTING_SUBMISSIONS_BYTES, ResearchError, SECClient
from .source_documents import FilingIdentity

EARNINGS_EXPORT_LISTINGS = {
    **LISTED_EARNINGS_ISSUERS,
    **{symbol: (COMPANY_BY_SYMBOL[symbol]["cik"], "Nasdaq") for symbol in EARNINGS_ARCHIVE_SYMBOLS},
}


def refresh_listed_earnings(archive, sec, documents, symbol, *, history_depth=RECENT_RELEASE_LIMIT):
    """Fetch up to `history_depth` recent earnings exhibits for one listing into the archive.

    Filings already retained are skipped. An exhibit that cannot be read or
    recognized is skipped and earlier verified releases are kept.
    """
    cik, exchange = EARNINGS_EXPORT_LISTINGS[symbol]
    if not 1 <= history_depth <= RESEARCH_RELEASE_LIMIT:
        raise ValueError("Choose a bounded number of earnings exhibits.")
    if documents.throttle is not sec.throttle:
        raise ValueError("SEC submissions and exhibit reads must share their request limit.")
    listing = OwnerSECListings(sec).confirmed_listing(symbol, cik, exchange)
    snapshot = sec.submissions_snapshot(listing, deadline=sec.monotonic() + 12,
                                        maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES, allow_cached=False)
    rows = [row for row in _filed_records(listing, snapshot)
            if row["form"] == "8-K" and row.get("notice_kind") == "earnings_release"]
    retained_ids = {item["event_id"] for item in archive.history(cik)}
    for row in rows[:history_depth]:
        filename = row["document_url"].rsplit("/", 1)[-1]
        filing = FilingIdentity(cik, row["accession"], row["form"], filename, row["filed_at"])
        if filing.filing_id in retained_ids or filing.document_url(filename) != row["document_url"]:
            continue
        try:
            report = _acquire(filing, documents)
            if report is not None:
                archive.retain_verified(report)
        except (DocumentError, OSError, ValueError):
            # Keep prior verified releases when a new exhibit cannot be read or recognized.
            continue


def main():
    """CLI: optionally refresh earnings exhibits from SEC, then export verified releases as JSON."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache", required=True, type=Path)
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--refresh", action="store_true", help="Check the original SEC filings first.")
    parser.add_argument("--symbol", action="append", choices=sorted(EARNINGS_EXPORT_LISTINGS),
                        help="Choose an exact supported stock. Repeat for multiple stocks.")
    parser.add_argument("--export-history", action="store_true", help="Export the full verified history for the chosen stocks.")
    parser.add_argument("--history-depth", default=RECENT_RELEASE_LIMIT, type=int,
                        choices=range(1, RESEARCH_RELEASE_LIMIT + 1), metavar="1–16",
                        help="Maximum original releases to check per issuer when refreshing.")
    args = parser.parse_args()
    if args.export_history and not args.symbol:
        parser.error("Choose at least one exact stock with --symbol for a history export.")
    if any(args.output.resolve().is_relative_to(path.resolve()) for path in (args.sec_cache, args.archive)):
        parser.error("Choose an export path outside the source archives.")
    directory = args.archive.absolute()
    try:
        directory.mkdir(mode=0o700, exist_ok=True)
        with _private_directory(directory):
            pass
    except (OSError, ValueError) as error:
        parser.error(str(error))
    archive = OwnerEarningsArchive(directory)
    exported = {}
    if args.refresh:
        user_agent = os.environ.get("SEC_USER_AGENT", "")
        sec = SECClient(user_agent, cache_dir=args.sec_cache)
        documents = DocumentClient(user_agent, throttle=sec.throttle)
    for symbol in dict.fromkeys(args.symbol or LISTED_EARNINGS_ISSUERS):
        cik, exchange = EARNINGS_EXPORT_LISTINGS[symbol]
        if args.refresh:
            try:
                refresh_listed_earnings(archive, sec, documents, symbol, history_depth=args.history_depth)
            except (OSError, ResearchError, ValueError):
                pass
        reports = archive.history(cik) if args.export_history else archive.releases(cik)
        if not reports:
            parser.error(f"No verified earnings exhibit is retained for {symbol}.")
        exported[f"{cik}:{symbol}:{exchange}"] = reports
    encoded = json.dumps(exported, sort_keys=True, separators=(",", ":")) + "\n"
    args.output.write_text(encoded, encoding="utf-8")
    print("Exported " + ", ".join(f"{key.split(':')[1]} {len(reports)}" for key, reports in exported.items()))


if __name__ == "__main__":
    main()

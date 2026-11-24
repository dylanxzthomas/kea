"""Export long-term iPhone financial histories from retained, verified SEC originals."""

import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from types import SimpleNamespace

from .market_history import MarketHistory
from .owner_listings import OwnerSECListings, _clock, _issuer_financials
from .research_api import utc_now


def export_history(sec_cache, included_screens, symbols, now):
    if not 1 <= len(symbols) <= 40 or len(set(symbols)) != len(symbols):
        raise ValueError("Choose one to forty distinct ticker symbols.")
    database = sec_cache / "market-history.sqlite3"
    if not database.is_file():
        raise ValueError("The SEC financial archive is missing.")
    listing_store = OwnerSECListings(SimpleNamespace(cache_dir=sec_cache))
    catalog = listing_store._stored(_clock(now))
    if catalog is None:
        raise ValueError("A verified cached SEC directory is required.")
    _, listings = catalog
    screens = json.loads(included_screens.read_text(encoding="utf-8"))
    included_listings = (row["listing"] for screen in screens for row in screen["results"])
    included = {(entry["symbol"], entry["cik"], entry["exchange"]) for entry in included_listings}
    archive = MarketHistory(database)
    histories = {}
    for symbol in symbols:
        matches = [listing for key, listing in listings.items() if key in included and listing["symbol"] == symbol]
        if len(matches) != 1:
            raise ValueError(f"The included catalog must have one exact listing for {symbol}.")
        listing = matches[0]
        cik = listing["cik"]
        snapshot = archive.latest_snapshot(cik, now)
        if snapshot is None:
            raise ValueError(f"No retained Company Facts receipt for {symbol}.")
        meta, raw = snapshot
        if sha256(raw).hexdigest() != meta["raw_sha256"] or meta["source_url"] != f"https://data.sec.gov/api/xbrl/companyfacts/CIK{cik}.json":
            raise ValueError(f"The retained Company Facts receipt for {symbol} has an invalid source or checksum.")
        facts = json.loads(raw, parse_float=Decimal)
        fields = _issuer_financials(listing, facts, meta["retrieved_at"], extended=True, as_reported=True)
        annual, quarterly = fields["annual_metrics"], fields["quarterly_metrics"]
        if not annual and not quarterly:
            raise ValueError(f"The retained receipt has no comparable figures for {symbol}.")
        key = ":".join((cik, symbol, listing["exchange"]))
        histories[key] = {
            "schema_version": "sec-listing-detail-v1",
            "financials_depth": "extended",
            "listing": listing,
            "filings_retrieved_at": None,
            "filings": [],
            "financials_retrieved_at": fields["financials_retrieved_at"],
            "annual_metrics": annual,
            "quarterly_metrics": quarterly,
            **{field: fields[field] for field in ("balance_sheets", "cash_flow_statements") if field in fields},
        }
    encoded = json.dumps(histories, sort_keys=True, separators=(",", ":")).encode("utf-8") + b"\n"
    if len(encoded) > 2_000_000:
        raise ValueError("The selected listing histories exceed the iPhone bundle limit.")
    return encoded


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache", required=True, type=Path)
    parser.add_argument("--included-screens", required=True, type=Path)
    parser.add_argument("--symbol", required=True, action="append")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.output.resolve() == args.included_screens.resolve() or args.output.resolve().is_relative_to(args.sec_cache.resolve()):
        parser.error("Choose an output path separate from the verified SEC source files.")
    try:
        data = export_history(args.sec_cache, args.included_screens, args.symbol, utc_now())
        args.output.write_bytes(data)
    except (KeyError, TypeError, ValueError, OSError) as error:
        parser.error(str(error))
    print(f"Exported histories for {len(args.symbol)} verified SEC listings.")


if __name__ == "__main__":
    main()

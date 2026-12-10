"""Export long-term iPhone financial histories from retained, verified SEC originals.

Design: docs/design/company-research.md
"""

import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from types import SimpleNamespace

from .asml_interim import ASML_LISTING, load_asml_metrics
from .market_history import MarketHistory
from .owner_business import ListedBusinessSources
from .owner_listings import OwnerSECListings, _clock, _company_profile, _filed_records, _issuer_financials
from .research_api import MAX_LISTING_SUBMISSIONS_BYTES, SubmissionsSnapshot, utc_now
from .spotify_interim import SPOTIFY_LISTING, load_spotify_metrics


# Match IncludedListedFinancialHistory's bounds in the iPhone app.
_HISTORY_LIMIT = 72
_MAX_INCLUDED_BYTES = 4_000_000


def _included_submissions(sec_cache, listing, now):
    path = sec_cache / f"{listing['cik']}.json"
    if not path.is_file():
        return {"filings_retrieved_at": None, "filings": []}
    if path.stat().st_size > MAX_LISTING_SUBMISSIONS_BYTES + 1_000:
        raise ValueError(f"The retained submissions for {listing['symbol']} exceed their byte bound.")
    cache = json.loads(path.read_text(encoding="utf-8"))
    if _clock(cache["retrieved_at"]) > _clock(now):
        raise ValueError(f"The retained submissions for {listing['symbol']} have a future retrieval time.")
    snapshot = SubmissionsSnapshot(cache["payload"], cache["retrieved_at"], "cached_snapshot")
    filings = _filed_records(listing, snapshot)
    profile = _company_profile(snapshot, filings)
    if report := profile["business_report"]:
        passages = ListedBusinessSources(sec_cache).read(listing["cik"], report, now=now)
        if passages is not None:
            profile["business_passages"] = passages
    return {"filings_retrieved_at": snapshot.retrieved_at, "filings": filings[:12], "company_profile": profile}


def export_history(sec_cache, included_screens, symbols, now, *, spotify_sources=None, asml_sources=None,
                   allow_unscreened_listed=False):
    """Encode long-term financial histories for the given symbols as JSON bytes for the iPhone bundle.

    Each symbol must map to one verified cached listing with a hash-checked
    Company Facts snapshot. Spotify and ASML quarters can come from their 6-K
    readers. Raises ValueError if the output exceeds the bundle size limit.
    """
    if not 1 <= len(symbols) <= _HISTORY_LIMIT or len(set(symbols)) != len(symbols):
        raise ValueError(f"Choose one to {_HISTORY_LIMIT} distinct ticker symbols.")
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
        matches = [listing for key, listing in listings.items()
                   if listing["symbol"] == symbol and (key in included or allow_unscreened_listed)]
        if len(matches) != 1:
            raise ValueError(f"The selected catalog must have one exact listing for {symbol}.")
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
            **_included_submissions(sec_cache, listing, now),
            "financials_retrieved_at": fields["financials_retrieved_at"],
            "annual_metrics": annual,
            "quarterly_metrics": quarterly,
            **{field: fields[field] for field in ("balance_sheets", "cash_flow_statements") if field in fields},
        }
        sources = {SPOTIFY_LISTING: spotify_sources, ASML_LISTING: asml_sources}.get(key)
        if sources is not None:
            capture = json.loads((sec_cache / f"{cik}.json").read_text(encoding="utf-8"))
            submissions = SubmissionsSnapshot(capture["payload"], capture["retrieved_at"], "cached_snapshot")
            original_filings = _filed_records(listing, submissions)
            if key == SPOTIFY_LISTING:
                metrics, checked_at = load_spotify_metrics(sources, original_filings, now=now)
            else:
                metrics, checked_at = load_asml_metrics(sources, original_filings, submissions.payload, now=now)
            histories[key]["quarterly_metrics"] = metrics
            histories[key]["financials_retrieved_at"] = max(checked_at, fields["financials_retrieved_at"], key=_clock)
    encoded = json.dumps(histories, sort_keys=True, separators=(",", ":")).encode("utf-8") + b"\n"
    if len(encoded) > _MAX_INCLUDED_BYTES:
        raise ValueError("The selected listing histories exceed the iPhone bundle limit.")
    return encoded


def main():
    """CLI: export histories for the chosen symbols to a file outside the SEC cache."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache", required=True, type=Path)
    parser.add_argument("--included-screens", required=True, type=Path)
    parser.add_argument("--symbol", required=True, action="append")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--spotify-sources", type=Path, help="Directory of retained original Spotify 6-Ks and their acquisition receipts.")
    parser.add_argument("--asml-sources", type=Path, help="Directory of retained original ASML exhibit/index pairs and their acquisition receipts.")
    parser.add_argument("--allow-unscreened-listed", action="store_true",
                        help="Use exact SEC directory listings with verified histories even if no screen ranks them.")
    args = parser.parse_args()
    if args.output.resolve() == args.included_screens.resolve() or args.output.resolve().is_relative_to(args.sec_cache.resolve()):
        parser.error("Choose an output path separate from the verified SEC source files.")
    try:
        data = export_history(args.sec_cache, args.included_screens, args.symbol, utc_now(),
                              spotify_sources=args.spotify_sources, asml_sources=args.asml_sources,
                              allow_unscreened_listed=args.allow_unscreened_listed)
        args.output.write_bytes(data)
    except (KeyError, TypeError, ValueError, OSError) as error:
        parser.error(str(error))
    print(f"Exported histories for {len(args.symbol)} verified SEC listings.")


if __name__ == "__main__":
    main()

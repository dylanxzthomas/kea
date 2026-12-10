"""Export a dated, model-free iPhone screener snapshot from cached public SEC data.

Design: docs/design/company-research.md
"""

import argparse
import json
from pathlib import Path
import sqlite3
from types import SimpleNamespace

from .market_history import MarketHistory
from .owner_industry import INDUSTRY_CLASSIFICATION_SOURCE, SECIndustryIndex
from .owner_listings import OwnerSECListings, _clock
from .owner_stock_screen import LIABILITIES_FIELD, PROFIT_MARGIN_FIELDS, GrowthAndMargin, read_reported_screen, supported_screen
from .research_api import utc_now


def industry_snapshot(database, screens):
    """SEC industry assignments for every issuer in the given screens, as of the oldest screen date."""
    as_of = min(screen["as_of"] for screen in screens)
    issuers = {row["listing"]["cik"] for screen in screens for row in screen["results"]}
    assignments = SECIndustryIndex(database).included_screen_assignments(issuers, now=as_of)
    return {"schema_version": "sec-included-screen-industries-v1", "as_of": as_of,
            "source_url": INDUSTRY_CLASSIFICATION_SOURCE, "assignments": assignments}


def main():
    """CLI: compute every reported screen from cached SEC data and write the screener snapshot (and optional industry file)."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--industry-output", type=Path)
    options = parser.parse_args()
    database = options.sec_cache / "market-history.sqlite3"
    if not database.is_file():
        parser.error("The SEC financial archive is missing.")
    outputs = [path.resolve() for path in (options.output, options.industry_output) if path is not None]
    source_paths = (database.resolve(), (options.sec_cache / "sec-listings.json").resolve())
    if len(set(outputs)) != len(outputs) or any(path in source_paths for path in outputs):
        parser.error("Choose an output path outside the source files.")

    now = utc_now()
    listings = OwnerSECListings(SimpleNamespace(cache_dir=options.sec_cache))
    catalog = listings._stored(_clock(now))
    if catalog is None:
        parser.error("A verified cached SEC listings catalog is required.")
    archive = MarketHistory(database)
    screens = []
    for metric in ("revenue_growth", "operating_margin", "operating_margin_change", "cash_flow_margin",
                   "free_cash_flow_margin", LIABILITIES_FIELD, *PROFIT_MARGIN_FIELDS):
        for period in ("quarterly", "annual"):
            if not supported_screen(metric, period, expanded=True):
                continue
            filters = [None, GrowthAndMargin(-100, -1000)] if metric in ("revenue_growth", "operating_margin") else [None]
            for criteria in filters:
                screens.append(read_reported_screen(archive, catalog, metric=metric, period=period, now=now,
                                                    expanded=True, criteria=criteria, include_all_results=True))
    if not all(screen["results"] for screen in screens):
        parser.error("The archive does not cover all included stock screens.")
    if options.industry_output:
        try:
            included = industry_snapshot(database, screens)
        except sqlite3.Error:
            parser.error("The verified SEC industry index is missing or could not be read.")
        if not included["assignments"]:
            parser.error("The archive has no verified classifications for included stocks.")
        options.industry_output.write_text(json.dumps(included, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
    options.output.write_text(json.dumps(screens, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Exported {len(screens)} SEC screens with {sum(len(screen['results']) for screen in screens)} ranked rows.")


if __name__ == "__main__":
    main()

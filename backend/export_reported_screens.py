"""Export a dated, model-free iPhone screener snapshot from cached public SEC data."""

import argparse
import json
from pathlib import Path
from types import SimpleNamespace

from .market_history import MarketHistory
from .owner_listings import OwnerSECListings, _clock
from .owner_stock_screen import LIABILITIES_FIELD, GrowthAndMargin, read_reported_screen, supported_screen
from .research_api import utc_now


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    options = parser.parse_args()
    database = options.sec_cache / "market-history.sqlite3"
    if not database.is_file():
        parser.error("The SEC financial archive is missing.")
    if options.output.resolve() in (database.resolve(), (options.sec_cache / "sec-listings.json").resolve()):
        parser.error("Choose an output path outside the source files.")

    now = utc_now()
    listings = OwnerSECListings(SimpleNamespace(cache_dir=options.sec_cache))
    catalog = listings._stored(_clock(now))
    if catalog is None:
        parser.error("A verified cached SEC listings catalog is required.")
    archive = MarketHistory(database)
    screens = []
    for metric in ("revenue_growth", "operating_margin", "operating_margin_change", "cash_flow_margin", "free_cash_flow_margin", LIABILITIES_FIELD):
        for period in ("quarterly", "annual"):
            if not supported_screen(metric, period, expanded=True):
                continue
            filters = [None, GrowthAndMargin(-100, -1000)] if metric in ("revenue_growth", "operating_margin") else [None]
            for criteria in filters:
                screens.append(read_reported_screen(archive, catalog, metric=metric, period=period, now=now,
                                                    expanded=True, criteria=criteria, include_all_results=True))
    if not all(screen["results"] for screen in screens):
        parser.error("The archive does not cover all included stock screens.")
    options.output.write_text(json.dumps(screens, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Exported {len(screens)} SEC screens with {sum(len(screen['results']) for screen in screens)} ranked rows.")


if __name__ == "__main__":
    main()

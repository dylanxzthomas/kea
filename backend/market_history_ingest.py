"""Refresh specific US-listed issuers from the SEC Company Facts API.

Design: docs/design/data-sources.md
"""

import argparse
from collections import defaultdict
from datetime import timedelta
import json
import os
from pathlib import Path
import re
import sqlite3
import sys

from .market_history import MarketHistory, SEC_FACTS_BASE
from .owner_listings import OwnerSECListings, _clock
from .research_api import MAX_COMPANY_FACTS_BYTES, ResearchError, SECClient, utc_now, validate_user_agent


_SYMBOL = re.compile(r"[A-Z0-9][A-Z0-9.-]{0,19}\Z", re.ASCII)
_BATCH_LIMIT = 100
_MIN_AGE = timedelta(hours=20)
_REQUEST_DEADLINE = 12


def ingest_listed_history(archive, sec, symbols, *, now=utc_now):
    """Verify exact SEC ticker identities, then retain one current payload per issuer."""
    symbols = tuple(symbols)
    if not 1 <= len(symbols) <= _BATCH_LIMIT or any(not isinstance(value, str) or not _SYMBOL.fullmatch(value) for value in symbols):
        raise ValueError("Choose up to 100 exact SEC ticker symbols.")
    symbols = tuple(dict.fromkeys(symbols))
    sec.user_agent = validate_user_agent(sec.user_agent)
    catalog = OwnerSECListings(sec, now=now)._current(sec.monotonic() + _REQUEST_DEADLINE)
    if catalog is None or _clock(now()) - _clock(catalog[0]) > timedelta(days=1):
        raise ResearchError("A current SEC listing directory is required.")
    symbols_set = set(symbols)
    resolved = defaultdict(set)
    for symbol, cik, _ in catalog[1]:
        if symbol in symbols_set:
            resolved[symbol].add(cik)
    checked_issuers = {}
    for symbol in symbols:
        candidates = resolved[symbol]
        if len(candidates) != 1:
            yield {"symbol": symbol, "cik": None, "status": "unconfirmed"}
            continue
        cik = next(iter(candidates))
        if cik not in checked_issuers:
            try:
                checked = archive.last_verified_at(cik)
                current = _clock(now())
                if checked and current - _MIN_AGE <= _clock(checked) <= current:
                    status = "recently_verified"
                else:
                    raw = sec.fetcher(f"{SEC_FACTS_BASE}{cik}.json", deadline=sec.monotonic() + _REQUEST_DEADLINE,
                                      maximum_bytes=MAX_COMPANY_FACTS_BYTES)
                    acquired = now()
                    status = "indexed" if archive.index_company_facts(cik, raw, retrieved_at=acquired, now=acquired) else "verified_unchanged"
            except (ResearchError, sqlite3.Error, ValueError, RecursionError, OSError):
                status = "unavailable"
            checked_issuers[cik] = status
        yield {"symbol": symbol, "cik": cik, "status": checked_issuers[cik]}


def main(argv=None):
    """CLI: refresh the given symbols from SEC Company Facts into the market-history database."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, type=Path)
    parser.add_argument("--sec-cache-directory", required=True, type=Path)
    parser.add_argument("--symbol", action="append", required=True, type=str.upper)
    args = parser.parse_args(argv)
    sec = SECClient(os.environ.get("SEC_USER_AGENT", ""), cache_dir=args.sec_cache_directory)
    try:
        for row in ingest_listed_history(MarketHistory(args.database), sec, args.symbol):
            print(json.dumps(row, separators=(",", ":")), flush=True)
    except (ValueError, ResearchError) as error:
        parser.error(str(error))
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Read attributed analyst estimates and rating changes for the private company reader.

Design: docs/design/data-sources.md
"""
from decimal import Decimal, DecimalException
from http.client import HTTPException
import json
import re
import time
from urllib.parse import urlencode
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

from .financial_history import _exact_number
from .research_api import NoRedirect, utc_now, valid_filing_date


ANALYST_ROUTE = "/owner/v1/analyst"
LISTING_ANALYST_ROUTE = "/owner/v1/listing-analyst"
ANALYST_SYMBOLS = frozenset({"AAPL", "AMD", "AMZN", "AVGO", "COST", "GOOG", "GOOGL", "META", "MSFT", "NVDA", "TSLA", "TSM"})
_FMP_ROOT = "https://financialmodelingprep.com/stable/"
_FMP_DOCS = "https://site.financialmodelingprep.com/developer/docs/stable/"
_MAX_BYTES = 256 * 1024
_READ_SECONDS = 4


def analyst_snapshot(symbol, cik, *, provider=None, estimates_at=None, ratings_at=None, estimates=(), ratings=(), verified_listing=False):
    """Build an analyst-snapshot-v1 reply.

    Status: 'unsupported' for symbols without coverage (unless the listing is
    verified), 'available' with data, 'unavailable' when a provider returned
    nothing, 'not_configured' when there is no provider.
    """
    if not verified_listing and symbol not in ANALYST_SYMBOLS:
        status = "unsupported"
    else:
        status = "available" if estimates_at or ratings_at else "unavailable" if provider else "not_configured"
    return {"schema_version": "analyst-snapshot-v1", "symbol": symbol, "cik": cik,
            "provider": provider, "estimates_retrieved_at": estimates_at, "ratings_retrieved_at": ratings_at,
            "annual_estimates": list(estimates), "rating_actions": list(ratings),
            "status": status}


def _records(rows, symbol):
    if (type(rows) is not list or len(rows) > 1000
            or any(type(row) is not dict or row.get("symbol") != symbol for row in rows)):
        raise ValueError("Unexpected analyst provider response.")
    return rows


def _range(row, name, count_field, *, nonnegative=False):
    count = row.get(count_field)
    values = tuple(row.get(f"{name}{suffix}") for suffix in ("Low", "Avg", "High"))
    exact = tuple(_exact_number(value) for value in values)
    if type(count) is not int or not 0 < count <= 500 or None in exact:
        return None
    low, avg, high = values
    if not low <= avg <= high or (nonnegative and low < 0):
        return None
    return dict(zip(("low", "average", "high"), exact, strict=True), contributors=count)


def _annual(rows, symbol, today):
    periods, conflicting = {}, set()
    for row in _records(rows, symbol):
        end = row.get("date")
        if not valid_filing_date(end) or end < today:
            continue
        revenue = _range(row, "revenue", "numAnalystsRevenue", nonnegative=True)
        eps = _range(row, "eps", "numAnalystsEps")
        if revenue is None and eps is None:
            continue
        estimate = {"period_end": end, "revenue": revenue, "eps": eps}
        if end in periods and estimate != periods[end]:
            conflicting.add(end)
        periods.setdefault(end, estimate)
    return [periods[end] for end in sorted(periods.keys() - conflicting)[:5]]


def _text(value, limit):
    if isinstance(value, str) and 0 < len(value) <= limit and value.isprintable() and value.strip():
        return " ".join(value.split())
    return None


def _rating_actions(rows, symbol, today):
    changes = set()
    for row in _records(rows, symbol):
        day = row.get("date")
        firm = _text(row.get("gradingCompany"), 120)
        previous = _text(row.get("previousGrade"), 48)
        current = _text(row.get("newGrade"), 48)
        action = _text(row.get("action"), 32)
        if valid_filing_date(day) and day <= today and firm and current and action:
            changes.add((day, firm, current, action, previous or ""))
    keys = ("date", "firm", "new_grade", "action", "previous_grade")
    ordered = sorted(changes, key=lambda entry: (-int(entry[0].replace("-", "")), *entry[1:]))[:12]
    return [dict(zip(keys, (*row[:-1], row[-1] or None), strict=True)) for row in ordered]


class OwnerAnalystCoverage:
    """Server-only credentials. Each endpoint has an independent retrieval time."""

    def __init__(self, key, *, now=utc_now, open_request=None, monotonic=time.monotonic):
        if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9_-]{12,128}", key, re.ASCII):
            raise ValueError("A dedicated analyst data credential is required.")
        self._key = key
        self._now = now
        self._open = open_request or build_opener(ProxyHandler({}), NoRedirect()).open
        self._clock = monotonic

    def _load(self, endpoint, **query):
        address = _FMP_ROOT + endpoint + "?" + urlencode(query)
        request = Request(address, headers={"apikey": self._key, "Accept": "application/json"})
        try:
            start = self._clock()
            with self._open(request, timeout=_READ_SECONDS) as response:
                if response.geturl() != address or response.status != 200:
                    return None
                raw = response.read(_MAX_BYTES + 1)
            if len(raw) <= _MAX_BYTES and self._clock() - start <= _READ_SECONDS:
                return json.loads(raw, parse_float=Decimal)
        except HTTPError as error:
            error.close()
        except (OSError, HTTPException, ValueError, DecimalException, RecursionError):
            return None
        return None

    def read(self, symbol, cik):
        """Return the analyst snapshot for a symbol; unsupported symbols get an empty 'unsupported' reply."""
        if symbol not in ANALYST_SYMBOLS:
            return analyst_snapshot(symbol, cik)
        return self._read(symbol, cik)

    def read_listing(self, listing):
        """The owner route verifies the issuer and ticker in the current SEC catalog first."""
        return self._read(listing["symbol"], listing["cik"], verified_listing=True)

    def _read(self, symbol, cik, *, verified_listing=False):
        provider = {"name": "Financial Modeling Prep", "estimates_reference": _FMP_DOCS + "financial-estimates",
                    "ratings_reference": _FMP_DOCS + "grades"}
        estimates = self._load("analyst-estimates", symbol=symbol, period="annual", page=0, limit=10)
        estimates_at = ratings_at = None
        try:
            retrieved_at = self._now()
            estimates = _annual(estimates, symbol, retrieved_at[:10])
            estimates_at = retrieved_at
        except (ValueError, DecimalException):
            estimates = []
        ratings = self._load("grades", symbol=symbol)
        try:
            retrieved_at = self._now()
            ratings = _rating_actions(ratings, symbol, retrieved_at[:10])
            ratings_at = retrieved_at
        except ValueError:
            ratings = []
        return analyst_snapshot(symbol, cik, provider=provider, estimates_at=estimates_at, ratings_at=ratings_at,
                                estimates=estimates, ratings=ratings, verified_listing=verified_listing)

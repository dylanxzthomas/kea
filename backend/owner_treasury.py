"""A dated U.S. Treasury reference for USD valuation assumptions.

Design: docs/design/data-sources.md
"""
import csv
from datetime import date, timedelta
from decimal import Decimal
from hashlib import sha256
from http.client import HTTPException
from io import StringIO
import re
import threading
import time
from urllib.request import Request, build_opener
from zoneinfo import ZoneInfo

from .research_api import NoRedirect, utc_now
from .source_documents import _stamp


TREASURY_ROUTE = "/owner/v1/treasury-reference"
TREASURY_SOURCE = "https://fred.stlouisfed.org/series/DGS10"
_FEED = "https://fred.stlouisfed.org/graph/fredgraph.csv?id=DGS10&cosd="
_US_EAST = ZoneInfo("America/New_York")
_MAX_BYTES = 8 * 1024
_TIMEOUT = 5
_REFRESH = 60 * 60
_RETRY = 60
_MAX_AGE = timedelta(days=10)
_WINDOW = timedelta(days=52)
_OBSERVATIONS = 22
_RATE = re.compile(r"(?:0|[1-9][0-9]?)(?:\.[0-9]{1,4})?\Z", re.ASCII)


def treasury_observations(raw, start, end):
    """Parse FRED's DGS10 CSV into the latest 22 dated ten-year yield observations.

    Blank or '.' rows (non-trading days) are skipped; out-of-order dates,
    weekend values or yields outside 0-50% raise ValueError.
    """
    if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
        raise ValueError("Expected a bounded DGS10 source.")
    reader = csv.reader(StringIO(raw.decode("utf-8-sig")), strict=True)
    if next(reader, None) != ["observation_date", "DGS10"]:
        raise ValueError("FRED did not return the expected series.")
    rows = []
    previous = start - timedelta(days=1)
    for row in reader:
        if len(row) != 2 or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", row[0], re.ASCII):
            raise ValueError("The observation date is ambiguous.")
        observed = date.fromisoformat(row[0])
        if not previous < observed <= end:
            raise ValueError("Daily observations must be in order and within the requested range.")
        previous = observed
        if row[1] in {"", "."}:
            continue
        if observed.weekday() >= 5 or not _RATE.fullmatch(row[1]) or not 0 <= Decimal(row[1]) <= 50:
            raise ValueError("The source did not return a ten-year yield percentage.")
        rows.append({"date": row[0], "percent": row[1]})
    if not rows:
        raise ValueError("The feed has no recent yield observations.")
    return rows[-_OBSERVATIONS:]


def _fetch(url):
    request = Request(url, headers={"Accept": "text/csv", "Accept-Encoding": "identity", "User-Agent": "Kea valuation reference/1.0"})
    deadline = time.monotonic() + _TIMEOUT
    with build_opener(NoRedirect).open(request, timeout=_TIMEOUT) as response:
        if (response.status != 200 or response.geturl() != url or response.headers.get_content_type() not in {"text/csv", "application/csv"}
                or response.headers.get("Content-Encoding", "identity").lower() != "identity"):
            raise ValueError("Unexpected response for the official DGS10 download.")
        data = bytearray()
        while len(data) <= _MAX_BYTES and time.monotonic() < deadline:
            chunk = response.read1(_MAX_BYTES + 1 - len(data))
            if not chunk:
                return bytes(data)
            data.extend(chunk)
        raise ValueError("The DGS10 download exceeded its read limit.")


class OwnerTreasury:
    """Cached ten-year US Treasury yield (FRED DGS10) for valuation assumptions; refreshed at most hourly."""
    def __init__(self, *, now=utc_now, clock=time.monotonic, fetch=_fetch):
        self._now, self._clock, self._fetch = now, clock, fetch
        self._lock = threading.Lock()
        self._refresh_at = 0
        self._capture = None

    def reference(self):
        """Return the fred-treasury-reference-v1 payload, refreshing first if due.

        Only one caller refreshes at a time; others read the last capture. Status is
        'stale' when the last observation is over 4 days old or the capture over an
        hour old, and 'unavailable' when the last observation is over 10 days old.
        """
        clock = self._clock()
        if clock >= self._refresh_at and self._lock.acquire(blocking=False):
            try:
                if clock >= self._refresh_at:
                    self._refresh()
            finally:
                self._lock.release()
        result = {"schema_version": "fred-treasury-reference-v1", "series": "DGS10", "currency": "USD", "unit": "percent",
                  "source_url": TREASURY_SOURCE, "status": "unavailable", "retrieved_at": None, "source_sha256": None, "observations": []}
        if self._capture is None:
            return result
        acquired, digest, rows = self._capture
        now = _stamp(self._now())
        last_day = date.fromisoformat(rows[-1]["date"])
        age = now.astimezone(_US_EAST).date() - last_day
        if age > _MAX_AGE:
            return result
        stale = age > timedelta(days=4) or now - _stamp(acquired) > timedelta(seconds=_REFRESH)
        return {**result, "status": "stale" if stale else "available", "retrieved_at": acquired, "source_sha256": digest, "observations": rows}

    def _refresh(self):
        try:
            day = _stamp(self._now()).astimezone(_US_EAST).date()
            start = day - _WINDOW
            raw = self._fetch(f"{_FEED}{start.isoformat()}&coed={day.isoformat()}")
            rows = treasury_observations(raw, start, day)
            self._capture = (self._now(), sha256(raw).hexdigest(), rows)
            self._refresh_at = self._clock() + _REFRESH
        except (OSError, HTTPException, csv.Error, ValueError):
            self._refresh_at = self._clock() + _RETRY

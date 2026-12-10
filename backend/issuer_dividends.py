"""Read original cash-distribution dates and amounts by listed security.

Design: docs/design/data-sources.md
"""
from calendar import monthrange
from datetime import date
from decimal import Decimal
from hashlib import sha256
from html import unescape
from http.client import HTTPException
import re
import threading
import time

from .documents import _VisibleTextParser, _reject_block_page
from .issuer_calendar import _MAX_BYTES, _MAX_STALE, _RETRY, _TTL, _fetch
from .research_api import utc_now
from .source_documents import _stamp


DIVIDEND_ROUTE = "/owner/v1/dividend-schedule"
TSM_DIVIDEND_URL = "https://investor.tsmc.com/english/latest-dividend"
_TABLE = re.compile(r'<table class="cols-[1-4]">(.*?)</table>', re.S)
_ROW = re.compile(r"<tr>(.*?)</tr>", re.S)
_CELL = re.compile(r"<(td|th)\b[^>]*>(.*?)</\1>", re.S)
_QUARTER = re.compile(r"([1-4])Q([0-9]{2})", re.ASCII)
_DATE = r"([0-9]{4}/[0-9]{2}/[0-9]{2})"
_TIME = re.compile(r'<time datetime="([0-9]{4}-[0-9]{2}-[0-9]{2})T[0-9]{2}:[0-9]{2}:[0-9]{2}Z"[^>]*>')
_PRICE = r"([0-9]{1,3}(?:\.[0-9]{1,8})?)"
_MONEY = re.compile(r"NT\$" + _PRICE + r" per common share (~?)US\$" + _PRICE + r" per ADR", re.ASCII)
_ANNOUNCEMENT = re.compile(r'<a href="(https://pr\.tsmc\.com/english/news/[0-9]{1,8})">([^<>]+)</a>')


def _plain(html):
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    return " ".join(parser.visible_text().split())


def _cells(row):
    return [value for _, value in _CELL.findall(row)]


def _date_pair(cell):
    match = re.fullmatch(_DATE + r" \(Common Shares\) " + _DATE + r" \(ADR\)", _plain(cell))
    if match is None:
        raise ValueError("The issuer must identify the dates for both securities.")
    return _checked_dates(cell, match.groups())


def _checked_dates(cell, displayed):
    days = tuple(date.fromisoformat(value.replace("/", "-")) for value in displayed)
    if [day.isoformat() for day in days] != _TIME.findall(cell):
        raise ValueError("The displayed and tagged dividend dates disagree.")
    return days


def parse_tsm_dividends(raw, checked_at):
    """Parse TSMC's official dividend page into per-quarter payment rows.

    The page must contain exactly one dividend table with the expected row
    labels; each column must match its quarter and announcement link, or
    ValueError is raised.
    """
    if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
        raise ValueError("The dividend source is empty or too large.")
    now = _stamp(checked_at)
    html = raw.decode("utf-8-sig")
    tables = _TABLE.findall(html)
    tables = [table for table in tables if 'view-field-ex-dividend-date-table-column' in table]
    if len(tables) != 1:
        raise ValueError("Expected a single official dividend table.")
    _reject_block_page(html, _plain(tables[0]))
    rows = [_cells(row) for row in _ROW.findall(tables[0])]
    labels = ["", "Ex-Dividend Date", "Record Date", "Cash Dividend", "Distribution Date", "Detailed Announcement"]
    if (len(rows) != len(labels) or not 2 <= len(rows[0]) <= 5
            or any(len(row) != len(rows[0]) for row in rows)
            or [_plain(row[0]) for row in rows] != labels):
        raise ValueError("The dividend theme does not establish the expected row and column identities.")
    payments = []
    for heading, ex, record, cash, payout, announcement in list(zip(*rows))[1:]:
        caption = _plain(heading)
        quarter = _QUARTER.fullmatch(caption)
        ex_date = re.fullmatch(_DATE, _plain(ex))
        amounts = _MONEY.fullmatch(_plain(cash))
        link = _ANNOUNCEMENT.fullmatch(announcement.strip())
        if not quarter or not ex_date or not amounts or not link or unescape(link[2]) != caption + " Announcement":
            raise ValueError("The issuer dividend column could not be matched to its quarter and announcement.")
        year, number = 2000 + int(quarter[2]), int(quarter[1])
        end = date(year, number * 3, monthrange(year, number * 3)[1])
        ex_day, = _checked_dates(ex, ex_date.groups())
        ordinary_record, ads_record = _date_pair(record)
        ordinary_pay, ads_pay = _date_pair(payout)
        ordinary_amount, estimate, ads_amount = amounts.groups()
        if (not end < ex_day <= ordinary_record <= ordinary_pay or not ex_day <= ads_record <= ads_pay
                or (max(ordinary_pay, ads_pay) - end).days > 365 or end > now.date()
                or not 0 < Decimal(ordinary_amount) <= 100 or not 0 < Decimal(ads_amount) <= 100):
            raise ValueError("The disclosed distribution values and fiscal interval conflict.")
        payments.append({
            "fiscal_year": year, "fiscal_quarter": number, "ex_dividend_date": ex_day.isoformat(),
            "announcement_url": link[1],
            "ads": {"currency": "USD", "amount": ads_amount, "estimated": estimate == "~",
                    "record_date": ads_record.isoformat(), "payment_date": ads_pay.isoformat()},
            "common": {"currency": "TWD", "amount": ordinary_amount, "estimated": False,
                       "record_date": ordinary_record.isoformat(), "payment_date": ordinary_pay.isoformat()},
        })
    keys = {(row["fiscal_year"], row["fiscal_quarter"]) for row in payments}
    if len(keys) != len(payments):
        raise ValueError("The issuer dividend table repeats a fiscal quarter.")
    return sorted(payments, key=lambda row: (row["fiscal_year"], row["fiscal_quarter"]), reverse=True)


class IssuerDividends:
    """Retain the last successful bounded disclosure across temporary source failures."""
    def __init__(self, *, fetcher=_fetch, now=utc_now, clock=time.monotonic):
        self._fetch, self._now, self._clock = fetcher, now, clock
        self._lock = threading.Lock()
        self._retry_at = 0
        self._capture = None

    def schedule(self):
        """Return issuer-dividend-schedule-v1 for TSM, refreshing first if due.

        Only one caller refreshes at a time. Status is 'checked' within the TTL,
        'stale' after it, and 'unavailable' past the maximum staleness or before
        the first successful read. Timing constants come from issuer_calendar.
        """
        reading = self._clock()
        if reading >= self._retry_at and self._lock.acquire(blocking=False):
            try:
                if reading >= self._retry_at:
                    self._refresh()
            finally:
                self._lock.release()
        captured = self._capture
        reply = {"schema_version": "issuer-dividend-schedule-v1", "symbol": "TSM", "cik": "0001046179",
                 "source_url": TSM_DIVIDEND_URL, "status": "unavailable", "checked_at": None, "source_sha256": None, "payments": []}
        if captured is None:
            return reply
        last, checked, digest, payments = captured
        elapsed = self._clock() - last
        if elapsed > _MAX_STALE:
            return reply
        return {**reply, "status": "checked" if elapsed < _TTL else "stale", "checked_at": checked,
                "source_sha256": digest, "payments": payments}

    def _refresh(self):
        try:
            raw = self._fetch(TSM_DIVIDEND_URL)
            checked = self._now()
            payments = parse_tsm_dividends(raw, checked)
            obtained = self._clock()
            self._capture = (obtained, checked, sha256(raw).hexdigest(), payments)
            self._retry_at = obtained + _TTL
        except (OSError, HTTPException, ValueError, RecursionError):
            self._retry_at = self._clock() + _RETRY

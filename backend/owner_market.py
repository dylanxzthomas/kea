"""Private, optional market data from Alpaca's IEX feed."""
from __future__ import annotations

from collections import OrderedDict
from datetime import date, datetime, time as wall_time, timedelta, timezone
from decimal import Decimal
from http.client import HTTPException
import json
import re
import threading
import time
from urllib import error, request
from urllib.parse import urlencode
from weakref import WeakValueDictionary
from zoneinfo import ZoneInfo

from .research import _instant
from .research_api import COMPANY_BY_SYMBOL, NoRedirect, RequestThrottle, utc_now


MARKET_PREFIX = "/owner/v1/market/"
MARKET_BENCHMARK_ROUTE = "/owner/v1/market-benchmark"
MARKET_BENCHMARK_TICKER = "SPY"
MARKET_BENCHMARK_TICKERS = frozenset({MARKET_BENCHMARK_TICKER, "QQQ"})
LISTING_MARKET_ROUTE = "/owner/v1/listing-market"
LISTING_QUOTES_ROUTE = "/owner/v1/listing-quotes"
MARKET_RANGES = {"1D": (7, "5Min"), "1W": (7, "30Min"), "1M": (30, "1Day"),
                 "3M": (90, "1Day"), "1Y": (365, "1Day")}
_FEED = "Alpaca IEX"
_BASE_URL = "https://data.alpaca.markets/v2/stocks"
_NEW_YORK = ZoneInfo("America/New_York")
_FIRST_TRADING_DAY = {"ANT": date(2026, 11, 19)}
_MAX_POINTS = 650
_MAX_BODY = 384_000
_MAX_PAGES = 3
_TOKEN = re.compile(r"[A-Za-z0-9_-]{1,512}\Z", re.ASCII)
_EQUITY_TICKER = re.compile(r"[A-Z0-9][A-Z0-9.-]{0,19}\Z", re.ASCII)
_QUOTE_LIMIT = 128
_CHART_LIMIT = 64


def market_response(ticker, period, *, status="not_configured", feed=None, snapshot=None, points=()):
    timestamp, price, change, percent = snapshot or (None, None, None, None)
    return {
        "ticker": ticker, "currency": "USD", "range": period, "status": status,
        "feed": feed, "as_of": timestamp, "session": None, "price": price,
        "change": change, "change_percent": percent,
        "points": [{"time": stamp, "price": close} for stamp, close in points],
    }


def quote_batch_response(quotes):
    return {"schema_version": "market-quote-batch-v1", "quotes": list(quotes)}


def _stamp(value):
    return value.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _ny_day(value):
    return value.astimezone(_NEW_YORK).date()


def _price(value):
    if type(value) not in (int, Decimal):
        raise ValueError("The market price must be numeric.")
    price = Decimal(value)
    if not price.is_finite() or not Decimal("0.000001") <= price <= Decimal("1000000000"):
        raise ValueError("The market price is outside the supported range.")
    return price


def _unique_fields(pairs):
    record = {}
    for key, value in pairs:
        if key in record:
            raise ValueError("Duplicate market data fields.")
        record[key] = value
    return record


def _invalid_number(_):
    raise ValueError("Invalid market data number.")


class AlpacaIEXClient:
    """Requests stay on the read-only data host and select one feed explicitly."""

    def __init__(self, key_id, secret, *, monotonic=time.monotonic):
        if not all(isinstance(item, str) and _TOKEN.fullmatch(item) for item in (key_id, secret)):
            raise ValueError("Invalid server-side market credentials.")
        self._key_id, self._secret = key_id, secret
        self._monotonic = monotonic
        self._throttle = RequestThrottle()

    def get(self, endpoint, params):
        url = f"{_BASE_URL}/{endpoint}?{urlencode({**params, 'feed': 'iex', 'currency': 'USD'})}"
        req = request.Request(url, headers={
            "APCA-API-KEY-ID": self._key_id,
            "APCA-API-SECRET-KEY": self._secret,
            "Accept": "application/json",
            "Accept-Encoding": "identity",
        })
        deadline = self._monotonic() + 3
        self._throttle.wait(deadline=deadline, monotonic=self._monotonic)
        try:
            opener = request.build_opener(request.ProxyHandler({}), NoRedirect())
            with opener.open(req, timeout=max(0.05, deadline - self._monotonic())) as response:
                if response.status != 200 or response.headers.get("Content-Encoding", "identity").lower() != "identity":
                    raise ValueError("Unexpected market data response.")
                raw = response.read(_MAX_BODY + 1)
        except error.HTTPError as exc:
            exc.close()
            raise ValueError("The authorized market feed is unavailable.") from None
        if len(raw) > _MAX_BODY:
            raise ValueError("The market data response is too large.")
        return json.loads(raw, parse_float=Decimal, parse_constant=_invalid_number, object_pairs_hook=_unique_fields)


class OwnerMarketData:
    """Bounded price and history projection. Each component can succeed alone."""

    def __init__(self, client, *, now=utc_now, monotonic=time.monotonic):
        self._client, self._now, self._monotonic = client, now, monotonic
        self._snapshot_cache = OrderedDict()
        self._chart_cache = OrderedDict()
        self._ticker_locks = WeakValueDictionary()
        self._cache_lock = threading.Lock()

    def _ticker_lock(self, ticker):
        with self._cache_lock:
            lock = self._ticker_locks.get(ticker)
            if lock is None:
                lock = threading.Lock()
                self._ticker_locks[ticker] = lock
            return lock

    def _fresh(self, cache, key):
        with self._cache_lock:
            value = cache.get(key)
            if value is not None and self._monotonic() < value[0]:
                cache.move_to_end(key)
                return value
            return None

    def _remember(self, cache, key, value, ttl):
        with self._cache_lock:
            cache[key] = (self._monotonic() + ttl, value)
            cache.move_to_end(key)
            limit = _QUOTE_LIMIT if cache is self._snapshot_cache else _CHART_LIMIT
            if len(cache) > limit:
                cache.popitem(last=False)

    def _snapshot(self, ticker):
        response = self._client.get("snapshots", {"symbols": ticker})
        return self._parse_snapshot(ticker, response[ticker])

    def _parse_snapshot(self, ticker, value):
        latest = value["latestTrade"]
        instant = _instant(latest["t"])
        latest_day = _ny_day(instant)
        now = _instant(self._now()).replace(microsecond=999_999)
        if instant > now or (ticker in _FIRST_TRADING_DAY and latest_day < _FIRST_TRADING_DAY[ticker]):
            raise ValueError("The trade time is outside the supported window.")
        price = _price(latest["p"])
        change, percent = None, None
        # The snapshot's previous bar belongs to its current daily bar. If that
        # date differs from the last trade, the comparison basis is ambiguous.
        try:
            previous = value["prevDailyBar"]
            if (_ny_day(_instant(value["dailyBar"]["t"])) == latest_day
                    and latest_day - timedelta(days=7) <= _ny_day(_instant(previous["t"])) < latest_day):
                prior_close = _price(previous["c"])
                change = float(price - prior_close)
                percent = float(round(100 * (price - prior_close) / prior_close, 4))
        except (KeyError, TypeError, ValueError):
            pass
        return _stamp(instant), float(price), change, percent

    def read_quotes(self, tickers):
        if (not 1 <= len(tickers) <= len(COMPANY_BY_SYMBOL) or len(set(tickers)) != len(tickers)
                or any(ticker not in COMPANY_BY_SYMBOL for ticker in tickers)):
            raise ValueError("Select an exact group of supported market tickers.")
        return self.read_listing_quotes(tickers)

    def read_listing_quotes(self, tickers):
        """The owner service verifies SEC identity before reaching these market reads."""
        if (not 1 <= len(tickers) <= len(COMPANY_BY_SYMBOL) or len(set(tickers)) != len(tickers)
                or any(not isinstance(ticker, str) or _EQUITY_TICKER.fullmatch(ticker) is None for ticker in tickers)):
            raise ValueError("Select a bounded group of validated listing tickers.")
        locked, missing, received = [], [], {}
        failures = (OSError, HTTPException, KeyError, ArithmeticError, TypeError, ValueError, RecursionError)
        try:
            for ticker in tickers:
                cached = self._fresh(self._snapshot_cache, ticker)
                if cached is not None:
                    received[ticker] = cached[1]
                    continue
                lock = self._ticker_lock(ticker)
                if not lock.acquire(blocking=False):
                    continue
                locked.append(lock)
                cached = self._fresh(self._snapshot_cache, ticker)
                if cached is not None:
                    received[ticker] = cached[1]
                else:
                    missing.append(ticker)
            if missing:
                try:
                    response = self._client.get("snapshots", {"symbols": ",".join(missing)})
                except failures:
                    response = {}
                for ticker in missing:
                    try:
                        snapshot = self._parse_snapshot(ticker, response[ticker])
                    except failures:
                        snapshot = None
                    self._remember(self._snapshot_cache, ticker, snapshot, 15 if snapshot else 8)
                    received[ticker] = snapshot
        finally:
            for lock in locked:
                lock.release()
        return quote_batch_response(market_response(ticker, "1D", status="available" if received.get(ticker) else "unavailable",
                                                    feed=_FEED, snapshot=received.get(ticker)) for ticker in tickers)

    def _points(self, ticker, period, now, snapshot):
        days, interval = MARKET_RANGES[period]
        end = now
        start = now - timedelta(days=days)
        if period == "1D" and snapshot is not None:
            trade_day = _ny_day(_instant(snapshot[0]))
            midnight = datetime.combine(trade_day, wall_time.min, tzinfo=_NEW_YORK)
            start = max(start, midnight)
            end = min(now, midnight + timedelta(days=1))
        if ticker in _FIRST_TRADING_DAY:
            start = max(start, datetime.combine(_FIRST_TRADING_DAY[ticker], wall_time.min, tzinfo=_NEW_YORK))
        if end <= start:
            return ()
        params = {
            "timeframe": interval, "start": _stamp(start), "end": _stamp(end),
            "adjustment": "split", "limit": _MAX_POINTS, "sort": "asc",
        }
        points = {}
        seen = set()
        for _ in range(_MAX_PAGES):
            response = self._client.get(f"{ticker}/bars", params)
            if response["symbol"] != ticker:
                raise ValueError("The market chart symbol differs from the request.")
            bars = response["bars"]
            if bars is None:
                bars = []
            if type(bars) is not list or len(bars) > _MAX_POINTS:
                raise ValueError("Invalid bounded market chart.")
            for bar in bars:
                instant = _instant(bar["t"]).replace(microsecond=0)
                price = _price(bar["c"])
                if start <= instant <= end:
                    if points.setdefault(instant, price) != price or len(points) > _MAX_POINTS:
                        raise ValueError("Conflicting or oversized chart.")
            next_page = response.get("next_page_token")
            if next_page is None:
                break
            if not isinstance(next_page, str) or not next_page or len(next_page) > 512 or next_page in seen:
                raise ValueError("Invalid market chart continuation.")
            seen.add(next_page)
            params["page_token"] = next_page
        else:
            raise ValueError("Market chart pagination exceeded its bound.")
        if period == "1D" and points:
            last_day = max(_ny_day(instant) for instant in points)
            points = {stamp: price for stamp, price in points.items() if _ny_day(stamp) == last_day}
        return tuple((_stamp(stamp), float(close)) for stamp, close in sorted(points.items()))

    def _cached(self, cache, key, load, *, ttl, missing):
        value = self._fresh(cache, key)
        if value is not None:
            return value[1]
        try:
            fresh = load()
        except (OSError, HTTPException, KeyError, ArithmeticError, TypeError, ValueError, RecursionError):
            fresh = missing
            ttl = 8
        self._remember(cache, key, fresh, ttl)
        return fresh

    def read(self, ticker, period):
        if ticker not in COMPANY_BY_SYMBOL:
            raise ValueError("Unsupported market ticker or chart range.")
        return self.read_listing(ticker, period)

    def read_listing(self, ticker, period):
        if not isinstance(ticker, str) or _EQUITY_TICKER.fullmatch(ticker) is None or period not in MARKET_RANGES:
            raise ValueError("Unsupported market ticker or chart range.")
        lock = self._ticker_lock(ticker)
        if not lock.acquire(timeout=2):
            return market_response(ticker, period, status="unavailable", feed=_FEED)
        try:
            snapshot = self._cached(self._snapshot_cache, ticker, lambda: self._snapshot(ticker), ttl=15, missing=None)
            now = _instant(self._now())
            cache_key = (ticker, period)
            # A fresh trading date can change the one-day chart's selection
            # independently of the chart TTL. Store that date alongside it.
            day = _ny_day(_instant(snapshot[0])) if period == "1D" and snapshot else None
            with self._cache_lock:
                cached_chart = self._chart_cache.get(cache_key)
                if cached_chart is not None and cached_chart[1][0] != day:
                    self._chart_cache.pop(cache_key)
            _, points = self._cached(
                self._chart_cache, cache_key, lambda: (day, self._points(ticker, period, now, snapshot)),
                ttl=25 if period == "1D" else 120, missing=(day, ()),
            )
        finally:
            lock.release()
        status = "available" if snapshot or points else "unavailable"
        return market_response(ticker, period, status=status, feed=_FEED, snapshot=snapshot, points=points)

"""Private, optional market data from Alpaca's IEX feed, with an Alpha Vantage daily-close fallback.

Design: docs/design/data-sources.md
"""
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
    """Build one USD market receipt from an optional `(as_of, price, change, percent)` snapshot and chart points."""
    timestamp, price, change, percent = snapshot or (None, None, None, None)
    return {
        "ticker": ticker, "currency": "USD", "range": period, "status": status,
        "feed": feed, "as_of": timestamp, "session": None, "price": price,
        "change": change, "change_percent": percent,
        "points": [{"time": stamp, "price": close} for stamp, close in points],
    }


def quote_batch_response(quotes):
    """Wrap market receipts in the `market-quote-batch-v1` envelope."""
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
        """GET an Alpaca data endpoint on the IEX feed in USD and return parsed JSON.

        Shares a request throttle, allows 3 s per call (including the throttle wait),
        caps the body at 384 KB and rejects duplicate keys or NaN/Infinity.
        """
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
        """Return `(as_of, price, change, percent)` from an Alpaca snapshot; change is None if the prior close is ambiguous."""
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
        """Quotes for distinct tickers from the curated COMPANY_BY_SYMBOL set only."""
        if (not 1 <= len(tickers) <= len(COMPANY_BY_SYMBOL) or len(set(tickers)) != len(tickers)
                or any(ticker not in COMPANY_BY_SYMBOL for ticker in tickers)):
            raise ValueError("Select an exact group of supported market tickers.")
        return self.read_listing_quotes(tickers)

    def read_listing_quotes(self, tickers):
        """The owner service verifies SEC identity before reaching these market reads.

        Fetches uncached tickers in one batched snapshot call. Quotes are cached 15 s
        (8 s for a failure); a ticker already being read by another thread is skipped
        and reported `unavailable` rather than waited on.
        """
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
        """Fetch split-adjusted bar closes for `period`, following at most 3 pages of 650 bars.

        For 1D the window is the last trade's New York day only. Raises ValueError on
        conflicting bars, oversized charts or bad continuation tokens.
        """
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
        """Price and chart for a curated COMPANY_BY_SYMBOL ticker; see `read_listing`."""
        if ticker not in COMPANY_BY_SYMBOL:
            raise ValueError("Unsupported market ticker or chart range.")
        return self.read_listing(ticker, period)

    def read_listing(self, ticker, period):
        """Return price snapshot plus chart for one validated ticker and range (1D, 1W, 1M, 3M, 1Y).

        Snapshot cached 15 s; chart cached 25 s for 1D and 120 s otherwise (failures 8 s).
        Waits up to 2 s for another read of the same ticker, then answers `unavailable`.
        """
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


# ---- fallback: Alpha Vantage daily closes (personal use) ------------------------------------

_AV_FEED = "Alpha Vantage close (personal use)"
_AV_SESSION = "daily_close"
_CLOSE_TIME = wall_time(16, 0)
_DAILY_DAYS = {"1W": 7, "1M": 30, "3M": 90}


def _close_stamp(day: str) -> str:
    """A daily close timestamped at the 4 p.m. New York close, so the app reads it as an instant."""
    return _stamp(datetime.combine(date.fromisoformat(day), _CLOSE_TIME, tzinfo=_NEW_YORK))


class AlphaVantageMarketData(OwnerMarketData):
    """The market routes from Alpha Vantage daily closes when no Alpaca keys are configured.

    It shares one client and cache with the analyst's re-pricing (backend.analyst.pricing
    .AlphaVantageCloses), so a ticker costs at most one daily request a day across charts, quotes
    and re-pricing. Every value is a completed daily close, labelled as such: the feed names the
    source and its personal-use license, the session reads "Daily close", and the time is the close.
    1W, 1M and 3M come from the daily series (the free window is about 100 trading days); 1Y comes
    from weekly closes; 1D is unavailable because intraday data is not free.
    """

    def __init__(self, closes, *, now=utc_now, monotonic=time.monotonic):
        super().__init__(None, now=now, monotonic=monotonic)
        self._closes = closes

    def _quote(self, ticker):
        points = self._closes.daily_series(ticker)
        if not points:
            return None
        day, close = points[-1]
        change = percent = None
        if len(points) > 1:
            prior = points[-2][1]
            if prior > 0:
                change = round(close - prior, 6)
                percent = round(100 * (close - prior) / prior, 4)
        return _close_stamp(day), float(close), change, percent

    def _with_session(self, response, available):
        if available:
            response["session"] = _AV_SESSION
        return response

    def read_listing_quotes(self, tickers):
        """Latest daily close and change versus the prior close for each ticker, labelled `daily_close`."""
        if (not 1 <= len(tickers) <= len(COMPANY_BY_SYMBOL) or len(set(tickers)) != len(tickers)
                or any(not isinstance(ticker, str) or _EQUITY_TICKER.fullmatch(ticker) is None for ticker in tickers)):
            raise ValueError("Select a bounded group of validated listing tickers.")
        quotes = []
        for ticker in tickers:
            try:
                snapshot = self._quote(ticker)
            except (OSError, ValueError, TypeError, KeyError, ArithmeticError):
                snapshot = None
            quotes.append(self._with_session(market_response(ticker, "1D", status="available" if snapshot else "unavailable",
                                                             feed=_AV_FEED, snapshot=snapshot), snapshot is not None))
        return quote_batch_response(quotes)

    def read_listing(self, ticker, period):
        """Daily-close chart for 1W/1M/3M, weekly closes for 1Y; 1D is always `unavailable` with a reason."""
        if not isinstance(ticker, str) or _EQUITY_TICKER.fullmatch(ticker) is None or period not in MARKET_RANGES:
            raise ValueError("Unsupported market ticker or chart range.")
        if period == "1D":
            response = market_response(ticker, period, status="unavailable", feed=_AV_FEED)
            response["reason"] = "Intraday prices need a licensed live feed. Daily closes are on 1W and longer."
            return response
        try:
            snapshot = self._quote(ticker)
            if period == "1Y":
                series = self._closes.weekly_series(ticker)
                cutoff = (date.fromisoformat(series[-1][0]) - timedelta(days=366)).isoformat() if series else ""
            else:
                series = self._closes.daily_series(ticker)
                cutoff = (date.fromisoformat(series[-1][0]) - timedelta(days=_DAILY_DAYS[period])).isoformat() if series else ""
        except (OSError, ValueError, TypeError, KeyError, ArithmeticError):
            snapshot, series, cutoff = None, [], ""
        if ticker in _FIRST_TRADING_DAY:
            cutoff = max(cutoff, _FIRST_TRADING_DAY[ticker].isoformat())
        points = tuple((_close_stamp(day), float(close)) for day, close in series if day >= cutoff)
        if period == "1Y" and not points:
            # A year is drawn only from weekly closes; the daily window (about five months) is not relabelled.
            response = market_response(ticker, period, status="unavailable", feed=_AV_FEED)
            response["reason"] = "A year of prices isn't available right now. Try 3M."
            return response
        if period == "1Y" and points and snapshot and points[-1][0] < snapshot[0]:
            # The weekly series ends on the last complete week; end the chart on the latest close.
            points = points + ((snapshot[0], snapshot[1]),)
        available = bool(snapshot or points)
        if not available:
            response = market_response(ticker, period, status="unavailable", feed=_AV_FEED)
            response["reason"] = "No recent daily close is available from the free price feed."
            return response
        return self._with_session(market_response(ticker, period, status="available", feed=_AV_FEED,
                                                  snapshot=snapshot, points=points), True)

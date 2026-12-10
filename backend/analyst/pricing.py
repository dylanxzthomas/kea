"""Live prices for the analyst, from the server's own Alpaca IEX market service. No model calls.

Two uses:

1. A new analysis prices its evidence at the latest completed daily close instead of the
   close frozen into the evidence file (`reprice_evidence`). Every price-dependent figure in
   the evidence is rebuilt from that one price, and the evidence says which price it used.
2. Published calls are re-priced once per trading day (`reprice_memo`): the published cases
   are kept exactly as written and the arithmetic is redone at today's close, so the implied
   return, holding-period returns and target prices follow the price; the desk then re-ranks.
   The call as published stays frozen beside it for the track record.

Without a market service, or without a close for a ticker, nothing is re-priced and the
published values are served as they are. A price is never invented.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import copy
from datetime import date, datetime, time as wall_time, timedelta, timezone
import json
import os
from pathlib import Path
import tempfile
import threading
from zoneinfo import ZoneInfo

from . import conviction as conviction_rules
from . import ratings

LIVE_SOURCE = "Alpaca IEX close"
STORED_SOURCE = "stored close"
NEW_YORK = ZoneInfo("America/New_York")
# Daily bars are final a little after the 4 p.m. close.
CLOSE_FINAL = wall_time(16, 20)
RETRY_SECONDS = 30 * 60

# Conviction checks whose result moves with the price. The others are kept from publication.
PRICE_CHECKS = ("the view is the same under every market calibration",
                "the base case alone points the same way as the weighted result")
CHECK_ORDER = ("the view is the same under every market calibration",
               "growth is funded by the business's own returns",
               "the base case alone points the same way as the weighted result",
               "every cited figure traced to the evidence",
               "the challengers moved the implied return by less than the calibration spread",
               "separate runs of the analysis agree within the calibration spread")
GROWTH_KEY = "growth is funded by the business's own returns"
CASE_INPUTS = ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years")


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def expected_session(now: datetime) -> date:
    """The latest trading day whose daily close should be final at `now` (weekends skipped;
    exchange holidays are not known here, so a holiday just means the previous close is kept)."""
    local = now.astimezone(NEW_YORK)
    day = local.date()
    if local.time() < CLOSE_FINAL:
        day -= timedelta(days=1)
    while day.weekday() >= 5:
        day -= timedelta(days=1)
    return day


class MarketCloses:
    """Latest completed daily close per ticker, from OwnerMarketData.read_listing(ticker, "1M").

    Each ticker is read at most once per trading day (and retried at most every 30 minutes while
    the expected close is missing). Results persist to `state_path` so a restart doesn't refetch.
    """

    def __init__(self, market_data, *, now=utc_now, state_path: Path | None = None, monotonic=None):
        import time
        self._market = market_data
        self._now = now
        self._monotonic = monotonic or time.monotonic
        self._path = Path(state_path) if state_path else None
        self._lock = threading.Lock()
        self._closes = self._load()
        self._tried: dict = {}

    @property
    def configured(self) -> bool:
        return self._market is not None

    def _load(self) -> dict:
        if not self._path:
            return {}
        try:
            raw = json.loads(self._path.read_text())
            return {t: c for t, c in raw.get("closes", {}).items() if _valid_close(c)}
        except (OSError, ValueError, AttributeError):
            return {}

    def _save(self) -> None:
        if not self._path:
            return
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            handle, temporary = tempfile.mkstemp(dir=self._path.parent, prefix=self._path.name, suffix=".tmp")
            with os.fdopen(handle, "w") as stream:
                json.dump({"schema_version": "analyst-closes-v1", "closes": self._closes}, stream, indent=1)
            os.replace(temporary, self._path)
        except OSError:
            pass

    def latest_close(self, ticker: str):
        """{"price", "date", "source"} or None. Never raises."""
        if self._market is None:
            return None
        want = expected_session(self._now()).isoformat()
        with self._lock:
            known = self._closes.get(ticker)
            if known and known["date"] >= want:
                return dict(known)
            tried = self._tried.get(ticker)
            if tried is not None and self._monotonic() - tried < RETRY_SECONDS:
                return dict(known) if known else None
            self._tried[ticker] = self._monotonic()
        fresh = self._fetch(ticker, want)
        with self._lock:
            if fresh and (not known or fresh["date"] >= known["date"]):
                self._closes[ticker] = fresh
                self._save()
                return dict(fresh)
            return dict(known) if known else None

    def refresh(self, tickers) -> None:
        """Warm the close for each ticker via latest_close (which applies its own caching and retry limits)."""
        for ticker in tickers:
            self.latest_close(ticker)

    def _fetch(self, ticker: str, want: str):
        try:
            response = self._market.read_listing(ticker, "1M")
        except Exception:
            return None
        if not isinstance(response, dict) or response.get("ticker") != ticker:
            return None
        by_day = {}
        for point in response.get("points") or []:
            try:
                instant = datetime.fromisoformat(str(point["time"]).replace("Z", "+00:00"))
                price = float(point["price"])
            except (KeyError, TypeError, ValueError):
                continue
            if price > 0:
                by_day[instant.astimezone(NEW_YORK).date().isoformat()] = price
        # Only completed sessions: today's bar is partial until the close is final.
        done = sorted(day for day in by_day if day <= want)
        if not done:
            return None
        return {"price": round(by_day[done[-1]], 4), "date": done[-1], "source": LIVE_SOURCE}


def _valid_close(close) -> bool:
    return (isinstance(close, dict) and isinstance(close.get("price"), (int, float)) and close["price"] > 0
            and isinstance(close.get("date"), str) and len(close["date"]) == 10)


# ---- new analyses: evidence at today's close -------------------------------

def reprice_evidence(evidence: dict, close) -> dict:
    """The evidence with every price-dependent figure rebuilt at `close`. Returns the stored
    evidence unchanged (but labelled "stored close") when there is no newer close."""
    stored = evidence.get("share_price") or {}
    old = stored.get("usd")
    if not close or not old or old <= 0 or close["date"] <= str(stored.get("close_date") or ""):
        if stored and "source" not in stored:
            evidence = {**evidence, "share_price": {**stored, "source": STORED_SOURCE}}
        return evidence
    from .pipeline import key, model  # the evidence builder's own grid and arithmetic
    price = float(close["price"])
    r = price / old
    ev = copy.deepcopy(evidence)
    ev["share_price"] = {"usd": price, "close_date": close["date"], "source": close.get("source", LIVE_SOURCE),
                         "frozen_evidence_close": {"usd": old, "close_date": stored.get("close_date")}}
    val = ev.get("valuation_calculated_by_code")
    if isinstance(val, dict):
        old_cap = val.get("market_value")
        val["share_price_usd"] = price
        if isinstance(old_cap, (int, float)):
            cap = old_cap * r
            val["market_value"] = round(cap)
            if isinstance(val.get("enterprise_value"), (int, float)):
                old_ev = val["enterprise_value"]
                new_ev = old_ev + (cap - old_cap)
                if isinstance(val.get("enterprise_value_to_operating_income"), (int, float)) and val["enterprise_value_to_operating_income"]:
                    operating = old_ev / val["enterprise_value_to_operating_income"]
                    val["enterprise_value_to_operating_income"] = round(new_ev / operating, 4) if operating else None
                val["enterprise_value"] = round(new_ev)
        for name in ("price_to_earnings_latest_fiscal_year", "price_to_earnings_trailing_twelve_months",
                     "market_value_to_revenue", "market_value_to_book_equity"):
            if isinstance(val.get(name), (int, float)):
                val[name] = round(val[name] * r, 4)
        for name in ("free_cash_flow_yield", "free_cash_flow_after_stock_pay_yield", "earnings_yield", "buyback_and_dividend_yield"):
            if isinstance(val.get(name), (int, float)):
                val[name] = round(val[name] / r, 4)
        # Older lab blocks (fixed 9% market return, superseded by the multiple model) would be stale
        # at a new price; the backend's own evidence builder leaves them out too.
        val.pop("growth_the_price_requires", None)
        val.pop("scenario_inputs", None)
    block = ev.get("multiple_model")
    if isinstance(block, dict):
        block["share_price_usd"] = price
        eps = block.get("reported_earnings_per_share")
        pe = round(price / eps, 2) if isinstance(eps, (int, float)) and eps > 0 else None
        block["multiple_of_reported_earnings_today"] = pe
        k = block.get("required_return")
        if pe and isinstance(k, (int, float)):
            block["years_of_advantage_the_price_pays_for"] = {
                f"earnings_growth_{int(g * 100)}pct": {f"return_on_new_investment_{int(roi * 100)}pct": model.implied_years(pe, g, roi, k)
                                                       for roi in key.RETURNS} for g in key.GROWTHS}
        if isinstance(block.get("dividend_yield"), (int, float)):
            block["dividend_yield"] = round(block["dividend_yield"] / r, 4)
    ev["price_note"] = (f"Priced at the {close['date']} close of ${price:,.2f} ({close.get('source', LIVE_SOURCE)}); "
                        f"the evidence was frozen at the {stored.get('close_date')} close of ${old:,.2f}. "
                        "Market value, multiples, yields and the years of advantage the price pays for were recalculated by code.")
    return ev


# ---- published calls: today's arithmetic on the cases as written ------------

def _cases(memo: dict) -> list:
    return [{k: c[k] for k in CASE_INPUTS} for c in memo.get("cases") or []]


def evaluate_at(memo: dict, price: float) -> dict:
    """ratings.evaluate on the memo's published (averaged) cases and starting earnings at `price`."""
    return ratings.evaluate({"earnings_basis": "reported", "cases": _cases(memo)}, share_price=price,
                            required_return=memo["required_return"], reported_earnings_per_share=memo["earnings_per_share_used"],
                            revenue_per_share=None)


def _conviction(memo: dict, calc: dict, spread: float) -> tuple[str, list]:
    failed = set(memo.get("conviction_failed_checks") or [])
    implied, required = calc["implied_annual_return"], memo["required_return"]
    base = next((c for c in calc["cases"] if c["name"] == "base"), calc["cases"][0])
    results = {}
    if implied is not None:
        gap = implied - required
        results[PRICE_CHECKS[0]] = abs(gap) > spread
        results[PRICE_CHECKS[1]] = base["implied_return"] is not None and (base["implied_return"] > required) == (gap > 0)
    for name, ok in results.items():
        failed.discard(name)
        if not ok:
            failed.add(name)
    ordered = [n for n in CHECK_ORDER if n in failed] + sorted(n for n in failed if n not in CHECK_ORDER)
    level = "high" if not ordered else "medium" if len(ordered) == 1 and GROWTH_KEY not in failed else "low"
    return level, ordered


def frozen_call(memo: dict) -> dict:
    """The call as published. Set once; later re-pricing never changes it."""
    return {"called_on": memo.get("called_on") or memo.get("written_on"),
            "called_price": memo.get("called_price") if memo.get("called_price") is not None else memo.get("share_price"),
            "called_price_date": memo.get("called_price_date") or memo.get("price_date"),
            "called_label": memo.get("called_label") or memo.get("label"),
            "called_conviction": memo.get("called_conviction") or memo.get("conviction"),
            "called_implied_annual_return": memo.get("called_implied_annual_return", memo.get("implied_annual_return"))}


def reprice_memo(memo: dict, close, *, spread: float) -> dict:
    """The memo at `close`, with the published call frozen beside it. Label and rank are set
    afterwards by the desk's ranking (they depend on every company's gap)."""
    out = {**memo, **frozen_call(memo)}
    usable = (close and close.get("price") and close["price"] > 0 and out.get("cases") and out.get("earnings_per_share_used")
              and close["date"] > str(out.get("called_price_date") or ""))
    if not usable:
        out.update(current_price=out.get("share_price"), current_price_date=out.get("price_date"),
                   price_source=out.get("called_price_source") or STORED_SOURCE, repriced=False, since_call_return=None)
        return out
    try:
        calc = evaluate_at(memo, float(close["price"]))
    except ratings.CaseError:
        out.update(current_price=out.get("share_price"), current_price_date=out.get("price_date"),
                   price_source=out.get("called_price_source") or STORED_SOURCE, repriced=False, since_call_return=None)
        return out
    price = float(close["price"])
    implied = calc["implied_annual_return"]
    by_name = {c["name"]: c for c in calc["cases"]}
    offers = calc["price_that_offers"]
    level, failed = _conviction(memo, calc, spread)
    out.update(
        share_price=price, price_date=close["date"],
        current_price=price, current_price_date=close["date"], price_source=close.get("source", LIVE_SOURCE), repriced=True,
        since_call_return=round(price / out["called_price"] - 1, 4) if out.get("called_price") else None,
        implied_annual_return=implied,
        implied_gap=None if implied is None else round(implied - memo["required_return"], 4),
        holding_periods=[{"years": int(k), "expected_annual_return": v["expected_annual_return"]}
                         for k, v in sorted(calc["by_holding_years"].items(), key=lambda kv: int(kv[0]))],
        target_prices=[{"target": float(t), "price": p} for t, p in sorted(offers["investor_targets"].items(), key=lambda kv: float(kv[0]))],
        cases=[{**c, "implied_return": by_name.get(c["name"], {}).get("implied_return", c.get("implied_return"))} for c in memo["cases"]],
        conviction=level, conviction_failed_checks=failed,
    )
    # Buy below, priced about right and avoid above come from the cases alone; they do not move with the price.
    return out


# ---- fallback: Alpha Vantage daily closes --------------------------------------------------

AV_SOURCE = "Alpha Vantage close (personal use)"
AV_URL = "https://www.alphavantage.co/query"
# The free tier allows 25 requests a day. Keep one spare; charts and quotes may use all but the
# last AV_ANALYST_RESERVE, which are kept for the analyst's re-pricing.
AV_DAILY_CAP = 24
AV_ANALYST_RESERVE = 6
AV_SERIES_POINTS = 120
# The free tier also rejects bursts (more than about one request a second), and a failed read is
# retried after a pause rather than written off for the day.
AV_MIN_INTERVAL = 1.5
AV_RETRY_SECONDS = 10 * 60


class AlphaVantageCloses:
    """Daily closes per ticker from Alpha Vantage, shared by the analyst and the market routes.

    One client and one on-disk cache serve analyst re-pricing, company charts and quotes, so a
    ticker costs at most one TIME_SERIES_DAILY request per trading day across all of them (plus one
    TIME_SERIES_WEEKLY request on a day a one-year chart is asked for). outputsize=full is a paid
    feature on this key, so daily history is the free "compact" window of about 100 trading days.

    Alpha Vantage's terms allow personal, non-commercial use, which covers this private pilot and is
    named in the source text. At most AV_DAILY_CAP requests are made per New York calendar day; the
    last AV_ANALYST_RESERVE are kept for the analyst. On any error or past the cap the cached values
    (or nothing) are returned and the caller falls back. The key is never logged.
    """

    def __init__(self, api_key: str, *, state_path: Path | None = None, now=utc_now, fetch=None,
                 cap: int = AV_DAILY_CAP, reserve: int = AV_ANALYST_RESERVE, monotonic=None, sleep=None,
                 min_interval: float = AV_MIN_INTERVAL):
        import time as _time
        self._monotonic = monotonic or _time.monotonic
        self._sleep = sleep or _time.sleep
        self._min_interval = min_interval
        self._last_request = None
        self._pace = threading.Lock()
        self._retry_at = {}
        self._key = api_key
        self._path = Path(state_path) if state_path else None
        self._now = now
        self._fetch_json = fetch or self._http
        self._cap = cap
        self._reserve = min(reserve, cap)
        self._lock = threading.Lock()
        state = self._load()
        self._closes = {t: c for t, c in (state.get("closes") or {}).items() if _valid_close(c)}
        self._requests = state.get("requests") if isinstance(state.get("requests"), dict) else {}
        self._daily = {t: v for t, v in (state.get("daily") or {}).items() if isinstance(v, dict) and isinstance(v.get("points"), list)}
        self._weekly = {t: v for t, v in (state.get("weekly") or {}).items() if isinstance(v, dict) and isinstance(v.get("points"), list)}

    @property
    def configured(self) -> bool:
        return bool(self._key)

    def _load(self) -> dict:
        if not self._path:
            return {}
        try:
            raw = json.loads(self._path.read_text())
            return raw if isinstance(raw, dict) else {}
        except (OSError, ValueError):
            return {}

    def _save(self) -> None:
        if not self._path:
            return
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            handle, temporary = tempfile.mkstemp(dir=self._path.parent, prefix=self._path.name, suffix=".tmp")
            with os.fdopen(handle, "w") as stream:
                json.dump({"schema_version": "analyst-av-closes-v2", "closes": self._closes, "requests": self._requests,
                           "daily": self._daily, "weekly": self._weekly}, stream)
            os.replace(temporary, self._path)
        except OSError:
            pass

    def _today(self) -> str:
        return self._now().astimezone(NEW_YORK).date().isoformat()

    def requests_today(self) -> int:
        """Alpha Vantage requests spent so far on today's New York date."""
        return int(self._requests.get(self._today(), 0))

    def _take_request(self, priority: bool) -> bool:
        """Under the lock: spend one of today's requests if the budget for this caller allows."""
        day = self._today()
        used = int(self._requests.get(day, 0))
        limit = self._cap if priority else self._cap - self._reserve
        if used >= limit:
            return False
        self._requests = {day: used + 1}
        self._save()
        return True

    # -- daily closes ------------------------------------------------------------------------

    def _ensure_daily(self, ticker: str, *, priority: bool) -> None:
        """Fetches the compact daily series at most once per ticker per day, when it is behind."""
        want = expected_session(self._now()).isoformat()
        day = self._today()
        with self._lock:
            known = self._closes.get(ticker)
            series = self._daily.get(ticker)
            fresh = known and known["date"] >= want and series and series["points"] and series["points"][-1][0] >= want
            checked = (series or {}).get("checked_on") == day or (known and known.get("checked_on") == day and series)
            waiting = self._monotonic() < self._retry_at.get(("daily", ticker), float("-inf"))
            if fresh or checked or waiting or not self._take_request(priority):
                return
        points = self._read_series("TIME_SERIES_DAILY", "Time Series (Daily)", ticker, want)
        with self._lock:
            if points:
                self._daily[ticker] = {"points": points[-AV_SERIES_POINTS:], "checked_on": day}
                last_day, last_price = points[-1]
                if not known or last_day >= known["date"]:
                    self._closes[ticker] = {"price": last_price, "date": last_day, "source": AV_SOURCE, "checked_on": day}
            else:
                # Not marked checked: a rate-limit or network failure is retried after a pause.
                self._retry_at[("daily", ticker)] = self._monotonic() + AV_RETRY_SECONDS
            self._save()

    def latest_close(self, ticker: str):
        """The analyst's read: priority over charts and quotes for the day's requests."""
        if not self._key:
            return None
        self._ensure_daily(ticker, priority=True)
        with self._lock:
            current = self._closes.get(ticker)
            return {k: current[k] for k in ("price", "date", "source")} if current else None

    def daily_series(self, ticker: str) -> list:
        """[(date, close), ...] oldest first, up to about 100 trading days. Charts and quotes."""
        if not self._key:
            return []
        self._ensure_daily(ticker, priority=False)
        with self._lock:
            return [tuple(p) for p in (self._daily.get(ticker) or {}).get("points") or []]

    def weekly_series(self, ticker: str) -> list:
        """[(week-ending date, close), ...] for the last year, refreshed at most once a day."""
        if not self._key:
            return []
        want = expected_session(self._now()).isoformat()
        day = self._today()
        with self._lock:
            cached = self._weekly.get(ticker)
            stale = not cached or cached.get("checked_on") != day
            if stale and self._monotonic() < self._retry_at.get(("weekly", ticker), float("-inf")):
                stale = False
            if stale and not self._take_request(False):
                stale = False
        if stale:
            points = self._read_series("TIME_SERIES_WEEKLY", "Weekly Time Series", ticker, want)
            with self._lock:
                if points:
                    self._weekly[ticker] = {"points": points[-54:], "checked_on": day}
                else:
                    self._retry_at[("weekly", ticker)] = self._monotonic() + AV_RETRY_SECONDS
                self._save()
        with self._lock:
            return [tuple(p) for p in (self._weekly.get(ticker) or {}).get("points") or []]

    def refresh(self, tickers) -> None:
        """Warm the close for each ticker via latest_close (which applies its own caching and retry limits)."""
        for ticker in tickers:
            self.latest_close(ticker)

    def _http(self, params: dict):
        from urllib import parse, request
        url = AV_URL + "?" + parse.urlencode(params)
        with request.urlopen(request.Request(url, headers={"User-Agent": "Kea analyst"}), timeout=20) as response:
            return json.loads(response.read(2_000_000))

    def _paced(self) -> None:
        with self._pace:
            if self._last_request is not None:
                wait = self._min_interval - (self._monotonic() - self._last_request)
                if wait > 0:
                    self._sleep(wait)
            self._last_request = self._monotonic()

    def _read_series(self, function: str, field: str, ticker: str, want: str) -> list:
        self._paced()
        try:
            body = self._fetch_json({"function": function, "symbol": ticker, "outputsize": "compact", "apikey": self._key})
        except Exception:
            return []
        series = body.get(field) if isinstance(body, dict) else None
        if not isinstance(series, dict):
            return []   # rate-limit notes and errors come back as other keys
        points = []
        for day in sorted(d for d in series if isinstance(d, str) and len(d) == 10 and d <= want):
            try:
                price = float(series[day]["4. close"])
            except (KeyError, TypeError, ValueError):
                continue
            if price > 0:
                points.append([day, round(price, 4)])
        return points


class FallbackCloses:
    """The first source with a close wins: the server's Alpaca service, then Alpha Vantage."""

    def __init__(self, *sources):
        self._sources = [s for s in sources if s is not None]

    @property
    def configured(self) -> bool:
        return any(getattr(s, "configured", True) for s in self._sources)

    def latest_close(self, ticker: str):
        """The first truthy close from the sources in order; a source that raises is skipped. None if none has one."""
        for source in self._sources:
            try:
                close = source.latest_close(ticker)
            except Exception:
                close = None
            if close:
                return close
        return None

    def refresh(self, tickers) -> None:
        """Warm the close for each ticker via latest_close (which applies its own caching and retry limits)."""
        for ticker in tickers:
            self.latest_close(ticker)

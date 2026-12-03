"""Market routes from Alpha Vantage daily closes when Alpaca is not configured. Offline: fake fetch."""
from datetime import date, datetime, timedelta, timezone
import tempfile
from pathlib import Path
import unittest

from backend.analyst.pricing import AV_SOURCE, AlphaVantageCloses
from backend.owner_market import AlphaVantageMarketData, OwnerMarketData


NOW = datetime(2026, 12, 3, 17, 0, tzinfo=timezone.utc)   # Thursday noon in New York: Dec 2 is the last close


def trading_days(end: date, count: int):
    days, day = [], end
    while len(days) < count:
        if day.weekday() < 5:
            days.append(day)
        day -= timedelta(days=1)
    return sorted(days)


class FakeAV:
    def __init__(self):
        self.calls = []
        days = trading_days(date(2026, 12, 2), 100)
        self.daily = {d.isoformat(): {"4. close": str(100 + i)} for i, d in enumerate(days)}
        weeks = [date(2026, 11, 27) - timedelta(weeks=n) for n in range(60)]
        self.weekly = {d.isoformat(): {"4. close": str(50 + i)} for i, d in enumerate(sorted(weeks))}

    def __call__(self, params):
        self.calls.append(params["function"])
        assert params["outputsize"] == "compact"
        if params["function"] == "TIME_SERIES_DAILY":
            return {"Time Series (Daily)": self.daily}
        return {"Weekly Time Series": self.weekly}


class AlphaVantageMarketTests(unittest.TestCase):
    def setUp(self):
        self.fake = FakeAV()
        self.dir = tempfile.TemporaryDirectory()
        self.closes = AlphaVantageCloses("k", state_path=Path(self.dir.name) / "av.json", now=lambda: NOW, fetch=self.fake,
                                         sleep=lambda seconds: None)
        self.market = AlphaVantageMarketData(self.closes, now=lambda: NOW)

    def tearDown(self):
        self.dir.cleanup()

    def test_is_owner_market_data(self):
        self.assertIsInstance(self.market, OwnerMarketData)

    def test_daily_ranges_are_closes_labelled_as_such(self):
        for period, days in (("1W", 7), ("1M", 30), ("3M", 90)):
            result = self.market.read_listing("NVDA", period)
            self.assertEqual(result["status"], "available")
            self.assertEqual(result["range"], period)
            self.assertEqual(result["feed"], "Alpha Vantage close (personal use)")
            self.assertEqual(result["session"], "daily_close")
            self.assertTrue(result["as_of"].startswith("2026-12-02T21:00:00"))   # 4 p.m. New York close
            first = date.fromisoformat(result["points"][0]["time"][:10])
            self.assertGreaterEqual(first, date(2026, 12, 2) - timedelta(days=days))
            self.assertEqual(result["points"][-1]["price"], 199.0)
            times = [p["time"] for p in result["points"]]
            self.assertEqual(times, sorted(set(times)))

    def test_one_day_is_unavailable_with_a_reason(self):
        result = self.market.read_listing("NVDA", "1D")
        self.assertEqual(result["status"], "unavailable")
        self.assertIn("Intraday", result["reason"])
        self.assertEqual(result["points"], [])
        self.assertEqual(self.fake.calls, [])

    def test_quote_change_against_prior_close(self):
        quote = self.market.read_listing_quotes(["NVDA"])["quotes"][0]
        self.assertEqual(quote["status"], "available")
        self.assertEqual(quote["price"], 199.0)
        self.assertEqual(quote["change"], 1.0)
        self.assertAlmostEqual(quote["change_percent"], 100 / 198, places=3)
        self.assertEqual(quote["session"], "daily_close")

    def test_one_request_serves_chart_quote_and_analyst(self):
        self.market.read_listing("NVDA", "1M")
        self.market.read_listing("NVDA", "3M")
        self.market.read_listing_quotes(["NVDA"])
        close = self.closes.latest_close("NVDA")
        self.assertEqual(close, {"price": 199.0, "date": "2026-12-02", "source": AV_SOURCE})
        self.assertEqual(self.fake.calls, ["TIME_SERIES_DAILY"])
        # A second server process reads the same cache from disk without a request.
        again = AlphaVantageCloses("k", state_path=Path(self.dir.name) / "av.json", now=lambda: NOW, fetch=self.fake, sleep=lambda seconds: None)
        self.assertEqual(len(again.daily_series("NVDA")), 100)
        self.assertEqual(self.fake.calls, ["TIME_SERIES_DAILY"])

    def test_year_uses_weekly_closes_ending_on_the_latest_close(self):
        result = self.market.read_listing("NVDA", "1Y")
        self.assertEqual(result["status"], "available")
        self.assertIn("TIME_SERIES_WEEKLY", self.fake.calls)
        self.assertLessEqual(len(result["points"]), 56)
        self.assertEqual(result["points"][-1]["price"], 199.0)
        self.assertTrue(result["points"][-1]["time"].startswith("2026-12-02"))

    def test_charts_leave_the_last_requests_for_the_analyst(self):
        closes = AlphaVantageCloses("k", now=lambda: NOW, fetch=self.fake, cap=4, reserve=2, sleep=lambda seconds: None)
        market = AlphaVantageMarketData(closes, now=lambda: NOW)
        market.read_listing("AAA", "1M")
        market.read_listing("BBB", "1M")
        self.assertEqual(market.read_listing("CCC", "1M")["status"], "unavailable")   # chart budget (4 - 2) spent
        self.assertIsNotNone(closes.latest_close("DDD"))                               # analyst still has 2
        self.assertIsNotNone(closes.latest_close("EEE"))
        self.assertIsNone(closes.latest_close("FFF"))                                  # cap reached
        self.assertEqual(closes.requests_today(), 4)

    def test_errors_and_rate_notes_give_unavailable_not_invented_prices(self):
        closes = AlphaVantageCloses("k", now=lambda: NOW, fetch=lambda params: {"Information": "rate limit"}, sleep=lambda seconds: None)
        market = AlphaVantageMarketData(closes, now=lambda: NOW)
        self.assertEqual(market.read_listing("NVDA", "1M")["status"], "unavailable")
        self.assertEqual(market.read_listing_quotes(["NVDA"])["quotes"][0]["status"], "unavailable")
        self.assertIsNone(closes.latest_close("NVDA"))

    def test_requests_are_spaced_and_failures_retried_later(self):
        clock = [0.0]
        slept = []
        answers = [{"Information": "burst"}, None]
        def fetch(params):
            answer = answers.pop(0) if answers else None
            return answer if answer is not None else self.fake(params)
        closes = AlphaVantageCloses("k", now=lambda: NOW, fetch=fetch, monotonic=lambda: clock[0],
                                    sleep=lambda seconds: (slept.append(seconds), clock.__setitem__(0, clock[0] + seconds)))
        self.assertEqual(closes.daily_series("NVDA"), [])          # burst note: nothing invented
        self.assertEqual(closes.daily_series("NVDA"), [])          # waiting out the retry pause, no request
        clock[0] += 601
        self.assertEqual(len(closes.daily_series("NVDA")), 100)    # retried after the pause
        closes.daily_series("AAPL")
        self.assertTrue(all(s <= 1.5 for s in slept))
        self.assertEqual(closes.requests_today(), 3)

    def test_year_without_weekly_data_is_unavailable_not_relabelled(self):
        def fetch(params):
            return self.fake(params) if params["function"] == "TIME_SERIES_DAILY" else {"Information": "burst"}
        closes = AlphaVantageCloses("k", now=lambda: NOW, fetch=fetch, sleep=lambda seconds: None)
        market = AlphaVantageMarketData(closes, now=lambda: NOW)
        result = market.read_listing("NVDA", "1Y")
        self.assertEqual(result["status"], "unavailable")
        self.assertIn("3M", result["reason"])

    def test_without_a_key_nothing_is_requested(self):
        closes = AlphaVantageCloses("", now=lambda: NOW, fetch=self.fake)
        market = AlphaVantageMarketData(closes, now=lambda: NOW)
        self.assertEqual(market.read_listing("NVDA", "1M")["status"], "unavailable")
        self.assertEqual(self.fake.calls, [])

    def test_invalid_ticker_and_range_are_refused(self):
        with self.assertRaises(ValueError):
            self.market.read_listing("nvda!", "1M")
        with self.assertRaises(ValueError):
            self.market.read_listing("NVDA", "5Y")


if __name__ == "__main__":
    unittest.main()

"""Offline market shaped responses for the private company screen."""
from decimal import Decimal
from io import BytesIO
from unittest import TestCase
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

from backend.owner_api import OwnerResearchService
from backend.owner_market import AlpacaIEXClient, OwnerMarketData
from tests.test_owner_api import request

NOW = "2026-11-22T19:00:00Z"  # Sunday
TARGET = "/owner/v1/market/GOOG?range=1D"
BENCHMARK_TARGET = "/owner/v1/market-benchmark?range=1M"
LATEST = "2026-11-20T19:05:01Z"


class FixtureClient:
    def __init__(self):
        self.calls = []
        self.snapshot_down = False
        self.bars_down = False
        self.missing_tickers = set()

    def get(self, endpoint, query):
        self.calls.append((endpoint, dict(query)))
        if endpoint == "snapshots":
            if self.snapshot_down:
                raise OSError("authored snapshot failure")
            return {ticker: {
                "latestTrade": {"p": Decimal("104.50"), "t": "2026-11-20T19:05:01.254821569Z"},
                "dailyBar": {"t": "2026-11-20T05:00:00Z"},
                "prevDailyBar": {"c": 100, "t": "2026-11-19T05:00:00Z"},
            } for ticker in query["symbols"].split(",") if ticker not in self.missing_tickers}
        if self.bars_down:
            raise OSError("authored chart failure")
        return {"symbol": endpoint.split("/")[0], "bars": [
            {"c": 102, "t": "2026-11-20T18:00:00Z"},
            {"c": 101, "t": "2026-11-19T17:30:00Z"},
            {"c": 100, "t": "2026-10-01T17:30:00Z"},
            {"c": 104, "t": "2026-11-20T19:00:00Z"},
        ], "next_page_token": None}


class MarketTests(TestCase):
    def setUp(self):
        self.clock = 0
        self.client = FixtureClient()
        self.market = OwnerMarketData(self.client, now=lambda: NOW, monotonic=lambda: self.clock)
        self.owner = OwnerResearchService(None, owner_inspection=True, market_data=self.market)

    def test_private_auth_applies_before_any_provider_access(self):
        for target, headers, status in (
            (TARGET, [], 401),
            (TARGET, ["Authorization: Bearer " + "b" * 64], 401),
            ("/owner/v1/market/GOOG?range=1D&range=1W", None, 400),
            ("/owner/v1/market/GOOG?range=bad", None, 400),
            ("/owner/v1/market/GOOG%2Fother?range=1D", None, 400),
        ):
            with self.subTest(target=target, status=status):
                self.assertEqual(request(self.owner, target, headers=headers)[0], status)
        self.assertEqual(self.client.calls, [])

    def test_quotes_join_one_snapshot_read_reuse_clocks_and_keep_missing_symbols(self):
        route = "/owner/v1/quotes?symbols=AAPL,GOOG,NVDA"
        self.assertEqual(request(self.owner, route, headers=[])[0], 401)
        self.assertEqual(request(self.owner, route + ",AAPL")[0], 400)
        self.assertEqual(request(self.owner, route + ",UNKNOWN")[0], 400)
        self.assertEqual(self.client.calls, [])
        self.client.missing_tickers.add("NVDA")
        status, result, _ = request(self.owner, route)
        self.assertEqual((status, result["schema_version"]), (200, "market-quote-batch-v1"))
        self.assertEqual([(q["ticker"], q["status"], q["as_of"], q["change_percent"], q["points"]) for q in result["quotes"]],
                         [("AAPL", "available", LATEST, 4.5, []), ("GOOG", "available", LATEST, 4.5, []),
                          ("NVDA", "unavailable", None, None, [])])
        self.assertEqual(self.client.calls, [("snapshots", {"symbols": "AAPL,GOOG,NVDA"})])
        self.market.read("GOOG", "1D")
        self.assertEqual(self.client.calls[-1][0], "GOOG/bars")
        self.assertEqual(request(self.owner, route)[1], result)
        unconfigured = OwnerResearchService(None, owner_inspection=True)
        self.assertEqual([quote["status"] for quote in request(unconfigured, route)[1]["quotes"]], ["not_configured"] * 3)

    def test_benchmark_validates_only_supported_funds_on_the_private_route(self):
        self.assertEqual(request(self.owner, BENCHMARK_TARGET, headers=[])[0], 401)
        for query in ("", "?range=bogus", "?range=1M&range=1Y", "?range=1M&symbol=TSLA",
                      "?range=1M&symbol=", "?range=1M&symbol=QQQ&symbol=SPY", "?range=1M&feed=other"):
            with self.subTest(query=query):
                self.assertEqual(request(self.owner, "/owner/v1/market-benchmark" + query)[0], 400)
        self.assertEqual(self.client.calls, [])
        status, benchmark, headers = request(self.owner, BENCHMARK_TARGET)
        self.assertEqual((status, benchmark["ticker"], benchmark["range"], benchmark["feed"]),
                         (200, "SPY", "1M", "Alpaca IEX"))
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(self.client.calls[0], ("snapshots", {"symbols": "SPY"}))
        self.assertEqual((self.client.calls[1][0], self.client.calls[1][1]["adjustment"]), ("SPY/bars", "split"))
        nasdaq_target = BENCHMARK_TARGET + "&symbol=QQQ"
        status, nasdaq, _ = request(self.owner, nasdaq_target)
        self.assertEqual((status, nasdaq["ticker"], nasdaq["range"], nasdaq["feed"]), (200, "QQQ", "1M", "Alpaca IEX"))
        self.assertEqual(self.client.calls[-2], ("snapshots", {"symbols": "QQQ"}))
        self.assertEqual(self.client.calls[-1][0], "QQQ/bars")
        unconfigured = OwnerResearchService(None, owner_inspection=True)
        received = request(unconfigured, BENCHMARK_TARGET)[1]
        self.assertEqual((received["ticker"], received["status"], received["points"]), ("SPY", "not_configured", []))
        absent_nasdaq = request(unconfigured, nasdaq_target)[1]
        self.assertEqual((absent_nasdaq["ticker"], absent_nasdaq["status"], absent_nasdaq["points"]),
                         ("QQQ", "not_configured", []))

    def test_weekend_chart_uses_last_trade_date_and_cache_retains_clock(self):
        status, body, headers = request(self.owner, TARGET)
        self.assertEqual(status, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(body, {
            "ticker": "GOOG", "currency": "USD", "range": "1D", "status": "available",
            "feed": "Alpaca IEX", "as_of": LATEST, "session": None,
            "price": 104.5, "change": 4.5, "change_percent": 4.5, "points": [
                {"time": "2026-11-20T18:00:00Z", "price": 102.0},
                {"time": "2026-11-20T19:00:00Z", "price": 104.0},
            ],
        })
        self.assertEqual(self.client.calls[0], ("snapshots", {"symbols": "GOOG"}))
        endpoint, query = self.client.calls[1]
        self.assertEqual(endpoint, "GOOG/bars")
        self.assertEqual(query["timeframe"], "5Min")
        self.assertEqual(query["adjustment"], "split")
        self.assertEqual(query["start"], "2026-11-20T05:00:00Z")
        self.assertEqual(query["end"], "2026-11-21T05:00:00Z")
        self.assertEqual(request(self.owner, TARGET)[1], body)
        self.assertEqual(len(self.client.calls), 2)
        self.clock = 16
        self.assertEqual(request(self.owner, TARGET)[1], body)
        self.assertEqual(len(self.client.calls), 3)

    def test_range_queries_keep_gooogle_share_classes_separate_and_limit_ipo_history(self):
        for period, interval in (("1W", "30Min"), ("1M", "1Day"), ("3M", "1Day"), ("1Y", "1Day")):
            with self.subTest(period=period):
                result = self.market.read("GOOGL", period)
                self.assertEqual(result["ticker"], "GOOGL")
                self.assertEqual(self.client.calls[-1][0], "GOOGL/bars")
                self.assertEqual(self.client.calls[-1][1]["timeframe"], interval)
        self.market.read("ANT", "1Y")
        self.assertEqual(self.client.calls[-1][1]["start"], "2026-11-19T05:00:00Z")

    def test_snapshot_and_chart_fail_independently_and_unconfigured_stays_empty(self):
        self.client.snapshot_down = True
        result = self.market.read("NVDA", "1D")
        self.assertEqual(result["status"], "available")
        self.assertIsNone(result["price"])
        self.assertIsNone(result["as_of"])
        self.assertTrue(result["points"])
        self.client.snapshot_down = False
        self.client.bars_down = True
        result = self.market.read("AAPL", "1D")
        self.assertEqual(result["status"], "available")
        self.assertEqual(result["price"], 104.5)
        self.assertEqual(result["points"], [])
        self.client.snapshot_down = True
        result = self.market.read("TSM", "1D")
        self.assertEqual(result["status"], "unavailable")
        self.assertIsNone(result["price"])
        self.assertEqual(result["points"], [])
        no_provider = OwnerResearchService(None, owner_inspection=True)
        result = request(no_provider, TARGET)[1]
        self.assertEqual(result["status"], "not_configured")
        self.assertIsNone(result["feed"])
        self.assertIsNone(result["price"])
        self.assertEqual(result["points"], [])

    def test_wrong_symbol_and_malformed_chart_do_not_replace_a_valid_quote(self):
        get = self.client.get

        def swapped(endpoint, query):
            response = get(endpoint, query)
            if endpoint != "snapshots":
                response["symbol"] = "GOOGL"
            return response

        self.client.get = swapped
        response = self.market.read("GOOG", "1M")
        self.assertEqual(response["status"], "available")
        self.assertEqual(response["points"], [])
        self.assertEqual(response["price"], 104.5)

    def test_trade_day_mismatch_leaves_previous_close_change_empty(self):
        get = self.client.get

        def stale_day(endpoint, query):
            response = get(endpoint, query)
            if endpoint == "snapshots":
                response[query["symbols"]]["dailyBar"]["t"] = "2026-11-19T05:00:00Z"
            return response

        self.client.get = stale_day
        response = self.market.read("GOOG", "1D")
        self.assertEqual(response["price"], 104.5)
        self.assertIsNone(response["change"])
        self.assertIsNone(response["change_percent"])

    def test_unseen_continuation_is_fetched_and_looping_token_omits_chart(self):
        get = self.client.get

        def paged(endpoint, query):
            response = get(endpoint, query)
            if endpoint != "snapshots":
                response["next_page_token"] = "authored-continuation"
            return response

        self.client.get = paged
        response = self.market.read("GOOG", "1M")
        self.assertEqual(response["status"], "available")
        self.assertEqual(response["points"], [])
        self.assertEqual(self.client.calls[-1][1]["page_token"], "authored-continuation")
        self.assertEqual(len(self.client.calls), 3)

    def test_alpaca_transport_pins_read_only_host_and_joins_feed_to_provider_query(self):
        class Response(BytesIO):
            status = 200
            headers = {}
        with patch("backend.owner_market.request.build_opener") as make_opener:
            make_opener.return_value.open.return_value = Response(b'{"price": 104.50}')
            client = AlpacaIEXClient("authored-key", "authored-secret")
            self.assertEqual(client.get("snapshots", {"symbols": "GOOG"}), {"price": Decimal("104.50")})
            args, _ = make_opener.return_value.open.call_args
            target = urlsplit(args[0].full_url)
            self.assertEqual((target.scheme, target.netloc, target.path), ("https", "data.alpaca.markets", "/v2/stocks/snapshots"))
            self.assertEqual(parse_qs(target.query), {"symbols": ["GOOG"], "feed": ["iex"], "currency": ["USD"]})
            self.assertEqual(args[0].get_header("Apca-api-secret-key"), "authored-secret")

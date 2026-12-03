"""Live prices for the analyst: closes from the market service, re-pricing published calls,
re-ranking, the frozen call, fallbacks and evidence re-pricing. No network, no model calls."""
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil
import tempfile
import unittest

from backend.analyst import pricing, publish, ratings
from backend.analyst.desk import AnalystDesk, PACKAGED

EVIDENCE = Path(__file__).resolve().parent.parent / "backend" / "analyst" / "pipeline" / "assets" / "evidence"


def at(text):
    return lambda: datetime.fromisoformat(text).astimezone(timezone.utc)


class FakeMarket:
    """OwnerMarketData.read_listing stand-in: daily 1M bars as {"time", "price"} points."""

    def __init__(self, closes=None, fail=False):
        self.closes = closes or {}
        self.fail = fail
        self.calls = []

    def read_listing(self, ticker, period):
        self.calls.append((ticker, period))
        if self.fail:
            raise ValueError("feed down")
        days = self.closes.get(ticker, {})
        return {"ticker": ticker, "range": period, "status": "available" if days else "unavailable",
                "points": [{"time": f"{day}T05:00:00Z", "price": price} for day, price in sorted(days.items())]}


class FixedCloses:
    """MarketCloses stand-in for desk tests."""

    def __init__(self, closes):
        self.closes = closes

    def latest_close(self, ticker):
        close = self.closes.get(ticker)
        return dict(close) if close else None

    def refresh(self, tickers):
        pass


def memo(ticker):
    return json.loads((PACKAGED / f"{ticker}.json").read_text())


class MarketClosesTest(unittest.TestCase):
    def test_latest_completed_session_only(self):
        market = FakeMarket({"NVDA": {"2026-12-01": 150.0, "2026-12-02": 152.0, "2026-12-03": 160.0}})
        # 11 a.m. New York on Dec 3: the Dec 3 bar is still forming.
        closes = pricing.MarketCloses(market, now=at("2026-12-03T11:00:00-05:00"))
        self.assertEqual(closes.latest_close("NVDA"), {"price": 152.0, "date": "2026-12-02", "source": pricing.LIVE_SOURCE})
        # After the close is final, the same day's bar counts.
        later = pricing.MarketCloses(market, now=at("2026-12-03T16:30:00-05:00"))
        self.assertEqual(later.latest_close("NVDA")["date"], "2026-12-03")

    def test_weekend_uses_friday(self):
        self.assertEqual(pricing.expected_session(at("2026-12-06T12:00:00-05:00")()).isoformat(), "2026-12-04")
        self.assertEqual(pricing.expected_session(at("2026-12-07T09:00:00-05:00")()).isoformat(), "2026-12-04")

    def test_one_read_per_session_and_retry_window(self):
        market = FakeMarket({"AAPL": {"2026-12-02": 200.0}})
        clock = [0.0]
        closes = pricing.MarketCloses(market, now=at("2026-12-03T11:00:00-05:00"), monotonic=lambda: clock[0])
        closes.latest_close("AAPL")
        closes.latest_close("AAPL")
        self.assertEqual(len(market.calls), 1)  # Dec 2 is the expected session: cached
        # Expected close missing: retried only after the window.
        market2 = FakeMarket({"AAPL": {"2026-12-01": 199.0}})
        closes2 = pricing.MarketCloses(market2, now=at("2026-12-03T11:00:00-05:00"), monotonic=lambda: clock[0])
        self.assertEqual(closes2.latest_close("AAPL")["date"], "2026-12-01")
        closes2.latest_close("AAPL")
        self.assertEqual(len(market2.calls), 1)
        clock[0] += pricing.RETRY_SECONDS + 1
        closes2.latest_close("AAPL")
        self.assertEqual(len(market2.calls), 2)

    def test_persisted_and_failure_falls_back(self):
        folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, folder)
        path = folder / "closes.json"
        closes = pricing.MarketCloses(FakeMarket({"MSFT": {"2026-12-02": 480.0}}), now=at("2026-12-03T11:00:00-05:00"), state_path=path)
        closes.latest_close("MSFT")
        reloaded = pricing.MarketCloses(FakeMarket(fail=True), now=at("2026-12-03T11:00:00-05:00"), state_path=path)
        self.assertEqual(reloaded.latest_close("MSFT")["price"], 480.0)
        self.assertIsNone(pricing.MarketCloses(FakeMarket(fail=True), now=at("2026-12-03T11:00:00-05:00")).latest_close("MSFT"))
        self.assertIsNone(pricing.MarketCloses(None).latest_close("MSFT"))


class RepriceMemoTest(unittest.TestCase):
    def test_math_matches_ratings_evaluate(self):
        m = memo("NVDA")
        out = pricing.reprice_memo(m, {"price": 120.0, "date": "2026-12-02", "source": pricing.LIVE_SOURCE}, spread=publish.calibration_spread())
        direct = ratings.evaluate({"earnings_basis": "reported", "cases": [{k: c[k] for k in pricing.CASE_INPUTS} for c in m["cases"]]},
                                  share_price=120.0, required_return=m["required_return"],
                                  reported_earnings_per_share=m["earnings_per_share_used"], revenue_per_share=None)
        self.assertTrue(out["repriced"])
        self.assertEqual(out["implied_annual_return"], direct["implied_annual_return"])
        self.assertEqual(out["implied_gap"], round(direct["implied_annual_return"] - m["required_return"], 4))
        self.assertEqual([h["expected_annual_return"] for h in out["holding_periods"]],
                         [direct["by_holding_years"][y]["expected_annual_return"] for y in (1, 3, 5, 10)])
        self.assertEqual({t["target"]: t["price"] for t in out["target_prices"]},
                         {float(k): v for k, v in direct["price_that_offers"]["investor_targets"].items()})
        # Price levels come from the cases alone.
        for key in ("buy_below", "priced_about_right_at", "avoid_above"):
            self.assertEqual(out[key], m[key])
        self.assertEqual((out["share_price"], out["price_date"], out["current_price"]), (120.0, "2026-12-02", 120.0))
        self.assertEqual(out["since_call_return"], round(120.0 / m["share_price"] - 1, 4))

    def test_unchanged_at_the_published_price(self):
        m = memo("AAPL")
        calc = pricing.evaluate_at(m, m["share_price"])
        self.assertEqual(calc["implied_annual_return"], m["implied_annual_return"])

    def test_call_is_frozen(self):
        m = memo("RIVN")
        first = pricing.reprice_memo(m, {"price": 20.0, "date": "2026-12-02"}, spread=publish.calibration_spread())
        again = pricing.reprice_memo(first, {"price": 25.0, "date": "2026-12-03"}, spread=publish.calibration_spread())
        for key in ("called_on", "called_price", "called_price_date", "called_label", "called_conviction", "called_implied_annual_return"):
            self.assertEqual(again[key], first[key])
        self.assertEqual(again["called_price"], m["share_price"])
        self.assertEqual(again["called_label"], m["label"])
        self.assertEqual(again["since_call_return"], round(25.0 / m["share_price"] - 1, 4))

    def test_no_close_or_no_newer_close_serves_publication(self):
        m = memo("WING")
        for close in (None, {"price": 1.0, "date": m["price_date"]}, {"price": 1.0, "date": "2020-01-01"}):
            out = pricing.reprice_memo(m, close, spread=publish.calibration_spread())
            self.assertFalse(out["repriced"])
            self.assertIsNone(out["since_call_return"])
            self.assertEqual(out["price_source"], pricing.STORED_SOURCE)
            self.assertEqual((out["implied_annual_return"], out["share_price"], out["current_price"]),
                             (m["implied_annual_return"], m["share_price"], m["share_price"]))

    def test_price_dependent_conviction_checks_recomputed(self):
        m = memo("NVDA")  # published high conviction, no failed checks
        self.assertEqual(m["conviction"], "high")
        spread = publish.calibration_spread()
        # Find a price where the gap sits inside the calibration spread: the view is no longer firm.
        price = m["priced_about_right_at"]
        out = pricing.reprice_memo(m, {"price": price, "date": "2026-12-02"}, spread=spread)
        self.assertLessEqual(abs(out["implied_gap"]), spread + 0.02)
        if abs(out["implied_gap"]) <= spread:
            self.assertIn(pricing.PRICE_CHECKS[0], out["conviction_failed_checks"])
            self.assertIn(out["conviction"], ("medium", "low"))
        # Checks that do not depend on price are kept from publication.
        r = memo("RIVN")
        kept = [c for c in r["conviction_failed_checks"] if c not in pricing.PRICE_CHECKS]
        out = pricing.reprice_memo(r, {"price": r["share_price"] * 1.1, "date": "2026-12-02"}, spread=spread)
        for check in kept:
            self.assertIn(check, out["conviction_failed_checks"])


class DeskPricingTest(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder)

    def test_rows_carry_pricing_fields_and_rerank(self):
        nvda = memo("NVDA")
        # Nvidia triples: its implied return falls and it should lose its top label.
        prices = FixedCloses({"NVDA": {"price": nvda["share_price"] * 3, "date": "2026-12-02", "source": pricing.LIVE_SOURCE}})
        desk = AnalystDesk(self.folder, prices=prices, start_worker=False)
        rows = {r["ticker"]: r for r in desk.desk()["companies"]}
        row = rows["NVDA"]
        for field in ("current_price", "current_price_date", "price_source", "repriced", "since_call_return", "label_changed_since_call",
                      "called_on", "called_price", "called_label"):
            self.assertIn(field, row)
        self.assertTrue(row["repriced"])
        self.assertEqual(row["called_label"], nvda["label"])
        self.assertNotEqual(row["label"], nvda["label"])
        self.assertTrue(row["label_changed_since_call"])
        self.assertAlmostEqual(row["since_call_return"], 2.0, places=3)
        self.assertFalse(rows["AAPL"]["repriced"])
        self.assertFalse(rows["AAPL"]["label_changed_since_call"])
        served = desk.memo("NVDA")
        self.assertEqual(served["share_price"], nvda["share_price"] * 3)
        self.assertEqual(served["called_price"], nvda["share_price"])

    def test_without_market_service_nothing_moves(self):
        desk = AnalystDesk(self.folder, start_worker=False)
        plain = {r["ticker"]: r for r in desk.desk()["companies"]}
        self.assertTrue(all(not r["repriced"] and r["since_call_return"] is None for r in plain.values()))
        self.assertEqual(plain["NVDA"]["implied_annual_return"], memo("NVDA")["implied_annual_return"])

    def test_publication_freezes_the_call(self):
        published = dict(memo("WING"), ticker="ZZZ", company="Test Co", written_on="2026-12-03", price_date="2026-12-02",
                         label="Strong Buy", price_source=pricing.LIVE_SOURCE)
        for key in ("called_on", "called_price", "called_label"):
            published.pop(key, None)

        class Budget:
            estimate = 1.0
            def remaining(self): return 10.0
            def can_cover(self, amount): return True

        desk = AnalystDesk(self.folder, budget=Budget(), pipeline=lambda ticker, cik, progress: published, start_worker=False)
        desk.run_once({"ticker": "ZZZ", "cik": None})
        stored = json.loads((self.folder / "published" / "ZZZ.json").read_text())
        self.assertEqual(stored["called_price"], published["share_price"])
        self.assertEqual(stored["called_on"], "2026-12-03")
        self.assertEqual(stored["called_price_source"], pricing.LIVE_SOURCE)
        self.assertEqual(stored["called_label"], stored["label"])  # the rank label at publication, not the pipeline's placeholder
        self.assertIn(stored["called_label"], ("Strong Avoid", "Avoid", "Hold", "Buy", "Strong Buy"))


class RepriceEvidenceTest(unittest.TestCase):
    def test_every_price_dependent_figure_rebuilt(self):
        from backend.analyst.pipeline import key, model
        ev = json.loads((EVIDENCE / "0000789019.json").read_text())
        old = ev["share_price"]["usd"]
        out = pricing.reprice_evidence(ev, {"price": old * 1.1, "date": "2026-12-02", "source": pricing.LIVE_SOURCE})
        r = 1.1
        val, old_val = out["valuation_calculated_by_code"], ev["valuation_calculated_by_code"]
        self.assertEqual(out["share_price"]["usd"], old * 1.1)
        self.assertEqual(out["share_price"]["close_date"], "2026-12-02")
        self.assertEqual(out["share_price"]["source"], pricing.LIVE_SOURCE)
        self.assertEqual(val["market_value"], round(old_val["market_value"] * r))
        self.assertAlmostEqual(val["price_to_earnings_trailing_twelve_months"], old_val["price_to_earnings_trailing_twelve_months"] * r, places=3)
        self.assertAlmostEqual(val["free_cash_flow_yield"], round(old_val["free_cash_flow_yield"] / r, 4), places=4)
        self.assertNotIn("growth_the_price_requires", val)
        block = out["multiple_model"]
        pe = round(old * 1.1 / block["reported_earnings_per_share"], 2)
        self.assertEqual(block["multiple_of_reported_earnings_today"], pe)
        self.assertEqual(block["years_of_advantage_the_price_pays_for"]["earnings_growth_10pct"]["return_on_new_investment_20pct"],
                         model.implied_years(pe, 0.10, 0.20, block["required_return"]))
        self.assertEqual(block["required_return"], ev["multiple_model"]["required_return"])  # risk, not price
        self.assertIn("price_note", out)
        # The stored evidence object is not changed.
        self.assertEqual(ev["share_price"]["usd"], old)

    def test_no_newer_close_keeps_the_frozen_close(self):
        ev = json.loads((EVIDENCE / "0000789019.json").read_text())
        for close in (None, {"price": 1.0, "date": ev["share_price"]["close_date"]}):
            out = pricing.reprice_evidence(ev, close)
            self.assertEqual(out["share_price"]["usd"], ev["share_price"]["usd"])
            self.assertEqual(out["share_price"]["source"], pricing.STORED_SOURCE)
            self.assertEqual(out["multiple_model"], ev["multiple_model"])


if __name__ == "__main__":
    unittest.main()

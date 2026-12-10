"""Any-company coverage: Alpha Vantage closes and evidence built on demand. Offline."""
from datetime import datetime, timezone
import json
from pathlib import Path
import tempfile
import unittest

from backend.analyst import desk as desk_module
from backend.analyst import pricing
from backend.analyst.pipeline import evidence_build as eb

# Thursday Dec 3, 2026, 9 a.m. New York: the latest final close is Wednesday Dec 2.
MORNING = datetime(2026, 12, 3, 14, 0, tzinfo=timezone.utc)


def av_body(*days):
    return {"Time Series (Daily)": {d: {"4. close": str(100 + i)} for i, d in enumerate(days)}}


class AlphaVantageTests(unittest.TestCase):
    def make(self, root, fetch, cap=20, now=MORNING):
        return pricing.AlphaVantageCloses("key", state_path=Path(root) / "av.json", now=lambda: now, fetch=fetch, cap=cap)

    def test_latest_completed_close_with_source(self):
        with tempfile.TemporaryDirectory() as root:
            calls = []
            closes = self.make(root, lambda p: calls.append(p) or av_body("2026-12-01", "2026-12-02", "2026-12-03"))
            close = closes.latest_close("CRWD")
            self.assertEqual(close, {"price": 101.0, "date": "2026-12-02", "source": pricing.AV_SOURCE})
            self.assertEqual(calls[0]["function"], "TIME_SERIES_DAILY")

    def test_one_request_per_ticker_per_day_and_cached_on_disk(self):
        with tempfile.TemporaryDirectory() as root:
            calls = []
            fetch = lambda p: calls.append(p) or av_body("2026-12-02")
            self.make(root, fetch).latest_close("DE")
            again = self.make(root, fetch)   # a restart reads the disk cache
            self.assertEqual(again.latest_close("DE")["date"], "2026-12-02")
            self.assertEqual(len(calls), 1)

    def test_daily_cap_falls_back_to_none(self):
        with tempfile.TemporaryDirectory() as root:
            calls = []
            closes = self.make(root, lambda p: calls.append(p) or av_body("2026-12-02"), cap=2)
            self.assertIsNotNone(closes.latest_close("A"))
            self.assertIsNotNone(closes.latest_close("B"))
            self.assertIsNone(closes.latest_close("C"))
            self.assertEqual(len(calls), 2)
            self.assertEqual(closes.requests_today(), 2)

    def test_errors_and_rate_limit_notes_give_none(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertIsNone(self.make(root, lambda p: {"Note": "rate limit"}).latest_close("X"))

            def boom(p):
                raise OSError("down")
            self.assertIsNone(self.make(Path(root) / "b", boom).latest_close("Y"))

    def test_fallback_chain_prefers_the_first_source(self):
        class Fixed:
            def __init__(self, close): self.close, self.calls = close, 0
            def latest_close(self, ticker): self.calls += 1; return self.close
        first, second = Fixed(None), Fixed({"price": 5.0, "date": "2026-12-02", "source": "b"})
        chain = pricing.FallbackCloses(first, second)
        self.assertEqual(chain.latest_close("T")["source"], "b")
        self.assertEqual(pricing.FallbackCloses(Fixed({"price": 1.0, "date": "2026-12-02", "source": "a"}), second).latest_close("T")["source"], "a")


def fact(value, start, end, form="10-K", filed="2026-02-01"):
    item = {"val": value, "end": end, "form": form, "filed": filed}
    if start:
        item["start"] = start
    return item


def facts(years=4, quarters=True):
    revenue, income, eps, shares, equity = [], [], [], [], []
    for i, y in enumerate(range(2026 - years, 2026)):
        start, end = f"{y - 1}-02-01", f"{y}-01-31"
        revenue.append(fact(1000 + 100 * i, start, end))
        income.append(fact(100 + 10 * i, start, end))
        eps.append(fact(1.0 + 0.1 * i, start, end))
        shares.append(fact(100, start, end))
        equity.append(fact(500, None, end))
    if quarters:
        for start, end in (("2025-02-01", "2025-04-30"), ("2025-05-01", "2025-07-31"), ("2025-08-01", "2025-10-31"), ("2025-11-01", "2026-01-31")):
            revenue.append(fact(330, start, end, "10-Q"))
            income.append(fact(33, start, end, "10-Q"))
            eps.append(fact(0.33, start, end, "10-Q"))
            shares.append(fact(100, start, end, "10-Q"))
    usd = lambda items: {"units": {"USD": items}}
    return {"us-gaap": {"Revenues": usd(revenue), "NetIncomeLoss": usd(income),
                        "EarningsPerShareDiluted": {"units": {"USD/shares": eps}},
                        "WeightedAverageNumberOfDilutedSharesOutstanding": {"units": {"shares": shares}},
                        "StockholdersEquity": usd(equity)}}


SUBMISSIONS = {"name": "EXAMPLE CORP", "sic": "7372", "sicDescription": "Prepackaged Software", "tickers": ["EXMP"]}
CLOSE = {"price": 40.0, "date": "2026-12-02", "source": pricing.AV_SOURCE}


class EvidenceBuildTests(unittest.TestCase):
    def test_builds_valid_evidence(self):
        ev = eb.build("0000000042", "EXMP", facts(), SUBMISSIONS, CLOSE, today="2026-12-03")
        self.assertEqual(eb.validate(ev), [])
        self.assertEqual(ev["share_price"], {"usd": 40.0, "close_date": "2026-12-02", "source": pricing.AV_SOURCE})
        self.assertEqual(ev["company"]["ticker"], "EXMP")
        self.assertEqual(ev["multiple_model"]["required_return"], round(eb.required_return() + ev["multiple_model"]["risk_adjustment"]["premium"], 4))
        self.assertEqual(ev["valuation_calculated_by_code"]["market_value"], 4000)

    def test_sixteen_week_fourth_quarter_still_counts(self):
        f = facts(quarters=False)
        for start, end in (("2025-09-01", "2025-11-23"), ("2025-11-24", "2026-02-15"), ("2026-02-16", "2026-05-10"), ("2026-05-11", "2026-08-30")):
            if (eb.date.fromisoformat(end) - eb.date.fromisoformat(start)).days > 100:
                continue
            for concept, unit, value in (("Revenues", "USD", 300), ("NetIncomeLoss", "USD", 30), ("EarningsPerShareDiluted", "USD/shares", 0.3)):
                f["us-gaap"][concept]["units"][unit].append(fact(value, start, end, "10-Q"))
        f["us-gaap"]["Revenues"]["units"]["USD"].append(fact(1600, "2025-09-01", "2026-08-30"))
        f["us-gaap"]["NetIncomeLoss"]["units"]["USD"].append(fact(160, "2025-09-01", "2026-08-30"))
        f["us-gaap"]["EarningsPerShareDiluted"]["units"]["USD/shares"].append(fact(1.6, "2025-09-01", "2026-08-30"))
        fin = eb.financials(f)
        self.assertIsNotNone(fin["trailing_twelve_months"])
        self.assertEqual(fin["trailing_twelve_months"]["four_quarters_ending"], "2026-08-30")

    def test_short_names(self):
        self.assertEqual(eb._short("DEERE & CO"), "Deere")
        self.assertEqual(eb._short("CrowdStrike Holdings, Inc."), "CrowdStrike")

    def test_refuses_without_three_years_quarters_or_price(self):
        for args in ((facts(years=2), CLOSE), (facts(quarters=False), CLOSE), (facts(), None), (facts(), {"price": 0, "date": "2026-12-02"})):
            with self.assertRaisesRegex(eb.EvidenceUnavailable, "three years of filed results and a current price"):
                eb.build("0000000042", "EXMP", args[0], SUBMISSIONS, args[1], today="2026-12-03")

    def test_frozen_files_pass_validation_except_known_gap(self):
        problems = {p.name: eb.validate(json.loads(p.read_text())) for p in eb.FROZEN_EVIDENCE.glob("*.json")}
        failing = {name for name, found in problems.items() if found}
        # Costco's frozen file has no trailing-twelve-month block (a pre-existing gap, reported).
        self.assertLessEqual(failing, {"0000909832.json"})

    def test_on_demand_builder_caches_and_checks_ticker(self):
        with tempfile.TemporaryDirectory() as root:
            fetched = []

            def fetch(url):
                fetched.append(url)
                return json.dumps({"facts": facts()} if "companyfacts" in url else SUBMISSIONS).encode()

            class Prices:
                def latest_close(self, ticker): return CLOSE
            builder = eb.OnDemandEvidence(Path(root), fetch=fetch, prices=Prices(), today="2026-12-03")
            first = builder.load_or_build("EXMP", "0000000042")
            second = builder.load_or_build("EXMP", "0000000042")
            self.assertEqual(first, second)
            self.assertEqual(len(fetched), 2)   # companyfacts + submissions, once
            with self.assertRaisesRegex(eb.EvidenceUnavailable, "lists 0000000043 under EXMP"):
                eb.OnDemandEvidence(Path(root) / "x", fetch=fetch, prices=Prices(), today="2026-12-03").load_or_build("OTHR", "0000000043")

    def test_no_price_refuses_before_fetching(self):
        class NoPrice:
            def latest_close(self, ticker): return None
        fetched = []
        builder = eb.OnDemandEvidence(Path(tempfile.mkdtemp()), fetch=lambda u: fetched.append(u), prices=NoPrice(), today="2026-12-03")
        with self.assertRaisesRegex(eb.EvidenceUnavailable, "current price"):
            builder.load_or_build("EXMP", "0000000042")
        self.assertEqual(fetched, [])


class ChooseEvidenceTests(unittest.TestCase):
    class Builder:
        def __init__(self, filed=False, fails=False):
            self.filed, self.fails, self.built = filed, fails, 0
        def filed_since(self, cik, frozen_on): return self.filed
        def load_or_build(self, ticker, cik):
            self.built += 1
            if self.fails:
                raise eb.EvidenceUnavailable(eb.REFUSAL)
            return eb.build(cik, ticker, facts(), SUBMISSIONS, CLOSE, today="2026-12-03")

    def frozen(self):
        return eb.build("0000000042", "EXMP", facts(), SUBMISSIONS, CLOSE, today="2026-11-25")

    def test_frozen_file_missing_ttm_is_rebuilt(self):
        frozen = {**self.frozen(), "trailing_twelve_months": None}
        builder = self.Builder()
        evidence, origin = eb.choose_evidence(frozen, ticker="EXMP", cik="0000000042", builder=builder, reprice=lambda e: e)
        self.assertEqual(origin, "rebuilt")
        self.assertEqual(eb.validate(evidence), [])

    def test_incomplete_frozen_file_and_failed_rebuild_stops(self):
        frozen = {**self.frozen(), "trailing_twelve_months": None}
        with self.assertRaises(eb.EvidenceUnavailable):
            eb.choose_evidence(frozen, ticker="EXMP", cik="0000000042", builder=self.Builder(fails=True), reprice=lambda e: e)

    def test_newer_10q_prefers_rebuild_but_falls_back_to_complete_frozen(self):
        _, origin = eb.choose_evidence(self.frozen(), ticker="EXMP", cik="0000000042", builder=self.Builder(filed=True), reprice=lambda e: e)
        self.assertEqual(origin, "rebuilt")
        _, origin = eb.choose_evidence(self.frozen(), ticker="EXMP", cik="0000000042", builder=self.Builder(filed=True, fails=True), reprice=lambda e: e)
        self.assertEqual(origin, "frozen")

    def test_current_complete_frozen_file_is_used(self):
        builder = self.Builder()
        _, origin = eb.choose_evidence(self.frozen(), ticker="EXMP", cik="0000000042", builder=builder, reprice=lambda e: e)
        self.assertEqual((origin, builder.built), ("frozen", 0))


class DeskAdmissionTests(unittest.TestCase):
    class Budget:
        estimate = 1.0
        def can_cover(self, amount): return True
        def remaining(self): return 100.0

    class Pipeline:
        coverage = {"MSFT": "0000789019"}
        any_filer = True

    def desk(self, root):
        return desk_module.AnalystDesk(Path(root), budget=self.Budget(), pipeline=self.Pipeline(), start_worker=False)

    def test_any_filer_needs_a_cik_and_is_advertised(self):
        with tempfile.TemporaryDirectory() as root:
            desk = self.desk(root)
            with self.assertRaisesRegex(desk_module.RunRefused, "CIK"):
                desk.start_run("CRWD", None)
            run = desk.start_run("CRWD", "0001535527")
            self.assertEqual(run["status"], "queued")
            self.assertTrue(desk.desk()["analyze_any_sec_filer"])

    def test_prepared_ticker_with_wrong_cik_is_refused(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaisesRegex(desk_module.RunRefused, "match"):
                self.desk(root).start_run("MSFT", "0000000001")

    def test_invalid_identity_is_a_validation_error(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(ValueError):
                self.desk(root).start_run("crwd!", "123")


if __name__ == "__main__":
    unittest.main()

"""News scan (analyst-news-v1): shape, reuse, budget, routes. Offline; the fan-out is faked."""
import json
import os
from pathlib import Path
import tempfile
import threading
import time
import unittest

from backend.analyst.desk import AnalystDesk
from backend.analyst.newsscan import MAX_CLAIMS, MAX_EVENTS, MAX_QUOTE, NewsScanner, ScanRefused, company_name, shape
from tests.test_analyst_desk import NOW, FakeBudget
from tests.test_assistant_api import AssistantFixture, request


def event(claim, date, corroborated, n_sources=2, quote="Revenue rose 18% to $92.3 billion."):
    sources = [{"url": f"https://site{i}.example/{abs(hash(claim)) % 1000}-{i}", "publisher": f"Outlet {i}",
                "site": f"site{i}.example", "tier": "major"} for i in range(n_sources)]
    return {"claim": claim, "date": date, "topic": "results", "sources": sources,
            "publishers": n_sources, "corroboration": "corroborated" if corroborated else "single source", "tier": "major",
            "quotes": [{"quote": quote, "url": sources[0]["url"]}]}


def gathered(events=None):
    return {"events": events if events is not None else [
                event("Older corroborated", "2026-11-01", True),
                event("Single newest", "2026-12-02", False, 1),
                event("Newest corroborated", "2026-12-01", True),
                event("Undated corroborated", None, True)],
            "queries": 19, "pages_read": 36}


class FakeGather:
    def __init__(self, result=None, cost=0.25, budget=None, gate=None, fail=None):
        self.result, self.cost, self.budget, self.gate, self.fail, self.calls = result or gathered(), cost, budget, gate, fail, []

    def __call__(self, name, ticker, cik, today):
        self.calls.append((name, ticker, cik, today))
        if self.gate:
            self.gate.wait(2)
        if self.budget is not None:
            self.budget.used += self.cost
        if self.fail:
            raise self.fail
        return self.result


class ShapeTests(unittest.TestCase):
    def test_sorted_corroborated_first_then_newest_and_capped(self):
        out = shape("MSFT", gathered(), scanned_at=NOW, cost_usd=0.25)
        self.assertEqual(out["schema_version"], "analyst-news-v1")
        self.assertEqual([e["headline"] for e in out["events"]],
                         ["Newest corroborated", "Older corroborated", "Undated corroborated", "Single newest"])
        self.assertEqual((out["searches"], out["pages_read"], out["cost_usd"], out["status"]), (19, 36, 0.25, "done"))
        first = out["events"][0]
        self.assertEqual(first["publishers"], ["Outlet 0", "Outlet 1"])
        self.assertTrue(first["corroborated"])
        self.assertEqual(first["claims"][0]["quote"], "Revenue rose 18% to $92.3 billion.")
        self.assertIsNone(first["claims"][1]["quote"])  # a source without a kept quote is still linked
        many = shape("MSFT", gathered([event(f"E{i}", f"2026-11-{i % 28 + 1:02d}", i % 2 == 0, 6, "x" * 900) for i in range(40)]),
                     scanned_at=NOW, cost_usd=None)
        self.assertEqual(len(many["events"]), MAX_EVENTS)
        self.assertTrue(all(len(e["claims"]) <= MAX_CLAIMS for e in many["events"]))
        self.assertTrue(all(len(c["quote"]) <= MAX_QUOTE for e in many["events"] for c in e["claims"] if c["quote"]))

    def test_partial_dates_are_not_presented_as_days(self):
        out = shape("MSFT", gathered([event("Month only", "2026-11", True)]), scanned_at=NOW, cost_usd=0)
        self.assertIsNone(out["events"][0]["date"])


class ScannerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.clock = [NOW]

    def tearDown(self):
        self.temp.cleanup()

    def scanner(self, **kwargs):
        kwargs.setdefault("now", lambda: self.clock[0])
        kwargs.setdefault("threaded", False)
        return NewsScanner(self.root, **kwargs)

    def test_runs_then_reuses_for_twelve_hours(self):
        budget = FakeBudget(remaining=5)
        gather = FakeGather(budget=budget)
        scanner = self.scanner(budget=budget, gather=gather, name_of=lambda t, c: "Microsoft")
        self.assertIsNone(scanner.read("MSFT"))
        status, running = scanner.start("MSFT", "0000789019")
        self.assertEqual((status, running["status"]), (202, "running"))
        done = scanner.read("MSFT")
        self.assertEqual((done["status"], done["cost_usd"], len(done["events"])), ("done", 0.25, 4))
        self.assertEqual(gather.calls, [("Microsoft", "MSFT", "0000789019", "2026-12-03")])
        self.clock[0] = "2026-12-03T21:59:00Z"
        self.assertEqual(scanner.start("MSFT", "0000789019")[0], 200)
        self.assertEqual(len(gather.calls), 1)  # reused, nothing spent
        self.clock[0] = "2026-12-03T22:01:00Z"
        self.assertEqual(scanner.start("MSFT", "0000789019")[0], 202)
        self.assertEqual(len(gather.calls), 2)

    def test_budget_and_configuration_refusals(self):
        with self.assertRaises(ScanRefused):
            self.scanner().start("MSFT", None)
        budget = FakeBudget(remaining=0.9)
        gather = FakeGather(budget=budget)
        with self.assertRaises(ScanRefused):
            self.scanner(budget=budget, gather=gather).start("MSFT", None)
        self.assertEqual(gather.calls, [])
        for ticker, cik in (("msft", None), ("MSFT", "789019"), ("", None)):
            with self.assertRaises(ValueError):
                self.scanner(budget=FakeBudget(), gather=FakeGather()).start(ticker, cik)

    def test_one_scan_at_a_time_and_running_object_returned(self):
        gate = threading.Event()
        budget = FakeBudget()
        scanner = self.scanner(budget=budget, gather=FakeGather(budget=budget, gate=gate), threaded=True)
        self.assertEqual(scanner.start("MSFT", None)[0], 202)
        status, again = scanner.start("MSFT", None)
        self.assertEqual((status, again["status"]), (202, "running"))
        with self.assertRaises(ScanRefused):
            scanner.start("AAPL", None)
        gate.set()
        for _ in range(100):
            if scanner.read("MSFT")["status"] == "done":
                break
            time.sleep(0.02)
        self.assertEqual(scanner.read("MSFT")["status"], "done")

    def test_failure_keeps_earlier_events_and_restart_recovers(self):
        budget = FakeBudget()
        scanner = self.scanner(budget=budget, gather=FakeGather(budget=budget))
        scanner.start("MSFT", None)
        self.clock[0] = "2026-12-04T10:00:00Z"
        failing = self.scanner(budget=budget, gather=FakeGather(budget=budget, fail=RuntimeError("secret page text")))
        failing.start("MSFT", None)
        failed = failing.read("MSFT")
        self.assertEqual(failed["status"], "failed")
        self.assertNotIn("secret", failed["error"])
        self.assertEqual(len(failed["events"]), 4)
        (self.root / "news" / "AAPL.json").write_text(json.dumps({"ticker": "AAPL", "status": "running", "events": []}))
        self.assertEqual(self.scanner().read("AAPL")["status"], "failed")

    def test_reuses_a_memo_runs_news_without_spending(self):
        work = self.root / "documents" / "memos-work"
        work.mkdir(parents=True)
        path = work / "0000789019.kea-2026-12-03.news-fanout.json"
        path.write_text(json.dumps(gathered()))
        stamp = time.mktime(time.strptime("2026-12-03 09:00:00", "%Y-%m-%d %H:%M:%S")) - time.timezone
        os.utime(path, (stamp, stamp))
        gather = FakeGather()
        status, scan = self.scanner(budget=FakeBudget(), gather=gather).start("MSFT", "0000789019")
        self.assertEqual((status, scan["status"], scan["cost_usd"], gather.calls), (200, "done", 0.0, []))

    def test_company_name_sources(self):
        self.assertEqual(company_name("MSFT", "0000789019"), "Microsoft")
        self.assertIsNone(company_name("ZZZZ", None))


class NewsRouteTests(AssistantFixture):
    def setUp(self):
        super().setUp()
        desk = AnalystDesk(self.root / "desk", budget=FakeBudget(), pipeline=lambda *a: None, now=lambda: NOW, start_worker=False)
        self.budget = FakeBudget()
        desk.news = NewsScanner(self.root / "desk", budget=self.budget, gather=FakeGather(budget=self.budget),
                                now=lambda: NOW, threaded=False)
        self.service.analyst_desk = desk

    def test_routes(self):
        self.assertEqual(request(self.service, "/owner/v1/analyst-news?ticker=MSFT")[0], 404)
        status, body, _ = request(self.service, "/owner/v1/analyst-news", method="POST", body={"ticker": "MSFT", "cik": "0000789019"})
        self.assertEqual((status, body["status"]), (202, "running"))
        status, body, _ = request(self.service, "/owner/v1/analyst-news?ticker=MSFT")
        self.assertEqual((status, body["status"], body["schema_version"]), (200, "done", "analyst-news-v1"))
        status, body, _ = request(self.service, "/owner/v1/analyst-news", method="POST", body={"ticker": "MSFT"})
        self.assertEqual((status, body["status"]), (200, "done"))
        for bad in ({"ticker": "msft"}, {"ticker": "MSFT", "cik": "1"}, {"ticker": "MSFT", "extra": 1}, []):
            self.assertEqual(request(self.service, "/owner/v1/analyst-news", method="POST", body=bad)[0], 400, bad)
        self.assertEqual(request(self.service, "/owner/v1/analyst-news?ticker=msft")[0], 400)
        self.assertEqual(request(self.service, "/owner/v1/analyst-news?ticker=MSFT", authorization=False)[0], 401)
        self.budget.left = 0.5
        status, body, _ = request(self.service, "/owner/v1/analyst-news", method="POST", body={"ticker": "AAPL"})
        self.assertEqual(status, 409)
        self.assertIn("budget", body["error"])


if __name__ == "__main__":
    unittest.main()

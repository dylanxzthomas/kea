"""Run traces: built from stored lab runs and fake jobs, saved by the desk, served by the route. Offline, no model call."""
import json
from pathlib import Path
import tempfile
import unittest

from backend.analyst import publish, trace
from backend.analyst.desk import PACKAGED, AnalystDesk, PipelineFailure
from backend.analyst.pipeline.run import Pipeline
from tests.test_analyst_desk import NOW, FakeBudget
from tests.test_assistant_api import AssistantFixture, request

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "analyst-lab" / "memos-v5"
SHAPE = {"schema_version", "status", "reason", "ticker", "company", "written_on", "cost_usd", "seconds",
         "steps", "drivers", "runs", "calculation", "checks", "news"}


def lab_pair(ticker="NVDA"):
    return [json.loads((LAB / f"{ticker}-{v}.json").read_text()) for v in "ab"]


def ledger_file(folder: Path, cik: str, setup: str) -> Path:
    rows = [
        {"at": "2026-11-27T07:05:46+00:00", "setup": setup, "cik": cik, "role": "driver-map", "model": "sonnet", "input_tokens": 1000, "output_tokens": 100, "cost_usd": 0.25, "seconds": 40},
        {"at": "2026-11-27T07:06:46+00:00", "setup": setup, "cik": cik, "role": "lead:a", "model": "sonnet", "input_tokens": 2000, "output_tokens": 200, "cost_usd": 0.4, "seconds": 100},
        {"at": "2026-11-27T07:06:47+00:00", "setup": setup, "cik": cik, "role": "lead:c", "model": "sonnet", "input_tokens": 2000, "output_tokens": 200, "cost_usd": 0.4, "seconds": 100},
        {"at": "2026-11-27T07:07:46+00:00", "setup": setup, "cik": cik, "role": "judge", "model": "sonnet", "input_tokens": 9, "output_tokens": 9, "cost_usd": 9.0, "seconds": 9},
        {"at": "2026-11-27T07:07:47+00:00", "setup": "other", "cik": cik, "role": "lead:a", "model": "sonnet", "input_tokens": 1, "output_tokens": 1, "cost_usd": 5.0, "seconds": 1},
    ]
    path = folder / "ledger.jsonl"
    path.write_text("\n".join(json.dumps(r) for r in rows) + "\n")
    return path


class TraceBuilderTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
    def tearDown(self): self.temp.cleanup()

    def test_lab_pair_gives_the_full_shape(self):
        records = lab_pair()
        pool = publish.pool_runs(records)
        memo = json.loads((PACKAGED / "NVDA.json").read_text())
        ledger = ledger_file(self.root, records[0]["cik"], records[0]["setup"])
        built = trace.from_records(records, pool=pool, memo=memo, ledger=ledger, setup=records[0]["setup"])
        self.assertTrue(SHAPE <= set(built))
        self.assertEqual(built["schema_version"], "analyst-trace-v1")
        # Lab grading and runs c and d are not part of the published pair; other setups are excluded.
        self.assertEqual([s["name"] for s in built["steps"]], ["Map the value drivers", "Lead analyst (run a)"])
        self.assertEqual(built["cost_usd"], 0.65)
        self.assertEqual([r["run"] for r in built["runs"]], ["a", "b"])
        self.assertEqual([x["role"] for x in built["runs"][0]["roles"]], ["Lead analyst", "Forensic checker", "Opposing analyst", "Chair"])
        self.assertTrue(all(len(x["text"]) <= trace.TEXT_LIMIT for r in built["runs"] for x in r["roles"]))
        self.assertTrue(built["runs"][0]["roles"][-1]["text"].lstrip("{\n ").startswith('"summary"'))
        self.assertEqual(built["runs"][0]["implied_return"], pool["single_run_implied_returns"][0])
        calc = built["calculation"]
        self.assertEqual(calc["weighted_implied_return"], pool["implied_annual_return"])
        self.assertEqual(calc["gap"], round(pool["implied_annual_return"] - calc["required_return"], 4))
        self.assertEqual(len(calc["cases"]), 3)
        self.assertTrue(all(set(c) == {"name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years", "implied_return"}
                            for c in calc["cases"]))
        self.assertTrue(calc["conviction_checks"] and all(set(c) == {"check", "passed"} for c in calc["conviction_checks"]))
        self.assertEqual(len(built["drivers"]), len(records[0]["driver_steps"]["map"]["drivers"]))
        self.assertTrue(all(d["history_test"] for d in built["drivers"]))
        self.assertGreater(built["checks"]["citations"], 0)
        self.assertLess(len(json.dumps(built)), 1_500_000)

    def test_failed_job_still_shows_the_roles_it_wrote(self):
        record = lab_pair()[0]
        job = Pipeline.__new__(Pipeline)
        job.budget = None
        collected = {"ticker": "NVDA", "cik": record["cik"], "name": "Nvidia", "today": "2026-12-03", "setup": "kea-2026-12-03",
                     "written": [{"lead": record["lead"], "challenges": record["challenges"], "final": record["final"]}],
                     "found": {"items": [{"id": "N-1", "corroboration": "corroborated"}, {"id": "N-2", "corroboration": "single source"}]}}
        built = job._trace(collected, "2026-12-03T00:00:00+00:00", 0.0, status="failed", reason="A check failed.")
        self.assertEqual((built["status"], built["reason"]), ("failed", "A check failed."))
        self.assertEqual(len(built["runs"]), 1)
        self.assertEqual(built["runs"][0]["roles"][0]["role"], "Lead analyst")
        self.assertEqual(built["news"]["corroborated"], 1)

    def test_fanout_news_counts(self):
        found = {"queries": 20, "pages_read": 36, "claims_kept": 138, "events": [{}, {}, {}], "events_corroborated": 1,
                 "search_results_returned": 113, "search_provider": "anthropic", "claims_dropped_unverified_quote": 3, "claims_dropped_stale": 2}
        self.assertEqual(trace.news_summary(found), {"searches": 20, "pages_read": 36, "claims": 138, "events": 3, "corroborated": 1,
                                                     "search_results": 113, "provider": "anthropic", "claims_dropped": 5})

    def test_published_before_traces_rebuilds_from_work_files(self):
        memo = json.loads((PACKAGED / "WING.json").read_text())
        memo.update(ticker="MSFT", company="Microsoft", cik="0000789019", written_on="2026-12-03")
        work = self.root / "documents" / "memos-work"
        work.mkdir(parents=True)
        prefix = "0000789019.kea-2026-12-03."
        (work / (prefix + "drivers.json")).write_text(json.dumps({"drivers": [{"name": "Azure growth", "measure": {"what": "Azure growth"}}]}))
        (work / (prefix + "research.1.json")).write_text(json.dumps({"driver": "Azure growth", "sources_dropped": 2, "items": []}))
        (work / (prefix + "kpi.x.json")).write_text(json.dumps({"release": "results-release-1", "kept": [], "rejected": [{"value": 1}]}))
        (work / (prefix + "news.json")).write_text(json.dumps({"items": [{"corroboration": "corroborated"}], "search_results_returned": 9}))
        built = trace.from_published(memo, work_dir=work, ledger=None)
        self.assertTrue(SHAPE <= set(built))
        self.assertEqual(built["drivers"][0]["name"], "Azure growth")
        self.assertTrue(all(x["summary"] == trace.NOT_RECORDED for r in built["runs"] for x in r["roles"]))
        whys = {d["why"] for d in built["checks"]["dropped"]}
        self.assertIn("its quote was not in the release, so the reading was not kept", whys)
        self.assertIn("cited by the model but never returned by the search", whys)
        self.assertEqual(built["news"]["claims"], 1)


class DeskTraceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
    def tearDown(self): self.temp.cleanup()

    def job(self, memo=None, failure=None):
        class Job:
            def __init__(self):
                self.coverage = None
                self.pending = None
            def __call__(self, ticker, cik, progress):
                progress("writing", "Writing.")
                self.pending = {"schema_version": "analyst-trace-v1", "status": "failed" if failure else "published", "ticker": ticker,
                                "written_on": "2026-12-03", "calculation": {"rank": 0}}
                if failure:
                    raise failure
                return memo
            def take_trace(self):
                found, self.pending = self.pending, None
                return found
        return Job()

    def test_trace_saved_on_publish_and_on_failure(self):
        memo = json.loads((PACKAGED / "WING.json").read_text())
        memo.update(ticker="MSFT", company="Microsoft", cik="0000789019", written_on="2026-12-03")
        desk = AnalystDesk(self.root, budget=FakeBudget(), pipeline=self.job(memo), now=lambda: NOW, start_worker=False)
        desk.run_once(desk.start_run("MSFT", "0000789019"))
        self.assertTrue((self.root / "traces" / "MSFT.json").exists())
        self.assertTrue((self.root / "traces" / "MSFT-20261203T100000.json").exists())
        served = desk.trace("MSFT")
        self.assertEqual(served["status"], "published")
        self.assertGreater(served["calculation"]["rank"], 0)  # today's place, from the desk's ranking

        failing = AnalystDesk(self.root / "f", budget=FakeBudget(), pipeline=self.job(failure=PipelineFailure("A check failed.")),
                              now=lambda: NOW, start_worker=False)
        failing.run_once(failing.start_run("COST", None))
        self.assertEqual(failing.run("COST")["status"], "failed")
        self.assertEqual(json.loads((self.root / "f" / "traces" / "COST.json").read_text())["status"], "failed")

    def test_packaged_traces_and_missing(self):
        desk = AnalystDesk(self.root, now=lambda: NOW, start_worker=False)
        for ticker in ("AAPL", "GOOGL", "LRCX", "NVDA", "RIVN", "WING"):
            found = desk.trace(ticker)
            self.assertTrue(SHAPE <= set(found), ticker)
            self.assertEqual(len(found["runs"]), 2, ticker)
        self.assertIsNone(desk.trace("ZZZZ"))
        with self.assertRaises(ValueError):
            desk.trace("nvda")


class TraceRouteTests(AssistantFixture):
    def setUp(self):
        super().setUp()
        self.service.analyst_desk = AnalystDesk(self.root / "desk", budget=FakeBudget(), pipeline=lambda *a: None,
                                                now=lambda: NOW, start_worker=False)

    def test_trace_route(self):
        status, body, _ = request(self.service, "/owner/v1/analyst-trace?ticker=NVDA")
        self.assertEqual((status, body["ticker"], body["schema_version"]), (200, "NVDA", "analyst-trace-v1"))
        self.assertEqual(request(self.service, "/owner/v1/analyst-trace?ticker=MSFT")[0], 404)
        for path in ("/owner/v1/analyst-trace", "/owner/v1/analyst-trace?ticker=nvda", "/owner/v1/analyst-trace?ticker=NVDA&x=1"):
            self.assertEqual(request(self.service, path)[0], 400, path)
        self.assertEqual(request(self.service, "/owner/v1/analyst-trace?ticker=NVDA", authorization=False)[0], 401)


if __name__ == "__main__":
    unittest.main()

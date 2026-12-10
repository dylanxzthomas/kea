"""The ported analyst job, end to end with every network step and model reply faked.

The model replies, driver steps and documents are replayed from the stored lab run
analyst-lab/memos-v5/NVDA-a.json, so this checks the job's flow, checks wiring and
publishing, not the model's quality. No network, no spend."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock

from backend.analyst import desk as desk_module
from backend.analyst.desk import PipelineFailure

ROOT = Path(__file__).resolve().parents[1]
RECORD = json.loads((ROOT / "analyst-lab" / "memos-v5" / "NVDA-a.json").read_text())


class FakeBudget:
    cap = 100.0
    estimate = 7.0
    document_settings = {}
    def spent(self): return 0.0
    def remaining(self): return 100.0
    def can_cover(self, amount): return True
    def check(self): pass
    def api_key(self): return "unused"
    def record(self, row): pass


class PipelineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        from backend.analyst.pipeline import make_pipeline
        cls.pipeline = make_pipeline(FakeBudget(), cache_dir=Path(cls.temp.name) / "work", today="2026-11-26")
        from backend.analyst.pipeline import documents, driverstep, latest, news, providers, reader, run, wide
        cls.mods = dict(documents=documents, driverstep=driverstep, latest=latest, news=news, providers=providers, reader=reader, run=run, wide=wide)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def fakes(self):
        m = self.mods
        docs = [{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "short")} for d in RECORD["documents"]]
        by_doc = {}
        for note_id, note in RECORD["sources"]["notes"].items():
            by_doc.setdefault(note["doc"], []).append({"id": note_id, "doc": note["doc"], "point": "p", "quote": note["quote"]})
        read = [{"notes": by_doc.get(d["doc_id"], []), "quotes_not_found_and_dropped": 0} for d in docs]
        news_items = [{"id": i, "claim": n["claim"], "corroboration": n["corroboration"], "sources": [{"url": u} for u in n["urls"]]}
                      for i, n in RECORD["sources"]["news"].items()]
        steps = RECORD["driver_steps"]
        found = {"map": steps["map"], "history": steps["history"],
                 "research": [{"reading": r["reading"], "items": []} for r in steps["research"]],
                 "blind_spots": steps["blind_spots"]}
        replies = {"lead": RECORD["lead"], "forensic": RECORD["challenges"]["forensic"], "skeptic": RECORD["challenges"]["skeptic"],
                   "chair": RECORD["final"]}
        calls = []
        def call(model, shared, task, *, tag, effort="medium", max_tokens=40000):
            calls.append(tag["role"])
            reply = {k: v for k, v in replies[tag["role"].split(":")[0]].items() if k != "calculated_by_code"}
            return "```json\n" + json.dumps(reply) + "\n```"
        passing = {k: {**v, "pass": True} for k, v in RECORD["checks"].items()}
        patches = [
            mock.patch.object(m["documents"], "fetch_all", return_value=docs),
            mock.patch.object(m["news"], "gather_news", return_value={"items": news_items, "consensus": {"id": "N-cons", "corroboration": "corroborated", "sources": []}, "competitors": []}),
            mock.patch.object(m["wide"], "fetch", side_effect=lambda cik, ticker, core, today, comps: (core, None)),
            mock.patch.object(m["reader"], "read_all", return_value=read),
            mock.patch.object(m["latest"], "extract", return_value={}),
            mock.patch.object(m["latest"], "bring_up_to_date", side_effect=lambda ev, checked, release: (ev, {"updated": True})),
            mock.patch.object(m["driverstep"], "gather", return_value=found),
            mock.patch.object(m["providers"], "call", side_effect=call),
            mock.patch.object(m["run"], "checks", return_value=passing),
        ]
        return patches, calls

    def run_with(self, patches, ticker="NVDA", cik=None):
        stages = []
        for p in patches:
            p.start()
        try:
            return self.pipeline(ticker, cik, lambda status, step: stages.append(status)), stages
        finally:
            for p in patches:
                p.stop()

    def test_replayed_run_publishes_an_averaged_memo(self):
        patches, calls = self.fakes()
        memo, stages = self.run_with(patches)
        self.assertEqual(memo["ticker"], "NVDA")
        self.assertEqual(memo["runs_averaged"], 2)
        self.assertTrue(memo["runs_agree"])
        self.assertEqual(sorted(calls), sorted(f"{r}:{v}" for r in ("lead", "forensic", "skeptic", "chair") for v in "ab"))
        self.assertEqual(stages[0], "reading")
        self.assertIn("checking", stages)
        self.assertIn("implied_gap", memo)
        self.assertTrue(memo["sources"])
        self.assertTrue(memo["drivers"])

    def test_failed_check_raises_and_nothing_is_returned(self):
        patches, _ = self.fakes()
        failing = {k: {**v, "pass": k != "1_quotes"} for k, v in RECORD["checks"].items()}
        patches[-1] = mock.patch.object(self.mods["run"], "checks", return_value=failing)
        with self.assertRaisesRegex(PipelineFailure, "quotes"):
            self.run_with(patches)

    def test_uncovered_and_mismatched_companies_are_refused(self):
        # Outside the prepared set, a company needs its CIK so its figures can be assembled on demand.
        with self.assertRaisesRegex(PipelineFailure, "SEC identity"):
            self.pipeline("ZZZZ", None, lambda *a: None)
        with self.assertRaisesRegex(PipelineFailure, "match"):
            self.pipeline("NVDA", "0000000001", lambda *a: None)
        self.assertIn("MSFT", self.pipeline.coverage)

    def test_desk_refuses_tickers_outside_coverage(self):
        with tempfile.TemporaryDirectory() as root:
            desk = desk_module.AnalystDesk(Path(root), budget=FakeBudget(), pipeline=self.pipeline, start_worker=False)
            with self.assertRaisesRegex(desk_module.RunRefused, "prepared"):
                desk.start_run("ZZZZ", None)
            self.assertIn({"ticker": "MSFT", "cik": "0000789019"}, desk.desk()["can_analyze"])


if __name__ == "__main__":
    unittest.main()

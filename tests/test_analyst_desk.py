"""Analyst desk, routes and conversation: offline, with authored memos and fake providers."""
from contextlib import contextmanager
from decimal import Decimal
import json
from pathlib import Path
import tempfile
import unittest

from backend.analyst import claude
from backend.analyst.chat import AnalystChat, OpenAIAnalystChatProvider, validate_request
from backend.analyst.desk import PACKAGED, AnalystDesk, PipelineFailure, RunRefused
from backend.budget import PilotBudgetLedger
from backend.model_provider import ENDPOINT, HTTPResponse, RateCard
from tests.test_assistant_api import AssistantFixture, request

NOW = "2026-12-03T10:00:00Z"


class FakeBudget:
    def __init__(self, remaining=20.0, estimate=7.0):
        self.left, self.estimate, self.used = remaining, estimate, 0.0
    def remaining(self): return self.left - self.used
    def can_cover(self, amount): return self.remaining() >= amount
    def spent(self): return self.used


def memo_for(ticker, company, implied, required=0.07, cik="0000000001"):
    source = json.loads((PACKAGED / "WING.json").read_text())
    source.update(ticker=ticker, company=company, cik=cik, implied_annual_return=implied, required_return=required,
                  implied_gap=round(implied - required, 4))
    return source


class DeskTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
    def tearDown(self): self.temp.cleanup()

    def desk(self, **kwargs):
        kwargs.setdefault("now", lambda: NOW)
        kwargs.setdefault("start_worker", False)
        return AnalystDesk(self.root, **kwargs)

    def test_packaged_desk_is_ordered_best_edge_first_and_relabelled(self):
        desk = self.desk().desk()
        self.assertEqual(desk["schema_version"], "analyst-desk-v1")
        tickers = [c["ticker"] for c in desk["companies"]]
        self.assertEqual(set(tickers), {"AAPL", "GOOGL", "LRCX", "NVDA", "RIVN", "WING"})
        edges = [c["implied_annual_return"] - c["required_return"] for c in desk["companies"]]
        self.assertEqual(edges, sorted(edges, reverse=True))
        self.assertEqual(tickers[0], "NVDA")
        self.assertEqual(tickers[-1], "RIVN")
        rivn = next(c for c in desk["companies"] if c["ticker"] == "RIVN")
        self.assertFalse(rivn["runs_agree"])
        self.assertTrue(all(c["headline"].startswith("Kea rates ") for c in desk["companies"]))
        self.assertTrue(all(c["summary"] and not c["summary"].startswith("Kea rates ") for c in desk["companies"]))
        self.assertEqual(desk["budget"], {"remaining_usd": None, "per_analysis_usd_estimate": None, "can_run": False})

    def test_memo_reads_and_missing_memo_is_none(self):
        desk = self.desk()
        memo = desk.memo("NVDA")
        self.assertEqual(memo["ticker"], "NVDA")
        for field in ("label", "rank", "ranked_among", "conviction", "cases", "sources", "drivers", "runs_averaged", "summary"):
            self.assertIn(field, memo)
        self.assertEqual(memo["runs_averaged"], 2)
        self.assertIsNone(desk.memo("MSFT"))
        with self.assertRaises(ValueError):
            desk.memo("not a ticker")

    def test_a_server_published_memo_joins_the_ranking(self):
        (self.root / "published").mkdir()
        (self.root / "published" / "MSFT.json").write_text(json.dumps(memo_for("MSFT", "Microsoft", 0.20)))
        desk = self.desk()
        self.assertEqual(desk.desk()["companies"][0]["ticker"], "MSFT")
        self.assertEqual(desk.memo("MSFT")["label"], "Strong Buy")

    def test_run_lifecycle_publishes_and_records_cost(self):
        budget = FakeBudget()
        stages = []
        def pipeline(ticker, cik, progress):
            for status in ("reading", "researching", "writing", "checking"):
                progress(status, f"{status} step")
                stages.append(status)
                budget.used += 1.0
            return memo_for(ticker, "Microsoft", 0.09, cik=cik)
        desk = self.desk(budget=budget, pipeline=pipeline)
        self.assertTrue(desk.desk()["budget"]["can_run"])
        run = desk.start_run("MSFT", "0000789019")
        self.assertEqual(run["status"], "queued")
        desk.run_once(run)
        done = desk.run("MSFT")
        self.assertEqual(done["status"], "published")
        self.assertEqual(done["cost_usd"], 4.0)
        self.assertEqual(stages, ["reading", "researching", "writing", "checking"])
        self.assertEqual(desk.memo("MSFT")["ticker"], "MSFT")
        reloaded = self.desk(budget=budget, pipeline=pipeline)
        self.assertEqual(reloaded.run("MSFT")["status"], "published")

    def test_budget_and_duplicate_runs_are_refused(self):
        desk = self.desk(budget=FakeBudget(remaining=5.0), pipeline=lambda *a: None)
        self.assertFalse(desk.desk()["budget"]["can_run"])
        with self.assertRaises(RunRefused):
            desk.start_run("MSFT", None)
        desk = self.desk(budget=FakeBudget(), pipeline=lambda *a: None)
        desk.start_run("MSFT", None)
        with self.assertRaisesRegex(RunRefused, "already running"):
            desk.start_run("MSFT", None)
        with self.assertRaisesRegex(RunRefused, "One analysis runs at a time"):
            desk.start_run("AMZN", None)

    def test_failed_check_is_not_published(self):
        def pipeline(ticker, cik, progress):
            progress("checking", "Checking every quote and figure.")
            raise PipelineFailure("Two cited figures did not match the filings, so nothing was published.")
        desk = self.desk(budget=FakeBudget(), pipeline=pipeline)
        desk.run_once(desk.start_run("MSFT", None))
        run = desk.run("MSFT")
        self.assertEqual(run["status"], "failed")
        self.assertIn("did not match", run["step"])
        self.assertIsNone(desk.memo("MSFT"))

    def test_unexpected_errors_show_no_detail_and_restart_marks_interrupted_runs(self):
        def pipeline(ticker, cik, progress):
            raise RuntimeError("secret detail sk-ant-123")
        desk = self.desk(budget=FakeBudget(), pipeline=pipeline)
        desk.run_once(desk.start_run("MSFT", None))
        self.assertNotIn("secret", json.dumps(desk.run("MSFT")))
        desk2 = self.desk(budget=FakeBudget(), pipeline=pipeline)
        desk2.start_run("AMZN", None)
        reloaded = self.desk(budget=FakeBudget(), pipeline=pipeline)
        self.assertEqual(reloaded.run("AMZN")["status"], "failed")
        self.assertEqual(reloaded.run("AMZN")["error"], "interrupted")

    def test_worker_thread_runs_queued_work(self):
        import time
        def pipeline(ticker, cik, progress):
            return memo_for(ticker, "Amazon", 0.08)
        desk = AnalystDesk(self.root, budget=FakeBudget(), pipeline=pipeline, now=lambda: NOW)
        try:
            desk.start_run("AMZN", None)
            for _ in range(100):
                if desk.run("AMZN")["status"] == "published":
                    break
                time.sleep(0.05)
            self.assertEqual(desk.run("AMZN")["status"], "published")
        finally:
            desk.close()


RATES = RateCard("gpt-test", Decimal("2.50"), Decimal("0.25"), Decimal("15.00"), 100000)


def openai_response(reply):
    data = {"model": "gpt-test", "service_tier": "default", "status": "completed",
            "usage": {"input_tokens": 1000, "input_tokens_details": {"cached_tokens": 0}, "output_tokens": 200,
                      "output_tokens_details": {"reasoning_tokens": 0}, "total_tokens": 1200},
            "output": [{"type": "message", "role": "assistant", "status": "completed",
                        "content": [{"type": "output_text", "text": json.dumps(reply)}]}]}
    return HTTPResponse(200, json.dumps(data).encode(), ENDPOINT)


class ChatTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.desk = AnalystDesk(self.root / "desk", budget=FakeBudget(), pipeline=lambda *a: None, now=lambda: NOW, start_worker=False)
        self.sent = []
    def tearDown(self): self.temp.cleanup()

    def chat(self, reply, *, transport=None):
        def default_transport(body, key, timeout, maximum):
            self.sent.append(json.loads(body))
            return openai_response(reply)
        provider = OpenAIAnalystChatProvider("sk-test-key", "gpt-test", RATES, transport=transport or default_transport)
        costs = self.root / "costs.sqlite3"
        @contextmanager
        def dependencies():
            with PilotBudgetLedger(costs, period_start="2026-12-01T00:00:00Z", period_end="2026-12-31T00:00:00Z",
                                   cap_usd=Decimal("1"), now=lambda: NOW) as ledger:
                yield provider, ledger
        return AnalystChat(self.desk, dependencies=dependencies)

    def test_grounded_reply_with_focus_memo_and_cleaned_actions(self):
        chat = self.chat({"text": "Kea rates Nvidia a Strong Buy.", "suggestions": ["What would change it?", "", "Compare with AMD", "x"],
                          "actions": [{"kind": "open_memo", "ticker": "NVDA", "label": "Open Nvidia"},
                                      {"kind": "open_memo", "ticker": "ZZZZ", "label": "bogus"},
                                      {"kind": "run_analysis", "ticker": "MSFT", "label": "Analyze Microsoft"}]})
        out = chat.respond({"messages": [{"role": "user", "text": "What do you think of NVDA right now?"}]})
        self.assertEqual(out["status"], "online")
        self.assertEqual([a["ticker"] for a in out["reply"]["actions"]], ["NVDA", "MSFT"])
        self.assertEqual(out["reply"]["actions"][0]["cik"], "0001045810")
        self.assertEqual(len(out["reply"]["suggestions"]), 3)
        payload = json.loads(self.sent[0]["input"])
        self.assertEqual(payload["FOCUS_MEMO"]["ticker"], "NVDA")
        self.assertEqual(len(payload["KEA_DESK"]), 6)
        self.assertTrue(payload["CAN_RUN"])
        self.assertIn("Kea", self.sent[0]["instructions"])
        self.assertNotIn("sk-test-key", json.dumps(self.sent))

    def test_history_is_capped_at_twelve_messages(self):
        chat = self.chat({"text": "Hi.", "actions": [], "suggestions": []})
        messages = [{"role": "user" if i % 2 == 0 else "assistant", "text": f"m{i}"} for i in range(21)]
        chat.respond({"messages": messages})
        self.assertEqual(len(json.loads(self.sent[0]["input"])["CONVERSATION"]), 12)

    def test_provider_failure_and_missing_provider_fall_back_to_offline_desk(self):
        def broken(*a):
            raise TimeoutError()
        out = self.chat({}, transport=broken).respond({"messages": [{"role": "user", "text": "Morning!"}]})
        self.assertEqual(out["status"], "offline")
        self.assertIn("Nvidia", out["reply"]["text"])
        self.assertEqual(out["reply"]["actions"][0]["kind"], "open_memo")
        offline = AnalystChat(self.desk).respond({"messages": [{"role": "user", "text": "How's Apple?"}], "ticker": "AAPL"})
        self.assertEqual(offline["status"], "offline")
        self.assertIn("Apple", offline["reply"]["text"])

    def test_requests_are_validated(self):
        for bad in ({}, {"messages": []}, {"messages": [{"role": "system", "text": "x"}]},
                    {"messages": [{"role": "user", "text": "x"}], "ticker": "nvda"},
                    {"messages": [{"role": "user", "text": "x"}, {"role": "assistant", "text": "y"}]},
                    {"messages": [{"role": "user", "text": "x"}], "extra": 1}):
            with self.assertRaises(ValueError):
                validate_request(bad)


class RouteTests(AssistantFixture):
    def setUp(self):
        super().setUp()
        self.budget = FakeBudget()
        self.service.analyst_desk = AnalystDesk(self.root / "desk", budget=self.budget, pipeline=lambda *a: None,
                                                now=lambda: NOW, start_worker=False)
        self.service.analyst_chat = AnalystChat(self.service.analyst_desk)

    def test_desk_memo_and_run_routes(self):
        status, body, _ = request(self.service, "/owner/v1/analyst-desk")
        self.assertEqual(status, 200)
        self.assertEqual(body["companies"][0]["ticker"], "NVDA")
        status, body, _ = request(self.service, "/owner/v1/analyst-memo?ticker=AAPL")
        self.assertEqual((status, body["ticker"]), (200, "AAPL"))
        status, body, _ = request(self.service, "/owner/v1/analyst-memo?ticker=MSFT")
        self.assertEqual(status, 404)
        status, body, _ = request(self.service, "/owner/v1/analyst-runs?ticker=MSFT")
        self.assertEqual((status, body), (200, {"run": None}))
        status, body, _ = request(self.service, "/owner/v1/analyst-runs", method="POST", body={"ticker": "MSFT", "cik": "0000789019"})
        self.assertEqual((status, body["run"]["status"]), (202, "queued"))
        status, body, _ = request(self.service, "/owner/v1/analyst-runs", method="POST", body={"ticker": "MSFT"})
        self.assertEqual(status, 409)
        self.assertIn("already running", body["error"])

    def test_route_validation(self):
        for path in ("/owner/v1/analyst-memo", "/owner/v1/analyst-memo?ticker=nvda", "/owner/v1/analyst-memo?ticker=NVDA&x=1",
                     "/owner/v1/analyst-desk?x=1", "/owner/v1/analyst-runs?ticker="):
            self.assertEqual(request(self.service, path)[0], 400, path)
        for body in ({"ticker": "msft"}, {"ticker": "MSFT", "cik": "123"}, {"ticker": "MSFT", "x": 1}, []):
            self.assertEqual(request(self.service, "/owner/v1/analyst-runs", method="POST", body=body)[0], 400, body)
        self.assertEqual(request(self.service, "/owner/v1/analyst-desk", authorization=False)[0], 401)

    def test_budget_refusal_route(self):
        self.budget.used = 19.0
        status, body, _ = request(self.service, "/owner/v1/analyst-runs", method="POST", body={"ticker": "MSFT"})
        self.assertEqual(status, 409)
        self.assertIn("budget", body["error"])

    def test_chat_route_offline_and_invalid(self):
        status, body, _ = request(self.service, "/owner/v1/analyst-chat", method="POST",
                                  body={"messages": [{"role": "user", "text": "What's on the desk today?"}]})
        self.assertEqual((status, body["status"]), (200, "offline"))
        self.assertTrue(body["reply"]["text"])
        status, _, _ = request(self.service, "/owner/v1/analyst-chat", method="POST", body={"messages": []})
        self.assertEqual(status, 400)

    def test_routes_absent_without_desk(self):
        self.service.analyst_desk = None
        self.assertEqual(request(self.service, "/owner/v1/analyst-desk")[0], 404)


class ClaudeClientTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / ".env").write_text("ANTHROPIC_API_KEY=sk-ant-test\nLAB_BUDGET_USD=10\n")
        (self.root / "ledger.jsonl").write_text(json.dumps({"cost_usd": 4.0}) + "\n")
        self.budget = claude.LabBudget(env_file=self.root / ".env", environ={})
    def tearDown(self): self.temp.cleanup()

    def test_budget_reads_cap_and_ledger(self):
        self.assertTrue(self.budget.configured)
        self.assertEqual(self.budget.remaining(), 6.0)
        self.assertTrue(self.budget.can_cover(6.0))
        self.assertFalse(self.budget.can_cover(6.5))

    def test_stream_is_parsed_and_cost_logged(self):
        events = [
            'event: message_start', 'data: {"type":"message_start","message":{"usage":{"input_tokens":1000,"cache_read_input_tokens":500,"cache_creation_input_tokens":0}}}',
            'data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}',
            'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\\"ok\\": "}}',
            'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"true}"}}',
            'data: {"type":"content_block_stop","index":0}',
            'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":100}}',
            'data: {"type":"message_stop"}']
        seen = []
        def transport(body, key, timeout, beta):
            seen.append((body, beta))
            return iter(events)
        client = claude.ClaudeClient(self.budget, transport=transport, tag={"cik": "0000789019"})
        text = client.call("sonnet", "shared", "task", role="lead")
        self.assertEqual(claude.parse_json(text), {"ok": True})
        self.assertEqual(seen[0][0]["model"], "claude-sonnet-5-5")
        self.assertEqual(seen[0][1], claude.FALLBACK_BETA)
        row = json.loads((self.root / "ledger.jsonl").read_text().splitlines()[-1])
        self.assertEqual(row["role"], "lead")
        self.assertAlmostEqual(row["cost_usd"], (1000 * 2 + 500 * 0.1 + 100 * 10) / 1e6)
        self.assertNotIn("sk-ant", (self.root / "ledger.jsonl").read_text())

    def test_search_collects_results_and_cap_stops_calls(self):
        events = [
            'data: {"type":"message_start","message":{"usage":{"input_tokens":10}}}',
            'data: {"type":"content_block_start","index":0,"content_block":{"type":"web_search_tool_result","tool_use_id":"x","content":[{"type":"web_search_result","url":"https://a.example/1","title":"A"}]}}',
            'data: {"type":"content_block_stop","index":0}',
            'data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":"done"}}',
            'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":5,"server_tool_use":{"web_search_requests":1}}}']
        client = claude.ClaudeClient(self.budget, transport=lambda *a: iter(events))
        text, results = client.call_with_search("sonnet", "system", "task", role="news")
        self.assertEqual((text, results), ("done", [{"url": "https://a.example/1", "title": "A"}]))
        (self.root / "ledger.jsonl").write_text(json.dumps({"cost_usd": 10.0}) + "\n")
        with self.assertRaises(claude.BudgetExceeded):
            client.call("haiku", "s", "t", role="reader")


if __name__ == "__main__":
    unittest.main()

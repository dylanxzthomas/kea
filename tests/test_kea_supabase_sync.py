"""The Mac-to-Supabase sync: offline, with a fake Kea server and a fake PostgREST."""
from datetime import datetime, timezone
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from contextlib import redirect_stdout, redirect_stderr
from urllib.parse import parse_qsl, unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("kea_supabase_sync", ROOT / "scripts" / "kea_supabase_sync.py")
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)

SERVICE_KEY = "service-role-secret-abc123"
OWNER_TOKEN = "owner-session-token-xyz789"
SUPABASE = "https://project.supabase.co"
SERVER = "https://desktop.example.ts.net"
NOW = datetime(2026, 12, 9, 12, 0, 0, tzinfo=timezone.utc)


def company(ticker, written_on="2026-11-20", label="Buy", cik="0000000001"):
    return {"ticker": ticker, "company": f"{ticker} Systems", "cik": cik, "label": label, "conviction": "Medium",
            "implied_annual_return": 0.12, "required_return": 0.08, "share_price": 100.0, "price_date": "2026-11-19",
            "written_on": written_on, "summary": f"Why {ticker}.", "headline": f"{ticker} headline", "rank": 1, "ranked_among": 3}


class FakeServer:
    def __init__(self, companies, *, can_run=True, runs=None):
        self.companies = companies
        self.can_run = can_run
        self.runs = dict(runs or {})
        self.memos = {c["ticker"]: {"ticker": c["ticker"], "company": c["company"], "written_on": c["written_on"], "thesis": "t"}
                      for c in companies}
        self.news = {}
        self.lenses = {"schema_version": "analyst-lenses-v1", "generated_at": "2026-12-09T00:00:00Z", "lenses": []}
        self.calls = []
        self.started = []

    def handle(self, method, url, headers, body):
        assert headers["Authorization"] == "Bearer " + OWNER_TOKEN
        parts = urlsplit(url)
        query = dict(parse_qsl(parts.query))
        self.calls.append((method, parts.path, query.get("ticker")))
        if parts.path == "/owner/v1/analyst-desk":
            return 200, {"schema_version": "analyst-desk-v1", "generated_at": "2026-12-09T11:59:00Z",
                         "budget": {"remaining_usd": 42.5, "per_analysis_usd_estimate": 4.5, "can_run": self.can_run},
                         "companies": self.companies, "runs": list(self.runs.values()), "can_analyze": [], "analyze_any_sec_filer": True}
        if parts.path == "/owner/v1/analyst-memo":
            memo = self.memos.get(query["ticker"])
            return (200, memo) if memo else (404, {"error": "none"})
        if parts.path == "/owner/v1/analyst-news":
            scan = self.news.get(query["ticker"])
            return (200, scan) if scan else (404, {"error": "none"})
        if parts.path == "/owner/v1/analyst-lenses":
            return 200, self.lenses
        if parts.path == "/owner/v1/analyst-runs" and method == "GET":
            return 200, {"run": self.runs.get(query["ticker"])}
        if parts.path == "/owner/v1/analyst-runs" and method == "POST":
            payload = json.loads(body)
            run = {"ticker": payload["ticker"], "cik": payload["cik"], "status": "queued", "step": "Waiting to start.",
                   "started_at": "2026-12-09T12:00:00Z", "finished_at": None, "cost_usd": 0.0, "error": None}
            self.runs[payload["ticker"]] = run
            self.started.append(payload)
            return 202, {"run": run}
        return 404, {"error": "Endpoint not found."}


class FakePostgrest:
    KEYS = {"kea_calls": "ticker", "kea_memos": "ticker", "kea_news": "ticker", "kea_desk": "key", "analysis_requests": "id"}

    def __init__(self):
        self.tables = {name: {} for name in self.KEYS}
        self.writes = []

    def handle(self, method, url, headers, body):
        assert headers["apikey"] == SERVICE_KEY and headers["Authorization"] == "Bearer " + SERVICE_KEY
        parts = urlsplit(url)
        table = parts.path.removeprefix("/rest/v1/")
        rows = self.tables[table]
        query = parse_qsl(parts.query)
        if method == "GET":
            found = list(rows.values())
            for key, value in query:
                if key == "status" and value.startswith("in.("):
                    allowed = value[4:-1].split(",")
                    found = [r for r in found if r["status"] in allowed]
            found.sort(key=lambda r: r.get("created_at") or "")
            return 200, found
        self.writes.append((method, table, parts.query))
        if method == "POST":
            assert dict(query) == {"on_conflict": self.KEYS[table]}
            assert "resolution=merge-duplicates" in headers["Prefer"]
            for row in json.loads(body):
                rows.setdefault(row[self.KEYS[table]], {}).update(row)
            if table == "kea_memos":
                for row in json.loads(body):
                    assert row["ticker"] in self.tables["kea_calls"], "memo before its call"
            return 201, None
        if method == "PATCH":
            filters = dict(query)
            target = rows.get(int(filters["id"].removeprefix("eq.")))
            if target and target["status"] == filters["status"].removeprefix("eq."):
                target.update(json.loads(body))
            return 204, None
        if method == "DELETE":
            (key, value), = query
            assert key == "ticker" and value.startswith("in.(") and value.endswith(")")
            for ticker in value[4:-1].split(","):
                ticker = ticker.strip('"')
                rows.pop(ticker, None)
                self.tables["kea_memos"].pop(ticker, None)  # on delete cascade
            return 204, None
        raise AssertionError(method)


class Harness:
    def __init__(self, server, db=None):
        self.server, self.db = server, db or FakePostgrest()
        self.urls = []

    def transport(self, method, url, headers, body, timeout):
        assert timeout and timeout <= 60
        self.urls.append(url)
        if url.startswith(SUPABASE + "/"):
            status, data = self.db.handle(method, url, headers, body)
        elif url.startswith(SERVER + "/"):
            status, data = self.server.handle(method, url, headers, body)
        else:
            raise AssertionError("unexpected host")
        return status, b"" if data is None else json.dumps(data).encode()


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        (root / "owner.json").write_text(json.dumps({"schema": "x", "address": "a", "session_token": OWNER_TOKEN}))
        self.env = root / "sync.env"
        self.env.write_text(f"SUPABASE_URL={SUPABASE}\nSUPABASE_SERVICE_ROLE_KEY={SERVICE_KEY}\n"
                            f"KEA_SERVER_URL={SERVER}\nKEA_OWNER_TOKEN_FILE={root / 'owner.json'}\n")
        self.state = root / "state.json"
        self.output = []

    def tearDown(self):
        self.temp.cleanup()

    def run_sync(self, harness, *extra):
        stdout, stderr = io.StringIO(), io.StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            code = sync.main(["--env", str(self.env), "--state", str(self.state), *extra], transport=harness.transport,
                             environ={}, now=lambda: NOW, sleep=lambda _: None)
        self.output.append(stdout.getvalue() + stderr.getvalue())
        return code

    def queue(self, db, *rows):
        for index, (ticker, status) in enumerate(rows, start=1):
            db.tables["analysis_requests"][index] = {"id": index, "user_id": "u", "ticker": ticker, "cik": None, "status": status,
                                                     "step": None, "error": None, "created_at": f"2026-12-09T10:0{index}:00Z",
                                                     "started_at": None, "finished_at": None}

    # a. calls --------------------------------------------------------------
    def test_desk_upserts_calls_and_deletes_removed_tickers(self):
        server = FakeServer([company("NVDA"), company("AAPL", label="Hold")])
        harness = Harness(server)
        harness.db.tables["kea_calls"]["RIVN"] = {"ticker": "RIVN"}
        self.assertEqual(self.run_sync(harness), 0, self.output)
        calls = harness.db.tables["kea_calls"]
        self.assertEqual(sorted(calls), ["AAPL", "NVDA"])
        self.assertEqual(calls["NVDA"]["call"], company("NVDA"))  # the desk row exactly as returned
        self.assertEqual((calls["NVDA"]["position"], calls["AAPL"]["position"]), (0, 1))
        self.assertEqual(calls["AAPL"]["label"], "Hold")
        self.assertEqual(calls["NVDA"]["written_on"], "2026-11-20")
        delete = [w for w in harness.db.writes if w[0] == "DELETE"]
        self.assertEqual(len(delete), 1)
        self.assertEqual(unquote(delete[0][2]), 'ticker=in.("RIVN")')
        meta = harness.db.tables["kea_desk"]["meta"]["value"]
        self.assertEqual(set(meta), {"generated_at", "synced_at", "budget_can_run"})
        self.assertTrue(meta["budget_can_run"])
        self.assertNotIn("42.5", json.dumps(harness.db.tables["kea_desk"]))
        self.assertIn("lenses", harness.db.tables["kea_desk"])

    def test_an_empty_desk_never_deletes_everything(self):
        harness = Harness(FakeServer([]))
        harness.db.tables["kea_calls"]["NVDA"] = {"ticker": "NVDA"}
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertIn("NVDA", harness.db.tables["kea_calls"])
        self.assertFalse([w for w in harness.db.writes if w[0] == "DELETE"])

    # b. memos --------------------------------------------------------------
    def test_memo_upload_skipped_when_unchanged(self):
        server = FakeServer([company("NVDA")])
        harness = Harness(server)
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(harness.db.tables["kea_memos"]["NVDA"]["memo"], server.memos["NVDA"])
        memo_writes = lambda: [w for w in harness.db.writes if w[1] == "kea_memos"]
        memo_reads = lambda: [c for c in server.calls if c[1] == "/owner/v1/analyst-memo"]
        self.assertEqual((len(memo_writes()), len(memo_reads())), (1, 1))
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual((len(memo_writes()), len(memo_reads())), (1, 1))  # not fetched, not sent
        # A new memo (new written_on) goes up.
        server.companies[0] = company("NVDA", written_on="2026-12-08")
        server.memos["NVDA"] = {**server.memos["NVDA"], "written_on": "2026-12-08"}
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(len(memo_writes()), 2)
        self.assertEqual(harness.db.tables["kea_memos"]["NVDA"]["written_on"], "2026-12-08")
        # A row missing in Supabase is sent again even though the state remembers it.
        del harness.db.tables["kea_memos"]["NVDA"]
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(len(memo_writes()), 3)

    def test_news_only_finished_scans_and_only_when_changed(self):
        server = FakeServer([company("NVDA"), company("AAPL")])
        server.news["NVDA"] = {"schema_version": "analyst-news-v1", "ticker": "NVDA", "status": "done",
                               "scanned_at": "2026-12-09T08:00:00Z", "cost_usd": 0.41, "events": []}
        server.news["AAPL"] = {"ticker": "AAPL", "status": "running", "scanned_at": None}
        harness = Harness(server)
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(sorted(harness.db.tables["kea_news"]), ["NVDA"])
        self.assertIsNone(harness.db.tables["kea_news"]["NVDA"]["scan"]["cost_usd"])
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(len([w for w in harness.db.writes if w[1] == "kea_news"]), 1)

    # d. queue --------------------------------------------------------------
    def test_queue_runs_queued_then_running_then_published(self):
        server = FakeServer([company("NVDA", written_on="2026-10-01")])
        harness = Harness(server)
        self.queue(harness.db, ("MSFT", "queued"), ("TSLA", "queued"))
        requests = harness.db.tables["analysis_requests"]
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(server.started, [{"ticker": "MSFT", "cik": None}])  # one at a time
        self.assertEqual((requests[1]["status"], requests[2]["status"]), ("running", "queued"))
        self.assertEqual(requests[1]["started_at"], "2026-12-09T12:00:00Z")
        # Still running on the server: the step follows it, nothing new starts.
        server.runs["MSFT"].update(status="writing", step="Building the cases.")
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual((requests[1]["status"], requests[1]["step"]), ("running", "Building the cases."))
        self.assertEqual(len(server.started), 1)
        # Published: the request closes, and the next one starts on a later pass.
        server.runs["MSFT"].update(status="published", step="Published.", finished_at="2026-12-09T12:20:00Z")
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(requests[1]["status"], "published")
        self.assertEqual(requests[1]["finished_at"], "2026-12-09T12:00:00Z")
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(server.started[-1], {"ticker": "TSLA", "cik": None})
        self.assertEqual(requests[2]["status"], "running")

    def test_failed_run_records_a_short_error(self):
        server = FakeServer([company("NVDA")])
        server.runs["MSFT"] = {"ticker": "MSFT", "status": "failed", "step": "x" * 900, "started_at": "2026-12-09T11:00:00Z"}
        harness = Harness(server)
        self.queue(harness.db, ("MSFT", "running"))
        self.assertEqual(self.run_sync(harness), 0, self.output)
        row = harness.db.tables["analysis_requests"][1]
        self.assertEqual(row["status"], "failed")
        self.assertLessEqual(len(row["error"]), 300)
        self.assertLessEqual(len(row["step"]), 200)

    def test_declined_when_budget_cannot_run(self):
        server = FakeServer([company("NVDA")], can_run=False)
        harness = Harness(server)
        self.queue(harness.db, ("MSFT", "queued"))
        self.assertEqual(self.run_sync(harness), 0, self.output)
        row = harness.db.tables["analysis_requests"][1]
        self.assertEqual(row["status"], "declined")
        self.assertTrue(row["error"] and len(row["error"]) <= 300)
        self.assertEqual(server.started, [])
        self.assertFalse(harness.db.tables["kea_desk"]["meta"]["value"]["budget_can_run"])

    def test_fresh_call_is_published_without_a_run(self):
        server = FakeServer([company("NVDA", written_on="2026-12-05")])
        harness = Harness(server)
        self.queue(harness.db, ("NVDA", "queued"))
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(harness.db.tables["analysis_requests"][1]["status"], "published")
        self.assertEqual(server.started, [])

    def test_waits_while_the_server_is_busy(self):
        server = FakeServer([company("NVDA")], runs={"AMD": {"ticker": "AMD", "status": "researching", "started_at": "x"}})
        harness = Harness(server)
        self.queue(harness.db, ("MSFT", "queued"))
        self.assertEqual(self.run_sync(harness), 0, self.output)
        self.assertEqual(harness.db.tables["analysis_requests"][1]["status"], "queued")
        self.assertEqual(server.started, [])

    def test_dry_run_writes_nothing_and_starts_nothing(self):
        server = FakeServer([company("NVDA"), company("AAPL")])
        harness = Harness(server)
        harness.db.tables["kea_calls"]["RIVN"] = {"ticker": "RIVN"}
        self.queue(harness.db, ("MSFT", "queued"))
        self.assertEqual(self.run_sync(harness, "--dry-run"), 0, self.output)
        self.assertEqual(harness.db.writes, [])
        self.assertEqual(server.started, [])
        self.assertFalse(self.state.exists())
        self.assertIn("would upsert kea_calls: 2 (NVDA, AAPL)", self.output[-1])
        self.assertIn("would delete kea_calls: 1 (RIVN)", self.output[-1])
        self.assertIn("would start analysis: 1 (MSFT)", self.output[-1])

    # validation and secrets --------------------------------------------------
    def test_company_names_read_as_people_say_them(self):
        for raw, shown in (("Amazon Com", "Amazon"), ("Alphabet Inc.", "Alphabet"), ("Eli Lilly & Co", "Eli Lilly"),
                           ("Costco Wholesale Corp /New", "Costco Wholesale"), ("Costco Wholesale /new", "Costco Wholesale"), ("Abc Inc /DE/", "Abc"), ("Netflix Inc", "Netflix"),
                           ("Johnson & Johnson", "Johnson & Johnson"), ("JPMorgan Chase & Co.", "JPMorgan Chase"),
                           ("Nvidia", "Nvidia"), ("Inc", "Inc"), ("Co", "Co"), ("Meta Platforms, Inc.", "Meta Platforms")):
            self.assertEqual(sync.display_name(raw), shown, raw)
        server = FakeServer([{**company("AMZN"), "company": "Amazon Com"}])
        server.memos["AMZN"]["company"] = "Amazon Com Inc"
        harness = Harness(server)
        self.assertEqual(self.run_sync(harness), 0, self.output)
        row = harness.db.tables["kea_calls"]["AMZN"]
        self.assertEqual((row["company"], row["call"]["company"]), ("Amazon", "Amazon"))
        self.assertEqual(harness.db.tables["kea_memos"]["AMZN"]["memo"]["company"], "Amazon")

    def test_ticker_validation_refuses_injection(self):
        for bad in ("AAPL);drop", "aapl", "AAPL&x=1", "A" * 11, "", None, "AAPL,MSFT", 'A"B', "AAPL)"):
            self.assertFalse(sync.valid_ticker(bad), bad)
            with self.assertRaises(sync.SyncError):
                sync.require_ticker(bad)
        for good in ("AAPL", "BRK.B", "BF-B", "X"):
            self.assertTrue(sync.valid_ticker(good))
        for bad_id in (0, -1, True, "1", 1.0, 2 ** 63):
            with self.assertRaises(sync.SyncError):
                sync.require_id(bad_id)

    def test_bad_tickers_from_either_side_never_reach_a_url(self):
        evil = company("NVDA")
        evil["ticker"] = "AAPL);drop"
        server = FakeServer([company("NVDA"), evil])
        harness = Harness(server)
        harness.db.tables["kea_calls"]["x&y=1"] = {"ticker": "x&y=1"}
        self.queue(harness.db, ("NVDA", "queued"))
        harness.db.tables["analysis_requests"][1]["ticker"] = "MSFT);drop"
        self.assertEqual(self.run_sync(harness), 1)
        self.assertTrue(all("drop" not in url and "x&y" not in unquote(url) for url in harness.urls), harness.urls)
        self.assertEqual(sorted(harness.db.tables["kea_calls"]), ["NVDA", "x&y=1"])
        self.assertIn("invalid ticker", self.output[-1])

    def test_secrets_never_appear_in_output(self):
        server = FakeServer([company("NVDA")])
        harness = Harness(server)
        self.run_sync(harness, "--dry-run")

        def failing(method, url, headers, body, timeout):
            raise sync.SyncError(f"boom {SERVICE_KEY} {OWNER_TOKEN}")
        stderr = io.StringIO()
        with redirect_stderr(stderr):
            code = sync.main(["--env", str(self.env), "--state", str(self.state)], transport=failing, environ={}, now=lambda: NOW)
        self.assertEqual(code, 1)
        self.output.append(stderr.getvalue())

        def crashing(method, url, headers, body, timeout):
            raise RuntimeError(f"{headers}")
        stderr = io.StringIO()
        with redirect_stderr(stderr):
            self.assertEqual(sync.main(["--env", str(self.env), "--state", str(self.state)], transport=crashing,
                                       environ={}, now=lambda: NOW), 1)
        self.output.append(stderr.getvalue())
        everything = "\n".join(self.output)
        self.assertNotIn(SERVICE_KEY, everything)
        self.assertNotIn(OWNER_TOKEN, everything)
        self.assertIn("kea-supabase-sync:", everything)
        self.assertNotIn(SERVICE_KEY, repr(sync.load_config(str(self.env), {})))

    def test_config_refuses_plain_http_off_this_machine(self):
        text = self.env.read_text().replace(SERVER, "http://desktop.example.ts.net")
        self.env.write_text(text)
        stderr = io.StringIO()
        with redirect_stderr(stderr):
            code = sync.main(["--env", str(self.env), "--state", str(self.state)], transport=lambda *a: (500, b""), environ={})
        self.assertEqual(code, 2)
        self.assertIn("KEA_SERVER_URL", stderr.getvalue())
        self.assertEqual(sync._base_url("http://127.0.0.1:8788", "X", allow_path=True), "http://127.0.0.1:8788")


if __name__ == "__main__":
    unittest.main()

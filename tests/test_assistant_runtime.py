"""Authored configuration/temp databases only: no operator credentials or network."""
from contextlib import closing
from dataclasses import FrozenInstanceError, replace
from datetime import datetime
from decimal import Decimal
import io
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch
import uuid

from backend import assistant_runtime as runtime, budget, owner_jobs, research_api
from backend.budget import PilotBudgetLedger
from backend.storage import PilotStore
from tests.test_generate_research import config_value
from tests.test_owner_api import fixture, BASIS
from tests.test_evidence_questions import Provider

START, END = "2026-11-18T00:00:00Z", "2026-11-22T00:00:00Z"
NOW = "2026-11-19T20:00:00Z"


class FixtureDateTime(datetime):
    @classmethod
    def now(cls, tz=None):
        fixed = datetime.fromisoformat(NOW)
        return fixed.astimezone(tz) if tz is not None else fixed.replace(tzinfo=None)


class NoEnvironment(dict):
    def get(self, *_):
        raise AssertionError("Dry-run must not inspect environment credentials")


class RuntimeTests(unittest.TestCase):
    def setUp(self):
        # Keep authored ledgers and all consumers on their shared fixture period.
        for clock_module in (budget, owner_jobs, research_api):
            self.enterContext(patch.object(clock_module, "datetime", FixtureDateTime))
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.research, self.cost = self.root / "research.sqlite3", self.root / "cost.sqlite3"
        self.version = fixture()
        with PilotStore(self.research) as store:
            store.save_version(self.version, storage_basis=BASIS)
        with PilotBudgetLedger(self.cost, period_start=START, period_end=END, cap_usd=Decimal("1"), now=lambda: NOW):
            pass
        self.research.chmod(0o600); self.cost.chmod(0o600)
        plan = config_value()
        plan["execution"]["maximum_cost_usd"] = "0.05"
        plan["budget"] = {"period_start": START, "period_end": END, "cap_usd": "1"}
        self.plan_path = self.root / "plan.json"
        self.plan_path.write_text(json.dumps(plan))
        self.value = {"schema": runtime.SCHEMA, "research_db": "research.sqlite3", "cost_db": "cost.sqlite3",
                      "job_db": "jobs.sqlite3", "sec_cache_dir": "sec-cache", "budget": {**plan["budget"], "authorized_remaining_usd": "1.5"},
                      "sec": {"user_agent": "Authored Fixture Contact fixture@invalid.invalid", "source_basis": "Authored offline fixture source basis; no actual rights or live source acquired."},
                      "questions": {"model": plan["model"], "rates": plan["rates"], "execution": plan["execution"], "reasoning_effort": "low"},
                      "plans": [{"plan_id": "authored-plan", "config_path": "plan.json", "raw_sha256": "a"*64, "normalized_sha256": "b"*64}],
                      "credentials": {"api_key_file": "never-read-key-file"}}
        self.path = self.root / "runtime.json"

    def load(self):
        self.path.write_text(json.dumps(self.value))
        return runtime.load_runtime_config(self.path)

    def tree(self):
        return {str(p.relative_to(self.root)): (p.stat().st_mode, p.read_bytes()) for p in self.root.rglob("*") if p.is_file()}

    def test_analyst_is_opt_in_and_uses_a_distinct_key(self):
        self.assertIsNone(self.load().analyst_key_env)
        config = {"provider": "financial_modeling_prep", "key_env": "KEA_ANALYST_KEY", "private_display_permitted": True}
        self.value["analyst_data"] = config
        self.assertEqual(self.load().analyst_key_env, "KEA_ANALYST_KEY")
        config["private_display_permitted"] = False
        with self.assertRaises(runtime.RuntimeConfigurationError):
            self.load()
        config.update(private_display_permitted=True, key_env="OWNER_RESEARCH_TOKEN")
        with self.assertRaises(runtime.RuntimeConfigurationError):
            self.load()

    def test_dryrun_config_and_paths_only_no_env_key_database_network_or_artifact_mutation(self):
        self.load()
        before = self.tree()
        with patch.object(runtime, "build_runtime", side_effect=AssertionError("runtime")), \
             patch.object(runtime, "verify_runtime_state", side_effect=AssertionError("DB read")), \
             patch.object(runtime, "_credentials", side_effect=AssertionError("key")), \
             patch.object(runtime.sqlite3, "connect", side_effect=AssertionError("DB open")), \
             patch.object(runtime.SECClient, "_network_fetch", side_effect=AssertionError("network")):
            output = io.StringIO()
            self.assertEqual(runtime.main(["--config", str(self.path)], out=output, environment=NoEnvironment()), 0)
            self.assertIn("Dry-run", output.getvalue())
        self.assertEqual(self.tree(), before)
        self.assertFalse((self.root / "jobs.sqlite3").exists())
        self.assertFalse((self.root / "sec-cache").exists())

    def test_actual_script_and_module_default_entrypoints_are_dryruns(self):
        self.load(); before = self.tree()
        for command in ([sys.executable, "scripts/run_private_assistant.py"], [sys.executable, "-m", "backend.assistant_runtime"]):
            result = subprocess.run([*command, "--config", str(self.path)], capture_output=True, text=True, timeout=5,
                                    cwd=Path(runtime.__file__).parent.parent, env={"PATH": os.environ.get("PATH", "")})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Dry-run", result.stdout)
        self.assertEqual(self.tree(), before)

    def test_closed_manifest_nested_fields_duplicates_and_bounds(self):
        mutations = [lambda v: v.update(unknown=True), lambda v: v["sec"].update(extra=True),
                     lambda v: v["credentials"].update(api_key_env="SENTINEL"),
                     lambda v: v["questions"].update(reasoning_effort="high"),
                     lambda v: v["questions"]["execution"].update(maximum_cost_usd="0.21"),
                     lambda v: v["budget"].update(authorized_remaining_usd="0.99"),
                     lambda v: v["budget"].update(authorized_remaining_usd="20.01"),
                     lambda v: v.update(port=True), lambda v: v["plans"][0].update(extra=True),
                     lambda v: v["plans"][0].update(raw_sha256="not-a-hash"),
                     lambda v: v.update(https_origins=["http://owner.example"])]
        original = json.dumps(self.value)
        for mutation in mutations:
            self.value = json.loads(original); mutation(self.value)
            with self.subTest(value=self.value), self.assertRaises((ValueError, TypeError)):
                self.load()
        self.value = json.loads(original)
        self.path.write_text('{"schema":"x","schema":"y"}')
        with self.assertRaises(ValueError): runtime.load_runtime_config(self.path)
        self.path.write_bytes(b" " * 16001)
        with self.assertRaises(ValueError): runtime.load_runtime_config(self.path)

    def test_frozen_plans_are_loaded_once_and_exact_period_cap_checked(self):
        config = self.load()
        with self.assertRaises(FrozenInstanceError): config.port = 9000
        fingerprint = config.plans[0].fingerprint
        self.plan_path.write_text("invalid")
        self.assertEqual(config.plans[0].fingerprint, fingerprint)
        with self.assertRaises(ValueError): replace(config, period_end="2026-11-23T00:00:00Z")
        with self.assertRaises(ValueError): replace(config, cap_usd=Decimal("0.5"))
        with self.assertRaises(ValueError): replace(config, plans=(config.plans[0], config.plans[0]))

    def test_paths_existing_private_distinct_including_hardlink_alias(self):
        config = self.load()
        with self.assertRaises(ValueError): replace(config, job_db=config.cost_db)
        link = self.root / "alias.sqlite3"; os.link(config.research_db, link)
        with self.assertRaises(ValueError): replace(config, job_db=link)
        with self.assertRaises(ValueError): replace(config, cost_db=self.root / "missing")
        with self.assertRaises(ValueError): replace(config, sec_cache_dir=config.research_db)
        config.cost_db.chmod(0o644)
        with self.assertRaises(ValueError): config.check_paths()
        config.cost_db.chmod(0o600)
        config.cost_db.chmod(0o400)
        with self.assertRaises(ValueError): config.check_paths()
        config.cost_db.chmod(0o600)
        self.root.chmod(0o755)
        with self.assertRaises(ValueError): config.check_paths()
        self.root.chmod(0o700)

    def test_existing_ledger_identity_cannot_create_reset_or_change_period_cap(self):
        config = self.load(); runtime.verify_runtime_state(config)
        for at in ("2026-11-17T23:59:59Z", END):
            with self.assertRaises(ValueError): runtime.verify_runtime_state(config, now=lambda: at)
        runtime.verify_runtime_state(config, now=lambda: START)
        with closing(sqlite3.connect(config.cost_db)) as connection, connection:
            connection.execute("UPDATE periods SET cap='0.5'")
        with patch.object(runtime, "JobStore", side_effect=AssertionError("jobs created")):
            with self.assertRaises(ValueError): runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        with closing(sqlite3.connect(config.cost_db)) as connection, connection:
            connection.execute("UPDATE periods SET cap='1'")
            connection.execute("DELETE FROM periods")
        with self.assertRaises(ValueError): runtime.verify_runtime_state(config)
        with closing(sqlite3.connect(config.cost_db)) as connection, connection:
            self.assertEqual(connection.execute("SELECT COUNT(*) FROM periods").fetchone()[0], 0)
        self.assertFalse(config.job_db.exists())

    def test_restart_accepts_spend_and_preserves_old_unknown_holds_without_new_grant(self):
        config = self.load()
        with PilotBudgetLedger(config.cost_db, period_start="2026-11-01T00:00:00Z", period_end="2026-11-02T00:00:00Z",
                               cap_usd=Decimal("0.5"), now=lambda: "2026-11-01T12:00:00Z") as ledger:
            old_unknown = ledger.reserve("authored-prior-period", Decimal("0.3")); ledger.retain_unknown(old_unknown)
        with PilotBudgetLedger(config.cost_db, period_start=START, period_end=END, cap_usd=Decimal("1"), now=lambda: NOW) as ledger:
            unknown = ledger.reserve("authored-unknown", Decimal("0.2")); ledger.retain_unknown(unknown)
            settled = ledger.reserve("authored-settled", Decimal("0.2")); ledger.settle(settled, Decimal("0.1"))
        runtime.verify_runtime_state(config)
        handle = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        handle.close()
        again = runtime.build_runtime(config, api_key="authored-key", token="c"*64); again.close()
        with PilotBudgetLedger(config.cost_db, period_start=START, period_end=END, cap_usd=Decimal("1"), now=lambda: NOW) as ledger:
            self.assertEqual(ledger.snapshot()["remaining_usd"], Decimal("0.7"))
            self.assertEqual(ledger.connection.execute("SELECT state FROM reservations WHERE id=?", (unknown,)).fetchone()[0], "unknown")
            self.assertEqual(ledger.connection.execute("SELECT maximum,state FROM reservations WHERE id=?", (old_unknown,)).fetchone(), ("0.3", "unknown"))

    def test_assembly_shares_sec_throttle_and_threadlocal_exact_ledger_contexts(self):
        config = self.load()
        with patch.object(runtime, "SECClient", wraps=runtime.SECClient) as sec_constructor, \
             patch.object(runtime, "DocumentClient", wraps=runtime.DocumentClient) as docs_constructor:
            handle = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        self.addCleanup(handle.close)
        service = handle.service
        with service.question_dependencies() as q, service.generation.dependencies(config.plans[0]) as g:
            service.question_policy.check_budget(q.budget)
            service.generation._runtime(config.plans[0], g)
            self.assertIs(service.owner.filing_checker.client, g.metadata_service.client)
            self.assertIs(g.document_client.throttle, g.metadata_service.client.throttle)
            self.assertIs(service.owner.quarter_report_reader.sec_client, g.metadata_service.client)
            self.assertIs(service.owner.quarter_report_reader.document_client, g.document_client)
            self.assertEqual(service.owner.annual_report_reader.directory, config.sec_cache_dir)
            self.assertIsNot(q.budget.connection, g.budget.connection)
            self.assertEqual(q.provider.reasoning_effort, "low")
        sec_constructor.assert_called_once(); docs_constructor.assert_called_once()
        self.assertIsNone(service.jobs.claim())
        self.assertEqual(config.sec_cache_dir.stat().st_mode & 0o777, 0o700)

    def test_no_key_read_until_explicit_serve_and_ledger_mismatch_precedes_key(self):
        config = self.load()
        with patch.object(runtime, "verify_runtime_state", side_effect=ValueError("SENTINEL")), \
             patch.object(runtime, "_credentials", side_effect=AssertionError("key")):
            error = io.StringIO()
            self.assertEqual(runtime.main(["--config", str(self.path), "--serve"], err=error, environment=NoEnvironment()), 1)
            self.assertNotIn("SENTINEL", error.getvalue())
        with patch.object(Path, "open", side_effect=AssertionError("file")):
            envconfig = replace(config, api_key_file=None, api_key_env="AUTHORED_KEY")
            self.assertEqual(runtime._credentials(envconfig, {"AUTHORED_KEY": "synthetic", "OWNER_RESEARCH_TOKEN": "c"*64}), ("synthetic", "c"*64))

    def test_start_shutdown_order_and_explicit_job_only_provider(self):
        config = self.load(); handle = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        events = []
        class Server:
            def __init__(self): self.stop = threading.Event()
            def serve_forever(self, **_): events.append("serve"); self.stop.wait(3)
            def shutdown(self): events.append("http-stop"); self.stop.set()
            def server_close(self): events.append("socket-close")
        server = Server()
        provider = Provider()
        with patch.object(runtime, "make_server", return_value=server) as factory, \
             patch.object(runtime.OpenAIEvidenceQuestionProvider, "answer", side_effect=AssertionError("no job")):
            handle.start()
            self.assertEqual(factory.call_args.args[0], ("127.0.0.1", 8788))
            self.assertIsNone(handle.service.jobs.claim())
            self.assertTrue(handle.service._thread.is_alive())
            handle.close()
        self.assertEqual(events, ["serve", "http-stop", "socket-close"])
        self.assertFalse(handle.service._thread)
        # Authored explicit job is the only cause of provider work; existing
        # question service tests verify one-attempt/durable call accounting.
        # A closed service never reopens its gate for old HTTP threads. Explicit
        # restart constructs a fresh runtime over the same durable stores.
        handle = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        self.addCleanup(handle.close)
        handle.service.now = lambda: "2026-11-19T20:00:00Z"
        handle.service.submit_question({"request_id": str(uuid.uuid4()), "symbol": "NVDA", "version_id": self.version.id,
                                        "question": "What does the source say about revenue?"})
        with patch.object(runtime, "OpenAIEvidenceQuestionProvider", return_value=provider):
            done = handle.service.run_one()
        self.assertEqual(done.state, "succeeded", done.receipt())
        self.assertEqual(provider.calls, 1)

    def test_explicit_authored_key_file_is_private_and_bounded_only_on_serve_path(self):
        config = self.load()
        config.api_key_file.write_bytes(b"authored-fixture-key\n")
        config.api_key_file.chmod(0o600)
        self.assertEqual(runtime._credentials(config, {"OWNER_RESEARCH_TOKEN": "c"*64}), ("authored-fixture-key", "c"*64))
        config.api_key_file.chmod(0o644)
        with self.assertRaises(ValueError): runtime._credentials(config, {})
        config.api_key_file.chmod(0o600)
        config.api_key_file.write_bytes(b"x"*513)
        with self.assertRaises(ValueError): runtime._credentials(config, {})

    def test_failed_worker_lock_closes_listener_and_does_not_recover_other_work(self):
        config = self.load(); one = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        one.service.start(); self.addCleanup(one.close)
        two = runtime.build_runtime(config, api_key="authored-key", token="c"*64)
        server = Mock()
        with patch.object(runtime, "make_server", return_value=server):
            with self.assertRaises(ValueError): two.start()
        server.server_close.assert_called_once()
        self.assertIsNone(two._server_thread)
        self.assertTrue(one.service._thread.is_alive())

    def test_active_worker_finish_is_waited_without_releasing_ownership_or_retrying(self):
        config = self.load(); events = []
        class Worker:
            alive = True
            def is_alive(self): return self.alive
            def join(self, timeout):
                self.assert_timeout = timeout; events.append("wait"); self.alive = False
        worker = Worker()
        class Service:
            _thread = worker
            def stop_admission(self): events.append("admission-stop")
            def close(self):
                events.append("close")
                if worker.is_alive(): raise runtime.AssistantError("active bounded attempt")
        handle = runtime.AssistantRuntime(config, Service(), "c"*64)
        handle.close()
        self.assertEqual(events, ["admission-stop", "close", "wait", "close"])
        self.assertEqual(worker.assert_timeout, 1)
        service = Mock(); service.close.side_effect = ValueError("unrelated failure")
        handle = runtime.AssistantRuntime(config, service, "c"*64)
        with self.assertRaises(ValueError): handle.close()
        service._thread.join.assert_not_called()

    def test_main_signal_lifecycle_restores_handlers_and_masks_cleanup_failure(self):
        self.load()
        for fail_close in (False, True):
            handle = Mock()
            if fail_close: handle.close.side_effect = ValueError("SENTINEL PRIVATE FAILURE")
            event = Mock(); event.wait.return_value = True
            output, error = io.StringIO(), io.StringIO()
            with patch.object(runtime, "_credentials", return_value=("authored-key", "c"*64)), \
                 patch.object(runtime, "build_runtime", return_value=handle), \
                 patch.object(runtime.threading, "Event", return_value=event), \
                 patch.object(runtime.signal, "signal", return_value=runtime.signal.SIG_DFL) as signals:
                status = runtime.main(["--config", str(self.path), "--serve"], out=output, err=error, environment=NoEnvironment())
            self.assertEqual(status, 1 if fail_close else 0)
            handle.start.assert_called_once(); handle.close.assert_called_once()
            self.assertEqual(signals.call_count, 4)
            self.assertNotIn("SENTINEL", error.getvalue())

    def test_http_cleanup_failure_still_stops_worker_and_never_skips_lock_cleanup(self):
        service, server = Mock(), Mock()
        server.shutdown.side_effect = ValueError("authored socket error")
        handle = runtime.AssistantRuntime(self.load(), service, "c"*64)
        handle.server, handle._server_thread = server, Mock()
        with self.assertRaises(ValueError): handle.close()
        server.server_close.assert_called_once(); service.close.assert_called_once()
        self.assertIsNone(handle.server)

    def test_owner_bearer_cannot_be_forwarded_as_provider_credential(self):
        config = self.load()
        with patch.object(runtime, "OpenAIResearchProvider", side_effect=AssertionError("provider constructed")), \
             patch.object(runtime, "verify_runtime_state", side_effect=AssertionError("DB opened")):
            with self.assertRaises(runtime.RuntimeConfigurationError) as failure:
                runtime.build_runtime(config, api_key="c"*64, token="c"*64)
        self.assertNotIn("c"*64, str(failure.exception))
        self.assertFalse(config.job_db.exists())


if __name__ == "__main__": unittest.main()

"""Offline runbook examples: authored metadata and temporary stores only."""
from contextlib import closing, redirect_stderr, redirect_stdout
from decimal import Decimal
import fcntl
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend.assistant_runtime import load_runtime_config
from backend.budget import PilotBudgetLedger
from backend.owner_jobs import JobStore
from backend.storage import PilotStore

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "docs/examples/private-host"
spec = importlib.util.spec_from_file_location("private_backup_example", EXAMPLES / "backup_stopped.example.py")
backup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(backup)


class PrivateHostExamples(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.research, self.cost, self.jobs = (self.root / name for name in ("research.sqlite3", "costs.sqlite3", "jobs.sqlite3"))
        with PilotStore(self.research): pass
        with PilotBudgetLedger(self.cost, period_start="2026-11-18T00:00:00Z", period_end="2026-11-22T00:00:00Z",
                               cap_usd=Decimal("1"), now=lambda: "2026-11-20T10:00:00Z") as ledger:
            unknown = ledger.reserve("authored-unknown", Decimal("0.2")); ledger.retain_unknown(unknown)
            measured = ledger.reserve("authored-measured", Decimal("0.2")); ledger.settle(measured, Decimal("0.03"))
        self.job_store = JobStore(self.jobs)
        self.job = self.job_store.submit(request_id="11111111-2222-4333-8444-555555555555", kind="question", symbol="NVDA",
                                         version_id="research:" + "a"*64, payload={"question": "Authored fixture only"}, fingerprint="b"*64)
        self.research.chmod(0o600); self.cost.chmod(0o600)
        value = json.loads((EXAMPLES / "runtime.template.json").read_text())
        value.update(research_db=str(self.research), cost_db=str(self.cost), job_db=str(self.jobs), sec_cache_dir=str(self.root / "sec"))
        value["budget"] = {"period_start": "2026-11-18T00:00:00Z", "period_end": "2026-11-22T00:00:00Z", "cap_usd": "1", "authorized_remaining_usd": "1.5"}
        value["sec"]["user_agent"] = "Authored Fixture Operator fixture@invalid.invalid"
        value["sec"]["source_basis"] = "Authored offline fixture only; no external source rights asserted."
        value["questions"]["model"] = "authored-never-call"
        value["questions"]["rates"].update(input_per_million="2", cached_input_per_million="1", output_per_million="8", maximum_input_tokens=100000)
        value["questions"]["execution"]["maximum_cost_usd"] = "0.05"
        self.manifest = self.root / "runtime.json"; self.manifest.write_text(json.dumps(value))
        self.config = load_runtime_config(self.manifest)

    def rows(self, path, query):
        with closing(backup.sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as connection:
            return connection.execute(query).fetchall()

    def test_unfilled_committed_template_fails_closed_without_runtime_or_key_access(self):
        with patch("backend.assistant_runtime._credentials", side_effect=AssertionError("credential read")), \
             patch("backend.assistant_runtime.build_runtime", side_effect=AssertionError("runtime")):
            with self.assertRaises(Exception): load_runtime_config(EXAMPLES / "runtime.template.json")
        self.assertEqual(self.config.https_origins, ("https://research.example.invalid:9443",))
        self.assertEqual(self.config.questions.execution.maximum_calls, 1)

    def test_backup_default_dryrun_never_opens_database_key_or_lock_or_creates_destination(self):
        destination = self.root / "planned"
        before = {p.name: p.read_bytes() for p in self.root.iterdir() if p.is_file()}
        with patch.object(backup.sqlite3, "connect", side_effect=AssertionError("database contents")), \
             patch.object(backup.fcntl, "flock", side_effect=AssertionError("lock mutation")), redirect_stdout(io.StringIO()):
            self.assertEqual(backup.main(["--config", str(self.manifest), "--destination", str(destination)]), 0)
        self.assertFalse(destination.exists())
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.root.iterdir() if p.is_file()})

    def test_copy_requires_explicit_stopped_writer_confirmation(self):
        destination = self.root / "not-copied"
        with redirect_stderr(io.StringIO()), patch.object(backup, "backup_stopped", side_effect=AssertionError("copy")):
            self.assertEqual(backup.main(["--config", str(self.manifest), "--destination", str(destination), "--copy"]), 1)
        self.assertFalse(destination.exists())

    def test_live_worker_flock_refuses_before_any_database_read_or_copy(self):
        lock = self.jobs.with_name(self.jobs.name + ".worker.lock")
        with lock.open("a+b") as held:
            fcntl.flock(held.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            with patch.object(backup.sqlite3, "connect", side_effect=AssertionError("database read")):
                with self.assertRaises(BlockingIOError): backup.backup_stopped(self.config, self.root / "busy")
        self.assertFalse((self.root / "busy").exists())
        self.assertEqual(list(self.root.glob(".assistant-backup-pending-*")), [])

    def test_complete_set_preserves_unknown_measured_costs_jobs_and_wal_rows(self):
        before = self.rows(self.cost, "SELECT call_id,maximum,actual,state FROM reservations ORDER BY call_id")
        destination = self.root / "complete"
        # Keep an idle WAL connection open to exercise SQLite backup including
        # its committed WAL content. No concurrent write/source/provider exists.
        with closing(backup.sqlite3.connect(self.cost)) as idle:
            idle.execute("PRAGMA journal_mode=WAL")
            idle.execute("CREATE TABLE authored_wal_probe (value TEXT)")
            idle.execute("INSERT INTO authored_wal_probe VALUES ('committed WAL row')"); idle.commit()
            backup.backup_stopped(self.config, destination)
        self.assertEqual(self.rows(destination / "costs.sqlite3", "SELECT call_id,maximum,actual,state FROM reservations ORDER BY call_id"), before)
        self.assertEqual(self.rows(self.cost, "SELECT call_id,maximum,actual,state FROM reservations ORDER BY call_id"), before)
        self.assertEqual(self.rows(destination / "costs.sqlite3", "SELECT value FROM authored_wal_probe"), [("committed WAL row",)])
        self.assertEqual(self.rows(destination / "jobs.sqlite3", "SELECT job_id,state FROM jobs"), [(self.job.job_id, "queued")])
        for name in ("research", "costs", "jobs"):
            self.assertEqual(self.rows(destination / (name + ".sqlite3"), "PRAGMA quick_check"), [("ok",)])
            self.assertEqual((destination / (name + ".sqlite3")).stat().st_mode & 0o777, 0o600)
        self.assertEqual(json.loads((destination / "backup.json").read_text())["files"], ["research.sqlite3", "costs.sqlite3", "jobs.sqlite3"])
        self.assertFalse(any("key" in p.name or "runtime" in p.name for p in destination.iterdir()))

    def test_existing_destination_preserved_and_failed_copy_never_publishes_partial_set(self):
        destination = self.root / "existing"; destination.mkdir(); sentinel = destination / "keep"; sentinel.write_text("preserve")
        with self.assertRaises(ValueError): backup.backup_stopped(self.config, destination)
        self.assertEqual(sentinel.read_text(), "preserve")
        with patch.object(backup.sqlite3, "connect", side_effect=ValueError("authored failure")):
            with self.assertRaises(ValueError): backup.backup_stopped(self.config, self.root / "failed")
        self.assertFalse((self.root / "failed").exists())
        self.assertEqual(list(self.root.glob(".assistant-backup-pending-*")), [])


if __name__ == "__main__": unittest.main()

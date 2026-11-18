"""Synthetic offline operator checks. No actual source/model/reviewer is used."""
from contextlib import closing
from dataclasses import asdict
from decimal import Decimal
import hashlib
import io
import json
from pathlib import Path
import sqlite3
import stat
import tempfile
import unittest
from unittest.mock import patch

from backend import operator_cli
from backend.research import (
    CallbackProvider, ExecutionLimits, ProviderIdentity, ResearchPacket,
    ReviewReceipt, SourceEvidence, SourcePermissions, run_research,
)
from backend.storage import PilotStore


START = "2026-11-18T12:00:00Z"
REVIEWED = "2026-11-18T12:01:00Z"
PUBLISHED = "2026-11-18T12:02:00Z"
QUOTE = "Fictional revenue was 100."


class FixtureBudget:
    def reserve(self, *args):
        return "synthetic-reservation"

    def settle(self, *args):
        pass

    def retain_unknown(self, *args):
        pass


def fixture(*, excerpt=QUOTE, expires=None):
    permission = SourcePermissions("Synthetic fixture use; not live commercial permission.", True, True, True, expires)
    source_version = "synthetic:v1:" + hashlib.sha256((excerpt + str(expires)).encode()).hexdigest()
    source = SourceEvidence("synthetic:source", source_version, "https://example.com/fictional-source", "Fictional source",
                            excerpt, "2026-11-17", "2026-11-18T11:00:00Z", permission, is_demo=True)
    packet = ResearchPacket("0001045810", "synthetic:event", (source,), unknowns=("The associated exhibit was not acquired.",), is_demo=True)
    def callback(packet, limits):
        citation = {"evidence_id": source.id, "source_version": source.source_version, "quote": excerpt}
        return {"draft": {"schema": "extractive-draft-v1", "packet_hash": packet.fingerprint,
                          "title": "Fictional disclosure", "summary": excerpt,
                          "facts": [{"text": excerpt, "citations": [citation]}],
                          "interpretations": [], "questions": ["What context remains missing?"]},
                "usage": {"provider": "test", "model": "synthetic", "input_tokens": 10, "output_tokens": 10, "cost_usd": "0"}}
    result = run_research(packet, provider=CallbackProvider(ProviderIdentity("test", "synthetic", True), callback),
                          limits=ExecutionLimits(Decimal("0.01")), budget=FixtureBudget(), call_id="synthetic", now=lambda: START)
    if result.version is None:
        raise AssertionError(result)
    version = result.version
    review = ReviewReceipt("operator:synthetic-test", version.id, packet.fingerprint, REVIEWED, True, True, True,
                           "Offline fixture source and numeric checks only; no actual human review is claimed.")
    return version, review


class OperatorCLITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name)
        self.db = self.directory / "pilot.sqlite3"
        self.receipt = self.directory / "manual-review.json"
        self.version, self.review = fixture()
        with PilotStore(self.db) as store:
            store.save_version(self.version, storage_basis="Synthetic offline test storage only.")
        self.receipt.write_text(json.dumps(asdict(self.review)), encoding="utf-8")

    def tearDown(self):
        self.temp.cleanup()

    def digest(self):
        return hashlib.sha256(self.db.read_bytes()).hexdigest()

    def run_cli(self, *args):
        out, err = io.StringIO(), io.StringIO()
        result = operator_cli.main(list(args), out=out, err=err)
        return result, out.getvalue(), err.getvalue()

    def publish(self, **options):
        args = ["publish", "--db", str(self.db), "--version", options.get("version", self.version.id),
                "--review-json", str(options.get("receipt", self.receipt))]
        if not options.get("default_time"):
            args += ["--published-at", options.get("published_at", PUBLISHED)]
        return self.run_cli(*args)

    def assert_unpublished(self):
        with PilotStore(self.db, read_only=True) as store:
            self.assertIsNone(store.get_published(self.version.id, at=PUBLISHED))

    def test_init_creates_empty_owner_only_database_without_seed_records(self):
        path = self.directory / "empty.sqlite3"
        result, out, err = self.run_cli("init", "--db", str(path))
        self.assertEqual(result, 0, err)
        self.assertIn("no research, review or publication was seeded", out)
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
        with closing(sqlite3.connect(path)) as connection:
            for table in ("research", "evidence", "reviews", "publications"):
                self.assertEqual(connection.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0], 0)

    def test_init_refuses_existing_database_without_modification(self):
        before = self.digest()
        result, out, err = self.run_cli("init", "--db", str(self.db))
        self.assertEqual(result, 1)
        self.assertIn("existing file was not modified", err)
        self.assertEqual(before, self.digest())

    def test_show_prints_exact_sources_unknowns_identity_and_provenance_read_only(self):
        before = self.digest()
        result, out, err = self.run_cli("show", "--db", str(self.db), "--version", self.version.id)
        self.assertEqual(result, 0, err)
        for value in (self.version.id, self.version.packet.fingerprint, "synthetic:source", "synthetic:v1", QUOTE,
                      "2026-11-17", "2026-11-18T11:00:00Z", "The associated exhibit was not acquired.",
                      "What context remains missing?", "measured_cost_usd", "GENERATION PROVENANCE"):
            self.assertIn(value, out)
        self.assertIn("inspection is not approval", out)
        self.assertEqual(before, self.digest())
        self.assert_unpublished()

    def test_show_does_not_emit_active_terminal_control_characters(self):
        version, _ = fixture(excerpt="Fictional text\u001b[31m was 100.")
        with PilotStore(self.db) as store:
            store.save_version(version, storage_basis="Synthetic offline terminal-safety test.")
        result, out, err = self.run_cli("show", "--db", str(self.db), "--version", version.id)
        self.assertEqual(result, 0, err)
        self.assertNotIn("\u001b", out)
        self.assertIn("\\u001b", out)

    def test_show_missing_database_never_creates_file(self):
        path = self.directory / "missing.sqlite3"
        result, _, _ = self.run_cli("show", "--db", str(path), "--version", self.version.id)
        self.assertEqual(result, 1)
        self.assertFalse(path.exists())

    def test_show_unknown_version_fails_without_changes(self):
        before = self.digest()
        result, _, err = self.run_cli("show", "--db", str(self.db), "--version", "research:" + "0" * 64)
        self.assertEqual(result, 1)
        self.assertIn("No stored research", err)
        self.assertEqual(before, self.digest())

    def test_exact_manually_authored_receipt_can_publish_locally(self):
        result, out, err = self.publish()
        self.assertEqual(result, 0, err)
        self.assertIn(self.version.id, out)
        self.assertIn(PUBLISHED, out)
        self.assertIn("no network delivery", out)
        with PilotStore(self.db, read_only=True) as store:
            published = store.get_published(self.version.id, at=PUBLISHED)
            self.assertEqual(published.review, self.review)
            self.assertEqual(published.published_at, PUBLISHED)

    def test_only_publication_time_can_default_to_current_utc(self):
        with patch("backend.operator_cli.utc_now", return_value=PUBLISHED):
            result, _, err = self.publish(default_time=True)
        self.assertEqual(result, 0, err)
        with PilotStore(self.db, read_only=True) as store:
            published = store.get_published(self.version.id, at=PUBLISHED)
            self.assertEqual(published.review.reviewed_at, REVIEWED)
            self.assertEqual(published.review.reviewer_id, self.review.reviewer_id)

    def test_identical_publication_is_idempotent_but_changed_time_is_not(self):
        self.assertEqual(self.publish()[0], 0)
        before = self.digest()
        self.assertEqual(self.publish()[0], 0)
        self.assertEqual(before, self.digest())
        result, _, err = self.publish(published_at="2026-11-18T12:03:00Z")
        self.assertEqual(result, 1)
        self.assertIn("immutable", err)
        self.assertEqual(before, self.digest())

    def test_missing_or_malformed_receipt_does_not_change_database(self):
        before = self.digest()
        for raw in ("not json", "[]", "{}", "{\"approved\":true,\"approved\":false}", "x" * 16_001):
            with self.subTest(raw=raw[:50]):
                self.receipt.write_text(raw)
                self.assertEqual(self.publish()[0], 1)
                self.assertEqual(before, self.digest())
        self.assertEqual(self.publish(receipt=self.directory / "missing.json")[0], 1)
        self.assertEqual(before, self.digest())
        self.assert_unpublished()

    def test_exact_fields_and_typed_booleans_are_required(self):
        before = self.digest()
        original = asdict(self.review)
        mutations = [{**original, "auto_approve": True}, {key: value for key, value in original.items() if key != "reviewer_id"},
                     {**original, "reviewer_id": " "}, {**original, "notes": ""}, {**original, "notes": "x" * 2_001}]
        for key in ("approved", "semantic_entailment_checked", "numeric_context_checked"):
            mutations.extend(({**original, key: "true"}, {**original, key: 1}))
        for payload in mutations:
            with self.subTest(payload=payload):
                self.receipt.write_text(json.dumps(payload))
                self.assertEqual(self.publish()[0], 1)
                self.assertEqual(before, self.digest())
        self.assert_unpublished()

    def test_false_approval_or_unchecked_context_cannot_partially_save(self):
        before = self.digest()
        for key in ("approved", "semantic_entailment_checked", "numeric_context_checked"):
            with self.subTest(key=key):
                self.receipt.write_text(json.dumps({**asdict(self.review), key: False}))
                self.assertEqual(self.publish()[0], 1)
                self.assertEqual(before, self.digest())
        with closing(sqlite3.connect(self.db)) as connection:
            self.assertEqual(connection.execute("SELECT COUNT(*) FROM reviews").fetchone()[0], 0)
            self.assertEqual(connection.execute("SELECT COUNT(*) FROM publications").fetchone()[0], 0)

    def test_receipt_version_or_packet_mismatch_keeps_database_unchanged(self):
        before = self.digest()
        for changes in ({"version_id": "research:" + "0" * 64}, {"packet_hash": "0" * 64}, {"packet_hash": "bad"}):
            with self.subTest(changes=changes):
                self.receipt.write_text(json.dumps({**asdict(self.review), **changes}))
                self.assertEqual(self.publish()[0], 1)
                self.assertEqual(before, self.digest())
        self.assert_unpublished()

    def test_review_time_is_explicit_and_publication_order_is_enforced(self):
        before = self.digest()
        for stamp in (None, "2026-11-18", "2026-11-18T12:01:00", "2026-11-18T12:01:00+00:60", "2026-11-18T11:59:00Z"):
            with self.subTest(stamp=stamp):
                self.receipt.write_text(json.dumps({**asdict(self.review), "reviewed_at": stamp}))
                self.assertEqual(self.publish()[0], 1)
                self.assertEqual(before, self.digest())
        self.receipt.write_text(json.dumps(asdict(self.review)))
        self.assertEqual(self.publish(published_at=START)[0], 1)
        self.assertEqual(before, self.digest())

    def test_expired_permission_blocks_manual_publication(self):
        version, review = fixture(expires="2026-11-18T12:01:30Z")
        with PilotStore(self.db) as store:
            store.save_version(version, storage_basis="Synthetic offline expiry test.")
        self.receipt.write_text(json.dumps(asdict(review)))
        before = self.digest()
        result, _, err = self.publish(version=version.id)
        self.assertEqual(result, 1)
        self.assertIn("expired", err)
        self.assertEqual(before, self.digest())

    def test_argparse_rejects_missing_review_file_without_touching_database(self):
        before = self.digest()
        with patch("sys.stderr", new=io.StringIO()):
            with self.assertRaises(SystemExit) as caught:
                operator_cli.main(["publish", "--db", str(self.db), "--version", self.version.id])
        self.assertEqual(caught.exception.code, 2)
        self.assertEqual(before, self.digest())


if __name__ == "__main__":
    unittest.main()

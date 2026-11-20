"""Synthetic offline local-pilot persistence tests; no real issuer claims."""
from dataclasses import replace
from contextlib import closing
from decimal import Decimal
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
from backend import storage as storage_module

from backend.research import (
    CallbackProvider, ExecutionLimits, ProviderIdentity, ResearchPacket,
    ResearchValidationError, ReviewReceipt, SourceEvidence, SourcePermissions,
    run_research,
)
from backend.storage import PilotStore, StorageError


START = '2026-11-18T12:00:00Z'
REVIEWED = '2026-11-18T12:01:00Z'
PUBLISHED = '2026-11-18T12:02:00Z'
BASIS = 'Fictional test source; operator-reviewed storage of synthetic fixtures only.'


class Budget:
    def reserve(self, *args): return 'synthetic-reservation'
    def settle(self, *args): pass
    def retain_unknown(self, *args): pass


def fixture(*, expires=None, extra=False):
    permissions = SourcePermissions('Synthetic local fixture, not commercial rights.', True, True, True, expires)
    evidence = SourceEvidence('synthetic:E1', 'synthetic:v1', 'https://example.com/source', 'Fictional source',
                              'Fictional revenue was 100.', '2026-11-17', '2026-11-18T11:00:00Z', permissions, is_demo=True)
    sources = (evidence,)
    if extra:
        sources = (replace(evidence, id='new-evidence'), replace(evidence, excerpt='Conflicting synthetic text.'))
    packet = ResearchPacket('TEST', 'synthetic:event', sources, is_demo=True)
    def synthesize(p, limits):
        source = p.evidence[0]
        return {'draft': {'schema': 'extractive-draft-v1', 'packet_hash': p.fingerprint,
                          'title': 'Fictional disclosure', 'summary': source.excerpt,
                          'facts': [{'text': source.excerpt, 'citations': [{'evidence_id': source.id, 'source_version': source.source_version, 'quote': source.excerpt}]}],
                          'interpretations': [], 'questions': ['What context is missing?']},
                'usage': {'provider': 'test', 'model': 'synthetic', 'input_tokens': 10, 'output_tokens': 10, 'cost_usd': '0'}}
    provider = CallbackProvider(ProviderIdentity('test', 'synthetic', True), synthesize)
    result = run_research(packet, provider=provider, limits=ExecutionLimits(Decimal('.01')), budget=Budget(), call_id='synthetic', now=lambda:START)
    assert result.state == 'review_required', result
    version = result.version
    review = ReviewReceipt('operator:test', version.id, packet.fingerprint, REVIEWED, True, True, True, 'Reviewed fictional wording and source context; no real issuer facts.')
    return version, review


class StorageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / 'pilot.sqlite3'
        self.store = PilotStore(self.path)

    def tearDown(self):
        self.store.close()
        self.temp.cleanup()

    def test_unreviewed_versions_never_appear_in_reader(self):
        version, _ = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.assertIsNone(self.store.get_published(version.id, at=PUBLISHED))
        self.assertEqual(self.store.list_published('TEST', at=PUBLISHED), ())
        self.assertEqual(self.store.get_version(version.id), version)

    def test_reopen_preserves_immutable_published_snapshots(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        publication = self.store.publish(version.id, review, published_at=PUBLISHED)
        self.store.close()
        self.store = PilotStore(self.path)
        self.assertEqual(self.store.get_published(version.id, at=PUBLISHED), publication)
        self.assertEqual(self.store.list_published('TEST', at=PUBLISHED), (publication,))
        self.assertEqual(publication.version.packet.evidence[0].retrieved_at, '2026-11-18T11:00:00Z')

    def test_repeated_save_and_publication_are_idempotent(self):
        version, review = fixture()
        for _ in range(2):
            self.store.save_version(version, storage_basis=BASIS)
            self.store.publish(version.id, review, published_at=PUBLISHED)
        for table in ('research', 'reviews', 'publications', 'evidence'):
            self.assertEqual(self.store.connection.execute(f'SELECT COUNT(*) FROM {table}').fetchone()[0], 1)

    def test_evidence_conflict_rejects_and_rolls_back_entire_version(self):
        version, _ = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        conflicting, _ = fixture(extra=True)
        with self.assertRaises(StorageError):
            self.store.save_version(conflicting, storage_basis=BASIS)
        self.assertEqual(self.store.connection.execute('SELECT COUNT(*) FROM evidence').fetchone()[0], 1)
        self.assertIsNone(self.store.get_version(conflicting.id))

    def test_changed_storage_basis_requires_new_review_not_overwrite(self):
        version, _ = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        with self.assertRaises(StorageError):
            self.store.save_version(version, storage_basis='New permission without identity coordination')
        self.assertEqual(self.store.get_version(version.id), version)

    def test_storage_basis_is_explicit(self):
        version, _ = fixture()
        for basis in ('', None, ' '*5):
            with self.subTest(basis=basis), self.assertRaises(StorageError):
                self.store.save_version(version, storage_basis=basis)

    def test_rejected_reviews_persist_but_never_publish(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        review = replace(review, approved=False)
        self.store.save_review(review)
        with self.assertRaises(ResearchValidationError):
            self.store.publish(version.id, review, published_at=PUBLISHED)
        self.assertEqual(self.store.connection.execute('SELECT COUNT(*) FROM reviews').fetchone()[0], 1)
        self.assertEqual(self.store.list_published('TEST', at=PUBLISHED), ())

    def test_wrong_packet_version_or_missing_semantic_review_cannot_publish(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        for invalid in (replace(review, packet_hash='wrong'), replace(review, version_id='wrong'),
                        replace(review, semantic_entailment_checked=False), replace(review, numeric_context_checked=False)):
            with self.subTest(review=invalid), self.assertRaises(ResearchValidationError):
                self.store.publish(version.id, invalid, published_at=PUBLISHED)
        self.assertEqual(self.store.connection.execute('SELECT COUNT(*) FROM reviews').fetchone()[0], 0)

    def test_publication_is_immutable(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.store.publish(version.id, review, published_at=PUBLISHED)
        with self.assertRaises(StorageError):
            self.store.publish(version.id, replace(review, notes='Different reviewed notes'), published_at=PUBLISHED)
        self.assertEqual(self.store.connection.execute('SELECT COUNT(*) FROM reviews').fetchone()[0], 1)

    def test_expired_display_permissions_do_not_return_in_feed(self):
        version, review = fixture(expires='2026-11-18T13:00:00Z')
        self.store.save_version(version, storage_basis=BASIS)
        self.store.publish(version.id, review, published_at=PUBLISHED)
        self.assertEqual(self.store.list_published('TEST', at='2026-11-18T14:00:00Z'), ())
        with self.assertRaises(StorageError):
            self.store.get_published(version.id, at='2026-11-18T14:00:00Z')

    def test_corrupt_checksum_and_tampered_generation_fail_closed(self):
        version, _ = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.store.connection.execute('UPDATE research SET snapshot=? WHERE id=?', ('{}', version.id))
        with self.assertRaises(StorageError):
            self.store.get_version(version.id)

    def test_research_snapshot_cannot_be_modified_before_save(self):
        version, _ = fixture()
        with self.assertRaises(StorageError):
            self.store.save_version(replace(version, draft=replace(version.draft, title='Tampered headline')), storage_basis=BASIS)
        self.assertEqual(self.store.connection.execute('SELECT COUNT(*) FROM evidence').fetchone()[0], 0)

    def test_unknown_schema_is_rejected_without_downgrade(self):
        other = Path(self.temp.name) / 'future.sqlite3'
        with closing(sqlite3.connect(other)) as connection:
            connection.execute('PRAGMA user_version=99')
        with self.assertRaises(StorageError):
            PilotStore(other)
        with closing(sqlite3.connect(other)) as connection:
            self.assertEqual(connection.execute('PRAGMA user_version').fetchone()[0], 99)

    def test_list_company_filter_limits_and_missing_version(self):
        self.assertIsNone(self.store.get_version('missing'))
        with self.assertRaises(StorageError):
            self.store.save_review(fixture()[1])
        for limit in (0, True, 101):
            with self.assertRaises(StorageError):
                self.store.list_published('TEST', at=PUBLISHED, limit=limit)
        self.assertEqual(self.store.list_published('OTHER', at=PUBLISHED), ())

    def test_reader_connection_never_creates_migrates_or_writes(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.store.publish(version.id, review, published_at=PUBLISHED)
        with PilotStore(self.path, read_only=True) as reader:
            self.assertEqual(reader.list_published('TEST', at=PUBLISHED)[0].version, version)
            with self.assertRaises(StorageError):
                reader.save_version(version, storage_basis=BASIS)
        missing = Path(self.temp.name) / 'missing.sqlite3'
        with self.assertRaises(sqlite3.OperationalError):
            PilotStore(missing, read_only=True)
        self.assertFalse(missing.exists())

    def test_evidence_roundtrip_and_corruption(self):
        evidence = fixture()[0].packet.evidence[0]
        self.store.save_evidence(evidence, storage_basis=BASIS)
        self.assertEqual(self.store.get_evidence(evidence.id, evidence.source_version), evidence)
        self.assertIsNone(self.store.get_evidence('missing', 'missing'))
        self.store.connection.execute('UPDATE evidence SET snapshot=?', ('{}',))
        with self.assertRaises(StorageError):
            self.store.get_evidence(evidence.id, evidence.source_version)

    def test_reader_does_not_serve_future_publication(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.store.publish(version.id, review, published_at=PUBLISHED)
        with self.assertRaises(StorageError):
            self.store.get_published(version.id, at=REVIEWED)

    def test_oversized_corrupt_snapshots_are_withheld_before_python_json_parse(self):
        version, review = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        self.store.publish(version.id, review, published_at=PUBLISHED)
        evidence = version.packet.evidence[0]
        cases = [("evidence", lambda: self.store.get_evidence(evidence.id, evidence.source_version)),
                 ("research", lambda: self.store.get_version(version.id)),
                 ("reviews", lambda: self.store.get_published(version.id, at=PUBLISHED))]
        oversized = "x"*(storage_module.MAX_SNAPSHOT_BYTES+1)
        for table, lookup in cases:
            original = self.store.connection.execute("SELECT snapshot FROM "+table).fetchone()[0]
            self.store.connection.execute("UPDATE "+table+" SET snapshot=?", (oversized,))
            with patch.object(storage_module.json, "loads", side_effect=AssertionError("Oversized snapshot reached JSON parser")):
                with self.assertRaises(StorageError):
                    lookup()
            self.store.connection.execute("UPDATE "+table+" SET snapshot=?", (original,))

    def test_deep_or_duplicate_stored_json_fails_with_safe_storage_error(self):
        version, _ = fixture()
        self.store.save_version(version, storage_basis=BASIS)
        for value in ('{"id":"first","id":"second"}', '['*2000+'0'+']'*2000):
            self.store.connection.execute("UPDATE research SET snapshot=?", (value,))
            with self.assertRaises(StorageError):
                self.store.get_version(version.id)

    def test_eligibility_scan_is_bounded_and_exhaustion_is_not_an_empty_success(self):
        version, _ = fixture()
        expired_evidence = replace(version.packet.evidence[0], permissions=replace(version.packet.evidence[0].permissions, expires_at=START))
        expired = replace(version, packet=replace(version.packet, evidence=(expired_evidence,)))
        ids = ["research:"+format(index, "064x") for index in range(storage_module.MAX_PUBLICATION_SCAN+1)]
        for version_id in ids:
            self.store.connection.execute("INSERT INTO research VALUES (?,?,?,?,?)", (version_id, "TEST", "{}", "0"*64, BASIS))
        self.store.connection.execute("INSERT INTO reviews VALUES (?,?,?,?)", ("synthetic-review", ids[0], "{}", "0"*64))
        for version_id in ids:
            self.store.connection.execute("INSERT INTO publications VALUES (?,?,?)", (version_id, "synthetic-review", PUBLISHED))
        with patch.object(self.store, "get_version", return_value=expired) as lookup:
            with self.assertRaises(StorageError):
                self.store.list_published("TEST", at=PUBLISHED, limit=1)
            self.assertEqual(lookup.call_count, storage_module.MAX_PUBLICATION_SCAN)

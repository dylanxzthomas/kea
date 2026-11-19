"""Private-generation rights remain distinct from publication rights.

All documents, provider receipts and approving reviewers below are fictional.
Selected fake non-test identities exercise the live-only export boundary in
temporary stores; no actual source, key, provider or human review is involved.
"""
from dataclasses import asdict, replace
from decimal import Decimal
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend import generate_research as g
from backend import operator_cli
from backend import research as r
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.pilot_api import DatabaseReader, PublishedResearchService
from backend.reader_export import export_brief, ReaderExportError
from backend.storage import PilotStore
from tests import test_generate_research as generation
from tests import test_research as core


NOW = generation.NOW
REVIEWED = "2026-11-18T20:01:00Z"
PUBLISHED = "2026-11-18T20:02:00Z"
READ_AT = "2026-11-18T20:03:00Z"
COMPANY = {"symbol": "NVDA", "name": "NVIDIA", "cik": "0001045810"}


class ModelPermissionTests(unittest.TestCase):
    def test_private_model_grant_never_implies_display_and_expiry_is_exclusive(self):
        private = r.SourcePermissions("Synthetic private-model test only", True, False, False)
        self.assertTrue(private.permits_model(NOW))
        self.assertFalse(private.permits(NOW))
        for expiry, allowed in (("2026-11-18T20:00:01Z", True), (NOW, False), ("2026-11-18T19:59:59Z", False)):
            permission = replace(private, expires_at=expiry)
            with self.subTest(expiry=expiry):
                self.assertEqual(permission.permits_model(NOW), allowed)
                self.assertFalse(permission.permits(NOW))
        no_model = replace(private, model_use=False, excerpt_display=True, derivative_display=True)
        self.assertFalse(no_model.permits_model(NOW))
        self.assertFalse(no_model.permits(NOW))
        full = replace(private, excerpt_display=True, derivative_display=True)
        self.assertTrue(full.permits_model(NOW))
        self.assertTrue(full.permits(NOW))

    def test_core_checks_every_source_model_permission_before_reserving(self):
        original = core.packet()
        private = r.SourcePermissions("Synthetic private model input", True, False, False)
        accepted = replace(original, evidence=tuple(replace(e, permissions=private) for e in original.evidence))
        provider, budget = core.Provider(), core.Budget()
        result = r.run_research(accepted, provider=provider, limits=r.ExecutionLimits(Decimal("0.01")),
                                budget=budget, call_id="synthetic-private-core", now=lambda: NOW)
        self.assertEqual(result.state, "review_required")
        self.assertEqual(provider.calls, 1)
        self.assertTrue(all(not e.permissions.permits(NOW) for e in result.version.packet.evidence))
        for denied in (replace(accepted.evidence[1], permissions=replace(private, model_use=False)),
                       replace(accepted.evidence[1], permissions=replace(private, expires_at=NOW)),
                       replace(accepted.evidence[1], acquisition="metadata_only")):
            provider, budget = core.Provider(), core.Budget()
            packet = replace(accepted, evidence=(accepted.evidence[0], denied))
            with self.subTest(denied=denied.acquisition, permission=denied.permissions):
                result = r.run_research(packet, provider=provider, limits=r.ExecutionLimits(Decimal("0.01")),
                                        budget=budget, call_id="synthetic-blocked-core", now=lambda: NOW)
                self.assertEqual(result.state, "blocked")
                self.assertEqual(provider.calls, 0)
                self.assertEqual(budget.calls, [])

    def test_generator_blocks_missing_or_expired_model_use_before_sources_and_budget(self):
        for permission in (r.SourcePermissions("No synthetic model grant", False, True, True),
                           r.SourcePermissions("Synthetic expired grant", True, False, False, NOW)):
            config = replace(g.parse_config(generation.config_value()), source_permissions=permission)
            metadata, provider = generation.Metadata(), generation.Provider()
            document_client, budget, store = object(), object(), object()
            outcome = g.generate(config, metadata_service=metadata, document_client=document_client,
                                 provider=provider, budget=budget, store=store, now=lambda: NOW)
            self.assertEqual(outcome.state, "blocked")
            self.assertEqual(metadata.calls, [])
            self.assertEqual(provider.calls, 0)
            self.assertIsNone(outcome.reservation_id)

    def test_private_generated_version_survives_reopen_but_all_publication_paths_stay_closed(self):
        for excerpt, derivative in ((False, False), (True, False), (False, True)):
            with self.subTest(excerpt=excerpt, derivative=derivative), tempfile.TemporaryDirectory() as directory:
                config = replace(g.parse_config(generation.config_value()), source_permissions=r.SourcePermissions(
                    "Synthetic private evaluation grant only", True, excerpt, derivative))
                provider, metadata, acquisitions = generation.Provider(), generation.Metadata(), []
                provider.identity = replace(provider.identity, is_test=False)  # Intentional live-shaped test double.

                def fetch(request, **bounds):
                    acquisitions.append(request.full_url)
                    return FetchResponse(200, ("<p>"+generation.QUOTE+"</p>").encode(), request.full_url)

                documents = DocumentClient("Synthetic rights fixture@unit.invalid", fetcher=fetch,
                                           throttle=generation.Throttle(), now=lambda: "2026-11-18T19:00:00Z")
                path, costs = Path(directory)/"research.sqlite3", Path(directory)/"costs.sqlite3"
                with PilotStore(path) as store, PilotBudgetLedger(costs, period_start=config.period_start,
                        period_end=config.period_end, cap_usd=config.cap_usd, now=lambda: NOW) as budget:
                    result = g.generate(config, metadata_service=metadata, document_client=documents, provider=provider,
                                        budget=budget, store=store, now=lambda: NOW)
                    self.assertEqual(result.state, "review_required", result)
                    self.assertEqual(provider.calls, 1)
                    self.assertEqual(len(acquisitions), 1)
                    self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.005"))
                with PilotStore(path, read_only=True) as store:
                    version = store.get_version(result.version_id)
                    rights = version.packet.evidence[0].permissions
                    self.assertEqual(rights, config.source_permissions)
                    self.assertIsNone(store.get_published(version.id, at=READ_AT))
                review = r.ReviewReceipt("synthetic-rights-reviewer-not-a-person", version.id, version.packet.fingerprint,
                    REVIEWED, True, True, True, "Synthetic approving receipt to test a denied publication; no real approval.")
                with self.assertRaises(r.ResearchValidationError):
                    r.publish_research(version, review, published_at=PUBLISHED)
                with PilotStore(path) as store:
                    with self.assertRaises(r.ResearchValidationError):
                        store.publish(version.id, review, published_at=PUBLISHED)
                    self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM reviews").fetchone()[0], 0)
                    self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM publications").fetchone()[0], 0)
                    self.assertEqual(store.list_published(COMPANY["cik"], at=READ_AT), ())
                with self.assertRaises(ReaderExportError):
                    export_brief(r.PublishedResearch(version, review, PUBLISHED), company=COMPANY, now=READ_AT)
                service = PublishedResearchService(DatabaseReader(path), exporter=export_brief, now=lambda: READ_AT)
                self.assertEqual(service.feed(["NVDA"], "live")["items"], [])
                self.assertEqual(provider.calls, 1)
                self.assertEqual(len(acquisitions), 1)
                # Authorized private inspection remains possible without using
                # a public reader/export route or creating a review/publication.
                out, err = io.StringIO(), io.StringIO()
                self.assertEqual(operator_cli.main(["show", "--db", str(path), "--version", version.id], out=out, err=err), 0)
                self.assertIn("review_required", out.getvalue())
                self.assertEqual(err.getvalue(), "")
                review_path = Path(directory)/"synthetic-denied-review.json"
                review_path.write_text(json.dumps(asdict(review)))
                out, err = io.StringIO(), io.StringIO()
                denied = operator_cli.main(["publish", "--db", str(path), "--version", version.id,
                    "--review-json", str(review_path), "--published-at", PUBLISHED], out=out, err=err)
                self.assertEqual(denied, 1)
                with PilotStore(path, read_only=True) as store:
                    self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM reviews").fetchone()[0], 0)
                    self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM publications").fetchone()[0], 0)

    def test_granting_display_after_generation_cannot_reuse_immutable_bindings(self):
        packet = core.packet()
        private = r.SourcePermissions("Synthetic private grant", True, False, False)
        packet = replace(packet, evidence=tuple(replace(e, permissions=private) for e in packet.evidence))
        result = r.run_research(packet, provider=core.Provider(), limits=r.ExecutionLimits(Decimal("0.01")),
                                budget=core.Budget(), call_id="synthetic-private-bindings", now=lambda: NOW)
        self.assertEqual(result.state, "review_required")
        version = result.version
        granted = replace(private, excerpt_display=True, derivative_display=True)
        modified = replace(version, packet=replace(packet, evidence=tuple(replace(e, permissions=granted) for e in packet.evidence)))
        old_review = r.ReviewReceipt("synthetic-reviewer", version.id, packet.fingerprint, REVIEWED, True, True, True,
                                   "Synthetic old binding, not actual review.")
        with self.assertRaises(r.ResearchValidationError):
            r.publish_research(modified, old_review, published_at=PUBLISHED)
        rebound_review = replace(old_review, packet_hash=modified.packet.fingerprint)
        with self.assertRaises(r.ResearchValidationError):
            r.publish_research(modified, rebound_review, published_at=PUBLISHED)

    def test_model_only_config_dry_run_keeps_environment_and_provider_unread(self):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            config = generation.config_value()
            config["source_permissions"].update(excerpt_display=False, derivative_display=False)
            config_path, research, cost = directory/"config.json", directory/"research.sqlite3", directory/"cost.sqlite3"
            config_path.write_text(json.dumps(config))
            with PilotStore(research):
                pass

            class NoEnvironment:
                def get(self, *args):
                    raise AssertionError("Dry-run read environment")

            out, err = io.StringIO(), io.StringIO()
            with patch.object(g, "OpenAIResearchProvider", side_effect=AssertionError("Provider constructed")), patch.object(g, "SECClient", side_effect=AssertionError("SEC constructed")):
                outcome = g.main(["--config", str(config_path), "--research-db", str(research), "--cost-db", str(cost)],
                                 environment=NoEnvironment(), out=out, err=err)
            self.assertEqual(outcome, 0)
            self.assertIn("Dry-run", out.getvalue())
            self.assertEqual(err.getvalue(), "")
            self.assertFalse(cost.exists())


if __name__ == "__main__":
    unittest.main()

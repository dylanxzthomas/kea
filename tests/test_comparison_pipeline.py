"""Synthetic composition only: no actual SEC, model or human review.

The fixture provider deliberately has a fake non-test identity to exercise the
live-only reader boundary in a temporary SQLite store. No resulting record is
shipped, persisted outside this test, or represented as real company research.
"""
from decimal import Decimal
from pathlib import Path
import tempfile
import unittest

from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.generate_research import generate, parse_config
from backend.pilot_api import DatabaseReader, PublishedResearchService
from backend.reader_export import READER_EXPORT_LIMITATIONS, export_brief
from backend.research import ProviderIdentity, ReviewReceipt
from backend.source_selection import RecentFilingService
from backend.storage import PilotStore
from scripts.check_contracts import validate_response
from tests import test_financial_context as financial_fixtures
from tests import test_generate_research as generation_fixtures
from tests import test_source_selection as selection_fixtures


class SyntheticPipelineProvider(generation_fixtures.Provider):
    # Intentional live-shaped test boundary; never an actual provider receipt.
    identity = ProviderIdentity("synthetic-comparison-pipeline", "fixture-generation-model", False)


class ComparisonPipelineTests(unittest.TestCase):
    def test_current_filing_comparison_survives_generation_review_storage_and_reader_refresh(self):
        config_value = generation_fixtures.config_value()
        config_value["call_id"] = "synthetic-comparison-pipeline-only"
        # Select a current comparative filing beyond the public latest-three
        # window without requiring a second baseline document.
        config_value["filing_id"] = selection_fixtures.filing(5)
        config_value["financial_context"] = financial_fixtures.value()
        expires_at = "2026-11-18T20:04:00Z"
        config_value["source_permissions"]["expires_at"] = expires_at
        config = parse_config(config_value)
        self.assertIsNone(config.baseline_source)
        sec, provider = selection_fixtures.SEC(), SyntheticPipelineProvider()
        acquisitions = []

        def fetch(request, **bounds):
            acquisitions.append(request.full_url)
            html = "<p>" + generation_fixtures.QUOTE + " " + generation_fixtures.BASELINE_QUOTE + "</p>"
            return FetchResponse(200, html.encode(), request.full_url)

        documents = DocumentClient("Synthetic pipeline fixture@unit.invalid", fetcher=fetch,
                                   throttle=generation_fixtures.Throttle(), now=lambda: "2026-11-18T19:00:00Z")
        reader_at = "2026-11-18T20:03:00Z"
        with tempfile.TemporaryDirectory() as directory:
            research_path, costs_path = Path(directory) / "research.sqlite3", Path(directory) / "costs.sqlite3"
            with PilotStore(research_path) as store, PilotBudgetLedger(costs_path, period_start=config.period_start,
                    period_end=config.period_end, cap_usd=config.cap_usd, now=lambda: generation_fixtures.NOW) as budget:
                outcome = generate(config, metadata_service=RecentFilingService(sec, (config.filing_id,)),
                                   document_client=documents, provider=provider, budget=budget, store=store,
                                   now=lambda: generation_fixtures.NOW)
                self.assertEqual(outcome.state, "review_required", outcome)
                original = store.get_version(outcome.version_id)
                self.assertEqual(original.packet.event_id, config.filing_id)
                self.assertEqual(len(original.packet.evidence), 1)
                self.assertEqual(len(original.packet.facts), 2)
                self.assertEqual(original.packet.calculations[0].result, Decimal("20"))
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.005"))
                self.assertIsNone(store.get_published(original.id, at=reader_at))

            # Closing and opening a fresh connection exercises the actual typed
            # NormalizedFact.value decoder, rather than reusing in-memory data.
            with PilotStore(research_path, read_only=True) as reopened:
                restored = reopened.get_version(original.id)
                self.assertEqual(restored, original)
                self.assertEqual(restored.packet.fingerprint, outcome.packet_hash)
                self.assertTrue(all(isinstance(fact.value, Decimal) for fact in restored.packet.facts))
                self.assertEqual(restored.packet.facts, provider.packet.facts)
                self.assertIsNone(reopened.get_published(restored.id, at=reader_at))

            service = PublishedResearchService(DatabaseReader(research_path), exporter=export_brief,
                export_limitations=READER_EXPORT_LIMITATIONS, now=lambda: reader_at)
            unpublished = service.feed(["NVDA"], "live")
            validate_response(unpublished)
            self.assertEqual(unpublished["items"], [])
            self.assertEqual(provider.calls, 1)

            # This explicit fixture receipt tests the publication gate. It does
            # not assert that any person reviewed actual external material.
            review = ReviewReceipt("synthetic-pipeline-reviewer-not-a-person", restored.id, restored.packet.fingerprint,
                "2026-11-18T20:01:00Z", True, True, True,
                "Authored synthetic automated test receipt only; no actual human/source review or commercial permission.")
            with PilotStore(research_path) as writer:
                writer.publish(restored.id, review, published_at="2026-11-18T20:02:00Z")
            with PilotStore(research_path, read_only=True) as reopened:
                publication = reopened.get_published(restored.id, at=reader_at)
                self.assertEqual(publication.version, restored)
                self.assertEqual(publication.review, review)

            feed = service.feed(["NVDA"], "live")
            validate_response(feed)
            self.assertEqual(len(feed["items"]), 1)
            brief = feed["items"][0]
            comparison = brief["comparisons"][0]
            self.assertEqual(comparison["result"], "20.00")
            self.assertEqual(comparison["previous"]["value"], "10")
            self.assertEqual(comparison["current"]["value"], "12")
            self.assertEqual(comparison["current"]["scale"], "1000000")
            self.assertEqual(comparison["previous"]["period_end"], "2025-09-30")
            self.assertEqual(comparison["current"]["period_end"], "2026-09-30")
            source = restored.packet.evidence[0]
            self.assertEqual(brief["sources"][0]["id"], source.id)
            self.assertEqual(brief["sources"][0]["retrieved_at"], source.retrieved_at)
            self.assertEqual(comparison["previous"]["citations"][0]["evidence_id"], source.id)
            self.assertEqual(comparison["current"]["citations"][0]["evidence_id"], source.id)
            self.assertEqual(service.feed(["NVDA"], "live"), feed)

            # Current permissions are rechecked from persisted records. Expiry
            # withdraws the fixture instead of generating or substituting data.
            reader_at = expires_at
            expired = service.feed(["NVDA"], "live")
            validate_response(expired)
            self.assertEqual(expired["items"], [])
            self.assertEqual(provider.calls, 1)
            self.assertEqual(len(acquisitions), 1)
            self.assertEqual(len(sec.calls), 1)
            self.assertIn("synthetic-5.htm", acquisitions[0])
            with PilotBudgetLedger(costs_path, period_start=config.period_start, period_end=config.period_end,
                    cap_usd=config.cap_usd, now=lambda: generation_fixtures.NOW) as reopened_budget:
                self.assertEqual(reopened_budget.snapshot()["committed_usd"], Decimal("0.005"))


if __name__ == "__main__":
    unittest.main()

"""Offline export-boundary tests; no actual source/model acquisition is claimed.

The fixtures deliberately use fictional excerpts, fake SEC accession paths and
non-test provider identity in selected cases to exercise a live-shaped boundary.
"""
from dataclasses import replace
from decimal import Decimal
import importlib.util
from pathlib import Path
import unittest

from backend import reader_export
from backend.research import (
    CallbackProvider, Citation, ExecutionLimits, ProviderIdentity, PublishedResearch,
    ResearchPacket, ReviewReceipt, SCHEMA_VERSION, SourceEvidence, SourcePermissions,
    publish_research, run_research,
)


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("reader_v1_contract_for_export", ROOT / "scripts/check_contracts.py")
contracts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(contracts)
COMPANY = {"symbol": "NVDA", "name": "NVIDIA", "cik": "0001045810"}
START = "2026-11-18T20:00:00Z"
COMPLETE = "2026-11-18T20:00:01Z"
REVIEW = "2026-11-18T20:00:02Z"
PUBLISHED = "2026-11-18T20:00:03Z"
EXPORTED = "2026-11-18T20:00:04Z"
QUOTE = "Fictional test revenue was $120 million."
QUALIFIER = "Possible interpretation, not a forecast."


class FixtureBudget:
    def reserve(self, call_id, maximum_usd):
        return "fictional-reservation:" + call_id

    def settle(self, reservation_id, measured_usd):
        pass

    def retain_unknown(self, reservation_id):
        pass


def record(*, packet_demo=False, provider_test=False, expiry=None,
           source_url="https://www.sec.gov/Archives/edgar/data/1045810/000104581026999992/fictional-current.htm",
           duplicate_source_citations=False, interpretation_text="Demand could affect future revenue."):
    permission = SourcePermissions(
        "Offline synthetic fixture flags; not an actual commercial data permission.",
        model_use=True, excerpt_display=True, derivative_display=True, expires_at=expiry,
    )
    evidence = (
        SourceEvidence("source:prior", "sha256:fictional-prior", "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-prior.htm",
                       "Fictional prior source", "Fictional prior revenue was $100 million.", "2026-11-17", "2026-11-17T17:00:00Z", permission, is_demo=packet_demo),
        SourceEvidence("source:current", "sha256:fictional-current", source_url,
                       "Fictional current source", QUOTE + "\nCaf\u00e9 demand remains uncertain.", "2026-11-18T18:00:00Z", "2026-11-18T19:00:00Z", permission, is_demo=packet_demo),
    )
    packet = ResearchPacket(COMPANY["cik"], "event:fictional-guidance", evidence, is_demo=packet_demo)
    citation = {"evidence_id": evidence[1].id, "source_version": evidence[1].source_version, "quote": QUOTE}
    citations = [citation]
    if duplicate_source_citations:
        citations.append({"evidence_id": evidence[1].id, "source_version": evidence[1].source_version, "quote": "Caf\u00e9 demand remains uncertain."})
    draft = {
        "schema": SCHEMA_VERSION, "packet_hash": packet.fingerprint,
        "title": "Fictional source update", "summary": QUOTE,
        "facts": [{"text": QUOTE, "citations": citations}],
        "interpretations": [] if interpretation_text is None else [{"text": interpretation_text, "citations": citations, "qualifier": QUALIFIER}],
        "questions": ["What explains the reported change?"],
    }
    response = {"draft": draft, "usage": {"provider": "fictional-provider", "model": "fictional-model", "input_tokens": 10, "output_tokens": 20, "cost_usd": "0.001"}}
    provider = CallbackProvider(ProviderIdentity("fictional-provider", "fictional-model", provider_test), lambda p, limits: response)
    clock = iter((START, COMPLETE))
    result = run_research(packet, provider=provider, limits=ExecutionLimits(Decimal("0.01")),
                          budget=FixtureBudget(), call_id="fictional-export-check", now=lambda: next(clock))
    if result.version is None:
        raise AssertionError(result)
    review = ReviewReceipt("fixture-reviewer-not-authenticated", result.version.id, packet.fingerprint,
                           REVIEW, True, True, True, "Offline fixture: source and numeric context flags only; no real human review is claimed.")
    return publish_research(result.version, review, published_at=PUBLISHED)


class ReaderExportTests(unittest.TestCase):
    def export(self, published=None, **kwargs):
        return reader_export.export_brief(published or record(), company=kwargs.get("company", COMPANY), now=kwargs.get("now", EXPORTED))

    def reject(self, published=None, **kwargs):
        with self.assertRaises(reader_export.ReaderExportError):
            self.export(published, **kwargs)

    def test_accepted_projection_passes_actual_v1_validator(self):
        published = record()
        brief = self.export(published)
        contracts.validate_response({"mode": "live", "generated_at": EXPORTED, "items": [brief],
                                     "warnings": list(reader_export.READER_EXPORT_LIMITATIONS)})
        self.assertEqual(brief["id"], published.version.id)
        self.assertEqual(brief["symbol"], "NVDA")
        self.assertEqual(brief["company_name"], "NVIDIA")
        self.assertEqual(brief["coverage"], "source_excerpt")
        self.assertFalse(brief["is_demo"])
        self.assertEqual(brief["kind"], "company_update")

    def test_source_ids_excerpts_urls_and_timestamps_are_preserved(self):
        published = record()
        brief = self.export(published)
        for source, evidence in zip(brief["sources"], published.version.packet.evidence):
            for key in ("id", "title", "url", "excerpt", "published_at", "retrieved_at"):
                self.assertEqual(source[key], getattr(evidence, key))
                if isinstance(source[key], str):
                    self.assertEqual(source[key].encode("utf-8"), getattr(evidence, key).encode("utf-8"))
        self.assertEqual(brief["published_at"], "2026-11-18T18:00:00Z")
        self.assertEqual(brief["retrieved_at"], "2026-11-18T19:00:00Z")
        self.assertNotEqual(brief["retrieved_at"], EXPORTED)

    def test_exports_reviewed_qualified_analysis_without_inferred_stance(self):
        published = record()
        brief = self.export(published)
        self.assertEqual(brief["facts"], [{"text": QUOTE, "evidence_ids": ["source:current"], "type": "fact"}])
        self.assertEqual(brief["summary"], QUOTE)
        self.assertEqual(brief["bull_case"], [])
        self.assertEqual(brief["bear_case"], [])
        self.assertNotIn("interpretations", brief)
        self.assertNotIn("filing_url", brief)
        self.assertEqual(brief["analysis"], [{"text": "Demand could affect future revenue. " + QUALIFIER,
            "evidence_ids": ["source:current"], "type": "interpretation"}])
        self.assertEqual(published.version.draft.interpretations[0].text, "Demand could affect future revenue.")
        self.assertEqual(brief["watch_next"], ["What explains the reported change?"])

    def test_absent_reviewed_interpretations_export_empty_analysis(self):
        self.assertEqual(self.export(record(interpretation_text=None))["analysis"], [])

    def test_analysis_limit_includes_qualification_without_truncation(self):
        maximum_text = "Possible " + "x" * (2000 - len(QUALIFIER) - 1 - len("Possible "))
        brief = self.export(record(interpretation_text=maximum_text))
        self.assertEqual(len(brief["analysis"][0]["text"]), 2000)
        self.assertEqual(brief["analysis"][0]["text"], maximum_text + " " + QUALIFIER)
        contracts.validate_response({"mode": "live", "generated_at": EXPORTED, "items": [brief], "warnings": []})
        self.reject(record(interpretation_text=maximum_text + "x"))

    def test_repeated_evidence_reference_is_deduplicated_without_new_ids(self):
        brief = self.export(record(duplicate_source_citations=True))
        self.assertEqual(brief["facts"][0]["evidence_ids"], ["source:current"])
        self.assertEqual(brief["analysis"][0]["evidence_ids"], ["source:current"])
        contracts.validate_response({"mode": "live", "generated_at": EXPORTED, "items": [brief], "warnings": []})

    def test_export_output_mutation_cannot_change_immutable_record(self):
        published = record()
        expected = self.export(published)
        modified = self.export(published)
        modified["facts"][0]["evidence_ids"].append("invented")
        modified["analysis"][0]["text"] = "Invented conclusion."
        modified["analysis"][0]["evidence_ids"].clear()
        modified["sources"][0]["excerpt"] = "modified"
        modified["watch_next"].clear()
        self.assertEqual(self.export(published), expected)

    def test_permissions_expiring_after_publication_block_later_export(self):
        published = record(expiry="2026-11-18T20:00:03.500000Z")
        self.reject(published)

    def test_expiry_boundary_is_exclusive(self):
        published = record(expiry=EXPORTED)
        self.reject(published)

    def test_unreviewed_version_is_not_a_published_record(self):
        self.reject(record().version)

    def test_malformed_publication_components_fail_with_bounded_export_error(self):
        published = record()
        self.reject(replace(published, version=None))
        self.reject(replace(published, review=None))
        self.reject(replace(published, version=replace(published.version, packet=None)))
        self.reject(replace(published, version=replace(published.version, provenance=None)))

    def test_rejected_or_incomplete_substantive_review_is_not_exported(self):
        published = record()
        for field in ("approved", "semantic_entailment_checked", "numeric_context_checked"):
            with self.subTest(field=field):
                self.reject(replace(published, review=replace(published.review, **{field: False})))

    def test_wrong_review_binding_is_rejected(self):
        published = record()
        for changes in ({"version_id": "another-version"}, {"packet_hash": "another-packet"}):
            with self.subTest(changes=changes):
                self.reject(replace(published, review=replace(published.review, **changes)))

    def test_published_state_label_cannot_override_review(self):
        published = record()
        self.reject(replace(published, state="draft"))
        self.reject(replace(published, version=replace(published.version, state="published")))

    def test_changed_draft_or_usage_receipt_fails_revalidation(self):
        published = record()
        changed = replace(published.version, draft=replace(published.version.draft, summary="Invented update."))
        self.reject(replace(published, version=changed))
        interpretation = replace(published.version.draft.interpretations[0], text="Demand could guarantee success.")
        changed = replace(published.version, draft=replace(published.version.draft, interpretations=(interpretation,)))
        self.reject(replace(published, version=changed))
        receipt = replace(published.version.provenance, measured_cost_usd=Decimal("0"))
        self.reject(replace(published, version=replace(published.version, provenance=receipt)))

    def test_wrong_company_cik_rejected(self):
        self.reject(company={**COMPANY, "cik": "0000789019"})

    def test_invalid_company_records_rejected(self):
        cases = [{**COMPANY, "cik": 1045810}, {**COMPANY, "cik": "1045810"}, {**COMPANY, "cik": "0000000000"},
                 {**COMPANY, "symbol": "nvda"}, {**COMPANY, "name": " "}, {**COMPANY, "extra": "ignored?"}, [], None]
        for company in cases:
            with self.subTest(company=company):
                self.reject(company=company)

    def test_test_provider_or_demo_packet_cannot_export_as_live(self):
        self.reject(record(provider_test=True))
        self.reject(record(packet_demo=True))

    def test_unsupported_source_host_or_port_cannot_export_as_v1(self):
        for url in ("https://example.com/filing.htm", "https://www.sec.gov.example.com/filing.htm", "https://www.sec.gov:444/filing.htm"):
            with self.subTest(url=url):
                self.reject(record(source_url=url))

    def test_original_publication_cannot_be_rewritten_or_exported_in_the_future(self):
        published = record()
        self.reject(published, now=REVIEW)
        self.reject(replace(published, published_at=START))

    def test_invalid_export_clock_is_rejected(self):
        for now in (None, "2026-11-18", "2026-11-18T20:00:04", "2026-11-18T20:00:04+00:60", "2026-02-30T20:00:04Z"):
            with self.subTest(now=now):
                self.reject(now=now)

    def test_export_at_later_time_does_not_refresh_sources_or_change_stable_id(self):
        published = record()
        first = self.export(published)
        second = self.export(published, now="2026-11-19T20:00:04Z")
        self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()

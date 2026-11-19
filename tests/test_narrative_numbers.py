"""Versioned compact financial-prose guard; authored offline fixtures only."""
from dataclasses import replace
from decimal import Decimal
from pathlib import Path
import tempfile
import unittest

from backend import research as r
from backend.storage import PilotStore
from tests import test_research as fixture


def source_packet(quote):
    packet = fixture.packet()
    source = replace(packet.evidence[0], excerpt=quote)
    return replace(packet, evidence=(source, packet.evidence[1]))


def draft(packet):
    source = packet.evidence[0]
    citation = {"evidence_id": source.id, "source_version": source.source_version, "quote": source.excerpt}
    return {"schema": r.SCHEMA_VERSION, "packet_hash": packet.fingerprint,
            "title": "Source disclosure", "summary": source.excerpt,
            "facts": [{"text": source.excerpt, "citations": [citation]}],
            "interpretations": [{"text": "The disclosure may affect demand.", "citations": [citation],
                "qualifier": "Possible interpretation, not a forecast."}], "questions": []}


class NarrativeNumberTests(unittest.TestCase):
    def test_unsupported_compact_periods_and_figures_rejected_in_all_narrative_fields(self):
        packet = source_packet("Revenue was $12 million.")
        for token in ("FY2027", "Q4", "45m", "FY2027Q4", "Q4FY2027", "45bps", "4.9x"):
            for field in ("title", "interpretations", "questions"):
                value = draft(packet)
                if field == "title":
                    value[field] = f"{token} revenue outlook"
                elif field == "interpretations":
                    value[field][0]["text"] = f"Demand may reach {token}."
                else:
                    value[field] = [f"Could {token} affect demand?"]
                with self.subTest(token=token, field=field), self.assertRaises(r.ResearchValidationError):
                    r.validate_draft(value, packet)

    def test_full_scaled_amount_cannot_reuse_the_old_regex_partial_prefix(self):
        packet = source_packet("Revenue was $4 million.")
        self.assertEqual(r._numbers("Revenue may reach $4.9B."), {"$4"})
        for field in ("title", "interpretations", "questions"):
            value = draft(packet)
            if field == "title":
                value[field] = "$4.9B revenue outlook"
            elif field == "interpretations":
                value[field][0]["text"] = "Revenue may reach $4.9B."
            else:
                value[field] = ["Could revenue reach $4.9B?"]
            with self.subTest(field=field), self.assertRaises(r.ResearchValidationError):
                r.validate_draft(value, packet)

    def test_exact_supported_compact_tokens_pass_without_rewriting_quotes(self):
        tokens = ("FY2027", "Q4", "45m", "$4.9B", "FY2027Q4", "Q4FY2027", "45bps", "4.9x")
        quote = "Source terminology: " + ", ".join(tokens) + "."
        packet = source_packet(quote)
        for token in tokens:
            value = draft(packet)
            value["title"] = f"Source discusses {token}"
            value["interpretations"][0]["text"] = f"The cited {token} could affect demand."
            value["questions"] = [f"What explains the cited {token}?"]
            with self.subTest(token=token):
                accepted = r.validate_draft(value, packet)
                self.assertEqual(accepted.facts[0].text.encode(), quote.encode())
                self.assertEqual(accepted.interpretations[0].citations[0].quote.encode(), quote.encode())

    def test_general_identifiers_are_not_reclassified_as_financial_values(self):
        packet = source_packet("Revenue was $12 million.")
        value = draft(packet)
        value["title"] = "F5 GPT4 v2 source context"
        value["interpretations"][0]["text"] = "F5 and GPT4 v2 may affect demand."
        value["questions"] = ["Could F5 or GPT4 v2 affect demand?"]
        r.validate_draft(value, packet)
        # Ambiguous scale/brand tokens such as 3M need literal source support.
        packet = source_packet("3M described product demand.")
        value = draft(packet)
        value["title"] = "3M source context"
        value["interpretations"][0]["text"] = "3M may face different demand."
        r.validate_draft(value, packet)

    def test_financial_tokens_must_be_in_the_claims_actual_cited_quote(self):
        packet = source_packet("Revenue was $12 million.")
        other = replace(packet.evidence[1], excerpt="A separate source mentioned FY2027.")
        packet = replace(packet, evidence=(packet.evidence[0], other))
        value = draft(packet)
        value["interpretations"][0]["text"] = "FY2027 may affect demand."
        with self.assertRaises(r.ResearchValidationError):
            r.validate_draft(value, packet)

    def test_normalized_fact_number_binding_does_not_accept_embedded_figures(self):
        self.assertEqual(r._numbers("FY2027 Q4 45m GPT4 F5"), set())
        packet = fixture.packet()
        fact = fixture.fact_for(packet)
        source = replace(packet.evidence[0], excerpt="Revenue was $12m.")
        fact = replace(fact, citations=(r.Citation(source.id, source.source_version, source.excerpt),))
        with self.assertRaisesRegex(r.ResearchValidationError, "absent from its cited quotation"):
            replace(packet, evidence=(source, packet.evidence[1]), facts=(fact,))

    def test_pipeline_uses_new_policy_and_rejects_without_refunding_known_usage(self):
        packet = fixture.packet()
        budget = fixture.Budget()
        provider = fixture.Provider(lambda out: out["draft"]["interpretations"][0].update(text="FY2027 may affect demand."))
        result = r.run_research(packet, provider=provider, limits=r.ExecutionLimits(Decimal("0.01")),
                                budget=budget, call_id="fictional-new-narrative", now=lambda: fixture.START)
        self.assertEqual(result.state, "rejected")
        self.assertIsNone(result.version)
        self.assertEqual(provider.calls, 1)
        self.assertEqual(budget.calls[-1][0], "settle")
        self.assertEqual(budget.calls[-1][-1], Decimal("0.005"))
        accepted = r.run_research(packet, provider=fixture.Provider(), limits=r.ExecutionLimits(Decimal("0.01")),
                                  budget=fixture.Budget(), call_id="fictional-new-policy", now=lambda: fixture.START)
        self.assertEqual(accepted.version.provenance.policy_version, "research-core-v2")

    def test_legacy_policy_remains_explicit_and_unknown_policy_is_refused(self):
        packet = fixture.packet()
        value = fixture.draft_for(packet)
        value["title"] = "FY2027 source outlook"
        with self.assertRaises(r.ResearchValidationError):
            r.validate_draft(value, packet)
        r.validate_draft(value, packet, policy_version="research-core-v1")
        with self.assertRaises(r.ResearchValidationError):
            r.validate_draft(value, packet, policy_version="research-core-unknown")

    def test_immutable_legacy_version_survives_actual_sqlite_close_reopen_and_publication_check(self):
        packet = fixture.packet()
        outcome = r.run_research(packet, provider=fixture.Provider(), limits=r.ExecutionLimits(Decimal("0.01")),
                                 budget=fixture.Budget(), call_id="fictional-legacy-fixture-seed", now=lambda: fixture.START)
        old_raw = fixture.draft_for(packet)
        old_raw["title"] = "FY2027 source outlook"
        old_draft = r.validate_draft(old_raw, packet, policy_version="research-core-v1")
        old_provenance = replace(outcome.version.provenance, policy_version="research-core-v1", raw_output_json=r._json(old_raw))
        old_id = "research:" + r._hash({"packet": packet.fingerprint, "draft": old_draft, "provenance": old_provenance})
        legacy = replace(outcome.version, id=old_id, draft=old_draft, provenance=old_provenance)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/"legacy-fixture.sqlite3"
            with PilotStore(path) as store:
                store.save_version(legacy, storage_basis="Authored synthetic historical-policy regression fixture only.")
            with PilotStore(path, read_only=True) as reopened:
                restored = reopened.get_version(old_id)
                self.assertEqual(restored, legacy)
                self.assertEqual(restored.provenance.policy_version, "research-core-v1")
                self.assertEqual(restored.provenance.raw_output_json.encode(), old_provenance.raw_output_json.encode())
            review = r.ReviewReceipt("synthetic-legacy-review-fixture", old_id, packet.fingerprint,
                "2026-11-18T20:01:00Z", True, True, True, "Synthetic fixture flags only; no actual source or human review.")
            published = r.publish_research(legacy, review, published_at="2026-11-18T20:02:00Z")
            self.assertEqual(published.version, legacy)
            self.assertTrue(published.version.is_demo)  # never a live export fixture


if __name__ == "__main__":
    unittest.main()

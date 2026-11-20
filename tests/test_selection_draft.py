"""Synthetic v2 selection/replay checks; no credentials, network or real review."""
import copy
from dataclasses import replace
from decimal import Decimal
import json
from pathlib import Path
import tempfile
import unittest

from backend import model_provider as m
from backend import research as r
from backend.storage import PilotStore, StorageError
from tests import test_model_provider as provider_fixture
from tests import test_research as fixture


def selection(packet):
    legacy = fixture.draft_for(packet)
    return {"schema": r.SELECTION_SCHEMA_VERSION, "packet_hash": packet.fingerprint,
            "title": legacy["title"], "summary_fact_index": 0,
            "facts": [{"citations": fact["citations"]} for fact in legacy["facts"]],
            "interpretations": legacy["interpretations"], "questions": legacy["questions"]}


def provider(packet, raw):
    response = provider_fixture.response(packet)
    response["output"][1]["content"][0]["text"] = json.dumps(raw, ensure_ascii=False)
    transport = provider_fixture.Transport(response)
    rates = m.RateCard(provider_fixture.MODEL, Decimal(2), Decimal(1), Decimal(8), 100_000)
    return m.OpenAIResearchProvider(provider_fixture.KEY, provider_fixture.MODEL, rates, transport), transport


class SelectionDraftTests(unittest.TestCase):
    def setUp(self):
        self.packet = fixture.packet()

    def run_selection(self, raw=None, packet=None):
        packet = self.packet if packet is None else packet
        raw = selection(packet) if raw is None else raw
        # Explicit historical-v2 callback replay. The current HTTP adapter only
        # accepts indexed v3; do not disguise this fixture as a current call.
        class LegacyReplay:
            identity = r.ProviderIdentity("openai", provider_fixture.MODEL, True)
            def __init__(self): self.calls = []
            def synthesize(self, packet, limits):
                self.calls.append((packet, limits))
                return {"draft": raw if raw.get("schema") == r.SELECTION_SCHEMA_VERSION else {},
                        "usage": {"provider": "openai", "model": provider_fixture.MODEL,
                                  "input_tokens": 1000, "output_tokens": 200, "cost_usd": ".0035"}}
        selected_provider = transport = LegacyReplay()
        budget = fixture.Budget()
        result = r.run_research(packet, provider=selected_provider, limits=r.ExecutionLimits(Decimal(".1")),
                                budget=budget, call_id="synthetic-selection", now=lambda: fixture.START)
        return result, transport, budget

    def test_legacy_independent_fact_text_still_rejects_and_settles_usage(self):
        raw = fixture.draft_for(self.packet)
        raw["facts"][0]["text"] = "Reported revenue reached $12 million."
        before = copy.deepcopy(raw)
        budget = fixture.Budget()
        legacy_provider = fixture.Provider(callback=lambda p, limits: {"draft": raw, "usage": {
            "provider": "unittest-fixture", "model": "synthetic-callback-v1", "input_tokens": 300,
            "output_tokens": 100, "cost_usd": ".005"}})
        result = r.run_research(self.packet, provider=legacy_provider, limits=r.ExecutionLimits(Decimal(".1")),
                                budget=budget, call_id="synthetic-legacy-mismatch", now=lambda: fixture.START)
        self.assertEqual(result.state, "rejected")
        self.assertIsNone(result.version)
        self.assertIn("Fact prose must exactly equal", result.reasons[0])
        self.assertEqual(raw, before)  # no silent repair of rejected legacy prose
        self.assertEqual(legacy_provider.calls, 1)
        self.assertEqual(budget.calls[-1][-1], Decimal(".005"))

    def test_v2_provider_cannot_downgrade_to_legacy_shape_and_usage_stays_settled(self):
        result, transport, budget = self.run_selection(fixture.draft_for(self.packet))
        self.assertEqual(result.state, "rejected")
        self.assertIsNone(result.version)
        self.assertIn("Draft schema", result.reasons[0])
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual(budget.calls[-1][-1], Decimal(".0035"))

    def test_model_selected_first_quote_and_summary_index_supply_exact_reader_fields(self):
        raw = selection(self.packet)
        raw["facts"][0]["citations"].append(fixture.citation(self.packet.evidence[1], fixture.PREVIOUS_QUOTE))
        raw["facts"].append({"citations": [fixture.citation(self.packet.evidence[1], fixture.PREVIOUS_QUOTE)]})
        raw["summary_fact_index"] = 1
        before = copy.deepcopy(raw)
        accepted = r.validate_draft(raw, self.packet)
        self.assertEqual(accepted.facts[0].text, fixture.CURRENT_QUOTE)
        self.assertEqual(accepted.facts[1].text, fixture.PREVIOUS_QUOTE)
        self.assertEqual(accepted.summary, fixture.PREVIOUS_QUOTE)
        self.assertEqual(len(accepted.facts[0].citations), 2)
        self.assertEqual(raw, before)
        self.assertNotIn("text", raw["facts"][0])
        self.assertNotIn("summary", raw)

    def test_quote_bytes_are_preserved_without_whitespace_or_unicode_rewriting(self):
        quote = "Reported revenue\t２０２６\t２０２５\nRevenue\t12\t10 — café\u00a0e\u0301."
        packet = replace(self.packet, evidence=(replace(self.packet.evidence[0], excerpt=quote), self.packet.evidence[1]))
        raw = selection(packet)
        raw.update(title="Source table", interpretations=[], questions=[])
        raw["facts"] = [{"citations": [fixture.citation(packet.evidence[0], quote)]}]
        accepted = r.validate_draft(raw, packet)
        self.assertEqual(accepted.summary.encode(), quote.encode())
        self.assertEqual(accepted.facts[0].text.encode(), quote.encode())

    def test_index_type_bounds_and_closed_selection_shape_fail_without_fallback(self):
        mutations = [lambda x, v=v: x.update(summary_fact_index=v)
                     for v in (-1, 1, 12, True, False, 0.0, "0", None)]
        mutations += [lambda x: x.update(summary=fixture.CURRENT_QUOTE),
                      lambda x: x["facts"][0].update(text=fixture.CURRENT_QUOTE),
                      lambda x: x.update(facts=[]), lambda x: x.update(facts=x["facts"] * 13),
                      lambda x: x["facts"][0].update(citations=[]),
                      lambda x: x["facts"][0].update(citations=None),
                      lambda x: x["facts"][0].update(citations=[None]),
                      lambda x: x["facts"][0].update(citations=[{}]),
                      lambda x: x.update(packet_hash="wrong"),
                      lambda x: x.update(schema="extractive-draft-unknown")]
        for mutate in mutations:
            raw = selection(self.packet)
            mutate(raw)
            with self.subTest(raw=raw), self.assertRaises(r.ResearchValidationError):
                r.validate_draft(raw, self.packet)

    def test_quotes_versions_and_citation_structure_remain_strict(self):
        for field, value in (("quote", "Revenue was $13 million."), ("quote", fixture.CURRENT_QUOTE + "\u00a0"),
                             ("quote", ""), ("quote", None), ("source_version", self.packet.evidence[1].source_version),
                             ("evidence_id", "unknown"), ("extra", "not allowed")):
            raw = selection(self.packet)
            raw["facts"][0]["citations"][0][field] = value
            with self.subTest(field=field, value=value), self.assertRaises(r.ResearchValidationError):
                r.validate_draft(raw, self.packet)
        raw = selection(self.packet)
        raw["facts"][0]["citations"] *= 2
        with self.assertRaises(r.ResearchValidationError):
            r.validate_draft(raw, self.packet)
        raw = selection(self.packet)
        raw["facts"][0]["citations"][0]["quote"] = "Revenue was $13 million."
        result, transport, budget = self.run_selection(raw)
        self.assertEqual(result.state, "rejected")
        self.assertIsNone(result.version)
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual(budget.calls[-1][-1], Decimal(".0035"))

    def test_v2_requires_new_policy_and_preserves_existing_narrative_number_guard(self):
        raw = selection(self.packet)
        for policy in (r.LEGACY_POLICY_VERSION, r.NUMERIC_POLICY_VERSION):
            with self.subTest(policy=policy), self.assertRaises(r.ResearchValidationError):
                r.validate_draft(raw, self.packet, policy_version=policy)
        for field in ("title", "interpretations", "questions"):
            raw = selection(self.packet)
            if field == "title":
                raw[field] = "FY2027 source outlook"
            elif field == "interpretations":
                raw[field][0]["text"] = "FY2027 may support demand."
            else:
                raw[field] = ["Could FY2027 support demand?"]
            with self.subTest(field=field), self.assertRaises(r.ResearchValidationError):
                r.validate_draft(raw, self.packet)

    def test_current_provider_requests_closed_indices_and_refuses_v2_downgrade(self):
        configured, transport = provider(self.packet, selection(self.packet))
        result = configured.synthesize(self.packet, r.ExecutionLimits(Decimal(".1")))
        self.assertEqual(result["draft"], {})
        self.assertEqual(result["usage"]["cost_usd"], "0.0035")
        body = json.loads(transport.calls[0][0])
        schema = body["text"]["format"]["schema"]
        self.assertTrue(body["text"]["format"]["strict"])
        self.assertEqual(schema["type"], "object")
        self.assertEqual(schema["properties"]["schema"]["enum"], [r.INDEXED_SCHEMA_VERSION])
        self.assertNotIn("summary", schema["properties"])
        self.assertEqual(schema["properties"]["summary_fact_index"],
                         {"type": "integer", "minimum": 0, "maximum": min(3, len(self.packet.evidence))-1})
        fact = schema["properties"]["facts"]["items"]
        self.assertEqual(set(fact["properties"]), {"citations"})
        branches = fact["properties"]["citations"]["items"]["anyOf"]
        self.assertEqual([(b["properties"]["evidence_id"]["enum"][0], b["properties"]["source_version"]["enum"][0])
                          for b in branches], [(e.id, e.source_version) for e in self.packet.evidence])
        def check_closed(node):
            if isinstance(node, dict):
                if node.get("type") == "object":
                    self.assertFalse(node["additionalProperties"])
                    self.assertEqual(set(node["required"]), set(node["properties"]))
                self.assertFalse(set(node) & {"allOf", "not", "if", "then", "else"})
                for value in node.values(): check_closed(value)
            elif isinstance(node, list):
                for value in node: check_closed(value)
        check_closed(schema)
        self.assertEqual(json.loads(body["input"])["schema"], r.INDEXED_SCHEMA_VERSION)
        self.assertIn("summary_fact_index", body["instructions"])
        self.assertEqual(body["tools"], [])
        self.assertEqual(body["truncation"], "disabled")

    def test_v2_explicit_callback_raw_provenance_reopens_and_requires_separate_review(self):
        raw = selection(self.packet)
        result, transport, budget = self.run_selection(raw)
        self.assertEqual(result.state, "review_required")
        version = result.version
        self.assertEqual(version.provenance.policy_version, r.POLICY_VERSION)
        self.assertEqual(json.loads(version.provenance.raw_output_json), raw)
        self.assertNotIn("summary", json.loads(version.provenance.raw_output_json))
        self.assertTrue(version.provenance.is_test)
        self.assertEqual(version.provenance.provider, "openai")
        self.assertEqual(version.provenance.measured_cost_usd, Decimal(".0035"))
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual([entry[0] for entry in budget.calls], ["reserve", "settle"])
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "synthetic-selection.sqlite3"
            with PilotStore(path) as store:
                store.save_version(version, storage_basis="Authored synthetic test source and response only.")
                self.assertEqual(store.list_published(self.packet.company_id, at="2026-11-18T20:02:00Z"), ())
            with PilotStore(path, read_only=True) as reopened:
                self.assertEqual(reopened.get_version(version.id), version)
                self.assertEqual(reopened.get_version(version.id).provenance.raw_output_json, version.provenance.raw_output_json)
            review = r.ReviewReceipt("synthetic-review-fixture", version.id, self.packet.fingerprint,
                "2026-11-18T20:01:00Z", True, True, True,
                "Synthetic fixture flags only; no actual source or human review.")
            publication = r.publish_research(version, review, published_at="2026-11-18T20:02:00Z")
            self.assertTrue(publication.version.is_demo)
            tampered = replace(version, draft=replace(version.draft, summary="Rewritten deterministic prose."))
            with self.assertRaises(r.ResearchValidationError):
                r.publish_research(tampered, review, published_at="2026-11-18T20:02:00Z")
            with PilotStore(path) as store, self.assertRaises(StorageError):
                store.save_version(tampered, storage_basis="Authored synthetic test source and response only.")

    def test_private_v2_generation_does_not_gain_display_permission(self):
        packet = replace(self.packet, evidence=tuple(replace(e, permissions=r.SourcePermissions(
            "Synthetic private-processing-only fixture.", True, False, False)) for e in self.packet.evidence))
        result, _, _ = self.run_selection(packet=packet)
        self.assertEqual(result.state, "review_required")
        version = result.version
        review = r.ReviewReceipt("synthetic-review-fixture", version.id, packet.fingerprint,
            "2026-11-18T20:01:00Z", True, True, True, "Synthetic flags; no actual source review.")
        with self.assertRaisesRegex(r.ResearchValidationError, "Source display permission"):
            r.publish_research(version, review, published_at="2026-11-18T20:02:00Z")

    def test_v1_raw_outputs_and_both_legacy_policies_replay_unchanged(self):
        seed, _, _ = self.run_selection()
        raw = fixture.draft_for(self.packet)
        old_numeric_gap = copy.deepcopy(raw)
        old_numeric_gap["title"] = "FY2027 source outlook"
        r.validate_draft(old_numeric_gap, self.packet, policy_version=r.LEGACY_POLICY_VERSION)
        with self.assertRaises(r.ResearchValidationError):
            r.validate_draft(old_numeric_gap, self.packet, policy_version=r.NUMERIC_POLICY_VERSION)
        for policy in (r.LEGACY_POLICY_VERSION, r.NUMERIC_POLICY_VERSION, r.SELECTION_POLICY_VERSION):
            with self.subTest(policy=policy), tempfile.TemporaryDirectory() as directory:
                raw = selection(self.packet) if policy == r.SELECTION_POLICY_VERSION else fixture.draft_for(self.packet)
                draft = r.validate_draft(raw, self.packet, policy_version=policy)
                provenance = replace(seed.version.provenance, policy_version=policy, raw_output_json=r._json(raw))
                version_id = "research:" + r._hash({"packet": self.packet.fingerprint, "draft": draft, "provenance": provenance})
                legacy = replace(seed.version, id=version_id, draft=draft, provenance=provenance)
                path = Path(directory) / "synthetic-legacy.sqlite3"
                with PilotStore(path) as store:
                    store.save_version(legacy, storage_basis="Synthetic historical-schema replay only.")
                with PilotStore(path, read_only=True) as reopened:
                    restored = reopened.get_version(version_id)
                    self.assertEqual(restored, legacy)
                    self.assertEqual(restored.provenance.raw_output_json, provenance.raw_output_json)
                review = r.ReviewReceipt("synthetic-legacy-review", version_id, self.packet.fingerprint,
                    "2026-11-18T20:01:00Z", True, True, True, "Synthetic flags; no actual human review.")
                self.assertEqual(r.publish_research(restored, review, published_at="2026-11-18T20:02:00Z").version, legacy)


if __name__ == "__main__":
    unittest.main()

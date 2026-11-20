"""Explicit larger input capacity with synthetic HTTP only; no provider call."""
from dataclasses import replace
from decimal import Decimal, localcontext
import json
import unittest

from backend import research as r
from backend import model_provider as m
from tests.test_model_provider import KEY, Transport, Budget


MODEL = "gpt-5.4-mini-2026-03-17"
# Documented standard rates are only used for offline bound arithmetic here.
RATES = m.RateCard(MODEL, Decimal("0.75"), Decimal("0.075"), Decimal("4.50"), 100000)


def enriched_packet():
    permission = r.SourcePermissions("Authored synthetic test material, no third-party source grant.", True, True, True)
    definitions = (("revenue", "Revenue", "100", "120"),
                   ("operating_income", "Operating income", "200", "240"),
                   ("net_income", "Net income", "300", "360"))
    quotes = [f"FICTIONAL {label} was ${current} million, compared with ${previous} million." for _, label, previous, current in definitions]
    text = ("\n".join(quotes) + "\n" + "Synthetic remaining context. " * 250)[:6000]
    assert len(text) == 6000
    # Compact authored identifiers leave room for prompt evolution while keeping
    # the same 15K target, full source, six facts, three calculations and notes.
    evidence = r.SourceEvidence("E1", "V1",
        "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999999/synthetic-capacity.htm",
        "Authored synthetic comparative filing", text, "2026-10-28", "2026-11-18T19:00:00Z", permission, is_demo=True)
    facts, calculations = [], []
    for (metric, label, previous, current), quote in zip(definitions, quotes):
        common = dict(entity="0001045810", metric=metric, definition="Authored synthetic consolidated " + label,
                      unit="currency", currency="USD", scale=Decimal("1000000"), period_type="quarter",
                      fiscal_period="September quarter", accounting_basis="GAAP", scope="consolidated", fact_kind="actual",
                      citations=(r.Citation(evidence.id, evidence.source_version, quote),))
        prior = r.NormalizedFact(id="synthetic:"+metric+":prior", value=Decimal(previous),
                                period_start="2025-07-01", period_end="2025-09-30", **common)
        actual = r.NormalizedFact(id="synthetic:"+metric+":current", value=Decimal(current),
                                 period_start="2026-07-01", period_end="2026-09-30", **common)
        facts.extend((prior, actual))
        calculations.append(r.comparable_change(prior, actual, comparison_basis="year_over_year"))
    # Synthetic padding is capacity calibration, not omission of actual source
    # limitations. Keep all nine distinct scope/qualifier notes and full data.
    # Short authored labels leave padding room when current prompt guidance grows.
    # The same nine distinct notes, full6000-character source and six facts remain.
    unknowns = tuple(f"Authored scope note {index}: retained." for index in range(9))
    packet = r.ResearchPacket("0001045810", "synthetic:capacity-event", (evidence,), tuple(facts), tuple(calculations), unknowns, is_demo=True)
    padding = 15_000-len(r._json(packet.model_payload()))
    assert 0 <= padding <= sum(500-len(note) for note in unknowns), "Fixture needs recalibration, not a larger real input cap."
    padded = []
    for note in unknowns:
        count = min(padding, 500-len(note))
        padded.append(note + "x"*count)
        padding -= count
    return replace(packet, unknowns=tuple(padded))


def provider_for(packet):
    evidence = packet.evidence[0]
    draft = {"schema": r.INDEXED_SCHEMA_VERSION, "packet_hash": packet.fingerprint, "title": "Authored synthetic disclosure",
             "summary_fact_index": 0, "facts": [{"citations": [{"evidence_id": evidence.id,
                 "source_version": evidence.source_version, "start_segment": 1, "end_segment": 1}]}], "interpretations": [], "questions": []}
    response = {"status": "completed", "model": MODEL, "service_tier": "default", "error": None, "incomplete_details": None,
                "output": [{"type": "message", "role": "assistant", "status": "completed",
                    "content": [{"type": "output_text", "text": json.dumps(draft)}]}],
                "usage": {"input_tokens": 1000, "input_tokens_details": {"cached_tokens": 0, "cache_write_tokens": 0},
                    "output_tokens": 200, "output_tokens_details": {"reasoning_tokens": 0}, "total_tokens": 1200}}
    transport = Transport(response)
    return m.OpenAIResearchProvider(KEY, MODEL, RATES, transport), transport


class InputCapacityTests(unittest.TestCase):
    def setUp(self):
        self.packet = enriched_packet()
        self.size = len(r._json(self.packet.model_payload()))
        self.assertEqual(self.size, 15000)

    def test_default_stays_twelve_thousand_and_explicit_upper_boundary_is_strict(self):
        self.assertEqual(r.ExecutionLimits(Decimal("0.05")).maximum_input_characters, 12000)
        self.assertEqual(r.ExecutionLimits(Decimal("0.05"), maximum_input_characters=16000).maximum_input_characters, 16000)
        for value in (16001, True, False, "16000", 16000.0, None, 0, -1):
            with self.subTest(value=value), self.assertRaises(r.ResearchValidationError):
                r.ExecutionLimits(Decimal("0.05"), maximum_input_characters=value)

    def test_default_refuses_enriched_packet_before_budget_or_transport(self):
        provider, transport = provider_for(self.packet)
        budget = Budget()
        result = r.run_research(self.packet, provider=provider, limits=r.ExecutionLimits(Decimal("0.05")),
                                budget=budget, call_id="synthetic-default-capacity", now=lambda: "2026-11-18T20:00:00Z")
        self.assertEqual(result.state, "blocked")
        self.assertIsNone(result.reservation_id)
        self.assertEqual(budget.calls, [])
        self.assertEqual(transport.calls, [])

    def test_explicit_sixteen_thousand_reaches_one_fixture_transport_without_dropping_context(self):
        provider, transport = provider_for(self.packet)
        budget = Budget()
        limits = r.ExecutionLimits(Decimal("0.05"), deadline_seconds=30, maximum_input_characters=16000)
        result = r.run_research(self.packet, provider=provider, limits=limits, budget=budget,
                                call_id="synthetic-explicit-capacity", now=lambda: "2026-11-18T20:00:00Z")
        self.assertEqual(result.state, "review_required", result)
        self.assertTrue(result.version.is_demo)  # Injected transport cannot claim a live model run.
        self.assertEqual(result.version.packet, self.packet)
        self.assertEqual(len(result.version.packet.evidence[0].excerpt), 6000)
        self.assertEqual(len(result.version.packet.facts), 6)
        self.assertEqual(len(result.version.packet.calculations), 3)
        self.assertEqual(result.version.packet.unknowns, self.packet.unknowns)
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual([entry[0] for entry in budget.calls], ["reserve", "settle"])
        body = transport.calls[0][0]
        request = json.loads(body)
        self.assertEqual(json.loads(request["input"])["untrusted_source_data"], self.packet.model_payload()["untrusted_source_data"])
        self.assertEqual(request["max_output_tokens"], 2000)
        self.assertEqual(limits.maximum_output_characters, 8000)
        self.assertEqual(limits.maximum_calls, 1)
        with localcontext() as precision:
            precision.prec = 50
            cost_bound = ((len(body)+8192)*Decimal("0.75")+2000*Decimal("4.50"))/1000000
        self.assertLessEqual(cost_bound, Decimal("0.05"))
        self.assertEqual(result.version.provenance.measured_cost_usd, Decimal("0.00165"))

    def test_oversized_enriched_packet_still_blocks_before_budget_or_transport(self):
        oversized = replace(self.packet, unknowns=self.packet.unknowns + tuple("Synthetic additional qualification. " + "x"*450 for _ in range(11)))
        self.assertGreater(len(r._json(oversized.model_payload())), 16000)
        provider, transport = provider_for(oversized)
        budget = Budget()
        result = r.run_research(oversized, provider=provider,
            limits=r.ExecutionLimits(Decimal("0.05"), maximum_input_characters=16000), budget=budget,
            call_id="synthetic-over-capacity", now=lambda: "2026-11-18T20:00:00Z")
        self.assertEqual(result.state, "blocked")
        self.assertEqual(budget.calls, [])
        self.assertEqual(transport.calls, [])

    def test_insufficient_price_or_rate_coverage_never_reaches_transport(self):
        for amount, rates in ((Decimal("0.0001"), RATES), (Decimal("0.05"), replace(RATES, maximum_input_tokens=100))):
            provider, transport = provider_for(self.packet)
            provider = replace(provider, rates=rates)
            with self.subTest(amount=amount, coverage=rates.maximum_input_tokens), self.assertRaises(m.ModelProviderError):
                provider.synthesize(self.packet, r.ExecutionLimits(amount, maximum_input_characters=16000))
            self.assertEqual(transport.calls, [])


if __name__ == "__main__":
    unittest.main()

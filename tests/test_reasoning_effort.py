"""Explicit reasoning controls with synthetic HTTP/config only; no paid calls."""
from dataclasses import replace
from decimal import Decimal, localcontext
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from backend import generate_research as g
from backend import model_provider as m
from backend import research as r
from backend.storage import PilotStore
from tests import test_generate_research as generation
from tests import test_model_provider as fixture


class ReasoningEffortTests(unittest.TestCase):
    def setUp(self):
        self.packet = fixture.packet()
        # Arbitrary offline fixture rates, not a live price assertion.
        self.rates = m.RateCard(fixture.MODEL, Decimal('.75'), Decimal('.075'), Decimal('4.5'), 100_000)
        self.limits = r.ExecutionLimits(Decimal('.05'), maximum_output_tokens=4000)

    def provider(self, effort=None, response=None):
        transport = fixture.Transport(fixture.response(self.packet) if response is None else response)
        # Positional fourth argument must continue to mean injected transport.
        return m.OpenAIResearchProvider(fixture.KEY, fixture.MODEL, self.rates, transport,
                                        reasoning_effort=effort), transport

    def test_omission_preserves_exact_legacy_request_bytes_and_defaults(self):
        provider, transport = self.provider()
        provider.synthesize(self.packet, self.limits)
        payload = self.packet.model_payload()
        text = json.dumps({key: value for key, value in payload.items() if key != 'system_instructions'},
                          ensure_ascii=False, allow_nan=False, separators=(',', ':'))
        old_request = {'model': fixture.MODEL, 'instructions': payload['system_instructions'], 'input': text,
            'text': {'format': {'type': 'json_schema', 'name': 'research_draft', 'strict': True, 'schema': m._schema(self.packet)}},
            'max_output_tokens': 4000, 'store': False, 'stream': False, 'background': False,
            'tools': [], 'tool_choice': 'none', 'truncation': 'disabled', 'service_tier': 'default'}
        self.assertEqual(transport.calls[0][0], json.dumps(old_request, ensure_ascii=False, allow_nan=False, separators=(',', ':')).encode())
        self.assertNotIn('reasoning', json.loads(transport.calls[0][0]))
        self.assertTrue(provider.identity.is_test)
        legacy = g.parse_config(generation.config_value())
        self.assertIsNone(legacy.reasoning_effort)
        self.assertEqual(legacy.execution.maximum_output_tokens, 2000)
        self.assertEqual(legacy.execution.maximum_output_characters, 8000)
        self.assertEqual(legacy.execution.maximum_input_characters, 12000)
        self.assertEqual(legacy.execution.maximum_calls, 1)

    def test_each_allowed_explicit_effort_reaches_actual_request_body(self):
        for effort in ('none', 'low', 'medium'):
            with self.subTest(effort=effort):
                config = g.parse_config(generation.config_value() | {'reasoning_effort': effort})
                self.assertEqual(config.reasoning_effort, effort)
                provider, transport = self.provider(effort)
                provider.synthesize(self.packet, self.limits)
                body = json.loads(transport.calls[0][0])
                self.assertEqual(body['reasoning'], {'effort': effort})
                self.assertEqual(body['max_output_tokens'], 4000)
                self.assertEqual(len(transport.calls), 1)
                self.assertEqual(provider.identity, r.ProviderIdentity('openai', fixture.MODEL, True))

    def test_invalid_explicit_config_values_and_provider_settings_fail_without_transport(self):
        for value in (None, 'high', 'xhigh', 'minimal', 'LOW', '', True, 0, [], {}):
            with self.subTest(config=value), self.assertRaises((g.GenerationError, ValueError)):
                g.parse_config(generation.config_value() | {'reasoning_effort': value})
            if value is not None:  # internal None represents omission, not JSON null
                transport = Mock()
                with self.subTest(provider=value), self.assertRaises(m.ModelProviderError):
                    m.OpenAIResearchProvider(fixture.KEY, fixture.MODEL, self.rates, transport, reasoning_effort=value)
                transport.assert_not_called()

    def test_injected_effort_mismatch_blocks_before_source_budget_or_storage(self):
        for configured, injected in (('low', None), ('none', None), ('medium', 'low'), (None, 'low')):
            config = replace(g.parse_config(generation.config_value()), reasoning_effort=configured)
            provider = generation.Provider()
            if injected is not None:
                provider.reasoning_effort = injected
            metadata, documents, budget, store = Mock(), Mock(), Mock(), Mock()
            result = g.generate(config, metadata_service=metadata, document_client=documents,
                                provider=provider, budget=budget, store=store, now=lambda: generation.NOW)
            self.assertEqual(result.state, 'blocked')
            self.assertIn('reasoning effort', result.reasons[0])
            self.assertEqual(provider.calls, 0)
            for dependency in (metadata, documents, budget, store):
                self.assertEqual(dependency.mock_calls, [])

    def test_cli_constructs_provider_with_keyword_effort_without_a_model_call(self):
        value = generation.config_value() | {'reasoning_effort': 'low'}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config, database, cost = root/'config.json', root/'research.sqlite3', root/'cost.sqlite3'
            config.write_text(json.dumps(value))
            with PilotStore(database):
                pass
            out, err = io.StringIO(), io.StringIO()
            with (patch.object(g, 'OpenAIResearchProvider') as factory,
                  patch.object(g, 'generate', return_value=g.GenerationOutcome('blocked')),
                  patch.object(g, 'PilotBudgetLedger')):
                status = g.main(['--config', str(config), '--research-db', str(database), '--cost-db', str(cost), '--execute'],
                    out=out, err=err, environment={'SEC_USER_AGENT': 'Offline fixture fixture@unit.invalid', 'OPENAI_API_KEY': fixture.KEY})
            self.assertEqual(status, 1)  # injected blocked outcome; no execution
            self.assertEqual(factory.call_args.kwargs, {'reasoning_effort': 'low'})
            self.assertEqual(err.getvalue(), '')
            self.assertNotIn(fixture.KEY, out.getvalue())

    def test_four_thousand_output_is_inclusive_of_reasoning_and_billed_once(self):
        response = fixture.response(self.packet)
        response['usage'].update(output_tokens=4000, total_tokens=5000, output_tokens_details={'reasoning_tokens': 3500})
        provider, transport = self.provider('low', response)
        budget = fixture.Budget()
        result = r.run_research(self.packet, provider=provider, limits=self.limits, budget=budget,
                                call_id='synthetic-low-inclusive', now=lambda: '2026-11-18T20:00:00Z')
        self.assertEqual(result.state, 'review_required')
        self.assertEqual(result.version.provenance.output_tokens, 4000)
        self.assertEqual(result.version.provenance.measured_cost_usd, Decimal('.0186825'))
        self.assertEqual(budget.calls[-1], ('settle', Decimal('.0186825')))
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual(json.loads(transport.calls[0][0])['max_output_tokens'], 4000)

    def test_exceeded_or_unreconciled_reasoning_usage_keeps_existing_rejection_accounting(self):
        for total_out, reasoning in ((4001, 3500), (4000, 4001)):
            response = fixture.response(self.packet)
            response['usage'].update(output_tokens=total_out, total_tokens=1000+total_out,
                                     output_tokens_details={'reasoning_tokens': reasoning})
            provider, transport = self.provider('medium', response)
            budget = fixture.Budget()
            result = r.run_research(self.packet, provider=provider, limits=self.limits, budget=budget,
                                    call_id='synthetic-effort-bound', now=lambda: '2026-11-18T20:00:00Z')
            self.assertEqual(result.state, 'rejected' if total_out == 4001 else 'failed')
            self.assertIsNone(result.version)
            self.assertEqual(budget.calls[-1][0], 'settle' if total_out == 4001 else 'unknown')
            self.assertEqual(len(transport.calls), 1)

    def test_incomplete_reasoning_response_settles_inclusive_usage_without_retry(self):
        response = fixture.response(self.packet)
        response.update(status='incomplete', incomplete_details={'reason': 'max_output_tokens'})
        response['usage'].update(output_tokens=4000, total_tokens=5000,
                                 output_tokens_details={'reasoning_tokens': 3500})
        provider, transport = self.provider('low', response)
        budget = fixture.Budget()
        result = r.run_research(self.packet, provider=provider, limits=self.limits, budget=budget,
                                call_id='synthetic-effort-incomplete', now=lambda: '2026-11-18T20:00:00Z')
        self.assertEqual(result.state, 'rejected')
        self.assertIsNone(result.version)
        self.assertEqual(budget.calls[-1], ('settle', Decimal('.0186825')))
        self.assertEqual(len(transport.calls), 1)

    def test_explicit_effort_bytes_and_four_thousand_tokens_are_in_price_preflight(self):
        provider, transport = self.provider('low')
        provider.synthesize(self.packet, self.limits)
        body = transport.calls[0][0]
        with localcontext() as context:
            context.prec = 100
            exact = ((len(body)+8192)*Decimal('.75')+4000*Decimal('4.5'))/1_000_000
            insufficient = exact - Decimal('.000000000001')
        transport.calls.clear()
        with self.assertRaises(m.ModelProviderError):
            provider.synthesize(self.packet, replace(self.limits, maximum_cost_usd=insufficient))
        self.assertEqual(transport.calls, [])


if __name__ == '__main__':
    unittest.main()

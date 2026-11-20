"""New-inference context guards; authored sources/HTTP only, no actual model."""
from copy import deepcopy
from dataclasses import replace
from decimal import Decimal
import json
from pathlib import Path
import tempfile
import unittest

from backend import model_provider as m, research as r
from backend.budget import PilotBudgetLedger
from backend.owner_api import DatabaseOwnerReader, OwnerResearchService
from backend.source_segments import catalog_for
from backend.storage import PilotStore
from tests import test_indexed_selection as selection, test_model_provider as http
from tests import test_owner_api as owner


NOW = "2026-11-18T20:00:00Z"
START, END = "2026-11-18T00:00:00Z", "2026-11-19T00:00:00Z"
RATES = m.RateCard(http.MODEL, Decimal(2), Decimal(1), Decimal(8), 100_000)


def packet(text):
    # Existing fixture supplies a fictional issuer-bound SEC URL and false
    # display flags, not actual source rights or a real publication review.
    original = owner.fixture(comparison=False).packet
    source = replace(original.evidence[0], excerpt=text)
    return r.ResearchPacket(original.company_id, original.event_id, (source,))


def adapter(p, raw):
    payload = http.response(p)
    payload["output"][1]["content"][0]["text"] = json.dumps(raw)
    transport = http.Transport(payload)
    return m.OpenAIResearchProvider(http.KEY, http.MODEL, RATES, transport), transport


class GenerationContextTests(unittest.TestCase):
    def setUp(self):
        self.p = packet("Quarterly statements; USD millions; three months ended.\n"
                        + "項目\t１２３\t" * 155
                        + "\nManagement says primarily related to temporary marks, not a sole cause.")
        self.assertLessEqual(len(self.p.evidence[0].excerpt), 2000)
        self.assertGreater(len(self.p.evidence[0].excerpt.encode()), 2000)
        self.last = len(catalog_for(self.p.evidence[0]).segments)
        self.assertGreater(self.last, 1)

    def test_short_multisegment_unicode_schema_pins_complete_source_and_positive_keeps_bytes(self):
        raw = selection.indexed(self.p, first=1, last=self.last)
        provider, transport = adapter(self.p, raw)
        result = r.run_research(self.p, provider=provider, limits=r.ExecutionLimits(Decimal('.1')),
                                budget=http.Budget(), call_id='authored-whole', now=lambda: NOW)
        self.assertEqual(result.state, 'review_required', result)
        self.assertEqual(result.version.draft.summary.encode(), self.p.evidence[0].excerpt.encode())
        self.assertEqual(json.loads(result.version.provenance.raw_output_json), raw)
        body = json.loads(transport.calls[0][0])
        schema = body['text']['format']['schema']
        for field in ('facts', 'interpretations'):
            branch = schema['properties'][field]['items']['properties']['citations']['items']['anyOf'][0]
            self.assertEqual(branch['properties']['start_segment'], {'type':'integer', 'enum':[1]})
            self.assertEqual(branch['properties']['end_segment'], {'type':'integer', 'enum':[self.last]})
        self.assertIn('one focused fact per distinct source', body['instructions'])
        self.assertIn('qualified AI synthesis', body['instructions'])
        self.assertEqual(len(transport.calls), 1)

    def test_partial_or_altered_new_response_settles_confirmed_usage_without_retry_or_repair(self):
        whole = selection.indexed(self.p, first=1, last=self.last)
        mutations = [lambda raw: raw['facts'][0]['citations'][0].update(start_segment=2),
                     lambda raw: raw['facts'][0]['citations'][0].update(end_segment=self.last-1),
                     lambda raw: raw['facts'][0]['citations'][0].update(start_segment=True),
                     lambda raw: raw['facts'][0]['citations'][0].update(evidence_id='not-this-source'),
                     lambda raw: raw['facts'][0]['citations'][0].update(source_version='not-this-version')]
        # Facts and interpretations each have their own range checks.
        partial_interpretation = deepcopy(whole)
        partial_interpretation['interpretations'] = [{
            'text':'Operating performance may reflect temporary marks.',
            'qualifier':'Possible interpretation, not a forecast.',
            'citations':[selection.citation(self.p.evidence[0], 2, self.last)]}]
        raw_values = []
        for mutate in mutations:
            raw = deepcopy(whole); mutate(raw); raw_values.append(raw)
        raw_values.append(partial_interpretation)
        with tempfile.TemporaryDirectory() as directory:
            with PilotBudgetLedger(Path(directory)/'cost.sqlite3', period_start=START, period_end=END,
                                   cap_usd=Decimal(1), now=lambda: NOW) as ledger:
                for index, raw in enumerate(raw_values):
                    with self.subTest(case=index):
                        before = deepcopy(raw)
                        provider, transport = adapter(self.p, raw)
                        result = r.run_research(self.p, provider=provider, limits=r.ExecutionLimits(Decimal('.1')),
                            budget=ledger, call_id=f'authored-partial-{index}', now=lambda: NOW)
                        self.assertEqual(result.state, 'rejected', result)
                        self.assertIsNone(result.version)
                        self.assertEqual(len(transport.calls), 1)
                        self.assertEqual(raw, before)
                        row = ledger.connection.execute('SELECT state,actual FROM reservations WHERE id=?',
                                                        (result.reservation_id,)).fetchone()
                        self.assertEqual(row, ('settled', '0.0035'))
                self.assertEqual(ledger.snapshot()['committed_usd'], Decimal('.0035')*len(raw_values))

    def test_exact_two_thousand_boundary_is_whole_but_longer_source_keeps_range_selection(self):
        for length in (2000, 2001):
            header = 'Authored heading and source.\n'
            p = packet(header + 'x'*(length-len(header)))
            self.assertEqual(len(p.evidence[0].excerpt), length)
            last = len(catalog_for(p.evidence[0]).segments)
            raw = selection.indexed(p, last=last if length==2000 else 1)
            provider, transport = adapter(p, raw)
            result = r.run_research(p, provider=provider, limits=r.ExecutionLimits(Decimal('.1')),
                                    budget=http.Budget(), call_id=f'authored-boundary-{length}', now=lambda: NOW)
            self.assertEqual(result.state, 'review_required', result)
            schema = json.loads(transport.calls[0][0])['text']['format']['schema']
            props = schema['properties']['facts']['items']['properties']['citations']['items']['anyOf'][0]['properties']
            if length == 2000:
                self.assertEqual(props['end_segment']['enum'], [last])
            else:
                self.assertEqual(props['start_segment'], {'type':'integer', 'minimum':1, 'maximum':last})
                self.assertEqual(props['end_segment'], {'type':'integer', 'minimum':1, 'maximum':last})
                self.assertLess(len(result.version.draft.summary), length)

    def test_preexisting_partial_v4_draft_reopens_with_same_identity_and_original_quotation(self):
        raw = selection.indexed(self.p, first=2, last=self.last)
        provider = r.CallbackProvider(r.ProviderIdentity('authored-replay', 'fictional-model', False),
            lambda p, limits: {'draft':raw, 'usage':{'provider':'authored-replay', 'model':'fictional-model',
                'input_tokens':100, 'output_tokens':100, 'cost_usd':'.005'}})
        result = r.run_research(self.p, provider=provider, limits=r.ExecutionLimits(Decimal('.1')),
                                budget=http.Budget(), call_id='historical-authored-v4', now=lambda: NOW)
        self.assertEqual(result.state, 'review_required', result)
        version = result.version
        original_quote = version.draft.summary
        self.assertNotEqual(original_quote, self.p.evidence[0].excerpt)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/'research.sqlite3'
            with PilotStore(path) as store:
                store.save_version(version, storage_basis=owner.BASIS)
            with PilotStore(path, read_only=True) as store:
                self.assertEqual(store.get_version(version.id), version)
            service = OwnerResearchService(DatabaseOwnerReader(path), owner_inspection=True, now=lambda:NOW)
            dto = service.draft('NVDA', version.id)
            self.assertEqual(dto['draft']['summary'].encode(), original_quote.encode())
            self.assertEqual(dto['version_id'], version.id)
            self.assertEqual(dto['provenance']['policy_version'], 'research-core-v4')
            self.assertEqual(dto['publication_status'], 'unpublished')
            self.assertFalse(dto['sources'][0]['permissions']['excerpt_display'])


if __name__ == '__main__':
    unittest.main()

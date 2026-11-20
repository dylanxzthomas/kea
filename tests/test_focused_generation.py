"""Authored new-inference shape and historical replay, never a real model."""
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
from tests import test_generation_context as context, test_indexed_selection as selection
from tests import test_model_provider as http, test_owner_api as owner


def packet(count=2):
    initial=context.packet('Authored annual statement; USD millions; fiscal period.\n'
        + 'Sales increased while expense-to-sales ratio also increased. '*7)
    sources=tuple(replace(initial.evidence[0],id=f'authored:source:{index}',source_version=f'authored:version:{index}',
        excerpt=f'Authored context {index}.\n'+initial.evidence[0].excerpt) for index in range(count))
    return r.ResearchPacket(initial.company_id,initial.event_id,sources)


def whole(source):
    return selection.citation(source,1,len(catalog_for(source).segments))


def focused(p):
    raw=selection.indexed(p)
    raw['facts']=[{'citations':[whole(source)]} for source in p.evidence[:3]]
    raw['interpretations']=[{'text':'For the annual period, the earnings contrast may reflect different cost movements.',
        'qualifier':'Possible interpretation, not a forecast.',
        'citations':[whole(source) for source in p.evidence[:2]]}]
    raw['questions']=['What undisclosed business driver explains the spending change?']
    return raw


class FocusedGenerationTests(unittest.TestCase):
    def test_new_schema_bounds_facts_by_actual_sources_and_allows_one_main_analysis_and_gap(self):
        for count in (1,2,3,4):
            with self.subTest(sources=count):
                p=packet(count);raw=focused(p)
                provider,transport=context.adapter(p,raw)
                result=r.run_research(p,provider=provider,limits=r.ExecutionLimits(Decimal('.1')),
                    budget=http.Budget(),call_id=f'authored-focused-{count}',now=lambda:context.NOW)
                self.assertEqual(result.state,'review_required',result)
                self.assertEqual(len(result.version.draft.facts),min(3,count))
                self.assertEqual(len(result.version.draft.interpretations),1)
                self.assertEqual(len(result.version.draft.questions),1)
                schema=json.loads(transport.calls[0][0])['text']['format']['schema']['properties']
                self.assertEqual(schema['facts']['maxItems'],min(3,count))
                self.assertEqual(schema['facts']['items']['properties']['citations']['maxItems'],1)
                self.assertEqual(schema['summary_fact_index']['maximum'],min(3,count)-1)
                self.assertEqual(schema['interpretations']['maxItems'],1)
                self.assertEqual(schema['questions']['maxItems'],1)
                self.assertEqual(schema['interpretations']['items']['properties']['text']['pattern'],'^[^0-9]* may [^0-9]*$')

    def test_extraneous_points_duplicate_fact_sources_or_nonmatching_analysis_settle_then_reject(self):
        p=packet();base=focused(p)
        mutations=[lambda raw:raw['interpretations'].append(deepcopy(raw['interpretations'][0])),
                   lambda raw:raw['questions'].append('What other unsupported gap remains?'),
                   lambda raw:raw['facts'].append(deepcopy(raw['facts'][0])),
                   lambda raw:raw['facts'][0]['citations'].append(whole(p.evidence[1])),
                   lambda raw:raw['facts'][1].update(citations=[whole(p.evidence[0]),whole(p.evidence[1])]),
                   lambda raw:raw['interpretations'][0].update(text='The annual contrast could reflect spending changes.'),
                   lambda raw:raw['interpretations'][0].update(text='The annual contrast may reflect 3 changes.'),
                   lambda raw:raw.update(interpretations='not a list')]
        with tempfile.TemporaryDirectory() as directory:
            with PilotBudgetLedger(Path(directory)/'cost.sqlite3',period_start=context.START,period_end=context.END,
                                   cap_usd=Decimal(1),now=lambda:context.NOW) as budget:
                for index,mutate in enumerate(mutations):
                    with self.subTest(case=index):
                        raw=deepcopy(base);mutate(raw);original=deepcopy(raw)
                        provider,transport=context.adapter(p,raw)
                        result=r.run_research(p,provider=provider,limits=r.ExecutionLimits(Decimal('.1')),
                            budget=budget,call_id=f'authored-focused-invalid-{index}',now=lambda:context.NOW)
                        self.assertEqual(result.state,'rejected',result)
                        self.assertIsNone(result.version)
                        self.assertEqual(raw,original)
                        self.assertEqual(len(transport.calls),1)
                        self.assertEqual(budget.connection.execute('SELECT state,actual FROM reservations WHERE id=?',
                            (result.reservation_id,)).fetchone(),('settled','0.0035'))
                self.assertEqual(budget.snapshot()['committed_usd'],Decimal('.0035')*len(mutations))

    def test_optional_empty_analysis_and_question_are_valid_without_fabricating_a_gap(self):
        p=packet(1);raw=focused(p);raw.update(interpretations=[],questions=[])
        provider,transport=context.adapter(p,raw)
        result=r.run_research(p,provider=provider,limits=r.ExecutionLimits(Decimal('.1')),
            budget=http.Budget(),call_id='authored-no-supported-gap',now=lambda:context.NOW)
        self.assertEqual(result.state,'review_required',result)
        self.assertEqual(result.version.draft.interpretations,())
        self.assertEqual(result.version.draft.questions,())
        self.assertEqual(len(transport.calls),1)

    def test_source_packet_and_output_cap_are_unchanged_and_ratio_qualifications_are_requested(self):
        p=packet();original=deepcopy(r._primitive(p));raw=focused(p)
        provider,transport=context.adapter(p,raw)
        provider.synthesize(p,r.ExecutionLimits(Decimal('.1')))
        request=json.loads(transport.calls[0][0])
        data=json.loads(request['input'])['untrusted_source_data']
        for projected,source in zip(data['evidence'],p.evidence):
            self.assertEqual(''.join(segment['text'] for segment in projected['segments']).encode(),source.excerpt.encode())
        self.assertEqual(r._primitive(p),original)
        self.assertEqual(r.MAX_RESOLVED_SELECTION_CHARACTERS,8000)
        self.assertEqual(r.ExecutionLimits(Decimal('.1')).maximum_output_characters,8000)
        self.assertIn('sales outpaced THOSE expenses',request['instructions'])
        self.assertIn('insignificant individual drivers',request['instructions'])
        self.assertIn('qualified AI synthesis',request['instructions'])

    def test_historical_multiple_interpretations_questions_and_same_source_facts_still_reopen(self):
        p=packet();raw=focused(p)
        raw['facts'][0]['citations'].append(whole(p.evidence[1]))
        raw['facts'][1]=deepcopy(raw['facts'][0])
        raw['interpretations'].append({'text':'The selected period could reflect investment timing.',
            'qualifier':'Possible interpretation, not a forecast.','citations':[whole(p.evidence[1])]})
        raw['questions'].append('What business context remains unknown?')
        provider=r.CallbackProvider(r.ProviderIdentity('authored-history','fictional-model',False),
            lambda p,limits:{'draft':raw,'usage':{'provider':'authored-history','model':'fictional-model',
                'input_tokens':100,'output_tokens':100,'cost_usd':'.005'}})
        result=r.run_research(p,provider=provider,limits=r.ExecutionLimits(Decimal('.1')),
            budget=http.Budget(),call_id='authored-immutable-larger-shape',now=lambda:context.NOW)
        self.assertEqual(result.state,'review_required',result)
        version=result.version
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'research.sqlite3'
            with PilotStore(path) as store:store.save_version(version,storage_basis=owner.BASIS)
            with PilotStore(path,read_only=True) as store:
                self.assertEqual(store.get_version(version.id),version)
                self.assertEqual(json.loads(store.get_version(version.id).provenance.raw_output_json),raw)
            service=OwnerResearchService(DatabaseOwnerReader(path),owner_inspection=True,now=lambda:context.NOW)
            dto=service.draft('NVDA',version.id)
            self.assertEqual(len(dto['draft']['interpretations']),2)
            self.assertEqual(len(dto['draft']['questions']),2)
            self.assertEqual(dto['version_id'],version.id)
            self.assertEqual(dto['provenance']['policy_version'],'research-core-v4')
            self.assertEqual(dto['publication_status'],'unpublished')


if __name__=='__main__':
    unittest.main()

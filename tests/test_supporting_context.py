"""Optional third same-snapshot passage; authored offline sources/providers only."""
from copy import deepcopy
from dataclasses import replace
from hashlib import sha256
import io
import json
import unittest
from unittest.mock import Mock, patch

from backend import documents as d, generate_research as g
from backend.source_documents import DocumentWindow, SourceDocumentError, acquire_current, validate_current_windows, window_receipt
from tests import test_generate_research as gt, test_explicit_source_pipeline as ep, test_financial_context as ft


SUPPORT = 'Fictional supporting driver could explain the result. ' + 's'*250
RAW = ep.RAW + ('<p>'+SUPPORT+'</p>').encode()
SUPPORT_START = len(ep.MAIN)+1+len(ep.BASIS+' '+'c'*250)+1
OLD_IDS = ('evidence:a2ca26f2398fa89ca57d3fee4c7fa1364b6ddb1c9dbc2c8efcf2acae77bf0013',
           'evidence:78740f0e77513a72ab1e5ad0acfe5879dde39f1cf6598ba4926b1303e7bf7919')


class SupportingContextTests(unittest.TestCase):
    def setUp(self):
        self.fixture=gt.GenerationTests();self.fixture.setUp()
        self.transport=Mock(side_effect=lambda req,**_:d.FetchResponse(200,RAW,req.full_url))
        self.clock=Mock(return_value='2026-11-18T19:00:00Z')
        self.client=d.DocumentClient('Offline synthetic fixture@unit.invalid',fetcher=self.transport,throttle=Mock(),now=self.clock)
        value=ft.value()
        for fact in value['facts']:fact['citations'].append({'source_role':'current_context','quote':ep.BASIS})
        self.financial=ft.f.parse_financial_context(value,company_id=ep.PARENT.cik)
        self.two=replace(self.fixture.config,maximum_excerpt_characters=200,current_context=DocumentWindow(ep.CONTEXT_START,200),financial_context=self.financial)
        self.three=replace(self.two,supporting_context=DocumentWindow(SUPPORT_START,200))
    def tearDown(self):self.fixture.tearDown()

    def test_three_windows_one_body_normalization_clock_keep_numeric_sources_and_all_receipts(self):
        captured=[];original=g.acquire_current
        def acquire(*args,**kwargs):
            values=original(*args,**kwargs);captured.extend(values);return values
        with patch.object(d,'_normalize_snapshot',wraps=d._normalize_snapshot) as normalize,patch.object(g,'acquire_current',side_effect=acquire):
            outcome=self.fixture.generate(config=self.three,document_client=self.client)
        self.assertEqual(outcome.state,'review_required');self.assertEqual(self.fixture.provider.calls,1)
        self.transport.assert_called_once();self.clock.assert_called_once();normalize.assert_called_once()
        packet=self.fixture.provider.packet
        self.assertEqual([p.role for p in captured],['current','current_context','supporting_context'])
        self.assertEqual(tuple(e.id for e in packet.evidence[:2]),OLD_IDS)
        self.assertEqual(len(packet.evidence),3);self.assertEqual(packet.evidence[2].excerpt,SUPPORT[:200])
        self.assertTrue(all(e.permissions==self.three.source_permissions for e in packet.evidence))
        receipts=[window_receipt(p.document) for p in captured]
        for key in ['raw_sha256','normalized_sha256','normalized_characters']:
            self.assertEqual(len({r[key] for r in receipts}),1)
        self.assertEqual(receipts[0]['raw_sha256'],sha256(RAW).hexdigest())
        self.assertEqual([r['start_character'] for r in receipts],[0,ep.CONTEXT_START,SUPPORT_START])
        self.assertEqual(len({e.retrieved_at for e in packet.evidence}),1)
        self.assertEqual(packet.calculations[0].result,20)
        for fact in packet.facts:
            self.assertEqual({c.evidence_id for c in fact.citations},set(OLD_IDS))
            self.assertTrue(any(c.quote==ep.BASIS for c in fact.citations))
        self.assertLessEqual(len(packet.unknowns),20)
        self.assertTrue(all(len(note)<=500 for note in packet.unknowns))
        for passage in captured:
            for limitation in passage.adapted.limitations:
                self.assertTrue(any(limitation in note and passage.role in note for note in packet.unknowns))
            self.assertIn(f'{passage.role} source evidence ID: {passage.adapted.evidence.id}.',packet.unknowns)
        range_notes=[n for n in packet.unknowns if 'Selected normalized document character range' in n]
        self.assertEqual(len(range_notes),3)
        self.assertTrue(any('three disjoint passages' in n and 'not independent corroboration' in n for n in packet.unknowns))
        payload=packet.model_payload()
        self.assertEqual(len(payload['untrusted_source_data']['evidence']),3)
        self.assertEqual(''.join(s['text'] for s in payload['untrusted_source_data']['evidence'][2]['segments']),SUPPORT[:200])
        self.assertIsNone(self.fixture.store.get_published(outcome.version_id,at=gt.NOW))

    def test_index_bound_third_keeps_all_index_clock_receipts_one_body(self):
        index=ep.index()
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,index if req.full_url.endswith('-index.htm') else RAW,req.full_url)
        with patch.object(d,'_normalize_snapshot',wraps=d._normalize_snapshot) as normalize:
            result=self.fixture.generate(config=replace(self.three,source_document=ep.SELECT),document_client=self.client)
        self.assertEqual(result.state,'review_required');self.assertEqual(self.transport.call_count,2)
        normalize.assert_called_once();self.assertEqual(self.clock.call_count,2)
        self.assertEqual([call.args[0].full_url for call in self.transport.call_args_list],[ep.PARENT.index_url,ep.PARENT.document_url(ep.SELECT.filename)])
        packet=self.fixture.provider.packet
        self.assertTrue(all(e.url==ep.PARENT.document_url(ep.SELECT.filename) for e in packet.evidence))
        index_notes=[n for n in packet.unknowns if 'index SHA-256' in n]
        self.assertEqual(len(index_notes),1)
        self.assertTrue(all(role in index_notes[0] for role in ('current','current_context','supporting_context')))
        self.assertIn(sha256(index).hexdigest(),index_notes[0]);self.assertIn('2026-11-18T19:00:00Z',index_notes[0])
        self.assertLessEqual(len(packet.unknowns),20);self.assertTrue(all(len(n)<=500 for n in packet.unknowns))

    def test_blank_supporting_window_rejects_all_without_fixture_spend(self):
        raw=ep.RAW+('<table><tr>'+'<td></td>'*300+'</tr></table>').encode()
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw,req.full_url)
        result=self.fixture.generate(config=self.three,document_client=self.client)
        self.assertEqual(result.state,'failed');self.transport.assert_called_once()
        self.assertEqual(self.fixture.provider.calls,0);self.assertEqual(self.fixture.budget.snapshot()['committed_usd'],0)

    def test_old_single_two_packet_and_projection_golden_bytes_unchanged(self):
        # Independently captured at c934c60 before introducing this third path.
        goldens=[('05033808e93d70ad734b74ec60c6378ecbdf4949424a7e32642e824d651f6a6b','8b04d199fe468731f7298d1016ab7dd1298c551878b9785a424afa372daaa5d2'),
                 ('c945fc005a3987035748bc2be1fe37a71a4a38951631a267fc3c3855d2636489','7d38f2b57508e4250f85a5608916d8f773b03832a983e387ff8327e46732c430')]
        for index,config in enumerate((self.fixture.config,self.two)):
            result=self.fixture.generate(config=replace(config,call_id=f'legacy-{index}'),document_client=self.client)
            self.assertEqual(result.state,'review_required')
            packet=self.fixture.provider.packet;projected=packet.model_payload();projected.pop('system_instructions')
            self.assertEqual(packet.fingerprint,goldens[index][0])
            self.assertEqual(sha256(json.dumps(projected,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode()).hexdigest(),goldens[index][1])
            if index==1:
                self.assertEqual(tuple(e.id for e in packet.evidence),OLD_IDS)
                self.assertEqual(sha256(json.dumps(packet.unknowns,ensure_ascii=False,separators=(',',':')).encode()).hexdigest(),'cd184ad4984745fea0f597e3c1b58450952543c176715c8c244c2ddb0700f39f')

    def test_three_plan_pairwise_disjoint_total_and_context_caps(self):
        self.assertEqual(len(validate_current_windows((DocumentWindow(0,2000),DocumentWindow(3000,2000),DocumentWindow(6000,2000)))),3)
        for windows in [(DocumentWindow(0,2001),DocumentWindow(3000,2000),DocumentWindow(6000,2000)),
                        (DocumentWindow(0,200),DocumentWindow(3000,2001),DocumentWindow(6000,200)),
                        (DocumentWindow(0,200),DocumentWindow(3000,200),DocumentWindow(6000,2001)),
                        (DocumentWindow(0,200),DocumentWindow(199,200),DocumentWindow(6000,200)),
                        (DocumentWindow(0,200),DocumentWindow(3000,200),DocumentWindow(199,200)),
                        (DocumentWindow(0,200),DocumentWindow(3000,200),DocumentWindow(3199,200)),
                        (DocumentWindow(0,200),)*4]:
            with self.subTest(windows=windows),self.assertRaises(SourceDocumentError):validate_current_windows(windows)
        self.assertEqual(len(validate_current_windows((DocumentWindow(400,200),DocumentWindow(0,200),DocumentWindow(200,200)))),3)

    def test_support_requires_current_context_and_never_baseline_combination(self):
        for changes in [dict(current_context=None),dict(baseline_source=g.BaselineSource(gt.BASELINE_FILING))]:
            with self.subTest(changes=changes),self.assertRaises(g.GenerationError):replace(self.three,**changes)
        with self.assertRaises(SourceDocumentError):
            acquire_current(gt.brief(),filing_id=gt.FILING,company_symbol='NVDA',start_character=0,maximum_characters=200,
                source_document=None,current_context=None,supporting_context=DocumentWindow(SUPPORT_START,200),document_client=self.client,permissions=self.three.source_permissions)
        self.transport.assert_not_called()

    def test_closed_config_optional_default_and_bad_supporting_fields(self):
        value=gt.config_value()|{'maximum_excerpt_characters':200,'current_context':{'start_character':ep.CONTEXT_START,'maximum_excerpt_characters':200},
            'supporting_context':{'start_character':SUPPORT_START,'maximum_excerpt_characters':200}}
        self.assertEqual(g.parse_config(value).supporting_context,DocumentWindow(SUPPORT_START,200))
        self.assertIsNone(g.parse_config(gt.config_value()).supporting_context)
        for bad in [None,True,{}, {'start_character':SUPPORT_START,'maximum_excerpt_characters':199},
                    {'start_character':True,'maximum_excerpt_characters':200}, {'start_character':SUPPORT_START,'maximum_excerpt_characters':2001},
                    {'start_character':SUPPORT_START,'maximum_excerpt_characters':200,'url':'https://evil.invalid'}]:
            with self.subTest(bad=bad),self.assertRaises(ValueError):g.parse_config(value|{'supporting_context':bad})
        value.pop('current_context')
        with self.assertRaises(g.GenerationError):g.parse_config(value)

    def test_missing_third_or_mismatched_snapshot_never_falls_back_or_calls_provider(self):
        result=self.fixture.generate(config=replace(self.three,supporting_context=DocumentWindow(9000,200)),document_client=self.client)
        self.assertEqual(result.state,'failed');self.assertEqual(self.fixture.provider.calls,0)
        self.assertEqual(self.fixture.budget.snapshot()['committed_usd'],0)
        windows=self.client.fetch_windows(gt.brief()['filing_url'],published_at=gt.brief()['published_at'],
            windows=(DocumentWindow(0,200),self.three.current_context,self.three.supporting_context))
        for third in [replace(windows[2],retrieved_at='2026-11-18T19:00:01Z'),
                      replace(windows[2],limitations=tuple(n.replace(window_receipt(windows[2])['normalized_sha256'],'0'*64) for n in windows[2].limitations)),
                      replace(windows[2],parser_version='unknown'),replace(windows[2],text=windows[2].text[:-1])]:
            fake=Mock();fake.fetch_windows.return_value=windows[:2]+(third,)
            result=self.fixture.generate(config=self.three,document_client=fake)
            self.assertEqual(result.state,'failed');self.assertEqual(self.fixture.provider.calls,0)

    def test_numeric_role_unchanged_and_whole_input_block_before_fixture_spend(self):
        value=ft.value();value['facts'][0]['citations'].append({'source_role':'supporting_context','quote':ep.BASIS})
        with self.assertRaises(ValueError):ft.f.parse_financial_context(value,company_id=ep.PARENT.cik)
        config=replace(self.three,execution=replace(self.three.execution,maximum_input_characters=1000))
        result=self.fixture.generate(config=config,document_client=self.client)
        self.assertEqual(result.state,'blocked');self.assertEqual(self.fixture.provider.calls,0)
        self.assertEqual(self.fixture.budget.snapshot()['committed_usd'],0)

    def test_third_generation_cli_default_no_environment_source_or_cost_creation(self):
        class NoEnvironment:
            def get(self,*_):raise AssertionError('Environment read')
        value=gt.config_value()|{'maximum_excerpt_characters':200,'current_context':{'start_character':ep.CONTEXT_START,'maximum_excerpt_characters':200},
            'supporting_context':{'start_character':SUPPORT_START,'maximum_excerpt_characters':200}}
        path=self.fixture.directory/'third-config.json';path.write_text(json.dumps(value))
        cost=self.fixture.directory/'must-not-create.sqlite'
        args=['--config',str(path),'--research-db',str(self.fixture.research_db),'--cost-db',str(cost)]
        with patch.object(g,'DocumentClient',side_effect=AssertionError('Constructed document client')),patch.object(g,'SECClient',side_effect=AssertionError('Constructed SEC client')):
            self.assertEqual(g.main(args,out=io.StringIO(),err=io.StringIO(),environment=NoEnvironment()),0)
        self.assertFalse(cost.exists())


if __name__=='__main__':unittest.main()

"""Authored source/index/provider transports and temporary SQLite only."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import FrozenInstanceError, replace
from decimal import Decimal
from hashlib import sha256
import json
from unittest.mock import Mock, patch
import unittest
import uuid

from backend import documents as d, generate_research as g
from backend import planned_source_acquisition as acquisition
from backend.owner_generation import GenerationDependencies, OwnerGenerationService
from backend.owner_jobs import JobStore
from backend.owner_projection import project_owner_draft
from backend.research import ProviderIdentity
from backend.research_api import COMPANY_BY_SYMBOL, normalize_submissions
from backend.source_documents import ExhibitSelection, FilingIdentity, DocumentWindow
from backend.source_planner import PassageRule, SelectionRule
from backend.storage import PilotStore
from tests import test_generate_research as gt, test_financial_context as ft


BASIS='Authored source-only private inspection fixture; no actual source rights asserted.'
PERIOD='Three months ended September 30, 2026'
UNIT='USD millions'
START='AUTHORED INCOME STATEMENTS'
END='NEXT AUTHORED SECTION'
TEXT=START+'\n'+PERIOD+'\n'+UNIT+'\n'+gt.QUOTE+'\n'+'Authored selected body. '*12+'\n'+END+'\n'
RAW=('<html><body>'+''.join('<p>'+line+'</p>' for line in TEXT.splitlines())+'</body></html>').encode()


def rule():
    return SelectionRule('authored-income-v1','primary',('10-Q','10-K'),(
        PassageRule('current',START,END,(PERIOD,),(UNIT,),(gt.QUOTE,)),))


def descriptor(form='10-Q',filename='synthetic-quarter.htm'):
    payload={'filings':{'recent':{'accessionNumber':['0001045810-26-999991'],'form':[form],
        'filingDate':['2026-11-17'],'primaryDocument':[filename],'acceptanceDateTime':['2026-11-17T18:00:00Z']}}}
    return normalize_submissions(COMPANY_BY_SYMBOL['NVDA'],payload,'2026-11-18T18:00:00Z')[0][0]


def index(brief, *, extra='', selected_href=None, cik='0001045810'):
    accession=brief['id'].split(':')[-1]
    parent=FilingIdentity('0001045810',accession,'8-K',brief['filing_url'].rsplit('/',1)[1],brief['published_at'])
    def row(seq,name,kind,href=None):
        target=href or parent.archive_path+name
        return f'<tr><td>{seq}</td><td>Authored fixture</td><td><a href="{target}">{name}</a></td><td>{kind}</td><td>1234</td></tr>'
    html=f'<html><body><div>SEC Accession No. {accession}</div><div>CIK: {cik}</div><table summary="Document Format Files"><tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>'
    html+=row(1,parent.primary_filename,'8-K')+row(2,'authored-results.htm','EX-99.1',selected_href)+extra+'</table></body></html>'
    return html.encode(),parent,row


class PlannedSourceAcquisitionTests(unittest.TestCase):
    def setUp(self):
        self.f=gt.GenerationTests();self.f.setUp();self.addCleanup(self.f.tearDown)
        self.f.provider.identity=ProviderIdentity('offline-fixture','fixture-generation-model',False)
        self.config=replace(self.f.config,source_permissions=replace(self.f.config.source_permissions,excerpt_display=False,derivative_display=False))
        self.value=descriptor();self.rule=rule();self.calls=[]
        self.clock=Mock(return_value='2026-11-18T19:00:00Z')
        self.transport=Mock(side_effect=self.response)
        self.client=d.DocumentClient('Authored source fixture@unit.invalid',throttle=self.f.throttle,
                                    fetcher=self.transport,now=self.clock)

    def response(self,request,**bounds):
        self.calls.append((request.full_url,bounds))
        return d.FetchResponse(200,RAW,request.full_url)

    def acquire(self,**changes):
        values=dict(symbol='NVDA',filing_id=self.value['id'],rule=self.rule,document_client=self.client,source_basis=BASIS)
        values.update(changes)
        return acquisition.acquire_planned_source(self.value,**values)

    def generate(self,captured,plan):
        return g.generate(plan.config,metadata_service=captured.metadata_service,document_client=captured.document_client,
            provider=self.f.provider,budget=self.f.budget,store=self.f.store,now=lambda:gt.NOW)

    def test_entry_only_acquires_once_then_whole_job_core_ledger_reopen_private_projection(self):
        context=self.acquire()
        self.transport.assert_not_called()
        with patch.object(d,'_normalize_snapshot',wraps=d._normalize_snapshot) as normalize:
            with context as captured:
                self.assertEqual(captured.status,'ready',captured.reason)
                self.transport.assert_called_once();self.clock.assert_called_once();self.assertEqual(normalize.call_count,1)
                plan=captured.prepared_plan(self.config)
                for field in ('source_permissions','storage_basis','model','rates','execution','period_start','period_end','cap_usd','reasoning_effort','call_id'):
                    self.assertEqual(getattr(plan.config,field),getattr(self.config,field))
                self.assertEqual(plan.raw_sha256,sha256(RAW).hexdigest())
                self.assertFalse(hasattr(captured.selection.source,'text'))
                jobs=JobStore(self.f.directory/'jobs.sqlite',now=lambda:gt.NOW)
                @contextmanager
                def dependencies(_):
                    yield GenerationDependencies(captured.metadata_service,captured.document_client,self.f.provider,self.f.budget,self.f.store)
                service=OwnerGenerationService(jobs,plans=(plan,),dependencies=dependencies,cost_db_path=self.f.cost_db,now=lambda:gt.NOW)
                job=service.submit(request_id=str(uuid.uuid4()),symbol='NVDA',filing_id=self.value['id'])
                done=service.execute(jobs.claim(job.job_id))
                self.assertEqual(done.state,'succeeded',done.receipt())
                self.assertEqual(normalize.call_count,2)  # planning + ORIGINAL generation revalidation, same bytes
                self.assertEqual(self.f.provider.calls,1);self.transport.assert_called_once();self.clock.assert_called_once()
                self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('0.005'))
                version_id=done.result['version_id']
                replay,metadata=captured.document_client,captured.metadata_service
            self.assertTrue(captured.closed);self.assertEqual(captured._captured.records,{})
        with PilotStore(self.f.research_db,read_only=True) as reopened:
            version=reopened.get_version(version_id)
            owner=project_owner_draft(version,company=COMPANY_BY_SYMBOL['NVDA'],now=gt.NOW)
            self.assertEqual(owner['review_status'],'not_verified');self.assertEqual(owner['publication_status'],'unpublished')
            self.assertEqual(owner['sources'][0]['retrieved_at'],'2026-11-18T19:00:00Z')
            self.assertFalse(owner['sources'][0]['permissions']['excerpt_display'])
            self.assertFalse(owner['sources'][0]['permissions']['derivative_display'])
            self.assertIsNone(reopened.get_published(version_id,at=gt.NOW))
        with self.assertRaises(acquisition.PlannedAcquisitionError):metadata.feed(['NVDA'],'live')
        with self.assertRaises(acquisition.PlannedAcquisitionError):replay.fetch_brief(self.value,start_character=plan.config.start_character,max_characters=plan.config.maximum_excerpt_characters)
        with self.assertRaises(acquisition.PlannedAcquisitionError):captured.prepared_plan(self.config)
        self.transport.assert_called_once()

    def test_wrong_thread_reads_fail_without_touching_real_transport(self):
        with self.acquire() as captured:
            plan=captured.prepared_plan(self.config)
            replay=captured.document_client
            with ThreadPoolExecutor(max_workers=1) as executor:
                with self.assertRaises(acquisition.PlannedAcquisitionError):executor.submit(lambda:captured.metadata_service).result()
                with self.assertRaises(acquisition.PlannedAcquisitionError):executor.submit(captured.prepared_plan,self.config).result()
                with self.assertRaises(acquisition.PlannedAcquisitionError):executor.submit(replay.fetch_brief,self.value,start_character=plan.config.start_character,max_characters=plan.config.maximum_excerpt_characters).result()
            self.transport.assert_called_once()

    def test_altered_descriptor_windows_url_publication_or_body_scope_cannot_replay(self):
        with self.acquire() as captured:
            plan=captured.prepared_plan(self.config);client=captured.document_client
            metadata=captured.metadata_service.feed(['NVDA'],'live')['items'][0]
            metadata['title']='Changed server metadata'
            with self.assertRaises(acquisition.PlannedAcquisitionError):client.fetch_brief(metadata,start_character=plan.config.start_character,max_characters=plan.config.maximum_excerpt_characters)
            self.assertEqual(captured.metadata_service.feed(['NVDA'],'live')['items'][0],self.value)
            bad=replace(plan.config,start_character=plan.config.start_character+1)
            self.assertEqual(self.generate(captured,replace(plan,config=bad)).state,'failed')
            with self.assertRaises(acquisition.PlannedAcquisitionError):client.fetch(self.value['filing_url'].replace('999991/','999992/'),published_at=self.value['published_at'],start_character=0,max_characters=200)
            with self.assertRaises(acquisition.PlannedAcquisitionError):client.fetch(self.value['filing_url'],published_at='2026-11-16',start_character=plan.config.start_character,max_characters=plan.config.maximum_excerpt_characters)
            with self.assertRaises(acquisition.PlannedAcquisitionError):client.fetch(self.value['filing_url'],published_at=self.value['published_at'])
            self.transport.assert_called_once();self.assertEqual(self.f.provider.calls,0)
            self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_template_cannot_carry_old_financial_context_baseline_company_or_exhibit(self):
        with self.acquire() as captured:
            financial=ft.f.parse_financial_context(ft.value(),company_id='0001045810')
            for config in (replace(self.config,financial_context=financial),replace(self.config,baseline_source=g.BaselineSource(gt.BASELINE_FILING)),
                           replace(self.config,company_symbol='MSFT',filing_id='sec:0000789019:0001045810-26-999991'),
                           replace(self.config,source_document=ExhibitSelection('other.htm',2))):
                with self.assertRaises(acquisition.PlannedAcquisitionError):captured.prepared_plan(config)
            self.assertIsNone(self.config.financial_context);self.assertIsNone(self.config.baseline_source)
            self.assertEqual(self.f.provider.calls,0)

    def test_three_planned_windows_keep_all_context_one_real_body_and_two_normalizations(self):
        blocks=[];rules=[]
        for n,role in enumerate(('current','current_context','supporting_context')):
            start,end=f'AUTHORED START {n}',f'AUTHORED END {n}'
            blocks.append(start+'\n'+PERIOD+'\n'+UNIT+'\n'+gt.QUOTE+'\n'+'Authored body. '*20+'\n'+end+'\n')
            rules.append(PassageRule(role,start,end,(PERIOD,),(UNIT,),(gt.QUOTE,)))
        raw=('<html>'+''.join('<p>'+line+'</p>' for line in ''.join(blocks).splitlines())+'</html>').encode()
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw,req.full_url)
        selected=SelectionRule('authored-three','primary',('10-Q',),tuple(rules))
        with patch.object(d,'_normalize_snapshot',wraps=d._normalize_snapshot) as normalize:
            with self.acquire(rule=selected) as captured:
                plan=captured.prepared_plan(self.config)
                self.assertIsNotNone(plan.config.current_context);self.assertIsNotNone(plan.config.supporting_context)
                outcome=self.generate(captured,plan)
                self.assertEqual(outcome.state,'review_required',outcome)
                self.assertEqual(len(self.f.provider.packet.evidence),3)
                self.assertEqual(normalize.call_count,2)
                bad=replace(plan.config,current_context=None,supporting_context=None)
                self.assertEqual(self.generate(captured,replace(plan,config=bad)).state,'failed')
                self.assertEqual(self.f.provider.calls,1)
        self.transport.assert_called_once();self.clock.assert_called_once()

    def test_unsupported_forms_scope_and_unprepared_matches_no_partial_dependency(self):
        for form in ('6-K','20-F','S-1','10-Q/A'):
            self.value=descriptor(form)
            with self.acquire() as captured:
                self.assertEqual(captured.status,'needs_source_selection');self.assertEqual(captured.reason_code,'unsupported_scope')
                with self.assertRaises(acquisition.PlannedAcquisitionError):captured.document_client
            self.transport.assert_not_called()
        self.value=descriptor()
        ambiguous=SelectionRule('authored-missing','primary',('10-Q',),(replace(rule().passages[0],start_heading='Missing real heading'),))
        with self.acquire(rule=ambiguous) as captured:
            self.assertEqual(captured.status,'needs_source_selection');self.assertEqual(captured.selection.passages,())
            with self.assertRaises(acquisition.PlannedAcquisitionError):captured.prepared_plan(self.config)
            with self.assertRaises(acquisition.PlannedAcquisitionError):captured.metadata_service
        self.assertEqual(self.f.provider.calls,0)

    def test_eight_k_unique_ex991_index_body_once_replay_keeps_original_two_clocks(self):
        self.value=descriptor('8-K','authored-cover.htm')
        raw_index,parent,_=index(self.value)
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw_index if req.full_url==parent.index_url else RAW,req.full_url)
        self.clock.side_effect=['2026-11-18T19:00:00Z','2026-11-18T19:00:01Z']
        selected=SelectionRule('authored-earnings','index_bound_ex99_1',('8-K',),rule().passages)
        with self.acquire(rule=selected) as captured:
            self.assertEqual(captured.status,'ready',captured.reason)
            plan=captured.prepared_plan(self.config)
            self.assertEqual(plan.config.source_document,ExhibitSelection('authored-results.htm',2))
            bound=captured.selection.source.indexed_document
            self.assertEqual(bound.index_retrieved_at,'2026-11-18T19:00:00Z')
            self.assertEqual(bound.index_raw_sha256,sha256(raw_index).hexdigest())
            self.assertEqual(captured.selection.source.retrieved_at,'2026-11-18T19:00:01Z')
            result=self.generate(captured,plan)
            self.assertEqual(result.state,'review_required',result)
            self.assertEqual([c.args[0].full_url for c in self.transport.call_args_list],[parent.index_url,parent.document_url('authored-results.htm')])
            self.assertEqual(self.clock.call_count,2)
            self.assertEqual(self.f.provider.packet.evidence[0].url,bound.source_url)
            self.assertTrue(any('index retrieved 2026-11-18T19:00:00Z' in n for n in self.f.provider.packet.unknowns))
            self.assertEqual(self.f.provider.packet.evidence[0].retrieved_at,'2026-11-18T19:00:01Z')
            with self.assertRaises(acquisition.PlannedAcquisitionError):captured.document_client.fetch_index(parent,ExhibitSelection('other.htm',3))
            with self.assertRaises(acquisition.PlannedAcquisitionError):captured.document_client.fetch_brief(self.value,start_character=plan.config.start_character,max_characters=plan.config.maximum_excerpt_characters)
        self.assertEqual(self.transport.call_count,2)

    def test_ambiguous_index_never_picks_first_or_fetches_cover_but_explicit_binding_works(self):
        self.value=descriptor('8-K','authored-cover.htm')
        _,parent,row=index(self.value)
        raw_index,_,_=index(self.value,extra=row(3,'other-results.htm','EX-99.1'))
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw_index if req.full_url==parent.index_url else RAW,req.full_url)
        selected=SelectionRule('authored-earnings','index_bound_ex99_1',('8-K',),rule().passages)
        with self.acquire(rule=selected) as captured:
            self.assertEqual(captured.status,'needs_source_selection');self.assertEqual(captured.reason_code,'needs_exhibit_selection')
            self.assertIsNone(captured.selection)
        self.assertEqual(self.transport.call_count,1)
        with self.acquire(rule=selected,exhibit_selection=ExhibitSelection('authored-results.htm',2)) as captured:
            self.assertEqual(captured.status,'ready')
        self.assertEqual(self.transport.call_count,3)

    def test_index_filer_or_link_conflict_fails_before_any_body_and_cleanup(self):
        self.value=descriptor('8-K','authored-cover.htm')
        selected=SelectionRule('authored-earnings','index_bound_ex99_1',('8-K',),rule().passages)
        for changes in ({'cik':'0000320193'},{'selected_href':'https://untrusted.invalid/earnings.htm'}):
            raw_index,parent,_=index(self.value,**changes)
            self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw_index,req.full_url)
            before=self.transport.call_count
            with self.assertRaises(ValueError):
                with self.acquire(rule=selected):pass
            self.assertEqual(self.transport.call_count,before+1)
        self.assertEqual(self.f.provider.calls,0)

    def test_canonical_descriptor_validation_and_explicit_basis_precede_source_contact(self):
        original=self.value
        for change in ({'symbol':'MSFT'},{'is_demo':True},{'id':gt.BASELINE_FILING},{'filing_url':original['filing_url'].replace('/1045810/','/320193/')},
                       {'filing_url':'https://untrusted.invalid/file.htm'},{'sources':[]}):
            self.value=original|change
            with self.assertRaises(acquisition.PlannedAcquisitionError):
                with self.acquire():pass
        self.value=original
        for basis in ('',' ','\ud800'):
            with self.assertRaises(acquisition.PlannedAcquisitionError):
                with self.acquire(source_basis=basis):pass
        self.transport.assert_not_called()

    def test_existing_response_size_encoding_redirect_and_stream_budget_guards_still_apply(self):
        for response in (d.FetchResponse(200,RAW,'https://untrusted.invalid/file.htm'),
                         d.FetchResponse(200,RAW,self.value['filing_url'],content_encoding='gzip'),
                         d.FetchResponse(200,b'x'*(d.MAX_DOCUMENT_BYTES+1),self.value['filing_url'])):
            self.transport.return_value=response;self.transport.side_effect=None
            with self.assertRaises(d.DocumentError):
                with self.acquire():pass
        self.transport.side_effect=self.response
        clock=iter((0.,31.));self.client.monotonic=lambda:next(clock)
        with self.assertRaises(d.DocumentError):
            with self.acquire():pass
        self.assertEqual(self.f.provider.calls,0)
        self.assertTrue(all(c.kwargs=={'timeout':5.0,'max_bytes':d.MAX_DOCUMENT_BYTES} for c in self.transport.call_args_list))

    def test_replay_cannot_be_reconfigured_into_a_network_fallback_or_mutated_body(self):
        with self.acquire() as captured:
            replay=captured.document_client
            for name,value in (('fetcher',lambda *a,**k:None),('now',lambda:'2099-01-01T00:00:00Z'),('throttle',self.f.throttle)):
                with self.assertRaises(acquisition.PlannedAcquisitionError):setattr(replay,name,value)
            with self.assertRaises(acquisition.PlannedAcquisitionError):delattr(replay,'fetcher')
            response=next(iter(captured._captured.records.values()))[0]
            with self.assertRaises(FrozenInstanceError):response.body=b'altered authored source'
            result=self.generate(captured,captured.prepared_plan(self.config))
            self.assertEqual(result.state,'review_required')
            self.transport.assert_called_once()

    def test_normalized_size_depth_and_index_after_body_clock_guard_preserved(self):
        for raw in (b'<p>'+b'x'*(d.MAX_NORMALIZED_CHARACTERS+1)+b'</p>',b'<div>'*(d.MAX_HTML_DEPTH+1)+b'authored'+b'</div>'*(d.MAX_HTML_DEPTH+1)):
            self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw,req.full_url)
            with self.assertRaises(d.DocumentError):
                with self.acquire():pass
        self.value=descriptor('8-K','authored-cover.htm')
        raw_index,parent,_=index(self.value)
        self.transport.side_effect=lambda req,**_:d.FetchResponse(200,raw_index if req.full_url==parent.index_url else RAW,req.full_url)
        self.clock.side_effect=['2026-11-18T19:00:02Z','2026-11-18T19:00:01Z']
        selected=SelectionRule('authored-earnings','index_bound_ex99_1',('8-K',),rule().passages)
        with self.assertRaises(ValueError):
            with self.acquire(rule=selected):pass
        self.assertEqual(self.f.provider.calls,0);self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_caller_exception_always_drops_byte_refs_and_stops_future_replay(self):
        captured=None
        with self.assertRaises(RuntimeError):
            with self.acquire() as captured:
                raise RuntimeError('Authored consumer error')
        self.assertTrue(captured.closed);self.assertEqual(captured._captured.records,{})
        self.assertNotIn('Authored selected body',repr(captured))
        with self.assertRaises(acquisition.PlannedAcquisitionError):captured.document_client


if __name__=='__main__':unittest.main()

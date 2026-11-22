"""Curated auto jobs; authored SEC/body/provider and temporary real ledgers only."""
from contextlib import contextmanager
from dataclasses import replace
from datetime import timedelta
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from unittest.mock import Mock, patch
import unittest
import uuid
from urllib import error

from backend import owner_auto_generation as auto, research_api
from backend.assistant_api import AssistantError, PrivateAssistantService
from backend.budget import PilotBudgetLedger, enable_open_ended
from backend.documents import DocumentClient, FetchResponse, TransientSECDocumentError
from backend.owner_generation import GenerationDependencies, OwnerGenerationService, PreparedMetadataService, PreparedResearchPlan
from backend.owner_filing_watch import OwnerFilingWatch, _stamp
from backend.owner_jobs import JobConflict, JobError, JobStore, WATCH_TRANSIENT_ERROR, filing_watch_request_id, filing_watch_retry_request_id
from backend.owner_projection import project_owner_draft
from backend.research import ProviderIdentity, _instant
from backend.source_documents import DocumentWindow
from backend.source_planner import PassageRule, SelectionRule
from backend.storage import PilotStore
from tests import test_generate_research as gt, test_owner_api as owner_fixture, test_financial_context as ft
from tests.test_assistant_api import request
from tests.test_planned_source_acquisition import index as authored_index


PERIOD='Three months ended September 30, 2026'
UNIT='USD millions'
START='AUTHORED INCOME STATEMENTS'
END='NEXT AUTHORED SECTION'
TEXT=START+'\n'+PERIOD+'\n'+UNIT+'\n'+gt.QUOTE+'\n'+'Authored source-only body. '*12+'\n'+END
RAW=('<html>'+''.join('<p>'+line+'</p>' for line in TEXT.splitlines())+'</html>').encode()


def rule():
    return SelectionRule('authored-financial-v1','primary',('10-Q','10-K'),(
        PassageRule('current',START,END,(PERIOD,),(UNIT,),(gt.QUOTE,)),))


class OwnerAutoGenerationTests(unittest.TestCase):
    def setUp(self):
        self.f=gt.GenerationTests();self.f.setUp();self.addCleanup(self.f.tearDown)
        self.clock=gt.NOW;self.body_clock='2026-11-18T19:00:00Z'
        self.f.provider.identity=ProviderIdentity('offline-fixture','fixture-generation-model',False)
        self.config=replace(self.f.config,source_permissions=replace(self.f.config.source_permissions,excerpt_display=False,derivative_display=False),
            execution=replace(self.f.config.execution,maximum_cost_usd=Decimal('.05')))
        self.policy=auto.AutoIssuerPolicy('authored-private-v1',self.config,(rule(),))
        self.jobs=JobStore(self.f.directory/'jobs.sqlite',now=lambda:self.clock)
        self.known=OwnerGenerationService(self.jobs,plans=(),dependencies=self.known_dependencies,cost_db_path=self.f.cost_db,now=lambda:self.clock)
        self.entries=0;self.metadata_calls=[];self.body_calls=[];self.raw=RAW
        self.metadata_payload=self.payload()
        self.sec=research_api.SECClient('Authored fixture fixture@unit.invalid',cache_dir=self.f.directory/'metadata-cache',fetcher=self.metadata_fetch)
        self.sec.throttle=self.f.throttle
        self.documents=DocumentClient('Authored fixture fixture@unit.invalid',throttle=self.sec.throttle,fetcher=self.body_fetch,now=lambda:self.body_clock)
        self.stamp_patch=patch.object(research_api,'utc_now',return_value='2026-11-18T18:00:00Z');self.stamp_patch.start();self.addCleanup(self.stamp_patch.stop)
        self.service=self.make_service()

    def payload(self,*,cik='0001045810',accessions=('0001045810-26-999991',),forms=None):
        forms=forms or ['10-Q']*len(accessions)
        return {'cik':cik,'filings':{'recent':{'accessionNumber':list(accessions),'form':forms,
            'filingDate':['2026-11-17']*len(accessions),'primaryDocument':['authored-'+str(n)+'.htm' for n in range(len(accessions))],
            'acceptanceDateTime':['2026-11-17T18:00:00Z']*len(accessions)}}}

    def metadata_fetch(self,url,**bounds):
        self.metadata_calls.append((url,bounds));return json.dumps(self.metadata_payload).encode()

    def body_fetch(self,request,**bounds):
        self.body_calls.append((request.full_url,bounds));return FetchResponse(200,self.raw,request.full_url)

    @contextmanager
    def known_dependencies(self,plan):
        # Existing known-plan behavior has its own explicit injected runtime.
        yield GenerationDependencies(self.f.metadata,self.f.documents,self.f.provider,self.f.budget,self.f.store)

    @contextmanager
    def dependencies(self,config):
        self.entries+=1
        metadata=PreparedMetadataService(self.sec,symbol=config.company_symbol,filing_id=config.filing_id,monotonic=self.sec.monotonic)
        yield GenerationDependencies(metadata,self.documents,self.f.provider,self.f.budget,self.f.store)

    def make_service(self,policies=None,dependencies=None,known=None):
        return auto.OwnerAutoGenerationService(self.jobs,known=known or self.known,policies=(self.policy,) if policies is None else policies,
            dependencies=dependencies or self.dependencies,now=lambda:self.clock)

    def submit(self,service=None,**changes):
        values=dict(request_id=str(uuid.uuid4()),symbol='NVDA',filing_id=gt.FILING,previous_version_id=None)
        values.update(changes);return (service or self.service).submit(**values)

    def run_job(self,job,service=None):
        return (service or self.service).execute(self.jobs.claim(job.job_id))

    def clear_metadata(self):
        for path in self.sec.cache_dir.glob('*.json'):path.unlink()

    def test_admission_durable_no_source_then_full_single_acquire_core_private_result(self):
        queued=self.submit()
        self.assertEqual(queued.state,'queued');self.assertEqual(self.entries,0)
        self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[]);self.assertEqual(self.f.provider.calls,0)
        original_payload=queued.payload;original_fingerprint=queued.fingerprint
        result=self.run_job(queued)
        self.assertEqual(result.state,'succeeded',result.receipt())
        self.assertEqual(result.payload,original_payload);self.assertEqual(result.fingerprint,original_fingerprint)
        self.assertEqual(set(result.result),{'schema_version','version_id','event_id','previous_version_id','change_kind','source_checked_at'})
        self.assertEqual(result.result['change_kind'],'initial_research')
        self.assertEqual(len(self.metadata_calls),1);self.assertIn('deadline',self.metadata_calls[0][1])
        self.assertEqual(len(self.body_calls),1);self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('.005'))
        with PilotStore(self.f.research_db,read_only=True) as store:
            version=store.get_version(result.result['version_id'])
            dto=project_owner_draft(version,company=research_api.COMPANY_BY_SYMBOL['NVDA'],now=self.clock)
            self.assertEqual(dto['review_status'],'not_verified');self.assertEqual(dto['publication_status'],'unpublished')
            self.assertTrue(all(not s['permissions']['excerpt_display'] and not s['permissions']['derivative_display'] for s in dto['sources']))
            self.assertEqual(version.packet.facts,());self.assertEqual(version.packet.calculations,())
            self.assertIsNone(store.get_published(version.id,at=self.clock))
        calls=self.f.budget.connection.execute('SELECT call_id FROM reservations').fetchall()
        self.assertEqual(len(calls),1);self.assertTrue(calls[0][0].startswith('assistant-research:'))
        self.assertNotEqual(calls[0][0],'assistant-auto:'+original_fingerprint)

    def test_same_uuid_replay_and_queued_duplicates_never_rewrite_or_send_twice(self):
        request_id=str(uuid.uuid4());first=self.submit(request_id=request_id);second=self.submit()
        self.assertEqual(self.submit(request_id=request_id),first)
        done1=self.run_job(first);self.body_clock='2026-11-18T19:01:00Z';done2=self.run_job(second)
        self.assertEqual(done2.state,'succeeded',done2.receipt())
        self.assertEqual(done1.result['version_id'],done2.result['version_id'])
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.body_calls),2)
        self.assertEqual(done2.result['source_checked_at'],self.body_clock)
        with self.assertRaises(JobConflict):self.submit(request_id=request_id,previous_version_id=done1.result['version_id'])
        self.assertEqual(self.submit(request_id=request_id).job_id,first.job_id)

    def test_actual_recheck_reuse_keeps_draft_clocks_and_delta_to_selected_previous(self):
        first=self.run_job(self.submit());version_id=first.result['version_id']
        old=self.f.store.get_version(version_id)
        self.body_clock='2026-11-18T19:02:00Z'
        second=self.run_job(self.submit(previous_version_id=version_id))
        self.assertEqual(second.state,'succeeded',second.receipt())
        self.assertEqual(second.result['change_kind'],'unchanged')
        self.assertEqual(second.result['source_checked_at'],self.body_clock)
        self.assertEqual(self.f.store.get_version(version_id),old)
        self.assertEqual(old.packet.evidence[0].retrieved_at,'2026-11-18T19:00:00Z')
        self.assertEqual(self.f.provider.calls,1)

    def test_changed_source_then_a_b_a_reuses_matching_older_success_without_model_retry(self):
        first=self.run_job(self.submit());a=first.result['version_id']
        self.raw=RAW.replace(b'Authored source-only body.', b'Authored materially changed statement.')
        self.body_clock='2026-11-18T19:01:00Z'
        second=self.run_job(self.submit(previous_version_id=a));b=second.result['version_id']
        self.assertEqual(second.state,'succeeded',second.receipt());self.assertNotEqual(a,b)
        self.assertEqual(second.result['change_kind'],'changed_source_snapshot')
        self.raw=RAW;self.body_clock='2026-11-18T19:02:00Z'
        third=self.run_job(self.submit(previous_version_id=b))
        self.assertEqual(third.state,'succeeded',third.receipt())
        self.assertEqual(third.result['version_id'],a);self.assertEqual(third.result['change_kind'],'changed_source_snapshot')
        self.assertEqual(third.result['source_checked_at'],self.body_clock)
        self.assertEqual(self.f.provider.calls,2);self.assertEqual(len(self.body_calls),3)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('.010'))

    def test_new_exact_filing_is_new_filing_not_comparison_or_old_source_fallback(self):
        first=self.run_job(self.submit())
        filing='sec:0001045810:0001045810-26-999992'
        self.metadata_payload=self.payload(accessions=('0001045810-26-999992','0001045810-26-999991'));self.clear_metadata()
        second=self.run_job(self.submit(filing_id=filing,previous_version_id=first.result['version_id']))
        self.assertEqual(second.state,'succeeded',second.receipt())
        self.assertEqual(second.result['event_id'],filing);self.assertEqual(second.result['change_kind'],'new_filing')
        self.assertEqual(self.f.provider.calls,2);self.assertIn('999992',self.body_calls[-1][0])

    def test_aliases_share_work_policy_but_wire_symbol_and_request_remain_exact(self):
        filing='sec:0001652044:0001045810-26-999991'
        cfg=replace(self.config,company_symbol='GOOGL',filing_id=filing)
        policy=replace(self.policy,template=cfg)
        self.metadata_payload=self.payload(cik='0001652044')
        service=self.make_service(policies=(policy,))
        first=self.run_job(self.submit(service,symbol='GOOGL',filing_id=filing),service)
        second=self.run_job(self.submit(service,symbol='GOOG',filing_id=filing),service)
        self.assertEqual(first.state,'succeeded',first.receipt());self.assertEqual(second.state,'succeeded',second.receipt())
        self.assertEqual(first.fingerprint,second.fingerprint);self.assertNotEqual(first.request_id,second.request_id)
        self.assertEqual(first.symbol,'GOOGL');self.assertEqual(second.symbol,'GOOG')
        self.assertEqual(first.result['version_id'],second.result['version_id']);self.assertEqual(self.f.provider.calls,1)
        self.assertTrue(all(url.startswith('https://data.sec.gov/submissions/CIK0001652044') for url,_ in self.metadata_calls))

    def test_prepared_known_plan_delegates_unchanged_and_unconfigured_issuer_blocks(self):
        # This known fixture source is exactly the existing operator path.
        raw=('<html><p>'+gt.QUOTE+'</p></html>').encode()
        plan=PreparedResearchPlan('authored-known',self.config,sha256(raw).hexdigest(),sha256(gt.QUOTE.encode()).hexdigest())
        known=OwnerGenerationService(self.jobs,plans=(plan,),dependencies=self.known_dependencies,cost_db_path=self.f.cost_db,now=lambda:self.clock)
        service=self.make_service(known=known)
        job=self.submit(service)
        self.assertEqual(set(job.payload),{'filing_id','plan_id'})
        result=self.run_job(job,service)
        self.assertEqual(result.state,'succeeded',result.receipt());self.assertEqual(self.entries,0)
        self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[])
        disabled=self.make_service(policies=())
        unprepared=self.submit(disabled,filing_id='sec:0001045810:0001045810-26-999993')
        self.assertEqual(unprepared.state,'blocked');self.assertEqual(unprepared.error_code,'needs_source_selection')

    def test_exhausted_inactive_or_wrong_canonical_budget_blocks_before_any_source(self):
        reservation=self.f.budget.reserve('other-authorized-authored-operation',self.config.cap_usd)
        self.f.budget.retain_unknown(reservation)
        blocked=self.run_job(self.submit())
        self.assertEqual(blocked.error_code,'budget_exhausted')
        self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[]);self.assertEqual(self.f.provider.calls,0)
        self.f.budget.settle(reservation,Decimal('0'))
        self.clock='2026-11-19T00:00:00Z'
        blocked=self.run_job(self.submit())
        self.assertEqual(blocked.error_code,'budget_exhausted')
        self.assertEqual(self.metadata_calls,[])
        self.clock=gt.NOW
        @contextmanager
        def other(config):
            with PilotBudgetLedger(self.f.directory/'other-ledger.sqlite',period_start=config.period_start,period_end=config.period_end,cap_usd=config.cap_usd,now=lambda:self.clock) as budget:
                yield GenerationDependencies(PreparedMetadataService(self.sec,symbol=config.company_symbol,filing_id=config.filing_id),self.documents,self.f.provider,budget,self.f.store)
        service=self.make_service(dependencies=other)
        blocked=self.run_job(self.submit(service),service)
        self.assertEqual(blocked.error_code,'budget_exhausted');self.assertEqual(self.metadata_calls,[])

    def test_open_ended_grant_keeps_curated_policy_available_after_old_cutoff(self):
        options = dict(period_start=self.config.period_start, period_end=self.config.period_end,
                       cap_usd=self.config.cap_usd)
        enable_open_ended(self.f.cost_db, **options)
        self.f.budget.close()
        self.clock = self.config.period_end
        self.f.budget = PilotBudgetLedger(self.f.cost_db, **options, open_ended=True, now=lambda: self.clock)

        job = self.submit()
        completed = self.run_job(job)
        self.assertEqual(completed.state, 'succeeded', completed.receipt())
        self.assertEqual(completed.fingerprint, job.fingerprint)
        self.assertEqual(self.f.provider.calls, 1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'], Decimal('.005'))

    def test_missing_or_expired_wrong_company_previous_blocks_before_any_source(self):
        for previous in ('research:'+'b'*64,):
            result=self.run_job(self.submit(previous_version_id=previous))
            self.assertEqual(result.error_code,'evidence_unavailable')
        foreign=owner_fixture.fixture(symbol='GOOG');self.f.store.save_version(foreign,storage_basis='Authored foreign fixture')
        result=self.run_job(self.submit(previous_version_id=foreign.id));self.assertEqual(result.error_code,'evidence_unavailable')
        expired=owner_fixture.fixture(event='expired-auto-previous',expiry='2026-11-18T20:00:01Z')
        self.f.store.save_version(expired,storage_basis='Authored expired fixture')
        self.clock='2026-11-18T20:00:02Z'
        result=self.run_job(self.submit(previous_version_id=expired.id));self.assertEqual(result.error_code,'evidence_unavailable')
        self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[]);self.assertEqual(self.f.provider.calls,0)

    def test_unsupported_form_ambiguous_missing_witness_and_absent_filing_never_pay(self):
        self.metadata_payload=self.payload(forms=['6-K'])
        first=self.run_job(self.submit());self.assertEqual(first.error_code,'needs_source_selection');self.assertEqual(self.body_calls,[])
        self.metadata_payload=self.payload();self.clear_metadata();self.raw=RAW+RAW
        second=self.run_job(self.submit());self.assertEqual(second.error_code,'needs_source_selection')
        self.raw=RAW.replace(UNIT.encode(),b'Unit absent')
        third=self.run_job(self.submit());self.assertEqual(third.error_code,'needs_source_selection')
        self.metadata_payload=self.payload(accessions=('0001045810-26-999990',));self.clear_metadata()
        fourth=self.run_job(self.submit());self.assertEqual(fourth.error_code,'needs_source_selection')
        self.assertEqual(self.f.provider.calls,0);self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_failed_provider_holds_and_failed_same_admission_blocks_even_changed_source(self):
        self.f.provider.fail=True
        first=self.run_job(self.submit());self.assertEqual(first.state,'failed')
        held=self.f.budget.snapshot()['committed_usd'];self.assertEqual(held,Decimal('.05'))
        self.raw=RAW+b'<!--changed after unknown failure-->';self.f.provider.fail=False
        entries=self.entries
        second=self.run_job(self.submit())
        self.assertEqual(second.state,'blocked');self.assertEqual(self.entries,entries)
        self.assertEqual(len(self.body_calls),1);self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],held)
        self.assertNotIn('SENTINEL',str(first.receipt()))

    def test_interrupted_restart_fails_once_no_hash_or_request_id_can_retry_it(self):
        queued=self.submit();self.jobs.claim(queued.job_id)
        self.assertEqual(self.jobs.recover_interrupted(),1)
        self.raw=RAW+b'<!--different snapshot-->'
        blocked=self.run_job(self.submit())
        self.assertEqual(blocked.state,'blocked');self.assertEqual(blocked.error_code,'interrupted')
        self.assertEqual(self.entries,0);self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[])
        self.assertEqual(self.submit(request_id=queued.request_id).state,'failed')

    def test_policy_replacement_keeps_original_request_receipt_and_queued_work_cannot_use_new_rule(self):
        request_id=str(uuid.uuid4());queued=self.submit(request_id=request_id)
        policy=replace(self.policy,template_id='explicit-new-server-revision')
        revised=self.make_service(policies=(policy,))
        self.assertEqual(self.submit(revised,request_id=request_id),queued)
        blocked=self.run_job(queued,revised)
        self.assertEqual(blocked.error_code,'needs_source_selection');self.assertEqual(self.entries,0)
        # A new request under a separately explicit server policy is new work.
        self.assertNotEqual(self.submit(revised).fingerprint,queued.fingerprint)

    def test_period_or_previous_access_ending_during_metadata_does_not_start_body(self):
        original=self.metadata_fetch
        def expires_during_metadata(url,**bounds):
            response=original(url,**bounds);self.clock='2026-11-19T00:00:00Z';return response
        self.sec.fetcher=expires_during_metadata
        result=self.run_job(self.submit())
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'budget_exhausted')
        self.assertEqual(len(self.metadata_calls),1)
        self.assertEqual(self.body_calls,[])
        self.assertEqual(self.f.provider.calls,0)
        self.clock=gt.NOW;self.clear_metadata()
        previous=owner_fixture.fixture(event='expires-during-metadata',expiry='2026-11-18T20:00:01Z',
            clocks=('2026-11-18T19:30:00Z','2026-11-18T19:30:01Z'))
        self.f.store.save_version(previous,storage_basis='Authored previous private source expiry')
        def previous_expires(url,**bounds):
            response=original(url,**bounds);self.clock='2026-11-18T20:00:02Z';return response
        self.sec.fetcher=previous_expires
        result=self.run_job(self.submit(previous_version_id=previous.id))
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'evidence_unavailable')
        self.assertEqual(self.body_calls,[]);self.assertEqual(self.f.provider.calls,0)

    def test_period_ending_during_index_does_not_start_exhibit_body(self):
        self.metadata_payload=self.payload(forms=['8-K'])
        descriptor=research_api.normalize_submissions(research_api.COMPANY_BY_SYMBOL['NVDA'],self.metadata_payload,'2026-11-18T18:00:00Z')[0][0]
        index_body,parent,_=authored_index(descriptor)
        selected=SelectionRule('authored-auto-earnings','index_bound_ex99_1',('8-K',),rule().passages)
        service=self.make_service(policies=(replace(self.policy,rules=(selected,)),))
        def expires_at_index(request,**bounds):
            self.body_calls.append((request.full_url,bounds))
            self.assertEqual(request.full_url,parent.index_url)
            self.clock='2026-11-19T00:00:00Z'
            return FetchResponse(200,index_body,request.full_url)
        self.documents.fetcher=expires_at_index
        result=self.run_job(self.submit(service),service)
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'budget_exhausted')
        self.assertEqual(len(self.body_calls),1);self.assertTrue(self.body_calls[0][0].endswith('-index.htm'))
        self.assertEqual(self.f.provider.calls,0);self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_source_crossing_active_period_or_grant_boundary_refuses_before_model_reservation(self):
        original=self.body_fetch
        def fetch(request,**bounds):
            response=original(request,**bounds);self.clock='2026-11-19T00:00:00Z';return response
        self.documents.fetcher=fetch
        result=self.run_job(self.submit())
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'budget_exhausted')
        self.assertEqual(len(self.body_calls),1);self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)
        self.clock=gt.NOW
        expiring=replace(self.policy,template=replace(self.config,source_permissions=replace(self.config.source_permissions,expires_at='2026-11-18T20:00:01Z')))
        def expires(request,**bounds):
            response=original(request,**bounds);self.clock='2026-11-18T20:00:02Z';return response
        self.documents.fetcher=expires
        service=self.make_service(policies=(expiring,))
        result=self.run_job(self.submit(service),service)
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'evidence_unavailable')
        self.assertEqual(self.f.provider.calls,0);self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_corrupt_success_result_is_not_permission_for_fresh_inference(self):
        first=self.run_job(self.submit())
        changed=dict(first.result,event_id='sec:0001045810:0001045810-26-999990')
        with self.jobs._connection() as connection:
            connection.execute('UPDATE jobs SET result=? WHERE job_id=?',(json.dumps(changed),first.job_id))
        result=self.run_job(self.submit())
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'evidence_unavailable')
        self.assertEqual(len(self.body_calls),2);self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('.005'))

    def test_invalid_template_limits_context_rules_and_ledger_sharing_refuse(self):
        financial=ft.f.parse_financial_context(ft.value(),company_id='0001045810')
        for cfg in (replace(self.config,financial_context=financial),replace(self.config,baseline_source=gt.g.BaselineSource(gt.BASELINE_FILING)),
                    replace(self.config,maximum_excerpt_characters=200,current_context=DocumentWindow(10000,200)),replace(self.config,start_character=1),
                    replace(self.config,cap_usd=Decimal('20.01')),replace(self.config,execution=replace(self.config.execution,maximum_cost_usd=Decimal('.21')))):
            with self.assertRaises(JobError):replace(self.policy,template=cfg)
        with self.assertRaises(JobError):replace(self.policy,rules=(rule(),rule()))
        with self.assertRaises(JobError):self.make_service(policies=(self.policy,self.policy))
        with self.assertRaises(JobError):self.make_service(policies=(self.policy,)*17)
        for changes in ({'symbol':'wrong'},{'filing_id':'https://arbitrary.invalid/source'}, {'filing_id':gt.FILING.replace('0001045810:','0000320193:')}):
            with self.assertRaises(JobError):self.submit(**changes)
        self.assertEqual(self.metadata_calls,[])

    def test_legacy_metadata_unshared_throttle_or_test_provider_cannot_contact_sources(self):
        @contextmanager
        def legacy(config):yield GenerationDependencies(self.f.metadata,self.documents,self.f.provider,self.f.budget,self.f.store)
        service=self.make_service(dependencies=legacy)
        result=self.run_job(self.submit(service),service)
        self.assertEqual(result.error_code,'provider_unavailable')
        self.documents.throttle=gt.Throttle()
        result=self.run_job(self.submit());self.assertEqual(result.error_code,'provider_unavailable')
        self.documents.throttle=self.sec.throttle
        self.f.provider.identity=replace(self.f.provider.identity,is_test=True)
        result=self.run_job(self.submit());self.assertEqual(result.error_code,'provider_unavailable')
        self.assertEqual(self.metadata_calls,[]);self.assertEqual(self.body_calls,[])


class FilingWatchRetryTests(unittest.TestCase):
    def setUp(self):
        fixture = OwnerAutoGenerationTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.fixture = fixture
        self.jobs = fixture.jobs
        self.owner = Mock()
        self.owner.drafts.return_value = {'items': []}
        self.event = gt.FILING
        self.initial_id = filing_watch_request_id(self.event)
        self.retry_id = filing_watch_retry_request_id(self.event)
        url = research_api.filing_url('0001045810', self.event.rsplit(':', 1)[-1], 'authored-0.htm')
        self.item = {'symbol': 'NVDA', 'event_id': self.event, 'form': '10-Q', 'published_at': '2026-11-17T18:00:00Z',
                     'source_url': url, 'status': 'pending'}
        self.watch_path = fixture.f.directory / 'watch.json'
        self.watch = self.make_watch()
        state = self.watch._load()
        state.update(started_at=fixture.clock, last_checked_at=fixture.clock, next_check_at='2026-11-19T00:00:00Z',
                     status='active', items=[self.item])
        self.watch._save(state)
        self.assistant = self.make_assistant()

    def now(self):
        return self.fixture.clock

    def make_watch(self, *, policy=None):
        return OwnerFilingWatch(path=self.watch_path, research_db=self.fixture.f.research_db, sec_client=self.fixture.sec,
            source_basis=self.fixture.config.source_permissions.basis, policies=(policy or self.fixture.policy,),
            now=self.now, budget_snapshot=self.fixture.f.budget.snapshot)

    def make_assistant(self, *, policy=None):
        generation = self.fixture.make_service(policies=(policy or self.fixture.policy,))
        return PrivateAssistantService(self.owner, self.jobs, generation=generation, now=self.now, filing_watch=self.watch)

    def advance(self, *, minutes=0, seconds=0):
        self.fixture.clock = _stamp(_instant(self.fixture.clock) + timedelta(minutes=minutes, seconds=seconds))

    def finish_initial(self, fetcher):
        self.fixture.documents.fetcher = fetcher
        self.watch.tick(self.assistant)
        result = self.assistant.run_one()
        self.assertEqual(result.request_id, self.initial_id)
        self.assertEqual(self.jobs.research_for_filing(self.event), (result,))
        return result

    def transient_initial(self):
        job = self.finish_initial(Mock(side_effect=error.URLError(TimeoutError('offline test timeout'))))
        self.assertEqual((job.state, job.error_code), ('failed', WATCH_TRANSIENT_ERROR))
        self.assertEqual(self.fixture.f.budget.connection.execute('SELECT COUNT(*) FROM reservations').fetchone()[0], 0)
        self.assertEqual(self.fixture.f.provider.calls, 0)
        return job

    def test_one_retry_after_delay_runs_once_across_restart_without_mutating_original(self):
        original = self.transient_initial()
        self.advance(minutes=14, seconds=59)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))
        self.advance(seconds=1)
        status, response, _ = request(self.assistant, '/owner/v1/filing-watch')
        self.assertEqual(status, 200)
        self.assertEqual(response['items'][0]['status'], 'failed')
        self.assertIsNone(self.jobs.get_request(self.retry_id))

        self.watch = self.make_watch()
        self.assistant = self.make_assistant()
        self.watch.tick(self.assistant)
        queued = self.jobs.get_request(self.retry_id)
        self.assertEqual((queued.state, queued.payload['retry_of'], queued.fingerprint, queued.version_id),
                         ('queued', original.job_id, original.fingerprint, original.version_id))
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], 0)
        self.assertEqual(self.jobs.get(original.job_id), original)
        self.watch.tick(self.assistant)
        self.assertEqual(len(self.jobs.research_for_filing(self.event)), 2)

        self.assistant = self.make_assistant()
        self.fixture.documents.fetcher = self.fixture.body_fetch
        result = self.assistant.run_one()
        self.assertEqual((result.job_id, result.state), (queued.job_id, 'succeeded'), result.receipt())
        self.assertEqual(self.fixture.f.provider.calls, 1)
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], Decimal('.005'))
        self.assertEqual(self.fixture.f.budget.connection.execute('SELECT COUNT(*) FROM reservations').fetchone()[0], 1)
        self.assertEqual(self.jobs.get(original.job_id), original)
        self.advance(minutes=15)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.assistant.run_one())

    def test_second_transient_failure_never_creates_a_third_job(self):
        self.transient_initial()
        self.advance(minutes=15)
        self.watch.tick(self.assistant)
        result = self.assistant.run_one()
        self.assertEqual((result.request_id, result.state, result.error_code), (self.retry_id, 'failed', 'generation_failed'))
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertEqual(len(self.jobs.research_for_filing(self.event)), 2)
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], 0)

    def test_manual_job_admitted_during_retry_download_takes_precedence_before_debit(self):
        self.transient_initial()
        self.advance(minutes=15)
        self.watch.tick(self.assistant)
        manual = None

        def fetch(request, **bounds):
            nonlocal manual
            manual = self.assistant.submit_research({'request_id': str(uuid.uuid4()), 'symbol': 'NVDA',
                                                     'filing_id': self.event, 'previous_version_id': None})
            return self.fixture.body_fetch(request, **bounds)

        self.fixture.documents.fetcher = fetch
        result = self.assistant.run_one()
        self.assertEqual((result.request_id, result.state, result.error_code), (self.retry_id, 'blocked', 'superseded_by_owner_request'))
        self.assertEqual(self.jobs.get(manual.job_id).state, 'queued')
        self.assertEqual(self.fixture.f.provider.calls, 0)
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], 0)
        self.fixture.documents.fetcher = self.fixture.body_fetch
        completed = self.assistant.run_one()
        self.assertEqual((completed.job_id, completed.state), (manual.job_id, 'succeeded'), completed.receipt())
        self.assertEqual(self.fixture.f.provider.calls, 1)
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], Decimal('.005'))

    def test_manual_job_already_admitted_takes_precedence_over_automatic_retry(self):
        self.transient_initial()
        self.advance(minutes=15)
        manual = self.assistant.submit_research({'request_id': str(uuid.uuid4()), 'symbol': 'NVDA',
                                                 'filing_id': self.event, 'previous_version_id': None})
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))
        self.fixture.documents.fetcher = self.fixture.body_fetch
        result = self.assistant.run_one()
        self.assertEqual((result.job_id, result.state), (manual.job_id, 'succeeded'), result.receipt())
        self.assertEqual(self.fixture.f.provider.calls, 1)

    def test_current_policy_budget_descriptor_and_reserved_ids(self):
        self.transient_initial()
        self.advance(minutes=15)
        for identifier in (self.initial_id, self.retry_id):
            with self.assertRaises(AssistantError):
                self.assistant.submit_research({'request_id': identifier, 'symbol': 'NVDA', 'filing_id': self.event,
                                                'previous_version_id': None})
        changed = replace(self.fixture.policy, template_id='changed-policy')
        self.make_watch(policy=changed).tick(self.make_assistant(policy=changed))
        self.assertIsNone(self.jobs.get_request(self.retry_id))
        hold = self.fixture.f.budget.reserve('unrelated-allowance', self.fixture.config.cap_usd)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))
        self.fixture.f.budget.settle(hold, Decimal(0))
        self.watch.tick(self.assistant)
        self.fixture.metadata_payload['filings']['recent']['primaryDocument'] = ['different-primary.htm']
        self.fixture.clear_metadata()
        self.fixture.documents.fetcher = Mock()
        result = self.assistant.run_one()
        self.assertEqual((result.error_code, result.state), ('source_changed', 'blocked'))
        self.fixture.documents.fetcher.assert_not_called()
        self.assertEqual(self.fixture.f.provider.calls, 0)

    def test_unknown_paid_provider_failure_never_retries(self):
        self.fixture.f.provider.fail = True
        original = self.finish_initial(self.fixture.body_fetch)
        self.assertEqual((original.error_code, original.state), ('generation_failed', 'failed'))
        self.assertEqual(self.fixture.f.provider.calls, 1)
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], Decimal('.05'))
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))

    def test_paid_rejected_output_never_retries(self):
        provider = self.fixture.f.provider
        synthesize = provider.synthesize

        def reject(packet, limits):
            response = synthesize(packet, limits)
            response['draft']['packet_hash'] = '0' * 64
            return response

        provider.synthesize = reject
        original = self.finish_initial(self.fixture.body_fetch)
        self.assertEqual((original.error_code, original.state), ('answer_rejected', 'failed'))
        self.assertEqual(self.fixture.f.budget.snapshot()['committed_usd'], Decimal('.005'))
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))

    def test_ambiguous_interruption_never_retries(self):
        self.watch.tick(self.assistant)
        self.jobs.claim()
        self.assertEqual(self.jobs.recover_interrupted(), 1)
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))

    def test_wrong_transport_target_cannot_be_a_typed_retry(self):
        wrong = TransientSECDocumentError('authored invalid route', source_url=self.item['source_url'] + '?wrong')
        original = self.finish_initial(Mock(side_effect=wrong))
        self.assertEqual(original.error_code, 'generation_failed')
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))

    def test_unsupported_layout_never_retries(self):
        self.fixture.raw = b'<html><p>An unsupported authored layout.</p></html>'
        original = self.finish_initial(self.fixture.body_fetch)
        self.assertEqual((original.state, original.error_code), ('blocked', 'needs_source_selection'))
        self.advance(minutes=16)
        self.watch.tick(self.assistant)
        self.assertIsNone(self.jobs.get_request(self.retry_id))


if __name__=='__main__':unittest.main()

"""Prepared jobs composed with authored transports/providers and temporary SQLite.

Non-test-shaped provider metadata exercises private projection, not actual AI or
human review. No operator files, external source, credentials or model requests.
"""
from contextlib import contextmanager
from dataclasses import replace
from decimal import Decimal
from hashlib import sha256
from pathlib import Path
import sqlite3
import threading
import unittest
from unittest.mock import Mock, patch
import uuid

from backend import owner_generation as generation
from backend import owner_jobs as jobs
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.owner_projection import project_owner_draft
from backend.research import ProviderIdentity
from backend.storage import PilotStore
from backend.research_api import SubmissionsSnapshot, SECDeadlineError, SECClient
from tests import test_generate_research as fixture
from tests import test_owner_api as owner_fixture
from backend.source_documents import DocumentWindow
from backend.documents import _normalize_snapshot


RAW=('<html><p>'+fixture.QUOTE+'</p></html>').encode()
RAW_HASH=sha256(RAW).hexdigest()
NORMAL_HASH=sha256(fixture.QUOTE.encode()).hexdigest()


class OwnerGenerationTests(unittest.TestCase):
    def setUp(self):
        self.f=fixture.GenerationTests();self.f.setUp();self.addCleanup(self.f.tearDown)
        self.f.provider.identity=ProviderIdentity('offline-fixture','fixture-generation-model',False)
        self.config=replace(self.f.config,source_permissions=replace(self.f.config.source_permissions,excerpt_display=False,derivative_display=False))
        self.jobs=jobs.JobStore(self.f.directory/'jobs.sqlite',now=lambda:fixture.NOW)
        self.plan=generation.PreparedResearchPlan('fictional-current-v1',self.config,RAW_HASH,NORMAL_HASH)
        self.entries=0
        self.service=self.service_for(self.plan)

    @contextmanager
    def dependencies(self,plan):
        self.entries+=1
        with PilotStore(self.f.research_db) as store, PilotBudgetLedger(self.f.cost_db,period_start=plan.config.period_start,
                period_end=plan.config.period_end,cap_usd=plan.config.cap_usd,now=lambda:fixture.NOW) as budget:
            yield generation.GenerationDependencies(self.f.metadata,self.f.documents,self.f.provider,budget,store)

    def service_for(self,*plans,dependencies=None,cost_db_path=None):
        return generation.OwnerGenerationService(self.jobs,plans=plans,dependencies=dependencies or self.dependencies,
                        cost_db_path=cost_db_path or self.f.cost_db,now=lambda:fixture.NOW)

    def submit(self,service=None,**changes):
        values=dict(request_id=str(uuid.uuid4()),symbol='NVDA',filing_id=fixture.FILING,previous_version_id=None)
        values.update(changes)
        return (service or self.service).submit(**values)

    def run_job(self,job,service=None):
        return (service or self.service).execute(self.jobs.claim(job.job_id))

    def test_real_composition_source_hash_core_ledger_save_reopen_owner_private(self):
        queued=self.submit();result=self.run_job(queued)
        self.assertEqual(result.state,'succeeded',result.receipt())
        self.assertEqual(set(result.result),{'schema_version','version_id','event_id','previous_version_id','change_kind','source_checked_at'})
        self.assertEqual(result.result['change_kind'],'initial_research')
        self.assertEqual(result.result['source_checked_at'],'2026-11-18T19:00:00Z')
        self.assertEqual(result.result['event_id'],fixture.FILING)
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.f.doc_calls),1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('0.005'))
        with PilotStore(self.f.research_db,read_only=True) as store:
            version=store.get_version(result.result['version_id'])
            owner=project_owner_draft(version,company=generation.COMPANY_BY_SYMBOL['NVDA'],now=fixture.NOW)
            self.assertEqual(owner['publication_status'],'unpublished');self.assertEqual(owner['review_status'],'not_verified')
            self.assertTrue(all(not s['permissions']['excerpt_display'] and not s['permissions']['derivative_display'] for s in owner['sources']))
            self.assertIsNone(store.get_published(version.id,at=fixture.NOW))
        self.assertEqual(self.jobs.get(result.job_id).receipt(),result.receipt())

    def test_same_request_replay_and_new_uuid_reuse_no_reacquisition_or_model(self):
        request_id=str(uuid.uuid4())
        first=self.run_job(self.submit(request_id=request_id))
        replay=self.submit(request_id=request_id)
        self.assertEqual(first.job_id,replay.job_id)
        second=self.run_job(self.submit(previous_version_id=first.result['version_id']))
        self.assertNotEqual(first.request_id,second.request_id)
        self.assertNotEqual(first.job_id,second.job_id)
        self.assertEqual(first.result['version_id'],second.result['version_id'])
        self.assertEqual(second.result['change_kind'],'unchanged')
        self.assertEqual(first.result['source_checked_at'],second.result['source_checked_at'])
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.f.doc_calls),1)

    def test_already_queued_duplicate_reuses_first_result_without_second_attempt(self):
        first,second=self.submit(),self.submit()
        self.run_job(first);self.run_job(second)
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.f.doc_calls),1)
        self.assertEqual(self.jobs.get(first.job_id).result['version_id'],self.jobs.get(second.job_id).result['version_id'])

    def test_unknown_exact_filing_blocks_without_dependencies_or_spend(self):
        unsupported=self.submit(filing_id=fixture.FILING[:-1]+'2')
        self.assertEqual(unsupported.state,'blocked')
        self.assertEqual(unsupported.error_code,'needs_source_selection')
        self.assertEqual(self.entries,0);self.assertEqual(self.f.provider.calls,0);self.assertEqual(self.f.doc_calls,[])
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)
        for changes in ({'symbol':'WRONG'},{'filing_id':fixture.FILING.replace('0001045810:','0000320193:')},
                        {'filing_id':'https://untrusted.invalid'}):
            with self.assertRaises(jobs.JobError):self.submit(**changes)

    def test_changed_raw_or_normalized_source_blocks_before_provider_and_reservation(self):
        for name,change in [('raw',{'raw_sha256':'a'*64}),('normalized',{'normalized_sha256':'b'*64})]:
            with self.subTest(name=name):
                plan=replace(self.plan,plan_id='mismatch-'+name,**change)
                service=self.service_for(plan)
                result=self.run_job(self.submit(service),service)
                self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'source_changed')
        self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.connection.execute('SELECT COUNT(*) FROM reservations').fetchone()[0],0)

    def test_wrong_previous_company_or_missing_version_blocks_before_sources(self):
        initial=self.run_job(self.submit())
        foreign=owner_fixture.fixture(symbol='GOOG')
        self.f.store.save_version(foreign,storage_basis='Authored unrelated-company fixture only.')
        wrong=self.run_job(self.submit(previous_version_id=foreign.id))
        self.assertEqual(wrong.error_code,'evidence_unavailable')
        missing='research:'+'c'*64
        result=self.run_job(self.submit(previous_version_id=missing))
        self.assertEqual(result.error_code,'evidence_unavailable')
        self.assertEqual(result.state,'blocked')
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.f.doc_calls),1)
        # A bad prior-version request does not poison reuse for a valid new request.
        self.assertEqual(self.run_job(self.submit()).state,'succeeded')
        self.assertEqual(self.f.provider.calls,1)

    def test_provider_failure_retains_hold_and_new_request_is_not_retry_permission(self):
        self.f.provider.fail=True
        failed=self.run_job(self.submit())
        self.assertEqual(failed.state,'failed')
        self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],self.config.execution.maximum_cost_usd)
        second=self.run_job(self.submit())
        self.assertEqual(second.state,'blocked');self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(len(self.f.doc_calls),1)
        self.assertNotIn('SENTINEL',str(failed.receipt()))

    def test_restart_interrupted_record_never_runs_provider_again(self):
        first=self.submit();self.jobs.claim(first.job_id)
        self.assertEqual(jobs.JobStore(self.jobs.path,now=lambda:fixture.NOW).recover_interrupted(),1)
        second=self.run_job(self.submit())
        self.assertEqual(second.state,'blocked');self.assertEqual(second.error_code,'interrupted')
        self.assertEqual(self.entries,0);self.assertEqual(self.f.provider.calls,0)

    def test_canonical_ledger_and_same_period_cap_required_before_source(self):
        wrong=self.service_for(self.plan,cost_db_path=self.f.directory/'other-cost.sqlite')
        result=self.run_job(self.submit(wrong),wrong)
        self.assertEqual(result.state,'failed')
        self.assertEqual(self.f.doc_calls,[]);self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)
        with self.assertRaises(jobs.JobError):self.service_for(self.plan,cost_db_path=self.jobs.path)
        with self.assertRaises(jobs.JobError):replace(self.plan,config=replace(self.config,cap_usd=Decimal('20.01')))

    def test_existing_shared_budget_exhaustion_blocks_before_acquisition(self):
        reservation=self.f.budget.reserve('other-explicit-fixture-job',self.config.cap_usd)
        self.f.budget.retain_unknown(reservation)
        result=self.run_job(self.submit())
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'budget_exhausted')
        self.assertEqual(self.f.doc_calls,[]);self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],self.config.cap_usd)

    def test_plan_identity_revision_policy_and_callid_independence(self):
        self.assertEqual(self.plan.fingerprint,replace(self.plan,config=replace(self.config,call_id='different-unused-legacy-call')).fingerprint)
        self.assertNotEqual(self.plan.fingerprint,replace(self.plan,plan_id='revision2').fingerprint)
        self.assertNotEqual(self.plan.fingerprint,replace(self.plan,raw_sha256='a'*64).fingerprint)
        with self.assertRaises(jobs.JobError):self.service_for(self.plan,self.plan)
        with self.assertRaises(jobs.JobError):replace(self.plan,config=replace(self.config,baseline_source=fixture.g.BaselineSource(fixture.BASELINE_FILING)))
        with self.assertRaises(jobs.JobError):replace(self.plan,normalized_sha256='bad')

    def test_updated_plan_before_claim_blocks_without_using_new_selection(self):
        queued=self.submit()
        new=self.service_for(replace(self.plan,plan_id='new-revision'))
        result=self.run_job(queued,new)
        self.assertEqual(result.state,'blocked');self.assertEqual(result.error_code,'needs_source_selection')
        self.assertEqual(self.entries,0)

    def test_refresh_same_bytes_different_retrieval_is_not_changed_source(self):
        first=self.run_job(self.submit())
        self.f.documents.now=lambda:'2026-11-18T19:30:00Z'
        updated=self.service_for(replace(self.plan,plan_id='explicit-review-revision2'))
        second=self.run_job(self.submit(updated,previous_version_id=first.result['version_id']),updated)
        self.assertEqual(second.state,'succeeded',second.receipt())
        self.assertNotEqual(second.result['version_id'],first.result['version_id'])
        self.assertEqual(second.result['change_kind'],'same_source_new_draft')
        self.assertEqual(second.result['source_checked_at'],'2026-11-18T19:30:00Z')
        self.assertEqual(self.f.provider.calls,2)

    def test_changed_snapshot_and_new_filing_have_distinct_delta(self):
        first=self.run_job(self.submit())
        raw=('<html><p>'+fixture.QUOTE+'</p><!--authored markup revision--></html>').encode()
        old_fetch=self.f.documents.fetcher
        self.f.documents.fetcher=lambda req,**kwargs:FetchResponse(200,raw,req.full_url)
        changed_plan=replace(self.plan,plan_id='explicit-changed-snapshot',raw_sha256=sha256(raw).hexdigest())
        updated=self.service_for(changed_plan)
        changed=self.run_job(self.submit(updated,previous_version_id=first.result['version_id']),updated)
        self.assertEqual(changed.result['change_kind'],'changed_source_snapshot',changed.receipt())
        filing=fixture.FILING[:-1]+'2'
        self.f.metadata=fixture.Metadata(fixture.brief()|{'id':filing,'filing_url':fixture.brief()['filing_url'].replace('999991/','999992/')})
        self.f.documents.fetcher=old_fetch
        fresh=self.service_for(replace(self.plan,plan_id='new-filing',config=replace(self.config,filing_id=filing)))
        next_result=self.run_job(self.submit(fresh,filing_id=filing,previous_version_id=first.result['version_id']),fresh)
        self.assertEqual(next_result.state,'succeeded',next_result.receipt())
        self.assertEqual(next_result.result['change_kind'],'new_filing')

    def test_aliases_reuse_one_issuer_result_but_keep_exact_request_symbol(self):
        filing='sec:0001652044:0001045810-26-999991'
        plan=replace(self.plan,config=replace(self.config,company_symbol='GOOGL',filing_id=filing))
        self.f.metadata=fixture.Metadata(fixture.brief()|{'symbol':'GOOGL','id':filing,
            'filing_url':'https://www.sec.gov/Archives/edgar/data/1652044/000104581026999991/fictional.htm'})
        service=self.service_for(plan)
        first=self.run_job(self.submit(service,symbol='GOOGL',filing_id=filing),service)
        second=self.run_job(self.submit(service,symbol='GOOG',filing_id=filing),service)
        self.assertEqual(first.state,'succeeded',first.receipt());self.assertEqual(second.state,'succeeded',second.receipt())
        self.assertEqual(first.symbol,'GOOGL');self.assertEqual(second.symbol,'GOOG')
        self.assertEqual(first.result['version_id'],second.result['version_id'])
        self.assertEqual(self.f.provider.calls,1);self.assertEqual(len(self.f.doc_calls),1)

    def test_three_same_snapshot_passages_acquire_once_keep_rights_and_all_evidence(self):
        main=fixture.QUOTE+' '+'m'*250
        context='Authored accounting context. '+'c'*250
        supporting='Authored supplementary business discussion. '+'s'*250
        raw=('<p>'+main+'</p><p>'+context+'</p><p>'+supporting+'</p>').encode()
        normalized,_=_normalize_snapshot(raw,'text/html')
        config=replace(self.config,maximum_excerpt_characters=200,
            current_context=DocumentWindow(len(main)+1,200),supporting_context=DocumentWindow(len(main)+1+len(context)+1,200))
        plan=replace(self.plan,config=config,raw_sha256=sha256(raw).hexdigest(),normalized_sha256=sha256(normalized.encode()).hexdigest())
        transport=Mock(side_effect=lambda req,**_:FetchResponse(200,raw,req.full_url))
        self.f.documents=DocumentClient('Authored test fixture@unit.invalid',throttle=self.f.throttle,fetcher=transport,now=lambda:'2026-11-18T19:00:00Z')
        service=self.service_for(plan)
        result=self.run_job(self.submit(service),service)
        self.assertEqual(result.state,'succeeded',result.receipt())
        transport.assert_called_once()
        packet=self.f.provider.packet
        self.assertEqual(len(packet.evidence),3)
        self.assertTrue(all(not e.permissions.excerpt_display and not e.permissions.derivative_display for e in packet.evidence))
        self.assertEqual(generation._snapshots(self.f.store.get_version(result.result['version_id'])),frozenset({(plan.normalized_sha256,plan.raw_sha256)}))
        self.assertTrue(any('three disjoint passages' in item for item in packet.unknowns))

    def test_same_client_replay_keeps_original_plan_even_after_server_revision(self):
        request_id=str(uuid.uuid4())
        queued=self.submit(request_id=request_id)
        revised=self.service_for(replace(self.plan,plan_id='revision-after-request'))
        self.assertEqual(self.submit(revised,request_id=request_id),queued)
        self.assertEqual(self.run_job(queued,revised).error_code,'needs_source_selection')
        missing=self.service_for()
        self.assertEqual(self.submit(missing,request_id=request_id).job_id,queued.job_id)
        with self.assertRaises(jobs.JobConflict):self.submit(revised,request_id=request_id,filing_id=fixture.FILING[:-1]+'2')
        self.assertEqual(self.entries,0)

    def test_blocked_unknown_plan_replay_never_turns_into_new_work(self):
        missing=self.service_for()
        request_id=str(uuid.uuid4())
        blocked=self.submit(missing,request_id=request_id)
        self.assertEqual(blocked.state,'blocked')
        self.assertEqual(self.submit(request_id=request_id),blocked)
        self.assertEqual(self.entries,0);self.assertEqual(self.f.provider.calls,0)

    def test_execute_requires_claim_and_replay_cannot_invoke_worker_twice(self):
        queued=self.submit()
        with self.assertRaises(jobs.JobError):self.service.execute(queued)
        result=self.run_job(queued)
        with self.assertRaises(jobs.JobError):self.service.execute(result)
        self.assertEqual(self.f.provider.calls,1)


class PreparedMetadataTests(unittest.TestCase):
    def payload(self):
        return {'cik':'0001045810','filings':{'recent':{'accessionNumber':['0001045810-26-999991'],
            'form':['10-Q'],'filingDate':['2026-11-17'],'primaryDocument':['synthetic-quarter.htm'],
            'acceptanceDateTime':['2026-11-17T18:00:00Z']}}}

    def test_construction_no_io_then_exact_descriptor_with_one_12_second_snapshot(self):
        client=Mock()
        service=generation.PreparedMetadataService(client,symbol='NVDA',filing_id=fixture.FILING,monotonic=lambda:100.)
        client.submissions_snapshot.assert_not_called()
        client.submissions_snapshot.return_value=SubmissionsSnapshot(self.payload(),'2026-11-18T18:00:00Z','cached_snapshot')
        result=service.feed(['NVDA'],'live')
        self.assertEqual(result['mode'],'live');self.assertEqual([item['id'] for item in result['items']],[fixture.FILING])
        client.submissions_snapshot.assert_called_once_with(generation.COMPANY_BY_SYMBOL['NVDA'],deadline=112.)
        client.submissions.assert_not_called()
        self.assertEqual(result['items'][0]['retrieved_at'],'2026-11-18T18:00:00Z')

    def test_wrong_company_issuer_identity_and_expired_snapshot_refused(self):
        client=Mock()
        service=generation.PreparedMetadataService(client,symbol='NVDA',filing_id=fixture.FILING,monotonic=lambda:0.)
        with self.assertRaises(jobs.JobError):service.feed(['GOOG'],'live')
        with self.assertRaises(jobs.JobError):service.feed(['NVDA'],'demo')
        client.submissions_snapshot.assert_not_called()
        wrong=self.payload();wrong['cik']='0000320193'
        client.submissions_snapshot.return_value=SubmissionsSnapshot(wrong,'2026-11-18T18:00:00Z','network')
        with self.assertRaises(ValueError):service.feed(['NVDA'],'live')
        clock=iter((0.,12.))
        service=generation.PreparedMetadataService(client,symbol='NVDA',filing_id=fixture.FILING,monotonic=lambda:next(clock))
        with self.assertRaises(SECDeadlineError):service.feed(['NVDA'],'live')

    def test_actual_sec_client_receives_deadline_and_preserves_cache_clock(self):
        import json
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            fetcher=Mock(return_value=json.dumps(self.payload()).encode())
            client=SECClient('Authored fixture fixture@unit.invalid',cache_dir=Path(directory),fetcher=fetcher,monotonic=lambda:20.)
            service=generation.PreparedMetadataService(client,symbol='NVDA',filing_id=fixture.FILING,monotonic=lambda:20.)
            with patch('backend.research_api.utc_now',return_value='2026-11-18T18:00:00Z'):
                first=service.feed(['NVDA'],'live');second=service.feed(['NVDA'],'live')
            fetcher.assert_called_once_with('https://data.sec.gov/submissions/CIK0001045810.json',deadline=32.)
            self.assertEqual(first,second)



if __name__=='__main__':unittest.main()

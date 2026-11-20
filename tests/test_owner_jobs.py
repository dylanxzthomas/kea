"""Temporary SQLite jobs, authored payloads; no actual source/provider/ledger."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
import stat
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
import uuid

from backend import owner_jobs as jobs


NOW = '2026-11-20T07:00:00.250000Z'
VERSION = 'research:' + 'a' * 64
FP = 'b' * 64


class OwnerJobTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / 'jobs.sqlite'
        self.store = jobs.JobStore(self.path, now=lambda: NOW)

    def submit(self, **changes):
        values = dict(request_id=str(uuid.uuid4()), kind='question', symbol='GOOG', version_id=VERSION,
                      payload={'question': 'Authored fixture only', 'nested': {'private': 'not-a-real-key'}}, fingerprint=FP)
        values.update(changes)
        return self.store.submit(**values)

    def test_exact_wire_roundtrip_and_private_payload_never_in_receipt(self):
        job = self.submit()
        receipt = job.receipt()
        self.assertEqual(set(receipt), {'schema_version','job_id','request_id','kind','state','symbol','version_id','created_at','updated_at','result','error'})
        self.assertEqual(receipt['schema_version'], 'assistant-job-v1')
        self.assertEqual(receipt['state'], 'queued')
        self.assertEqual(str(uuid.UUID(receipt['job_id'])), receipt['job_id'])
        self.assertEqual(receipt['created_at'], NOW)
        self.assertNotIn('not-a-real-key', json.dumps(receipt))
        copied = job.payload; copied['question'] = 'altered'
        self.assertEqual(jobs.JobStore(self.path).get(job.job_id).payload['question'], 'Authored fixture only')

    def test_idempotency_is_exact_request_and_works_after_reopen(self):
        request_id = str(uuid.uuid4())
        first = self.submit(request_id=request_id)
        self.assertEqual(self.submit(request_id=request_id).job_id, first.job_id)
        for mutation in ({'symbol':'NVDA'}, {'payload':{'question':'different'}}, {'fingerprint':'c'*64}, {'version_id':None}, {'kind':'research'}):
            with self.subTest(mutation=mutation), self.assertRaises(jobs.JobConflict):
                self.submit(request_id=request_id, **mutation)
        different = self.submit()
        self.assertNotEqual(different.job_id, first.job_id)
        self.assertEqual(self.store.find('question','GOOG',FP).job_id, different.job_id)

    def test_concurrent_duplicate_admission_and_claim_have_one_winner(self):
        request_id = str(uuid.uuid4())
        with ThreadPoolExecutor(max_workers=8) as executor:
            records = list(executor.map(lambda _: self.submit(request_id=request_id), range(16)))
        self.assertEqual(len({record.job_id for record in records}), 1)
        with ThreadPoolExecutor(max_workers=8) as executor:
            claims = list(executor.map(lambda _: self.store.claim(records[0].job_id), range(16)))
        self.assertEqual(sum(record is not None for record in claims), 1)
        self.assertEqual(self.store.get(records[0].job_id).state,'running')

    def test_one_running_across_instances_finish_unblocks_next_queued(self):
        first, second = self.submit(), self.submit()
        self.assertEqual(self.store.claim().job_id, first.job_id)
        other = jobs.JobStore(self.path, now=lambda: NOW)
        self.assertIsNone(other.claim(second.job_id))
        self.assertEqual(other.get(first.job_id).state, 'running')  # constructor never recovers a live worker
        result = {'schema_version':'owner-answer-v1','answer':'Authored answer'}
        finished = self.store.finish(first.job_id,state='succeeded',result=result)
        result['answer'] = 'altered'
        self.assertEqual(finished.result['answer'],'Authored answer')
        self.assertEqual(other.claim().job_id,second.job_id)
        self.assertEqual(other.get(first.job_id).receipt()['result'],finished.result)

    def test_recovery_fails_only_running_and_never_requeues_or_fakes_refund(self):
        running, queued = self.submit(),self.submit()
        self.store.claim(running.job_id)
        reopened = jobs.JobStore(self.path, now=lambda: NOW)
        self.assertEqual(reopened.recover_interrupted(),1)
        recovered = reopened.get(running.job_id).receipt()
        self.assertEqual(recovered['state'],'failed')
        self.assertEqual(recovered['error']['code'],'interrupted')
        self.assertIn('No automatic retry',recovered['error']['message'])
        self.assertIsNone(recovered['result'])
        self.assertEqual(reopened.recover_interrupted(),0)
        self.assertIsNone(reopened.claim(running.job_id))
        self.assertEqual(reopened.claim().job_id,queued.job_id)

    def test_terminal_repetition_idempotent_but_never_rewritten(self):
        record = self.submit()
        result = {'schema_version':'owner-answer-v1','answer':'Fixture'}
        first = self.store.finish(record.job_id,state='succeeded',result=result)
        self.assertEqual(self.store.finish(record.job_id,state='succeeded',result=result), first)
        for args in ({'state':'failed','error_code':'provider_failed'}, {'state':'succeeded','result':dict(result,answer='changed')}):
            with self.assertRaises(jobs.JobConflict): self.store.finish(record.job_id,**args)

    def test_static_errors_and_kind_specific_result_schema(self):
        record = self.submit()
        for args in ({'state':'failed','error_code':'raw-error-secret'}, {'state':'failed'},
                     {'state':'blocked','error_code':'provider_failed','result':{'raw':'private'}},
                     {'state':'succeeded','result':{'schema_version':'assistant-research-result-v1'}},
                     {'state':'running','error_code':'provider_failed'}):
            with self.subTest(args=args),self.assertRaises(jobs.JobError): self.store.finish(record.job_id,**args)
        blocked = self.store.finish(record.job_id,state='blocked',error_code='evidence_unavailable')
        self.assertEqual(blocked.receipt()['error'],{'code':'evidence_unavailable','message':jobs.ERROR_MESSAGES['evidence_unavailable']})
        research=self.submit(kind='research',version_id=None)
        self.assertEqual(self.store.finish(research.job_id,state='succeeded',result={'schema_version':'assistant-research-result-v1'}).state,'succeeded')

    def test_queue_bound_and_total_bound_fail_closed_without_deleting_history(self):
        queued=[self.submit() for _ in range(jobs.MAX_QUEUED)]
        with self.assertRaises(jobs.JobCapacity): self.submit()
        self.store.claim(queued[0].job_id)
        extra=self.submit()
        self.store.finish(extra.job_id,state='failed',error_code='provider_failed')
        with patch.object(jobs,'MAX_JOBS',jobs.MAX_QUEUED+1),self.assertRaises(jobs.JobCapacity): self.submit()
        self.assertEqual(self.store.get(extra.job_id).state,'failed')

    def test_json_bounds_invalid_shape_and_nan_fail_before_admission(self):
        bad=[{'payload':[]},{'payload':{'bad':float('nan')}},{'payload':{'bad':object()}},
             {'payload':{1:'bad'}},{'payload':{'bad':'é'*jobs.MAX_PAYLOAD_BYTES}},
             {'request_id':str(uuid.uuid4()).upper()},{'request_id':'not-uuid'},
             {'fingerprint':'F'*64},{'version_id':'wrong'},{'symbol':'goog'},{'kind':'other'}]
        nested={}
        for _ in range(14): nested={'nested':nested}
        bad.append({'payload':nested})
        for mutation in bad:
            with self.subTest(mutation=list(mutation)),self.assertRaises(jobs.JobError):self.submit(**mutation)
        record=self.submit()
        with self.assertRaises(jobs.JobError):self.store.finish(record.job_id,state='succeeded',result={'schema_version':'owner-answer-v1','answer':'x'*jobs.MAX_RESULT_BYTES})
        self.assertEqual(self.store.get(record.job_id).state,'queued')

    def test_clock_rollback_does_not_mutate_running_or_terminal_state(self):
        record=self.submit()
        self.store.now=lambda:'2026-11-19T00:00:00Z'
        with self.assertRaises(jobs.JobError):self.store.claim(record.job_id)
        self.assertEqual(self.store.get(record.job_id).state,'queued')
        self.store.now=lambda:NOW;self.store.claim(record.job_id)
        self.store.now=lambda:'2026-11-19T00:00:00Z'
        with self.assertRaises(jobs.JobError):self.store.finish(record.job_id,state='failed',error_code='interrupted')
        self.assertEqual(self.store.get(record.job_id).state,'running')

    def test_request_lookup_is_exact_and_survives_reopen(self):
        request_id=str(uuid.uuid4())
        self.assertIsNone(self.store.get_request(request_id))
        job=self.submit(request_id=request_id)
        self.assertEqual(jobs.JobStore(self.path).get_request(request_id),job)
        with self.assertRaises(jobs.JobError):self.store.get_request(request_id.upper())

    def test_internal_filtered_lookup_never_repoints_request_identity(self):
        succeeded=self.submit(symbol='GOOGL')
        self.store.finish(succeeded.job_id,state='succeeded',result={'schema_version':'owner-answer-v1'})
        queued=self.submit(symbol='GOOG')
        self.assertEqual(self.store.find('question',None,FP,states=('succeeded',),exclude_job_id=queued.job_id).job_id,succeeded.job_id)
        self.assertIsNone(self.store.find('question','GOOG',FP,states=('succeeded',)))
        for states in ((),('unknown',),['queued']*6,'running'):
            with self.assertRaises(jobs.JobError):self.store.find('question',None,FP,states=states)
        self.assertEqual(self.store.get(queued.job_id).request_id,queued.request_id)

    def test_job_file_is_private_and_existing_permissions_normalized_after_validation(self):
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode),0o600)
        os.chmod(self.path,0o644)
        jobs.JobStore(self.path)
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode),0o600)
        other=Path(self.directory.name)/'unrelated.sqlite'
        connection=sqlite3.connect(other)
        try:connection.execute('CREATE TABLE unrelated (value TEXT)');connection.commit()
        finally:connection.close()
        os.chmod(other,0o644)
        with self.assertRaises(jobs.JobError):jobs.JobStore(other)
        self.assertEqual(stat.S_IMODE(other.stat().st_mode),0o644)

    def test_other_database_not_adopted_or_migrated(self):
        other=Path(self.directory.name)/'other.sqlite'
        connection=sqlite3.connect(other)
        try:connection.execute('CREATE TABLE private_data (value TEXT)');connection.commit()
        finally:connection.close()
        with self.assertRaises(jobs.JobError):jobs.JobStore(other)
        connection=sqlite3.connect(other)
        try:self.assertEqual(connection.execute('PRAGMA user_version').fetchone()[0],0)
        finally:connection.close()


if __name__=='__main__':unittest.main()

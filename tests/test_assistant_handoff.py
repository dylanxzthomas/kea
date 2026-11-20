"""Authored existing SQLite/configs only; no real ledger/key/source/provider."""
from contextlib import closing
from decimal import Decimal
import fcntl
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import unittest
from unittest.mock import patch

from backend import assistant_handoff as handoff, assistant_runtime as runtime
from backend.budget import PilotBudgetLedger
from backend.owner_jobs import JobStore
from tests import test_assistant_runtime as fixture


NEXT_END='2026-11-23T00:00:00Z'


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.f=fixture.RuntimeTests();self.f.setUp();self.addCleanup(self.f.doCleanups)
        self.config=self.f.load()
        self.jobs=JobStore(self.config.job_db,now=lambda:fixture.NOW)
        self.lock=self.config.job_db.with_name(self.config.job_db.name+'.worker.lock')
        self.lock.write_bytes(b'');self.lock.chmod(0o600)
        self.legacy=self.f.root/'legacy.sqlite3'
        with PilotBudgetLedger(self.legacy,period_start='2026-11-01T00:00:00Z',period_end='2026-11-02T00:00:00Z',
                cap_usd=Decimal(20),now=lambda:'2026-11-01T12:00:00Z') as ledger:
            hold=ledger.reserve('authored-legacy-unknown',Decimal('.05'));ledger.retain_unknown(hold)
        self.legacy.chmod(0o600)
        self.destination=self.f.root/'successor'

    def options(self):
        return dict(legacy_cost_dbs=(self.legacy,),overall_ceiling=Decimal(20),successor_end=NEXT_END,now=lambda:fixture.END)

    def prepare(self,**changes):
        options=self.options()|dict(destination=self.destination,writers_stopped=True,old_process_exited=True)|changes
        return handoff.prepare(self.f.path,**options)

    def current(self):
        return PilotBudgetLedger(self.config.cost_db,period_start=fixture.START,period_end=fixture.END,
                                 cap_usd=Decimal(1),now=lambda:fixture.NOW)

    def rows(self,path=None):
        with closing(sqlite3.connect(path or self.config.cost_db)) as db:
            return (db.execute('SELECT * FROM periods ORDER BY id').fetchall(),db.execute('SELECT * FROM reservations ORDER BY id').fetchall())

    def test_default_preview_is_readonly_no_credentials_environment_clients_or_initialization(self):
        key=self.f.root/'never-read-key-file';key.write_text('AUTHORED-SECRET-DO-NOT-READ');key.chmod(0o600)
        self.f.load();before=self.f.tree();original=Path.open
        original_preview=handoff.preview
        def opened(path,*args,**kwargs):
            if path==key:raise AssertionError('Provider key file was read')
            return original(path,*args,**kwargs)
        with patch.object(Path,'open',opened),patch.object(runtime,'_credentials',side_effect=AssertionError('credentials')), \
             patch.object(runtime,'SECClient',side_effect=AssertionError('source client')), \
             patch.object(runtime,'OpenAIResearchProvider',side_effect=AssertionError('provider')), \
             patch.object(handoff,'preview',side_effect=lambda *args,**kwargs:original_preview(*args,**kwargs,now=lambda:fixture.NOW)):
            out,err=io.StringIO(),io.StringIO()
            status=handoff.main(['--config',str(self.f.path),'--legacy-cost-db',str(self.legacy),
                '--overall-ceiling','20','--successor-end',NEXT_END],out=out,err=err)
        self.assertEqual(status,2,err.getvalue())
        result=json.loads(out.getvalue())
        self.assertEqual(result['known_committed_usd'],'0.05')
        self.assertEqual(result['reason'],'await_current_period_end')
        self.assertEqual(Decimal(result['successor_cap_usd']),Decimal(1))  # old original grant is not enlarged
        self.assertNotIn('AUTHORED-SECRET',out.getvalue()+err.getvalue())
        self.assertEqual(self.f.tree(),before)

    def test_actual_or_full_maximum_holds_and_current_remaining_both_bound_cap(self):
        with self.current() as ledger:
            settled=ledger.reserve('settled',Decimal('.2'));ledger.settle(settled,Decimal('.1'))
            unknown=ledger.reserve('unknown',Decimal('.2'));ledger.retain_unknown(unknown)
            ledger.reserve('reserved',Decimal('.3'))
        result=handoff.preview(self.f.path,**self.options())
        self.assertEqual(Decimal(result['known_committed_usd']),Decimal('.65'))
        self.assertEqual(Decimal(result['current_remaining_usd']),Decimal('.4'))
        self.assertEqual(Decimal(result['successor_cap_usd']),Decimal('.4'))
        constrained=handoff.preview(self.f.path,**(self.options()|{'overall_ceiling':Decimal('.7')}))
        self.assertEqual(Decimal(constrained['successor_cap_usd']),Decimal('.05'))
        self.assertTrue(constrained['ready'])

    def test_prepare_preserves_old_rows_absolute_paths_rights_and_private_frozen_cap_restart(self):
        with self.current() as ledger:
            reservation=ledger.reserve('old-paid',Decimal('.2'));ledger.settle(reservation,Decimal('.1'))
        before=self.rows();legacy_before=self.rows(self.legacy)
        prepared=self.prepare()
        self.assertEqual(prepared['schema_version'],'assistant-handoff-prepared-v1')
        self.assertEqual(Decimal(prepared['successor_cap_usd']),Decimal('.9'))
        self.assertEqual(self.destination.stat().st_mode&0o777,0o700)
        self.assertTrue(all(path.stat().st_mode&0o777==0o600 for path in self.destination.iterdir()))
        new=runtime.load_runtime_config(self.destination/'runtime.json')
        self.assertEqual((new.period_start,new.period_end,new.cap_usd),(fixture.END,NEXT_END,Decimal('.9')))
        self.assertEqual(new.authorized_remaining_usd,Decimal('.9'))
        self.assertEqual((new.cost_db,new.research_db,new.job_db),(self.config.cost_db,self.config.research_db,self.config.job_db))
        self.assertEqual(new.api_key_file,self.config.api_key_file)
        for name in ('source_permissions','model','rates','execution','storage_basis'):
            self.assertEqual(getattr(new.plans[0].config,name),getattr(self.config.plans[0].config,name))
        after=self.rows();self.assertEqual([row for row in after[0] if row in before[0]],before[0])
        self.assertEqual(after[1],before[1]);self.assertEqual(self.rows(self.legacy),legacy_before)
        self.assertEqual(len(after[0]),len(before[0])+1)
        receipt=json.loads((self.destination/'handoff.json').read_text())
        self.assertEqual(receipt['schema_version'],'assistant-handoff-prepared-v1')
        with PilotBudgetLedger(new.cost_db,period_start=new.period_start,period_end=new.period_end,
                cap_usd=new.cap_usd,now=lambda:new.period_start) as ledger:
            charge=ledger.reserve('authored-successor-paid',Decimal('.05'));ledger.settle(charge,Decimal('.01'))
        runtime.verify_runtime_state(new,now=lambda:new.period_start)
        stable=self.rows()
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertEqual(self.rows(),stable)
        with PilotBudgetLedger(new.cost_db,period_start=new.period_start,period_end=new.period_end,
                cap_usd=new.cap_usd,now=lambda:new.period_start) as reopened:
            self.assertEqual(reopened.snapshot()['remaining_usd'],Decimal('.89'))

    def test_global_grant_bound_not_another_twenty_and_no_zero_or_below_attempt_dummy_grant(self):
        with PilotBudgetLedger(self.legacy,period_start='2026-11-01T00:00:00Z',period_end='2026-11-02T00:00:00Z',
                cap_usd=Decimal(20),now=lambda:'2026-11-01T12:00:00Z') as ledger:
            paid=ledger.reserve('old-bulk-paid',Decimal('19.5'));ledger.settle(paid,Decimal('19.5'))
        with self.current() as ledger:
            paid=ledger.reserve('canonical-paid',Decimal('.2'));ledger.settle(paid,Decimal('.2'))
        result=handoff.preview(self.f.path,**self.options())
        self.assertEqual(Decimal(result['successor_cap_usd']),Decimal('.25'))
        before=self.rows()
        for ceiling in (Decimal('19.79'),Decimal('19.75')):
            options=self.options()|{'overall_ceiling':ceiling}
            self.assertFalse(handoff.preview(self.f.path,**options)['ready'])
            with self.assertRaises(handoff.HandoffError):self.prepare(overall_ceiling=ceiling)
        self.assertEqual(self.rows(),before);self.assertFalse(self.destination.exists())

    def test_missing_ack_busy_existing_lock_and_pending_jobs_refuse_without_allocation(self):
        before=self.rows()
        for changes in ({'writers_stopped':False},{'old_process_exited':False}):
            with self.assertRaises(handoff.HandoffError):self.prepare(**changes)
        with self.lock.open('r+b') as stream:
            fcntl.flock(stream,fcntl.LOCK_EX|fcntl.LOCK_NB)
            with self.assertRaises(handoff.HandoffError):self.prepare()
        job=self.jobs.submit(request_id='11111111-1111-4111-8111-111111111111',kind='question',symbol='NVDA',
            version_id=self.f.version.id,payload={'question':'Authored pending question?'},fingerprint='a'*64)
        self.assertEqual(handoff.preview(self.f.path,**self.options())['reason'],'pending_jobs_require_operator_review')
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.jobs.claim(job.job_id)
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertEqual(self.rows(),before);self.assertFalse(self.destination.exists())

    def test_existing_successor_overlap_or_destination_aliases_and_secret_path_are_refused(self):
        before=self.rows()
        self.destination.mkdir(mode=0o700)
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.destination.rmdir()
        for legacy in ((self.config.cost_db,), (self.legacy,self.legacy)):
            with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**(self.options()|{'legacy_cost_dbs':legacy}))
        alias=self.f.root/'canonical-alias.sqlite3';os.link(self.config.cost_db,alias)
        with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**(self.options()|{'legacy_cost_dbs':(alias,)}))
        old_alias=self.f.root/'legacy-alias.sqlite3';os.link(self.legacy,old_alias)
        with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**(self.options()|{'legacy_cost_dbs':(self.legacy,old_alias)}))
        self.f.value['credentials']={'api_key_file':'plan.json'};self.f.load()
        original=Path.open
        def guarded(path,*args,**kwargs):
            if path==self.f.plan_path:raise AssertionError('Secret alias was read')
            return original(path,*args,**kwargs)
        with patch.object(Path,'open',guarded),self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**self.options())
        self.assertEqual(self.rows(),before)

    def test_writer_change_during_staging_is_detected_without_overwriting_old_rows(self):
        original=handoff._stage
        def changed(*args):
            stage=original(*args)
            with self.current() as ledger:ledger.reserve('late-standalone-writer',Decimal('.1'))
            return stage
        with patch.object(handoff,'_stage',side_effect=changed),self.assertRaises(handoff.HandoffError):self.prepare()
        periods,reservations=self.rows()
        self.assertEqual(len(periods),1);self.assertEqual(len(reservations),1)
        self.assertFalse(self.destination.exists())
        self.assertFalse(list(self.f.root.glob('.successor-stage-*')))

    def test_publish_failure_retains_frozen_allocation_and_stage_and_refuses_recompute(self):
        with patch.object(handoff,'_publish',side_effect=OSError('authored-publish-failure')):
            with self.assertRaises(handoff.HandoffError):self.prepare()
        stable=self.rows();self.assertEqual(len(stable[0]),2)
        stages=list(self.f.root.glob('.successor-stage-*'));self.assertEqual(len(stages),1)
        self.assertEqual(stages[0].stat().st_mode&0o777,0o700)
        self.assertFalse(self.destination.exists())
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertEqual(self.rows(),stable)
        self.assertEqual(list(self.f.root.glob('.successor-stage-*')),stages)

    def test_overlapping_existing_period_and_bad_bounds_refuse_without_reset(self):
        for options in ({'overall_ceiling':Decimal('20.01')},{'successor_end':fixture.END},
                        {'successor_end':'2026-11-24T00:00:00Z'}):
            with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**(self.options()|options))
        with PilotBudgetLedger(self.config.cost_db,period_start=fixture.END,period_end='2026-11-22T12:00:00Z',
                cap_usd=Decimal('.2'),now=lambda:fixture.END):pass
        before=self.rows()
        self.assertEqual(handoff.preview(self.f.path,**self.options())['reason'],'successor_period_exists_or_overlaps')
        with self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertEqual(self.rows(),before)

    def test_stage_write_failure_leaves_no_allocation_or_partial_output(self):
        before=self.rows();original=handoff._write;writes=[]
        def fail(path,value):
            writes.append(path)
            if len(writes)==2:raise OSError('Authored disk failure')
            return original(path,value)
        with patch.object(handoff,'_write',side_effect=fail),self.assertRaises(OSError):self.prepare()
        self.assertEqual(self.rows(),before)
        self.assertFalse(self.destination.exists());self.assertFalse(list(self.f.root.glob('.successor-stage-*')))

    def test_postcommit_old_writer_is_detected_before_publishing_usable_manifest(self):
        original=handoff._ledger;reads=[]
        def ledger(path,connection=None):
            if path==self.config.cost_db and connection is None:
                reads.append(path)
                if len(reads)==2:
                    with self.current() as current:current.reserve('stray-after-commit',Decimal('.1'))
            return original(path,connection)
        with patch.object(handoff,'_ledger',side_effect=ledger),self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertFalse(self.destination.exists())
        self.assertEqual(len(self.rows()[0]),2)
        self.assertEqual(len(list(self.f.root.glob('.successor-stage-*'))),1)

    def test_existing_publish_destination_is_never_overwritten(self):
        original=handoff._publish
        def raced(stage,destination):
            destination.mkdir(mode=0o700)
            (destination/'operator-note').write_text('Preserve this authored note')
            return original(stage,destination)
        with patch.object(handoff,'_publish',side_effect=raced),self.assertRaises(handoff.HandoffError):self.prepare()
        self.assertEqual((self.destination/'operator-note').read_text(),'Preserve this authored note')
        self.assertFalse((self.destination/'runtime.json').exists())
        self.assertEqual(len(self.rows()[0]),2)

    def test_actual_module_entrypoint_is_default_readonly_preview(self):
        before=self.f.tree()
        # A fresh process runs the actual __main__ parser with a clock patched
        # before import; production gets no --now flag or environment override.
        entry="import runpy,sys; import backend.research_api as sec; sec.utc_now=lambda:'"+fixture.NOW+"'; sys.argv=['backend.assistant_handoff',*sys.argv[1:]]; runpy.run_module('backend.assistant_handoff',run_name='__main__')"
        result=subprocess.run([sys.executable,'-c',entry,'--config',str(self.f.path),
            '--legacy-cost-db',str(self.legacy),'--overall-ceiling','20','--successor-end',NEXT_END],
            capture_output=True,text=True,timeout=5,cwd=Path(handoff.__file__).parent.parent,env={})
        self.assertEqual(result.returncode,2,result.stderr)
        self.assertEqual(json.loads(result.stdout)['schema_version'],'assistant-handoff-preview-v1')
        self.assertEqual(json.loads(result.stdout)['reason'],'await_current_period_end')
        self.assertEqual(self.f.tree(),before)

    def test_future_parent_cannot_be_copied_into_consecutive_unspent_future_grants(self):
        options=self.options()|{'overall_ceiling':Decimal(1)}
        future=handoff.preview(self.f.path,**(options|{'now':lambda:fixture.NOW}))
        self.assertEqual(future['reason'],'await_current_period_end')
        with self.assertRaises(handoff.HandoffError):self.prepare(overall_ceiling=Decimal(1),now=lambda:fixture.NOW)
        first=self.prepare(overall_ceiling=Decimal(1))
        self.assertEqual(Decimal(first['successor_cap_usd']),Decimal('.95'))
        next_manifest=self.destination/'runtime.json'
        second_options=options|{'successor_end':'2026-11-24T00:00:00Z'}
        preview=handoff.preview(next_manifest,**second_options)
        self.assertEqual(preview['reason'],'await_current_period_end')
        before=self.rows()
        with self.assertRaises(handoff.HandoffError):
            handoff.prepare(next_manifest,**second_options,destination=self.f.root/'second',writers_stopped=True,old_process_exited=True)
        self.assertEqual(self.rows(),before)
        with PilotBudgetLedger(self.config.cost_db,period_start=fixture.END,period_end=NEXT_END,
                cap_usd=Decimal('.95'),now=lambda:fixture.END) as ledger:
            call=ledger.reserve('authored-entire-successor',Decimal('.95'));ledger.settle(call,Decimal('.95'))
        at_expiry=handoff.preview(next_manifest,**(second_options|{'now':lambda:NEXT_END}))
        self.assertEqual(Decimal(at_expiry['successor_cap_usd']),Decimal(0))
        self.assertFalse(at_expiry['ready'])

    def test_time_is_rechecked_after_staging_and_successor_end_must_be_future(self):
        before=self.rows();clock=[fixture.END];original=handoff._stage
        def expired(*args):
            stage=original(*args);clock[0]=NEXT_END;return stage
        with patch.object(handoff,'_stage',side_effect=expired),self.assertRaises(handoff.HandoffError):
            self.prepare(now=lambda:clock[0])
        self.assertEqual(self.rows(),before)
        self.assertFalse(self.destination.exists())
        self.assertEqual(handoff.preview(self.f.path,**(self.options()|{'now':lambda:NEXT_END}))['reason'],'successor_period_has_ended')

    def test_nonnull_unsettled_actual_and_missing_settled_actual_fail_closed(self):
        with self.current() as ledger:reservation=ledger.reserve('authored-state-check',Decimal('.1'))
        for state,actual in [('reserved','10'),('unknown','10'),('settled',None)]:
            with closing(sqlite3.connect(self.config.cost_db)) as db,db:
                db.execute('UPDATE reservations SET state=?,actual=? WHERE id=?',(state,actual,reservation))
            with self.subTest(state=state),self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**self.options())
        self.assertEqual(len(self.rows()[0]),1)

    def test_malformed_fixed_types_and_duplicate_cross_period_call_ids_refuse(self):
        with closing(sqlite3.connect(self.legacy)) as db,db:
            db.execute('ALTER TABLE reservations RENAME TO previous_reservations')
            db.execute('CREATE TABLE reservations (id TEXT PRIMARY KEY,call_id TEXT NOT NULL,period_id TEXT NOT NULL,maximum TEXT NOT NULL,actual TEXT,state TEXT NOT NULL)')
            periods=db.execute('SELECT * FROM periods').fetchall()
            start,end='2026-11-02T00:00:00Z','2026-11-03T00:00:00Z'
            second=sha256(f'{start}/{end}'.encode()).hexdigest()
            db.execute('INSERT INTO periods VALUES (?,?,?,?)',(second,start,end,'20'))
            for period in (periods[0][0],second):
                call='authored-duplicate-call'
                identifier='reservation:'+sha256(f'{period}/{call}'.encode()).hexdigest()
                db.execute('INSERT INTO reservations VALUES (?,?,?,?,?,?)',(identifier,call,period,'.1',None,'reserved'))
        with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**self.options())
        with closing(sqlite3.connect(self.legacy)) as db,db:
            db.execute('DROP TABLE reservations')
            db.execute('CREATE TABLE reservations (id INTEGER PRIMARY KEY,call_id TEXT NOT NULL,period_id TEXT NOT NULL,maximum TEXT NOT NULL,actual TEXT,state TEXT NOT NULL)')
        with self.assertRaises(handoff.HandoffError):handoff.preview(self.f.path,**self.options())

    def check_associated_future(self,path):
        start,end='2026-11-24T00:00:00Z','2026-11-25T00:00:00Z'
        with PilotBudgetLedger(path,period_start=start,period_end=end,cap_usd=Decimal('.95'),now=lambda:start):pass
        before=self.rows();legacy_before=self.rows(self.legacy)
        options=self.options()|{'overall_ceiling':Decimal(1)}
        result=handoff.preview(self.f.path,**options)
        self.assertEqual(result['reason'],'unexpired_associated_period')
        self.assertFalse(result['ready'])
        self.assertEqual(Decimal(result['successor_cap_usd']),Decimal('.95'))
        with self.assertRaises(handoff.HandoffError):self.prepare(overall_ceiling=Decimal(1))
        self.assertEqual(self.rows(),before);self.assertEqual(self.rows(self.legacy),legacy_before)
        self.assertFalse(self.destination.exists())

    def test_unused_nonoverlapping_canonical_future_allocation_blocks_transfer(self):
        self.check_associated_future(self.config.cost_db)

    def test_unused_nonoverlapping_legacy_future_allocation_blocks_transfer(self):
        self.check_associated_future(self.legacy)

    def test_expired_associated_history_permits_carryforward_without_rejecting_own_successor(self):
        start,end='2026-11-20T00:00:00Z','2026-11-21T00:00:00Z'
        with PilotBudgetLedger(self.legacy,period_start=start,period_end=end,cap_usd=Decimal('.95'),now=lambda:start) as ledger:
            charge=ledger.reserve('authored-expired-associated',Decimal('.2'));ledger.settle(charge,Decimal('.1'))
        result=self.prepare(overall_ceiling=Decimal(1))
        self.assertEqual(Decimal(result['successor_cap_usd']),Decimal('.85'))
        self.assertTrue((self.destination/'runtime.json').is_file())


if __name__=='__main__':
    unittest.main()

"""Authored HTTP/SQLite admission races, never a live listener or provider."""
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
import io
import json
import sqlite3
import threading
from unittest.mock import patch
import unittest

from backend import assistant_api as api, assistant_runtime as runtime
from backend.owner_generation import OwnerGenerationService, PreparedResearchPlan
from backend.owner_jobs import JobConflict
from tests import test_assistant_api as fixture, test_generate_research as generation


class ShutdownAdmissionTests(fixture.AssistantFixture):
    def rows(self):
        with self.jobs._connection() as connection:
            return connection.execute('SELECT COUNT(*) FROM jobs').fetchone()[0]

    def configure_research(self):
        config=generation.g.parse_config(generation.config_value())
        plan=PreparedResearchPlan('authored-shutdown',config,'a'*64,'b'*64)
        def dependencies(_):raise AssertionError('Admission must not open model/budget/source dependencies')
        self.service.generation=OwnerGenerationService(self.jobs,plans=(plan,),dependencies=dependencies,
            cost_db_path=self.costs,now=lambda:fixture.NOW)
        return {'request_id':self.body()['request_id'],'symbol':'NVDA','filing_id':generation.FILING,'previous_version_id':None}

    def test_closed_valid_new_posts_return_503_no_job_cost_or_provider_and_auth_still_first(self):
        research=self.configure_research()
        self.service.stop_admission();self.service.stop_admission()
        caps=self.service.capabilities()
        self.assertFalse(caps['questions_enabled']);self.assertFalse(caps['research_enabled'])
        for path,body in [('/assistant/v1/questions',self.body()),('/assistant/v1/research',research)]:
            with self.subTest(path=path):
                status,result,_=fixture.request(self.service,path,method='POST',body=body)
                self.assertEqual(status,503)
                self.assertEqual(set(result),{'error'})
                self.assertNotIn(body['request_id'],result['error'])
        with patch.object(self.service,'submit_question',side_effect=AssertionError('Unauthenticated admission')):
            status,_,_=fixture.request(self.service,'/assistant/v1/questions',method='POST',body=self.body(),authorization=False)
            self.assertEqual(status,401)
        self.assertEqual(self.rows(),0);self.assertEqual(self.provider.calls,0);self.assertFalse(self.costs.exists())

    def test_slow_http_body_arriving_after_shutdown_cannot_enqueue(self):
        entered,release=threading.Event(),threading.Event()
        class SlowInput(io.BytesIO):
            def read(self,count=-1):
                entered.set()
                if not release.wait(3):raise AssertionError('Authored body barrier timed out')
                return super().read(count)
        connection=fixture.Connection('/assistant/v1/questions',method='POST',body=self.body())
        connection.input=SlowInput(connection.input.getvalue())
        handler=api.make_handler(self.service,token=fixture.TOKEN)
        with ThreadPoolExecutor(max_workers=1) as workers:
            pending=workers.submit(handler,connection,('127.0.0.1',123),type('Server',(),{'server_port':8788})())
            try:
                self.assertTrue(entered.wait(2))
                self.service.stop_admission()
            finally:
                release.set()
            pending.result(timeout=3)
        head,body=bytes(connection.output).split(b'\r\n\r\n',1)
        self.assertEqual(int(head.split(b' ')[1]),503)
        self.assertEqual(set(json.loads(body)),{'error'})
        self.assertEqual(self.rows(),0);self.assertEqual(self.provider.calls,0);self.assertFalse(self.costs.exists())

    def test_closure_waits_for_preceding_durable_enqueue_then_refuses_later_admission(self):
        entered,release,closing=threading.Event(),threading.Event(),threading.Event()
        events=[];original=self.jobs.submit
        def delayed(**kwargs):
            entered.set()
            if not release.wait(3):raise AssertionError('Authored enqueue barrier timed out')
            result=original(**kwargs);events.append('enqueued');return result
        def stop():
            closing.set();self.service.stop_admission();events.append('closed')
        with patch.object(self.jobs,'submit',side_effect=delayed),ThreadPoolExecutor(max_workers=2) as workers:
            pending=workers.submit(self.service.submit_question,self.body())
            self.assertTrue(entered.wait(2))
            stopped=workers.submit(stop)
            try:
                self.assertTrue(closing.wait(2))
                self.assertFalse(stopped.done())
            finally:
                release.set()
            admitted=pending.result(timeout=3);stopped.result(timeout=3)
        self.assertEqual(events,['enqueued','closed'])
        self.assertEqual(self.jobs.get(admitted.job_id).state,'queued')
        with self.assertRaises(api.AdmissionClosed):self.service.submit_question(self.body())
        self.assertEqual(self.rows(),1);self.assertEqual(self.provider.calls,0);self.assertFalse(self.costs.exists())

    def test_research_enqueue_has_same_closure_linearization_without_canceling_queued_work(self):
        body=self.configure_research()
        entered,release,closing=threading.Event(),threading.Event(),threading.Event()
        original=self.jobs.submit
        def delayed(**kwargs):
            entered.set()
            if not release.wait(3):raise AssertionError('Authored research barrier timed out')
            return original(**kwargs)
        def stop():closing.set();self.service.stop_admission()
        with patch.object(self.jobs,'submit',side_effect=delayed),ThreadPoolExecutor(max_workers=2) as workers:
            pending=workers.submit(self.service.submit_research,body)
            self.assertTrue(entered.wait(2));stopped=workers.submit(stop)
            try:self.assertTrue(closing.wait(2));self.assertFalse(stopped.done())
            finally:release.set()
            job=pending.result(timeout=3);stopped.result(timeout=3)
        self.assertEqual(job.state,'queued')
        self.assertEqual(self.service.submit_research(body).job_id,job.job_id)
        with self.assertRaises(JobConflict):self.service.submit_research(body|{'filing_id':generation.BASELINE_FILING})
        self.assertEqual(self.jobs.get(job.job_id).state,'queued')
        self.assertEqual(self.rows(),1);self.assertEqual(self.provider.calls,0);self.assertFalse(self.costs.exists())

    def test_completed_question_uuid_replay_read_and_conflict_preserve_single_settled_bill(self):
        body=self.body();job=self.service.submit_question(body)
        self.assertEqual(self.service.run_one().state,'succeeded')
        self.service.stop_admission()
        status,replayed,_=fixture.request(self.service,'/assistant/v1/questions',method='POST',body=body)
        self.assertEqual(status,200);self.assertEqual(replayed['job_id'],job.job_id)
        status,_,_=fixture.request(self.service,'/assistant/v1/jobs?job_id='+job.job_id)
        self.assertEqual(status,200)
        status,_,_=fixture.request(self.service,'/assistant/v1/questions',method='POST',body=body|{'question':'Different valid question?'})
        self.assertEqual(status,409)
        self.assertIsNone(self.service.run_one())
        self.assertEqual(self.provider.calls,1);self.assertEqual(self.rows(),1)
        connection=sqlite3.connect(self.costs.as_uri()+'?mode=ro',uri=True)
        try:
            rows=connection.execute('SELECT state,actual FROM reservations').fetchall()
            self.assertEqual(len(rows),1);self.assertEqual(rows[0][0],'settled')
            self.assertEqual(Decimal(rows[0][1]),Decimal('.001'))
        finally:connection.close()

    def test_closed_instance_cannot_restart_but_fresh_instance_keeps_prestart_admission(self):
        self.service.close()
        with self.assertRaises(api.AssistantError):self.service.start()
        fresh=api.PrivateAssistantService(self.owner,self.jobs,question_dependencies=self.dependencies,
            question_policy=self.policy,now=lambda:fixture.NOW)
        try:
            self.assertTrue(fresh.capabilities()['questions_enabled'])
            self.assertEqual(fresh.submit_question(self.body()).state,'queued')
            self.assertEqual(self.provider.calls,0)
        finally:fresh.close()

    def test_runtime_closes_admission_before_listener_and_worker(self):
        events=[]
        class Service:
            def stop_admission(self):events.append('admission-stop')
            def close(self):events.append('worker-close')
        class Server:
            def shutdown(self):events.append('http-stop')
            def server_close(self):events.append('socket-close')
        class Thread:
            def join(self,timeout):events.append('http-join')
        handle=runtime.AssistantRuntime(None,Service(),'authored-unused-token')
        handle.server=Server();handle._server_thread=Thread()
        handle.close()
        self.assertEqual(events,['admission-stop','http-stop','http-join','socket-close','worker-close'])


if __name__=='__main__':
    unittest.main()

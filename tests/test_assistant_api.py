"""Private assistant service/HTTP checks using authored data and temporary ledgers."""
from contextlib import contextmanager
from decimal import Decimal
import io
import hashlib
import json
from pathlib import Path
import tempfile
import threading
import unittest
import uuid
from unittest.mock import Mock, patch

from backend.assistant_api import PrivateAssistantService, QuestionDependencies, QuestionPolicy, make_handler, AssistantError
from backend.budget import PilotBudgetLedger, enable_open_ended
from backend.owner_api import DatabaseOwnerReader, OwnerResearchService
from backend.owner_jobs import JobStore, JobConflict
from backend.research import ExecutionLimits
from backend.storage import PilotStore
from tests.test_owner_api import fixture, NOW, TOKEN, BASIS
from tests.test_evidence_questions import Provider

START="2026-11-19T19:00:00Z"
END="2026-11-19T21:00:00Z"


class Connection:
    def __init__(self,path,*,method="GET",body=None,raw_body=None,extra_headers=(),authorization=True):
        data=raw_body if raw_body is not None else json.dumps(body).encode() if body is not None else b""
        headers=["Host: localhost:8788","Connection: close"]
        if authorization:headers.append("Authorization: Bearer "+TOKEN)
        if body is not None or raw_body is not None:headers.extend(["Content-Type: application/json","Content-Length: "+str(len(data))])
        headers.extend(extra_headers)
        self.input=io.BytesIO((f"{method} {path} HTTP/1.1\r\n"+"\r\n".join(headers)+"\r\n\r\n").encode()+data)
        self.output=bytearray()
    def makefile(self,*a):return self.input
    def sendall(self,data):self.output.extend(data)
    def settimeout(self,*a):pass


def request(service,path,**kwargs):
    connection=Connection(path,**kwargs)
    make_handler(service,token=TOKEN)(connection,("127.0.0.1",123),type("Server",(),{"server_port":8788})())
    head,body=bytes(connection.output).split(b"\r\n\r\n",1)
    return int(head.split(b" ")[1]),json.loads(body),head


class AssistantFixture(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name)
        self.research=self.root/"research.sqlite3";self.costs=self.root/"costs.sqlite3"
        self.version=fixture()
        with PilotStore(self.research) as store:store.save_version(self.version,storage_basis=BASIS)
        self.owner=OwnerResearchService(DatabaseOwnerReader(self.research),owner_inspection=True,now=lambda:NOW)
        self.jobs=JobStore(self.root/"jobs.sqlite3",now=lambda:NOW)
        self.provider=Provider()
        self.policy=QuestionPolicy(self.costs,START,END,Decimal("1"),ExecutionLimits(Decimal("0.05")))
        @contextmanager
        def dependencies():
            with PilotBudgetLedger(self.costs,period_start=START,period_end=END,cap_usd=Decimal("1"),now=lambda:NOW) as budget:
                yield QuestionDependencies(self.provider,budget)
        self.dependencies=dependencies
        self.service=PrivateAssistantService(self.owner,self.jobs,question_dependencies=dependencies,question_policy=self.policy,now=lambda:NOW)
    def tearDown(self):self.service.close();self.temp.cleanup()
    def body(self,**changes):
        data={"request_id":str(uuid.uuid4()),"symbol":"NVDA","version_id":self.version.id,"question":"What does the source say about revenue?"}
        data.update(changes);return data


class AssistantServiceTests(AssistantFixture):
    def test_admission_is_durable_and_never_calls_model_until_worker_claims(self):
        body=self.body();job=self.service.submit_question(body)
        self.assertEqual(job.state,"queued");self.assertEqual(self.provider.calls,0)
        self.assertEqual(JobStore(self.jobs.path).get(job.job_id).state,"queued")
        done=self.service.run_one();self.assertEqual(done.state,"succeeded");self.assertEqual(self.provider.calls,1)
        receipt=self.service.receipt(job.job_id)
        self.assertEqual(receipt["result"]["question"],body["question"])
        self.assertEqual(receipt["version_id"],self.version.id)
        self.assertNotIn("payload",receipt)

    def test_same_request_reuses_receipt_and_conflict_cannot_start_second_attempt(self):
        body=self.body();first=self.service.submit_question(body);self.service.run_one()
        self.assertEqual(self.service.submit_question(body).job_id,first.job_id)
        self.assertIsNone(self.service.run_one());self.assertEqual(self.provider.calls,1)
        with self.assertRaises(JobConflict):self.service.submit_question({**body,"question":"Different question"})

    def test_wrong_company_and_unavailable_version_block_without_reservation(self):
        for body in [self.body(symbol="GOOG"),self.body(version_id="research:"+"a"*64)]:
            job=self.service.submit_question(body);out=self.service.run_one()
            self.assertEqual(out.state,"blocked");self.assertEqual(out.error_code,"evidence_unavailable")
        self.assertEqual(self.provider.calls,0);self.assertFalse(self.costs.exists())

    def test_canonical_ledger_mismatch_refuses_before_provider(self):
        other=self.root/"other-costs.sqlite3"
        @contextmanager
        def wrong():
            with PilotBudgetLedger(other,period_start=START,period_end=END,cap_usd=Decimal("1"),now=lambda:NOW) as budget:
                yield QuestionDependencies(self.provider,budget)
        self.service.question_dependencies=wrong
        self.service.submit_question(self.body());done=self.service.run_one()
        self.assertEqual(done.state,"failed");self.assertEqual(self.provider.calls,0)

    def test_startup_recovery_is_guarded_by_exclusive_process_worker_lock(self):
        self.service.start()
        other=PrivateAssistantService(self.owner,self.jobs)
        with self.assertRaises(AssistantError):other.start()
        other.close()
        self.assertIsNotNone(self.service._thread)

    def test_busy_job_queue_keeps_both_filing_monitors_running(self):
        events = []
        done = threading.Event()
        completed_jobs = 0
        clock = 0

        def run_one():
            nonlocal completed_jobs, clock
            completed_jobs += 1
            clock += 35
            events.append(f"job {completed_jobs}")
            if completed_jobs == 4:
                self.service._stop.set()
                done.set()
            return object()

        self.service.filing_watch = Mock()
        self.service.filing_watch.tick.side_effect = lambda _: events.append("issuer check")
        self.service.listing_watch = Mock()
        self.service.listing_watch.tick.side_effect = lambda: events.append("listing check")
        with patch("backend.assistant_api.time", Mock(monotonic=lambda: clock)), patch.object(self.service, "run_one", run_one):
            self.service.start()
            try:
                self.assertTrue(done.wait(5), "worker did not process the test jobs")
            finally:
                self.service.close()
        self.assertEqual(events, ["issuer check", "job 1", "listing check", "job 2",
                                  "issuer check", "job 3", "listing check", "job 4"])
        self.assertFalse(self.costs.exists())

    def test_interrupted_job_is_failed_without_automatic_model_retry(self):
        job=self.service.submit_question(self.body());self.jobs.claim(job.job_id)
        self.service.start();self.service.close()
        done=self.jobs.get(job.job_id)
        self.assertEqual(done.state,"failed");self.assertEqual(done.error_code,"interrupted");self.assertEqual(self.provider.calls,0)

    def test_result_read_refuses_changed_text_or_lost_original_access(self):
        job=self.service.submit_question(self.body());self.service.run_one()
        with self.jobs._connection() as c:
            result=self.jobs.get(job.job_id).result;result["facts"][0]["text"]="tampered"
            c.execute("UPDATE jobs SET result=? WHERE job_id=?",(json.dumps(result),job.job_id))
        with self.assertRaises(ValueError):self.service.receipt(job.job_id)

    def test_window_end_disables_new_work_but_preserves_reads_and_exact_replay(self):
        body=self.body();job=self.service.submit_question(body);self.service.run_one()
        self.service.now=lambda:END
        self.assertFalse(self.service.capabilities()["questions_enabled"])
        self.assertEqual(self.service.submit_question(body).job_id,job.job_id)
        self.assertEqual(self.service.receipt(job.job_id)["state"],"succeeded")
        with self.assertRaises(AssistantError):self.service.submit_question(self.body())
        self.assertEqual(self.provider.calls,1)
        self.assertIsNone(self.jobs.claim())

    def test_open_ended_admission_continues_after_old_window_and_uses_the_same_grant(self):
        first = self.service.submit_question(self.body())
        self.assertEqual(self.service.run_one().state, "succeeded")
        options = dict(period_start=START, period_end=END, cap_usd=Decimal("1"))
        enable_open_ended(self.costs, **options)
        policy = QuestionPolicy(self.costs, START, END, Decimal("1"), self.policy.limits, open_ended=True)

        @contextmanager
        def dependencies():
            with PilotBudgetLedger(self.costs, **options, open_ended=True, now=lambda: END) as budget:
                yield QuestionDependencies(self.provider, budget)

        service = PrivateAssistantService(self.owner, self.jobs, question_dependencies=dependencies,
                                          question_policy=policy, now=lambda: END, open_ended=True)
        self.addCleanup(service.close)
        self.assertTrue(service.capabilities()["questions_enabled"])
        self.assertEqual(service.receipt(first.job_id)["state"], "succeeded")
        service.submit_question(self.body(question="How did the company describe the revenue figures?"))
        self.assertEqual(service.run_one().state, "succeeded")
        self.assertEqual(self.provider.calls, 2)
        with PilotBudgetLedger(self.costs, **options, open_ended=True) as budget:
            self.assertEqual(budget.connection.execute("SELECT count(*) FROM periods").fetchone()[0], 1)
            self.assertEqual(budget.connection.execute("SELECT count(*) FROM reservations").fetchone()[0], 2)

    def test_research_receipt_cannot_point_to_another_filing_of_the_same_company(self):
        result = {"schema_version": "assistant-research-result-v1", "version_id": self.version.id,
                  "event_id": self.version.packet.event_id, "previous_version_id": None,
                  "change_kind": "initial_research", "source_checked_at": NOW}
        for filing, accepted in ((self.version.packet.event_id, True),
                                 ("sec:0001045810:0001045810-26-999999", False)):
            job = self.jobs.submit(request_id=str(uuid.uuid4()), kind="research", symbol="NVDA",
                                   version_id=None, payload={"filing_id": filing, "plan_id": "authored"},
                                   fingerprint=hashlib.sha256(filing.encode()).hexdigest())
            self.jobs.claim(job.job_id)
            self.jobs.finish(job.job_id, state="succeeded", result=result)
            if accepted:
                self.assertEqual(self.service.receipt(job.job_id)["result"], result)
            else:
                with self.assertRaises(AssistantError):
                    self.service.receipt(job.job_id)

    def test_default_service_has_no_execution_capability(self):
        service=PrivateAssistantService(self.owner,self.jobs)
        self.assertFalse(service.capabilities()["questions_enabled"])
        self.assertFalse(service.capabilities()["research_enabled"])
        with self.assertRaises(AssistantError):service.submit_question(self.body())


class AssistantHTTPTests(AssistantFixture):
    def test_question_post_then_poll_and_original_owner_read(self):
        body=self.body();status,job,headers=request(self.service,"/assistant/v1/questions",method="POST",body=body)
        self.assertEqual(status,202);self.assertEqual(job["request_id"],body["request_id"])
        self.assertIn(b"Cache-Control: no-store",headers);self.assertEqual(self.provider.calls,0)
        self.service.run_one()
        status,done,_=request(self.service,"/assistant/v1/jobs?job_id="+job["job_id"])
        self.assertEqual(status,200);self.assertEqual(done["state"],"succeeded")
        self.assertEqual(request(self.service,"/owner/v1/companies")[0],200)
        self.assertEqual(request(self.service,"/assistant/v1/questions",method="POST",body=body)[0],200)
        self.assertEqual(self.provider.calls,1)

    def test_unauthorized_post_is_refused_before_body_or_job_admission(self):
        status,_,_=request(self.service,"/assistant/v1/questions",method="POST",body=self.body(),authorization=False)
        self.assertEqual(status,401);self.assertIsNone(self.jobs.claim());self.assertEqual(self.provider.calls,0)

    def test_duplicate_json_keys_unknown_fields_and_control_text_are_refused(self):
        data=self.body()
        for raw in [json.dumps({**data,"unknown":True}).encode(),
                    ('{"request_id":"'+data["request_id"]+'","request_id":"'+data["request_id"]+'"}').encode(),
                    json.dumps({**data,"question":"bad\0text"}).encode(),b'{"number":NaN}']:
            with self.subTest(raw=raw[:20]):self.assertEqual(request(self.service,"/assistant/v1/questions",method="POST",raw_body=raw)[0],400)
        self.assertEqual(self.provider.calls,0)

    def test_ambiguous_framing_oversized_body_and_nonassistant_body_rejected(self):
        for path,extra,body in [("/assistant/v1/questions",("Content-Length: 1",),self.body()),
                                ("/assistant/v1/questions",("Transfer-Encoding: chunked",),self.body()),
                                ("/owner/v1/companies",(),self.body()),
                                ("/assistant/v1/questions?x=y",(),self.body()),
                                ("/assistant/v1/questions",(),{"oversize":"x"*5000})]:
            self.assertEqual(request(self.service,path,method="POST",body=body,extra_headers=extra)[0],400)
        self.assertEqual(self.provider.calls,0)

    def test_conflict_and_missing_capability_keep_existing_read_routes(self):
        data=self.body();request(self.service,"/assistant/v1/questions",method="POST",body=data)
        self.assertEqual(request(self.service,"/assistant/v1/questions",method="POST",body={**data,"question":"Changed"})[0],409)
        caps=request(self.service,"/assistant/v1/capabilities")[1]
        self.assertEqual(set(caps),{"schema_version","questions_enabled","research_enabled","maximum_question_characters","maximum_active_jobs"})
        self.assertEqual(request(self.service,"/assistant/v1/jobs?job_id=bad")[0],400)
        self.assertEqual(request(self.service,"/assistant/v1/jobs?job_id="+str(uuid.uuid4()))[0],404)


if __name__=="__main__":unittest.main()

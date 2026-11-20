"""Explicit metadata deadlines, authored transport and clocks only."""
from dataclasses import replace
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

from backend import research_api as api
from backend import disclosure_check as d
from tests.test_disclosure_check import CONTACT, RETRIEVED, NOW, payload, baseline, config


class Clock:
    def __init__(self): self.value = 0.0
    def __call__(self): return self.value


class Response:
    status = 200
    def __init__(self, clock, *, chunks=(b'{}', b''), step=0, socket=True):
        self.clock, self.chunks, self.step = clock, iter(chunks), step
        self.headers = {}
        self.sizes, self.timeouts = [], []
        self.fp = type('FP', (), {'raw': type('Raw', (), {'_sock': self})()})() if socket else None
    def __enter__(self): return self
    def __exit__(self, *args): pass
    def geturl(self): return 'https://data.sec.gov/submissions/CIK0001045810.json'
    def settimeout(self, value): self.timeouts.append(value)
    def read1(self, size):
        self.sizes.append(size); self.clock.value += self.step
        return next(self.chunks)


class DeadlineTests(unittest.TestCase):
    def client(self, clock, directory): return api.SECClient(CONTACT, cache_dir=Path(directory), monotonic=clock)

    def test_remaining_socket_timeout_recomputed_per_chunk_and_final_json(self):
        clock = Clock()
        with tempfile.TemporaryDirectory() as directory:
            client = self.client(clock, directory)
            response = Response(clock, chunks=(b'{',b'}',b''), step=0.1)
            opener = Mock(); opener.open.return_value = response
            with patch.object(api.request, 'build_opener', return_value=opener):
                result = client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'], deadline=1.0)
            self.assertEqual(result.payload, {}); self.assertEqual(result.acquisition, 'network')
            self.assertEqual(opener.open.call_args.kwargs['timeout'], 1.0)
            self.assertEqual(response.timeouts, [1.0,0.9,0.8])
            self.assertTrue(all(size == 16384 for size in response.sizes))

    def test_slow_stream_fails_deadline_not_source_receipt(self):
        clock = Clock()
        with tempfile.TemporaryDirectory() as directory:
            client = self.client(clock, directory)
            response = Response(clock, chunks=(b'{',b'}',b''), step=0.6)
            opener = Mock(); opener.open.return_value = response
            with patch.object(api.request, 'build_opener', return_value=opener), self.assertRaises(api.SECDeadlineError):
                client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'], deadline=1.0)
            self.assertEqual(len(response.sizes),2); self.assertAlmostEqual(response.timeouts[1],0.4)
            self.assertFalse((Path(directory)/'0001045810.json').exists())

    def test_expired_cache_lock_and_throttle_admission_make_no_contact(self):
        clock = Clock()
        with tempfile.TemporaryDirectory() as directory:
            fetch = Mock(return_value=b'{}')
            client = api.SECClient(CONTACT, cache_dir=Path(directory), fetcher=fetch, monotonic=clock)
            for deadline in (0.0,-1,True,float('inf'),float('nan')):
                with self.subTest(deadline=deadline), self.assertRaises(api.ResearchError):
                    client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'], deadline=deadline)
            client.cache_lock.acquire()
            try:
                with self.assertRaises(api.SECDeadlineError):
                    client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'],deadline=0.005)
            finally: client.cache_lock.release()
            fetch.assert_not_called()
            throttle = api.RequestThrottle(); throttle.last_start = 0.0
            with patch.object(api.time,'sleep') as sleep, self.assertRaises(api.SECDeadlineError):
                throttle.wait(deadline=0.5,monotonic=clock)
            sleep.assert_not_called(); self.assertEqual(throttle.last_start,0.0)
            throttle.lock.acquire()
            try:
                with self.assertRaises(api.SECDeadlineError): throttle.wait(deadline=0.005,monotonic=clock)
            finally: throttle.lock.release()

    def test_body_status_redirect_compression_length_and_unsupported_deadline_socket_refused(self):
        for field, value in [('status',403),('headers',{'Content-Length':'3000001'}),('headers',{'Content-Length':'bad'}),('headers',{'Content-Encoding':'gzip'}),('fp',None)]:
            clock = Clock()
            with tempfile.TemporaryDirectory() as directory:
                client = self.client(clock,directory); response = Response(clock)
                setattr(response,field,value)
                opener=Mock();opener.open.return_value=response
                with patch.object(api.request,'build_opener',return_value=opener), self.assertRaises(api.ResearchError):
                    client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'],deadline=12.)
                self.assertEqual(response.sizes,[])
        clock=Clock()
        with tempfile.TemporaryDirectory() as directory:
            client=self.client(clock,directory);response=Response(clock)
            response.geturl=lambda:'https://evil.invalid/'
            opener=Mock();opener.open.return_value=response
            with patch.object(api.request,'build_opener',return_value=opener),self.assertRaises(api.ResearchError):
                client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'],deadline=12.)

    def test_final_read_closes_socket_and_truncated_declared_body_refused(self):
        for truncated in (False,True):
            clock=Clock()
            with tempfile.TemporaryDirectory() as directory:
                client=self.client(clock,directory);response=Response(clock,chunks=(b'{}',))
                response.closed=False;response.headers={'Content-Length':'7' if truncated else '2'}
                response.isclosed=lambda:response.closed
                original=response.read1
                def final_read(size):
                    value=original(size);response.closed=True;return value
                response.read1=final_read
                original_timeout=response.settimeout
                def timeout(value):
                    if response.closed: raise OSError('Authored closed socket')
                    original_timeout(value)
                response.settimeout=timeout
                opener=Mock();opener.open.return_value=response
                with patch.object(api.request,'build_opener',return_value=opener):
                    if truncated:
                        with self.assertRaises(api.ResearchError): client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'],deadline=12.)
                    else: self.assertEqual(client.submissions_snapshot(api.COMPANY_BY_SYMBOL['NVDA'],deadline=12.).payload,{})
                self.assertEqual(len(response.timeouts),1)

    def test_old_default_transport_keeps_read_path_and_fetcher_signature(self):
        with tempfile.TemporaryDirectory() as directory:
            client=api.SECClient(CONTACT,cache_dir=Path(directory))
            response=Mock();response.status=200;response.read.return_value=b'{}';response.__enter__=Mock(return_value=response);response.__exit__=Mock(return_value=None)
            opener=Mock();opener.open.return_value=response
            with patch.object(api.request,'build_opener',return_value=opener): self.assertEqual(client.submissions(api.COMPANY_BY_SYMBOL['NVDA'])[0],{})
            response.read.assert_called_once_with(api.MAX_RESPONSE_BYTES+1)
            response.read1.assert_not_called();self.assertEqual(opener.open.call_args.kwargs['timeout'],5)

    def test_single_12s_budget_partial_success_and_remaining_fail_without_calls(self):
        clock=Clock(); calls=[]
        class SEC:
            def submissions_snapshot(self,company,*,deadline):
                calls.append((company['cik'],deadline))
                clock.value += 4 if len(calls)==1 else 9
                return api.SubmissionsSnapshot(payload(),RETRIEVED,'network')
        prior=baseline({'0000320193':['sec:0000320193:0000320193-25-000001']})
        result=d.check_disclosures(config(('NVDA','AAPL','TSM'),prior),sec_client=SEC(),now=lambda:NOW,monotonic=clock)
        self.assertEqual(len(calls),2);self.assertEqual([deadline for _,deadline in calls],[12.,12.])
        self.assertEqual([r['status'] for r in result['results']],['unseen','failed','failed'])
        self.assertEqual([r['error_code'] for r in result['results']][1:],['check_deadline_exceeded']*2)
        self.assertEqual(result['next_baseline']['issuers']['0000320193'],prior['issuers']['0000320193'])
        self.assertNotIn('0001046179',result['next_baseline']['issuers'])

    def test_deadline_expires_during_normalization_no_baseline_advance(self):
        clock=Clock()
        class SEC:
            def submissions_snapshot(self,company,*,deadline): return api.SubmissionsSnapshot(payload(),RETRIEVED,'cached_snapshot')
        original=d._strict_window
        def slow(*args):
            result=original(*args);clock.value=12.;return result
        with patch.object(d,'_strict_window',side_effect=slow):
            result=d.check_disclosures(config(),sec_client=SEC(),now=lambda:NOW,monotonic=clock)
        self.assertEqual(result['results'][0]['error_code'],'check_deadline_exceeded')
        self.assertEqual(result['next_baseline']['issuers'],{})


if __name__ == '__main__': unittest.main()

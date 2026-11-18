"""Local socket-pair/memory HTTP admission tests; no public listener or model."""
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
import io
import json
from pathlib import Path
import queue
import socket
import tempfile
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from backend.budget import PilotBudgetLedger
from backend.http_limits import BoundedHTTPServer, RateLimits, RequestLimiter
from backend.pilot_api import PublishedResearchService
from backend.research import SourceEvidence, SourcePermissions
from backend.research_api import make_handler
from backend.storage import PilotStore


class Clock:
    value = 0.0
    def __call__(self):
        return self.value


class MemorySocket:
    def __init__(self, target, method="GET", forwarded="203.0.113.1"):
        self.input = io.BytesIO(f"{method} {target} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nX-Forwarded-For: {forwarded}\r\n\r\n".encode())
        self.output = bytearray()
    def makefile(self, *args):
        return self.input
    def sendall(self, data):
        self.output.extend(data)
    def settimeout(self, *args):
        pass


class Service:
    def __init__(self):
        self.calls = 0
    def feed(self, symbols, mode):
        self.calls += 1
        return {"mode": mode, "generated_at": "2026-11-18T20:00:00Z", "items": [], "warnings": []}


def response(handler, path, *, peer="127.0.0.1", method="GET", forwarded="203.0.113.1"):
    connection = MemorySocket(path, method, forwarded)
    handler(connection, (peer, 1), object())
    head, body = bytes(connection.output).split(b"\r\n\r\n", 1)
    headers = {}
    for line in head.split(b"\r\n")[1:]:
        name, value = line.decode().split(":", 1)
        headers[name.lower()] = value.strip()
    return int(head.split(b" ", 2)[1]), headers, json.loads(body)


class LimitTests(unittest.TestCase):
    def setUp(self):
        self.clock = Clock()

    def limiter(self, **options):
        defaults = {"peer_burst": 2, "peer_per_second": 1.0, "global_burst": 100,
                    "global_per_second": 100.0, "maximum_peers": 4, "idle_seconds": 10.0}
        return RequestLimiter(RateLimits(**(defaults | options)), clock=self.clock)

    def raw_request(self, headers, *, target="/health", server_port=8787):
        service = Service()
        connection = MemorySocket(target)
        connection.input = io.BytesIO(("GET "+target+" HTTP/1.1\r\n"+"\r\n".join(headers)+"\r\n\r\n").encode())
        make_handler(service, limiter=self.limiter())(connection, ("127.0.0.1", 1), SimpleNamespace(server_port=server_port))
        return bytes(connection.output), service

    def test_actual_loopback_host_and_optional_same_origin_remain_supported(self):
        for headers in (["Host: localhost:8787"], ["Host: 127.0.0.1:8787"],
                        ["Host: localhost:8787", "Origin: http://localhost:8787"]):
            raw, _ = self.raw_request(headers)
            self.assertIn(b"200 OK", raw)

    def test_rebinding_hosts_foreign_origins_duplicate_authorities_and_wrong_ports_are_denied(self):
        cases = [["Host: attacker.invalid:8787"], ["Host: localhost.attacker.invalid:8787"],
                 ["Host: localhost:8787", "Host: localhost:8787"], [], ["Host: localhost:9999"], ["Host: localhost:"],
                 ["Host: localhost:8787", "Origin: https://attacker.invalid"],
                 ["Host: localhost:8787", "Origin: null"],
                 ["Host: localhost:8787", "Origin: http://127.0.0.1:8787"],
                 ["Host: localhost:8787", "Origin: http://localhost:8787", "Origin: http://localhost:8787"],
                 ["Host: localhost:8787", "Sec-Fetch-Site: cross-site"],
                 ["Host: attacker.invalid:8787", "X-Forwarded-Host: localhost:8787"]]
        for headers in cases:
            with self.subTest(headers=headers):
                raw, service = self.raw_request(headers, target="/v1/feed?symbols=NVDA&mode=live")
                self.assertIn(b"403 Forbidden", raw)
                self.assertEqual(service.calls, 0)
                self.assertNotIn(b"attacker.invalid", raw)

    def test_reader_rejects_ambiguous_body_framing_and_expectation_without_dispatch(self):
        for extra in (["Content-Length: 1"], ["Content-Length: 0", "Content-Length: 0"], ["Content-Length: -1"],
                      ["Transfer-Encoding: chunked"], ["Content-Length: 99999999999999999999"]):
            raw, service = self.raw_request(["Host: localhost:8787", *extra], target="/v1/feed?symbols=NVDA&mode=live")
            self.assertIn(b"400 Bad Request", raw)
            self.assertEqual(service.calls, 0)
        raw, service = self.raw_request(["Host: localhost:8787", "Expect: 100-continue", "Content-Length: 100"])
        self.assertIn(b"417 Expectation Failed", raw)
        self.assertNotIn(b"100 Continue", raw)
        self.assertEqual(service.calls, 0)

    def test_absolute_form_or_fragment_target_does_not_route_to_reader(self):
        for target in ("http://attacker.invalid/v1/feed?symbols=NVDA&mode=live", "/v1/feed?symbols=NVDA&mode=live#ignored"):
            raw, service = self.raw_request(["Host: localhost:8787"], target=target)
            self.assertIn(b"400 Bad Request", raw)
            self.assertEqual(service.calls, 0)

    def test_peer_burst_refill_and_retry_after_without_sleep(self):
        limiter = self.limiter()
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.assertEqual(limiter.check("127.0.0.1").retry_after, 1)
        self.clock.value = 0.4
        self.assertFalse(limiter.check("127.0.0.1").allowed)
        self.clock.value = 1.0
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.assertFalse(limiter.check("127.0.0.1").allowed)

    def test_global_ceiling_applies_across_distinct_peers(self):
        limiter = self.limiter(global_burst=2, global_per_second=0.5)
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.assertTrue(limiter.check("127.0.0.2").allowed)
        denied = limiter.check("127.0.0.3")
        self.assertFalse(denied.allowed)
        self.assertEqual(denied.retry_after, 2)
        self.assertEqual(limiter.tracked_peer_count, 2)
        self.clock.value = 2
        self.assertTrue(limiter.check("127.0.0.3").allowed)

    def test_peer_cache_is_bounded_no_active_eviction_idle_expiry_recovers(self):
        limiter = self.limiter(maximum_peers=2)
        limiter.check("127.0.0.1")
        limiter.check("127.0.0.2")
        for number in range(3, 100):
            self.assertFalse(limiter.check(f"127.0.0.{number}").allowed)
            self.assertLessEqual(limiter.tracked_peer_count, 2)
        # Flooding new addresses never resets an existing peer's token count.
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.clock.value = 10
        self.assertTrue(limiter.check("127.0.0.3").allowed)
        self.assertEqual(limiter.tracked_peer_count, 1)

    def test_clock_regression_invalid_clock_and_ipv4_mapped_ipv6(self):
        limiter = self.limiter(peer_burst=1)
        self.clock.value = 10
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.clock.value = 0
        self.assertFalse(limiter.check("::ffff:127.0.0.1").allowed)
        self.assertEqual(limiter.tracked_peer_count, 1)
        self.clock.value = float("nan")
        self.assertFalse(limiter.check("127.0.0.2").allowed)
        self.assertEqual(limiter.tracked_peer_count, 1)

    def test_threaded_admission_cannot_overspend_peer_burst(self):
        limiter = self.limiter(peer_burst=12, idle_seconds=20)
        with ThreadPoolExecutor(max_workers=8) as executor:
            outcomes = list(executor.map(lambda _: limiter.check("127.0.0.1").allowed, range(100)))
        self.assertEqual(sum(outcomes), 12)
        self.assertEqual(limiter.tracked_peer_count, 1)

    def test_invalid_configuration_does_not_allow_unbounded_state(self):
        for options in ({"maximum_peers": 0}, {"maximum_peers": 10001}, {"peer_burst": True}, {"peer_per_second": 0},
                        {"global_per_second": float("inf")}, {"idle_seconds": 0.5}, {"global_burst": 1001}):
            with self.subTest(options=options), self.assertRaises(ValueError):
                RateLimits(**options)

    def test_every_endpoint_error_and_unsupported_method_consumes_shared_capacity(self):
        cases = [("/health", "GET", 200), ("/v1/companies", "GET", 200),
                 ("/v1/feed?symbols=NVDA&mode=demo", "GET", 200), ("/missing", "GET", 404),
                 ("/v1/feed?symbols=UNKNOWN&mode=live", "GET", 400), ("/"+"x"*600, "GET", 400),
                 ("/health", "POST", 501), ("/health", "UNRECOGNIZED", 501)]
        for path, method, expected in cases:
            with self.subTest(path=path, method=method):
                service = Service()
                handler = make_handler(service, limiter=self.limiter(peer_burst=1))
                self.assertEqual(response(handler, path, method=method)[0], expected)
                code, headers, body = response(handler, "/health")
                self.assertEqual(code, 429)
                self.assertEqual(headers["retry-after"], "1")
                self.assertEqual(headers["connection"], "close")
                self.assertEqual(body, {"error": "Request rate limit reached; retry later."})
                self.assertNotIn("Python", headers.get("server", ""))

    def test_forwarded_for_cannot_rotate_peer_identity_or_bypass_feed_limit(self):
        service = Service()
        limiter = self.limiter(peer_burst=1)
        handler = make_handler(service, limiter=limiter)
        self.assertEqual(response(handler, "/health", forwarded="203.0.113.1")[0], 200)
        self.assertEqual(response(handler, "/v1/feed?symbols=NVDA&mode=live", forwarded="198.51.100.2")[0], 429)
        self.assertEqual(service.calls, 0)
        self.assertEqual(limiter.tracked_peer_count, 1)
        self.assertEqual(response(handler, "/health", peer="127.0.0.2")[0], 200)

    def test_published_reader_uses_same_http_gate_before_any_database_read(self):
        class Reader:
            def list_published(self, *args, **kwargs):
                raise AssertionError("Rate-limited request reached database")
        service = PublishedResearchService(Reader(), exporter=lambda *args, **kwargs: {}, now=lambda: "2026-11-18T20:00:00Z")
        handler = make_handler(service, limiter=self.limiter(peer_burst=1))
        self.assertEqual(response(handler, "/v1/companies")[0], 200)
        self.assertEqual(response(handler, "/v1/feed?symbols=NVDA&mode=live")[0], 429)

    def test_worker_ceiling_rejects_socket_without_creating_another_thread(self):
        started, release, finished = queue.Queue(), threading.Event(), queue.Queue()
        def blocking_handler(connection, peer, server):
            started.put(peer)
            release.wait(timeout=2)
            finished.put(peer)
        # Construct a real server socket without binding/listening. Connections
        # below are local OS socket pairs, not outbound/public network requests.
        server = BoundedHTTPServer(("127.0.0.1", 0), blocking_handler, maximum_workers=1, pending_connections=2, bind_and_activate=False)
        first, first_peer = socket.socketpair()
        second, second_peer = socket.socketpair()
        try:
            server.process_request(first, ("127.0.0.1", 1))
            self.assertEqual(started.get(timeout=1), ("127.0.0.1", 1))
            self.assertEqual(server.active_requests, 1)
            with patch("threading.Thread", side_effect=AssertionError("Saturated request created another thread")):
                server.process_request(second, ("127.0.0.2", 2))
            second_peer.settimeout(1)
            raw = second_peer.recv(2_000)
            self.assertIn(b"503 Service Unavailable", raw)
            self.assertIn(b"Retry-After: 1", raw)
            self.assertEqual(json.loads(raw.split(b"\r\n\r\n", 1)[1]), {"error": "The local research reader is busy; retry later."})
            self.assertEqual(server.active_requests, 1)
            release.set()
            self.assertEqual(finished.get(timeout=1), ("127.0.0.1", 1))
        finally:
            release.set()
            first_peer.close()
            second_peer.close()
            server.server_close()

    def test_worker_slot_released_after_handler_failure(self):
        class FailedServer(BoundedHTTPServer):
            def finish_request(self, *args):
                raise RuntimeError("synthetic handler error")
            def handle_error(self, *args):
                pass
        server = FailedServer(("127.0.0.1", 0), object, maximum_workers=1, bind_and_activate=False)
        left, right = socket.socketpair()
        try:
            # Execute thread body deterministically, exercising its real finally.
            server._slots.acquire()
            server._active = 1
            server.process_request_thread(left, ("127.0.0.1", 1))
            self.assertEqual(server.active_requests, 0)
            self.assertTrue(server._slots.acquire(blocking=False))
            server._slots.release()
        finally:
            right.close()
            server.server_close()

    def test_server_rejects_public_bind_or_unbounded_worker_settings(self):
        for address, options in ((("0.0.0.0", 0), {}), (("127.0.0.1", 0), {"maximum_workers": 0}),
                                 (("127.0.0.1", 0), {"maximum_workers": 33}), (("127.0.0.1", 0), {"pending_connections": 65})):
            with self.assertRaises(ValueError):
                BoundedHTTPServer(address, object, bind_and_activate=False, **options)

    def test_sql_caller_values_stay_data_not_statements(self):
        with tempfile.TemporaryDirectory() as directory:
            with PilotStore(Path(directory)/"research.sqlite3") as store:
                evidence = SourceEvidence("ordinary", "v1", "https://example.invalid/fixture", "Synthetic fixture", "Quoted test text.",
                     "2026-11-17", "2026-11-18T12:00:00Z", SourcePermissions("Synthetic fixture only", True, True, True), is_demo=True)
                store.save_evidence(evidence, storage_basis="Synthetic fixture storage only")
                self.assertIsNone(store.get_evidence("ordinary' OR 1=1 --", "v1"))
                self.assertEqual(store.get_evidence("ordinary", "v1"), evidence)
            with PilotBudgetLedger(Path(directory)/"costs.sqlite3", period_start="2026-11-18T00:00:00Z",
                    period_end="2026-11-19T00:00:00Z", cap_usd=Decimal(1), now=lambda: "2026-11-18T12:00:00Z") as budget:
                reservation = budget.reserve("caller'); DROP TABLE reservations; --", Decimal("0.1"))
                budget.settle(reservation, Decimal("0.05"))
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.05"))
                self.assertEqual(budget.connection.execute("SELECT COUNT(*) FROM reservations").fetchone()[0], 1)


if __name__ == "__main__":
    unittest.main()

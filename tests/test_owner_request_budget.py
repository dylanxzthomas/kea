"""Owner-only common-flow admission, synthetic request bytes and a frozen clock."""
import io
import unittest
from unittest.mock import patch

from backend import owner_api as api
from backend.http_limits import RateLimits, RequestLimiter
from tests.test_owner_api import Connection, TOKEN


PRIORITY = ("NVDA", "ANT", "AAPL", "TSM", "GOOG")
DETAIL = "/owner/v1/draft?symbol=NVDA&version_id=research%3A" + "a"*64


def common_paths(*, new_versions=False):
    """Static upper scheduling envelope, not a trace of a physical UI session.

    Five final desk reads plus up to four already-admitted canceled reads can
    follow lists arriving one by one. New version IDs can repeat that on refresh.
    """
    lists = ["/owner/v1/drafts?symbol=" + symbol for symbol in PRIORITY]
    return (["/owner/v1/companies"] + lists + [DETAIL]*9 + lists
            + ([DETAIL]*9 if new_versions else []) + [DETAIL]*2)


class AuthoredService:
    def __init__(self): self.reads = 0
    def companies(self): self.reads += 1; return {"fixture_only": True}
    def drafts(self, symbol): self.reads += 1; return {"fixture_only": True}
    def draft(self, symbol, version): self.reads += 1; return {"fixture_only": True}


def send(handler, target):
    connection = Connection(target)
    handler(connection, ("127.0.0.1", 1), type("Server", (), {"server_port": 8788})())
    return bytes(connection.output)


class OwnerRequestBudgetTests(unittest.TestCase):
    def test_legacy_burst_reproduces_thirteenth_valid_request_429(self):
        service = AuthoredService()
        handler = api.make_handler(service, token=TOKEN, limiter=RequestLimiter(RateLimits(), clock=lambda: 0.0))
        paths = ["/owner/v1/companies"] + ["/owner/v1/drafts?symbol="+symbol for symbol in PRIORITY] + [DETAIL]*6
        self.assertEqual(len(paths), 12)
        for path in paths: self.assertTrue(send(handler, path).startswith(b"HTTP/1.1 200"))
        response = send(handler, "/owner/v1/drafts?symbol=NVDA")
        self.assertTrue(response.startswith(b"HTTP/1.1 429")); self.assertIn(b"Retry-After: 1", response)
        self.assertEqual(service.reads, 12)

    def test_owner_default_covers_31_request_envelope_and_still_refuses_33(self):
        service = AuthoredService()
        with patch.object(api, "RequestLimiter", wraps=RequestLimiter) as constructor:
            handler = api.make_handler(service, token=TOKEN)
        self.assertEqual(constructor.call_args.args, (api.OWNER_RATE_LIMITS,))
        # Freeze only the limiter clock after testing the production default.
        handler = api.make_handler(service, token=TOKEN, limiter=RequestLimiter(api.OWNER_RATE_LIMITS, clock=lambda: 0.0))
        paths = common_paths(new_versions=True)
        self.assertEqual(len(paths), 31)
        for path in paths: self.assertTrue(send(handler, path).startswith(b"HTTP/1.1 200"))
        self.assertTrue(send(handler, DETAIL).startswith(b"HTTP/1.1 200"))
        refused = send(handler, DETAIL)
        self.assertTrue(refused.startswith(b"HTTP/1.1 429")); self.assertIn(b"Retry-After: 1", refused)
        self.assertEqual(service.reads, 32)
        self.assertNotIn(TOKEN.encode(), refused)

    def test_only_owner_peer_burst_changes_sustained_global_worker_and_public_defaults_stay(self):
        self.assertEqual(api.OWNER_RATE_LIMITS, RateLimits(peer_burst=32))
        self.assertEqual(RateLimits().peer_burst, 12)
        now = [0.0]
        limiter = RequestLimiter(api.OWNER_RATE_LIMITS, clock=lambda: now[0])
        self.assertTrue(all(limiter.check("127.0.0.1").allowed for _ in range(32)))
        self.assertFalse(limiter.check("127.0.0.1").allowed)
        now[0] = 1.0
        self.assertTrue(limiter.check("127.0.0.1").allowed)
        self.assertFalse(limiter.check("127.0.0.1").allowed)
        limiter = RequestLimiter(api.OWNER_RATE_LIMITS, clock=lambda: 0.0)
        self.assertTrue(all(limiter.check("127.0.0.1").allowed for _ in range(32)))
        self.assertTrue(all(limiter.check("127.0.0.2").allowed for _ in range(16)))
        self.assertFalse(limiter.check("127.0.0.2").allowed)
        self.assertFalse(limiter.check("127.0.0.3").allowed)
        with patch.object(api, "BoundedHTTPServer") as server:
            api.make_server(("127.0.0.1", 0), AuthoredService(), token=TOKEN)
        self.assertEqual(server.call_args.args[0], ("127.0.0.1", 0))
        self.assertEqual(server.call_args.kwargs, {})  # unchanged8workers/16backlog defaults


if __name__ == "__main__": unittest.main()

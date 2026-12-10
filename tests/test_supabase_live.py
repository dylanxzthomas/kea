"""Live integration tests against the deployed Kea Supabase project, as a signed-out client would
see it: the public anon key from App/KeaConfig.plist, no user, real HTTPS.

Black-box: only the public interface is used (PostgREST and the kea-chat function), and the checks
are about what an outsider can and cannot do. Opt-in, so the default suite stays offline:

    KEA_LIVE_TESTS=1 python3 -m unittest tests.test_supabase_live -v
"""
import json
import os
import plistlib
import unittest
import urllib.error
import urllib.request
from pathlib import Path

CONFIG = plistlib.loads((Path(__file__).resolve().parent.parent / "App" / "KeaConfig.plist").read_bytes())
BASE = CONFIG["SupabaseURL"].rstrip("/")
ANON = CONFIG["SupabaseAnonKey"]


def request(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                 headers={"apikey": ANON, "Authorization": f"Bearer {ANON}",
                                          "Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read()
            return response.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        raw = error.read()
        try:
            return error.code, json.loads(raw) if raw else None
        except ValueError:
            return error.code, raw.decode(errors="replace")


@unittest.skipUnless(os.environ.get("KEA_LIVE_TESTS") == "1", "live Supabase tests are opt-in (KEA_LIVE_TESTS=1)")
class SignedOutClientTests(unittest.TestCase):
    def test_published_calls_are_readable_without_an_account(self):
        status, rows = request("GET", "/rest/v1/kea_calls?select=ticker,label")
        self.assertEqual(status, 200)
        self.assertIsInstance(rows, list)
        for row in rows:
            self.assertRegex(row["ticker"], r"^[A-Z][A-Z0-9.\-]{0,9}$")
            self.assertIn(row["label"], {"Strong Buy", "Buy", "Hold", "Avoid", "Strong Avoid"})

    def test_memos_news_and_lenses_need_an_account(self):
        for table in ("kea_memos", "kea_news", "kea_desk"):
            status, rows = request("GET", f"/rest/v1/{table}?select=*")
            self.assertEqual((status, rows), (200, []), f"{table} leaked rows to a signed-out client")

    def test_configuration_and_other_peoples_rows_are_invisible(self):
        for table in ("kea_limits", "chat_usage", "analysis_requests", "events_mirror", "feedback", "profiles"):
            status, rows = request("GET", f"/rest/v1/{table}?select=*")
            self.assertTrue(status in (401, 403) or rows == [], f"{table}: {status} {rows}")

    def test_signed_out_clients_cannot_write_or_queue_work(self):
        status, body = request("POST", "/rest/v1/analysis_requests", {"ticker": "AAPL"})
        self.assertIn(status, (401, 403))
        self.assertEqual(body["code"], "42501")  # row-level security
        status, _ = request("POST", "/rest/v1/kea_calls", {"ticker": "EVIL", "company": "x", "call": {}, "label": "Buy"})
        self.assertIn(status, (401, 403))

    def test_the_chat_allowance_cannot_be_called_directly(self):
        status, _ = request("POST", "/rest/v1/rpc/take_chat_slot", {"p_user": "00000000-0000-0000-0000-000000000000"})
        self.assertIn(status, (401, 403, 404))

    def test_kea_chat_refuses_a_caller_without_a_user(self):
        status, body = request("POST", "/functions/v1/kea-chat", {"messages": [{"role": "user", "text": "hi"}]})
        self.assertEqual(status, 401)
        self.assertEqual(body["error"], "Sign in to talk with Kea.")

    def test_kea_chat_answers_the_web_preflight(self):
        status, _ = request("OPTIONS", "/functions/v1/kea-chat")
        self.assertEqual(status, 204)


if __name__ == "__main__":
    unittest.main()

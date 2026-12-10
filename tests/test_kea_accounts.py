"""Signed-in Kea users on the private server: token checks, route access, daily limits, tailoring.
No network: Supabase is a fake `fetch`; the analyst desk and chat are fakes."""
from datetime import datetime, timezone
import json
import re
import tempfile
import unittest
from pathlib import Path

from backend import accounts
from backend.accounts import KeaUser, SupabaseUsers, UsageLimits, user_route_allowed
from backend.analyst import routes as analyst_routes
from backend.analyst.chat import AnalystChat, clean_profile, validate_request_with_profile
from tests.test_assistant_api import AssistantFixture, Connection, TOKEN
from backend.assistant_api import make_handler

USER_ID = "8b0a7c2e-1f3d-4e5a-9b6c-7d8e9f0a1b2c"
JWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyLTEyMyJ9.c2lnbmF0dXJlLXZhbHVl"
OTHER_JWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJzdHJhbmdlciJ9.YmFkLXNpZ25hdHVyZQ"


class FakeUsers:
    def __init__(self):
        self.profiles = 0
    def verify(self, token):
        return KeaUser(USER_ID, "friend@example.com") if token == JWT else None
    def profile(self, user):
        self.profiles += 1
        return {"first_name": "Sam", "experience": "just_starting", "goals": ["find_stocks"], "watchlist": ["AAPL"]}


class FakeDesk:
    def __init__(self):
        self.started = []
        self.refuse = False
        self.news = None
    def desk(self):
        return {"schema_version": "analyst-desk-v1", "companies": [], "runs": [], "budget": {"can_run": True}}
    def memo(self, ticker):
        return None
    def start_run(self, ticker, cik):
        from backend.analyst.desk import RunRefused
        if self.refuse:
            raise RunRefused("Not now.")
        self.started.append(ticker)
        return {"ticker": ticker, "status": "queued"}


class FakeChat:
    def __init__(self):
        self.profiles = []
    def respond(self, body, *, profile=None):
        _, _, sent = validate_request_with_profile(body)
        self.profiles.append(profile if profile is not None else sent)
        return {"status": "online", "reply": {"text": "Hi.", "actions": [], "suggestions": []}}


def call(service, path, *, method="GET", body=None, bearer=None, owner=False):
    headers = () if owner else ((f"Authorization: Bearer {bearer}",) if bearer else ())
    connection = Connection(path, method=method, body=body, extra_headers=headers, authorization=owner)
    make_handler(service, token=TOKEN)(connection, ("127.0.0.1", 123), type("Server", (), {"server_port": 8788})())
    head, raw = bytes(connection.output).split(b"\r\n\r\n", 1)
    return int(head.split(b" ")[1]), json.loads(raw)


class UserAccessTests(AssistantFixture):
    def setUp(self):
        super().setUp()
        self.desk, self.chat, self.users = FakeDesk(), FakeChat(), FakeUsers()
        self.usage_dir = tempfile.TemporaryDirectory()
        self.usage = UsageLimits(Path(self.usage_dir.name) / "usage.json", per_day={"chat": 2, "analysis": 1, "news": 3})
        self.service.analyst_desk, self.service.analyst_chat = self.desk, self.chat
        self.service.kea_users, self.service.kea_usage = self.users, self.usage

    def tearDown(self):
        self.usage_dir.cleanup()
        super().tearDown()

    def test_owner_token_keeps_every_route(self):
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, owner=True)[0], 200)
        self.assertEqual(call(self.service, "/owner/v1/companies", owner=True)[0], 200)

    def test_user_reaches_analyst_but_not_owner_routes(self):
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, bearer=JWT)[0], 200)
        self.assertEqual(call(self.service, "/owner/v1/companies", bearer=JWT)[0], 200)  # public directory
        for path in ("/owner/v1/listing-watch", "/owner/v1/filing-watch", "/owner/v1/brokerage", "/owner/v1/drafts?symbol=NVDA",
                     "/owner/v1/analyst?symbol=NVDA", "/assistant/v1/capabilities"):
            # Signed-in members get "not available" (404), not "signed out", on owner-only routes.
            self.assertEqual(call(self.service, path, bearer=JWT)[0], 404, path)
        status, _ = call(self.service, "/owner/v1/brokerage-connect", method="POST", body={}, bearer=JWT)
        self.assertEqual(status, 404)

    def test_unknown_or_missing_token_is_refused(self):
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, bearer=OTHER_JWT)[0], 401)
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE)[0], 401)
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, bearer="not-a-token")[0], 401)

    def test_chat_has_a_daily_limit_and_uses_the_server_profile(self):
        body = {"messages": [{"role": "user", "text": "Hi"}], "profile": {"first_name": "Spoof"}}
        for _ in range(2):
            self.assertEqual(call(self.service, analyst_routes.CHAT_ROUTE, method="POST", body=body, bearer=JWT)[0], 200)
        status, payload = call(self.service, analyst_routes.CHAT_ROUTE, method="POST", body=body, bearer=JWT)
        self.assertEqual(status, 429)
        self.assertIn("limit", payload["error"])
        self.assertEqual(self.chat.profiles[0]["first_name"], "Sam")  # the server's copy wins over the body

    def test_owner_is_not_limited_and_may_send_a_profile(self):
        body = {"messages": [{"role": "user", "text": "Hi"}], "profile": {"first_name": "Dylan", "experience": "few_years"}}
        for _ in range(4):
            self.assertEqual(call(self.service, analyst_routes.CHAT_ROUTE, method="POST", body=body, owner=True)[0], 200)
        self.assertEqual(self.chat.profiles[-1], {"first_name": "Dylan", "experience": "few_years"})

    def test_new_analysis_counts_only_when_started(self):
        self.desk.refuse = True
        self.assertEqual(call(self.service, analyst_routes.RUNS_ROUTE, method="POST", body={"ticker": "MSFT"}, bearer=JWT)[0], 409)
        self.desk.refuse = False
        self.assertEqual(call(self.service, analyst_routes.RUNS_ROUTE, method="POST", body={"ticker": "MSFT"}, bearer=JWT)[0], 202)
        status, payload = call(self.service, analyst_routes.RUNS_ROUTE, method="POST", body={"ticker": "AMZN"}, bearer=JWT)
        self.assertEqual(status, 429)
        self.assertEqual(self.desk.started, ["MSFT"])

    def test_without_supabase_configured_only_the_owner_gets_in(self):
        self.service.kea_users = None
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, bearer=JWT)[0], 401)
        self.assertEqual(call(self.service, analyst_routes.DESK_ROUTE, owner=True)[0], 200)


class RouteAllowListTests(unittest.TestCase):
    def test_allowed_routes(self):
        self.assertTrue(user_route_allowed("GET", "/owner/v1/analyst-memo?ticker=NVDA"))
        self.assertTrue(user_route_allowed("GET", "/owner/v1/market/NVDA?range=1M"))
        self.assertTrue(user_route_allowed("GET", "/owner/v1/quotes?symbols=NVDA"))
        self.assertTrue(user_route_allowed("POST", "/owner/v1/analyst-chat"))
        self.assertFalse(user_route_allowed("POST", "/owner/v1/analyst-desk"))
        self.assertFalse(user_route_allowed("GET", "/owner/v1/brokerage"))
        self.assertFalse(user_route_allowed("DELETE", "/owner/v1/analyst-desk"))


class SupabaseUsersTests(unittest.TestCase):
    def setUp(self):
        self.calls, self.now = [], [1000.0]
        self.responses = {}

    def fetch(self, url, headers):
        self.calls.append((url, headers))
        for prefix, response in self.responses.items():
            if url.startswith(prefix):
                if isinstance(response, Exception):
                    raise response
                return response
        return 404, b""

    def users(self, service_key=None):
        return SupabaseUsers("https://proj.supabase.co", "anon-key", service_key, fetch=self.fetch, clock=lambda: self.now[0])

    def test_valid_token_is_checked_once_then_cached(self):
        self.responses["https://proj.supabase.co/auth/v1/user"] = (200, json.dumps({"id": USER_ID, "email": "a@b.co"}).encode())
        users = self.users()
        self.assertEqual(users.verify(JWT), KeaUser(USER_ID, "a@b.co"))
        self.assertEqual(users.verify(JWT).id, USER_ID)
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.calls[0][1]["apikey"], "anon-key")
        self.now[0] += 301
        users.verify(JWT)
        self.assertEqual(len(self.calls), 2)

    def test_rejected_and_outage(self):
        users = self.users()
        self.responses["https://proj.supabase.co/auth/v1/user"] = (401, b"")
        self.assertIsNone(users.verify(JWT))
        self.responses["https://proj.supabase.co/auth/v1/user"] = OSError("down")
        self.assertIsNone(users.verify(OTHER_JWT))
        self.responses["https://proj.supabase.co/auth/v1/user"] = (200, json.dumps({"id": USER_ID}).encode())
        self.assertIsNotNone(users.verify(OTHER_JWT))  # the outage wasn't cached
        self.assertIsNone(users.verify("short.jwt.x"))

    def test_bad_user_payload_is_refused(self):
        self.responses["https://proj.supabase.co/auth/v1/user"] = (200, b'{"id": "not-a-uuid"}')
        self.assertIsNone(self.users().verify(JWT))

    def test_profile_needs_the_service_key_and_is_cleaned(self):
        self.assertIsNone(self.users().profile(KeaUser(USER_ID)))
        base = "https://proj.supabase.co/rest/v1/"
        self.responses[base + "profiles"] = (200, b'[{"first_name": "Sam"}]')
        self.responses[base + "investor_profiles"] = (200, json.dumps([{"experience": "seasoned", "goals": ["find_stocks", "bogus"],
                                                                         "horizon": "five_plus", "risk_comfort": "wait",
                                                                         "holdings": ["NVDA", "bad ticker"]}]).encode())
        self.responses[base + "watchlist_items"] = (200, b'[{"ticker": "AAPL"}, {"ticker": "MSFT"}]')
        users = self.users("service-key")
        profile = users.profile(KeaUser(USER_ID))
        self.assertEqual(profile["first_name"], "Sam")
        self.assertEqual(profile["experience"], "seasoned")
        self.assertNotIn("goals", profile)  # one bad goal drops the field rather than guessing
        self.assertEqual(profile["holdings"], ["NVDA"])
        self.assertEqual(profile["watchlist"], ["AAPL", "MSFT"])
        self.assertTrue(all(h[1]["apikey"] == "service-key" for h in self.calls))

    def test_url_must_be_https(self):
        with self.assertRaises(ValueError):
            SupabaseUsers("http://proj.supabase.co", "anon")

    def test_from_environ(self):
        self.assertEqual(accounts.from_environ({}), (None, None))
        with tempfile.TemporaryDirectory() as root:
            users, usage = accounts.from_environ({"SUPABASE_URL": "https://p.supabase.co", "SUPABASE_ANON_KEY": "a",
                                                  "KEA_USER_CHAT_PER_DAY": "5"}, state_dir=Path(root))
            self.assertIsNotNone(users)
            self.assertEqual(usage.per_day["chat"], 5)
            self.assertEqual(usage.per_day["analysis"], 1)


class UsageLimitTests(unittest.TestCase):
    def test_daily_reset_and_persistence(self):
        day = [datetime(2026, 12, 3, 23, 0, tzinfo=timezone.utc)]
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "usage.json"
            usage = UsageLimits(path, per_day={"news": 1}, now=lambda: day[0])
            self.assertTrue(usage.take("u", "news"))
            self.assertFalse(usage.take("u", "news"))
            reopened = UsageLimits(path, per_day={"news": 1}, now=lambda: day[0])
            self.assertFalse(reopened.take("u", "news"))
            day[0] = datetime(2026, 12, 4, 0, 1, tzinfo=timezone.utc)
            self.assertTrue(reopened.take("u", "news"))
            self.assertEqual(reopened.remaining("u")["news"], 0)


class ProfileTailoringTests(unittest.TestCase):
    def test_clean_profile(self):
        self.assertIsNone(clean_profile(None))
        self.assertEqual(clean_profile({"goals": ["learn_analysis", "learn_analysis"]}), {"goals": ["learn_analysis"]})
        for bad in ({"experience": "expert"}, {"first_name": "x" * 41}, {"holdings": ["nvda"]}, {"ssn": "1"},
                    {"goals": ["find_stocks"] * 5}, {"first_name": "<script>"}):
            with self.assertRaises(ValueError, msg=str(bad)):
                clean_profile(bad)
        self.assertEqual(len(clean_profile({"watchlist": [f"T{i}" for i in range(40)]})["watchlist"]), 25)

    def test_request_accepts_profile(self):
        messages, ticker, profile = validate_request_with_profile(
            {"messages": [{"role": "user", "text": "Hi"}], "profile": {"experience": "just_starting"}})
        self.assertEqual(profile, {"experience": "just_starting"})
        with self.assertRaises(ValueError):
            validate_request_with_profile({"messages": [{"role": "user", "text": "Hi"}], "extra": 1})

    def test_payload_puts_the_users_companies_first(self):
        class Desk:
            def desk(self):
                rows = [{"ticker": t, "company": t, "label": "Hold", "conviction": "medium", "implied_annual_return": 0.07,
                         "required_return": 0.07, "summary": "", "written_on": "2026-12-01"} for t in ("NVDA", "AAPL", "MSFT")]
                return {"companies": rows, "runs": [], "budget": {"can_run": True, "per_analysis_usd_estimate": 4.5}}
            def memo(self, ticker):
                return None
        chat = AnalystChat(Desk())
        data, _ = chat.payload([{"role": "user", "text": "What should I look at?"}], None,
                               {"first_name": "Sam", "watchlist": ["MSFT"], "holdings": ["AAPL"]})
        payload = json.loads(data)
        self.assertEqual([c["ticker"] for c in payload["KEA_DESK"]][:2], ["AAPL", "MSFT"])
        self.assertEqual(payload["USER_PROFILE"]["first_name"], "Sam")
        plain, _ = chat.payload([{"role": "user", "text": "Hi"}], None)
        self.assertIsNone(json.loads(plain)["USER_PROFILE"])

    def test_instructions_cover_tailoring_without_changing_calls(self):
        from backend.analyst.chat import INSTRUCTIONS
        self.assertIn("USER_PROFILE", INSTRUCTIONS)
        self.assertIn("never what the calls are", INSTRUCTIONS)


if __name__ == "__main__":
    unittest.main()


class RouteTableTests(unittest.TestCase):
    """Every server route, classified. A route found in the source but missing here fails, so
    a new route can't become user-reachable (or go unreviewed) by accident."""

    USER = {
        "/owner/v1/analyst-desk", "/owner/v1/analyst-memo", "/owner/v1/analyst-runs", "/owner/v1/analyst-trace",
        "/owner/v1/analyst-news", "/owner/v1/analyst-lenses", "/owner/v1/analyst-chat",
        "/owner/v1/market/", "/owner/v1/market-benchmark", "/owner/v1/quotes", "/owner/v1/listing-market", "/owner/v1/listing-quotes",
        "/owner/v1/companies", "/owner/v1/listings", "/owner/v1/listing",
        "/owner/v1/financials", "/owner/v1/filings", "/owner/v1/quarter-report", "/owner/v1/annual-report",
        "/owner/v1/prospectus-financials", "/owner/v1/listing-report", "/owner/v1/listed-earnings",
        "/owner/v1/trailing-financials", "/owner/v1/holdings-filings", "/owner/v1/listing-analyst-evidence",
        "/owner/v1/reporting-calendar", "/owner/v1/issuer-news",
        "/owner/v1/stock-screen", "/owner/v1/screen-industries", "/owner/v1/industry-peers",
        "/owner/v1/valuation-reference", "/owner/v1/treasury-reference", "/owner/v1/dividend-schedule", "/owner/v1/listing-insider",
    }
    OWNER = {
        # the owner's brokerage
        "/owner/v1/brokerage", "/owner/v1/brokerage-history", "/owner/v1/brokerage-activity",
        "/owner/v1/brokerage-options", "/owner/v1/brokerage-connect",
        # owner drafts and the private assistant
        "/owner/v1/drafts", "/owner/v1/draft", "/assistant/v1/questions", "/assistant/v1/research",
        "/assistant/v1/jobs", "/assistant/v1/capabilities",
        # the owner's watches
        "/owner/v1/listing-watch", "/owner/v1/listing-watch/batch", "/owner/v1/filing-watch",
        # licensed third-party estimates and ratings (not public-source)
        "/owner/v1/analyst", "/owner/v1/listing-analyst",
    }

    def source_routes(self):
        root = Path(__file__).resolve().parent.parent / "backend"
        text = "\n".join(p.read_text() for p in [*root.glob("*.py"), *(root / "analyst").glob("*.py")])
        found = set(re.findall(r'"(/(?:owner|assistant)/v1/[a-z0-9\-/]*)"', text))
        return {route for route in found if not route.endswith("/v1/")}

    def test_every_route_is_classified(self):
        self.assertFalse(self.USER & self.OWNER)
        unclassified = self.source_routes() - self.USER - self.OWNER
        self.assertFalse(unclassified, f"Classify these routes in RouteTableTests: {sorted(unclassified)}")

    def test_user_routes_are_exactly_the_user_column(self):
        for route in self.USER:
            sample = route + "NVDA" if route.endswith("/") else route
            method = "POST" if route == "/owner/v1/analyst-chat" else "GET"
            self.assertTrue(user_route_allowed(method, sample), route)

    def test_owner_routes_stay_owner_only(self):
        for route in self.OWNER:
            for method in ("GET", "POST"):
                self.assertFalse(user_route_allowed(method, route), f"{method} {route}")

    def test_writes_stay_owner_only_except_analyst_posts(self):
        for route in self.USER - {"/owner/v1/analyst-chat", "/owner/v1/analyst-runs", "/owner/v1/analyst-news"}:
            self.assertFalse(user_route_allowed("POST", route), route)

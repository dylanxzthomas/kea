"""Offline private-owner boundary tests, using authored fictional issuer data.

Non-test-shaped provider metadata exercises the private lane; no actual provider,
human review, source acquisition or commercial license is claimed by fixtures.
"""
from dataclasses import replace
from decimal import Decimal
from hashlib import sha256
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import urlencode

from backend import owner_api as api
from backend import owner_projection as projection
from backend.http_limits import RateLimits, RequestLimiter
from backend.pilot_api import DatabaseReader, PublishedResearchService
from backend.reader_export import export_brief, ReaderExportError
from backend.research import (
    CallbackProvider, Citation, ExecutionLimits, NormalizedFact, ProviderIdentity,
    ResearchPacket, ReviewReceipt, SourceEvidence, SourcePermissions,
    comparable_change, run_research,
)
from backend.storage import PilotStore


NOW = "2026-11-19T20:00:00Z"
START = "2026-11-18T20:00:00Z"
COMPLETE = "2026-11-18T20:00:01Z"
TOKEN = "a" * 64  # Authored test token, not an actual session credential.
BASIS = "Offline fixture storage only; no actual source rights asserted."
PREVIOUS = "Fictional prior revenue was $100 million."
CURRENT = "Fictional current revenue was $120 million."


class Budget:
    def reserve(self, *args): return "fictional-reservation"
    def settle(self, *args): pass
    def retain_unknown(self, *args): raise AssertionError("Unexpected fixture failure")


def fixture(*, event="one", symbol="NVDA", expiry=None, display=False,
            demo=False, provider_test=False, clocks=(START, COMPLETE), comparison=True, filing_event=None):
    company = api.COMPANY_BY_SYMBOL[symbol]
    permission = SourcePermissions("Authored fictional fixture; no source license claim.", True, display, display, expiry)
    source = SourceEvidence("fixture:" + event, "fixture-v1:" + event,
        f"https://www.sec.gov/Archives/edgar/data/{int(company['cik'])}/000104581026999999/fictional.htm",
        "Authored fictional source", PREVIOUS + " " + CURRENT,
        "2026-11-18", "2026-11-18T19:00:00Z", permission, is_demo=demo)
    citations = tuple(Citation(source.id, source.source_version, quote) for quote in (PREVIOUS, CURRENT))
    facts = tuple(NormalizedFact(identifier, company["cik"], "revenue", "Consolidated revenue",
        Decimal(value), "currency", "USD", Decimal("1000000"), year + "-07-01", year + "-09-30",
        "quarter", "Q3", "GAAP", "consolidated", "actual", (citation,))
        for identifier, value, year, citation in zip(("prior", "current"), ("100", "120"), ("2025", "2026"), citations))
    calculations = (comparable_change(*facts, comparison_basis="year_over_year"),) if comparison else ()
    packet = ResearchPacket(company["cik"], filing_event or "fictional-event:" + event, (source,), facts, calculations,
                            ("Only an authored excerpt is available; cash conversion was not examined.",), is_demo=demo)
    def synthesize(packet, limits):
        citation = {"evidence_id": source.id, "source_version": source.source_version, "quote": CURRENT}
        return {"draft": {"schema": "extractive-draft-v1", "packet_hash": packet.fingerprint,
            "title": "Fictional revenue disclosure", "summary": CURRENT,
            "facts": [{"text": CURRENT, "citations": [citation]}],
            "interpretations": [{"text": "Demand could affect future revenue.", "qualifier": "Possible interpretation, not a forecast.", "citations": [citation]}],
            "questions": ["What explains the reported change?"]},
            "usage": {"provider": "fictional-provider", "model": "fictional-model", "input_tokens": 12,
                      "output_tokens": 34, "cost_usd": "0.0001"}}
    clock = iter(clocks)
    result = run_research(packet, provider=CallbackProvider(ProviderIdentity("fictional-provider", "fictional-model", provider_test), synthesize),
        limits=ExecutionLimits(Decimal("0.01")), budget=Budget(), call_id="fixture:"+event, now=lambda: next(clock))
    if result.version is None:
        raise AssertionError(result)
    return result.version


class Connection:
    def __init__(self, target, *, method="GET", headers=None, host="localhost:8788"):
        values = [f"Host: {host}", "Connection: close"] + (["Authorization: Bearer " + TOKEN] if headers is None else headers)
        self.input = io.BytesIO((f"{method} {target} HTTP/1.1\r\n" + "\r\n".join(values) + "\r\n\r\n").encode())
        self.output = bytearray()
    def makefile(self, *args): return self.input
    def sendall(self, data): self.output.extend(data)
    def settimeout(self, seconds): pass


def request(service, target="/owner/v1/drafts?symbol=NVDA", **kwargs):
    connection = Connection(target, **kwargs)
    api.make_handler(service, token=TOKEN)(connection, ("127.0.0.1", 123), type("Server", (), {"server_port": 8788})())
    head, body = bytes(connection.output).split(b"\r\n\r\n", 1)
    return int(head.split(b" ")[1]), json.loads(body), head


def detail_target(version, symbol="NVDA"):
    return "/owner/v1/draft?" + urlencode({"symbol": symbol, "version_id": version.id})


class OwnerAPITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / "owner.sqlite3"
        with PilotStore(self.path): pass
        self.reader = api.DatabaseOwnerReader(self.path)
        self.service = api.OwnerResearchService(self.reader, owner_inspection=True, now=lambda: NOW)

    def tearDown(self): self.temp.cleanup()

    def test_issuer_headlines_read_is_authenticated_and_issuer_bounded(self):
        from backend.issuer_news import IssuerNewsProvider
        from tests.test_issuer_news import AMD_RSS, ATOM, RSS, NOW as NEWS_CLOCK

        calls = []
        def fetch(source):
            calls.append(source.publisher)
            return {"NVIDIA Newsroom": RSS, "AMD Investor Relations": AMD_RSS, "Apple Newsroom Australia": ATOM}[source.publisher]
        news = IssuerNewsProvider(fetcher=fetch, now=lambda: NEWS_CLOCK)
        self.addCleanup(news.close)
        service = api.OwnerResearchService(self.reader, owner_inspection=True, issuer_news=news)
        target = "/owner/v1/issuer-news?symbols=NVDA"
        self.assertEqual(request(service, target, headers=[])[0], 401)
        self.assertEqual(request(service, "/owner/v1/issuer-news?symbols=MSFT")[0], 400)
        self.assertEqual(request(service, target + ",NVDA")[0], 400)
        self.assertEqual(request(self.service, target)[0], 404)
        self.assertEqual(calls, [])
        status, payload, _ = request(service, target)
        self.assertEqual((status, payload["schema_version"]), (200, "issuer-news-v1"))
        self.assertEqual([row["symbol"] for row in payload["items"]], ["NVDA"])
        self.assertEqual(calls, ["NVIDIA Newsroom"])
        status, payload, _ = request(service, "/owner/v1/issuer-news?symbols=AAPL,AMD,NVDA")
        self.assertEqual(status, 200)
        self.assertEqual([row["symbol"] for row in payload["items"]], ["NVDA", "AAPL", "AMD"])
        self.assertCountEqual(calls, ["NVIDIA Newsroom", "AMD Investor Relations", "Apple Newsroom Australia"])

    def save(self, version):
        with PilotStore(self.path) as store:
            store.save_version(version, storage_basis=BASIS)
        return version

    def test_private_generation_save_reopen_detail_retains_evidence_math_unknowns_and_status(self):
        version = self.save(fixture())
        status, body, headers = request(self.service, detail_target(version))
        self.assertEqual(status, 200)
        self.assertEqual(set(body), {"schema_version", "inspected_at", "access", "state", "review_status", "publication_status", "version_id", "event_id", "packet_hash", "company", "draft", "sources", "comparisons", "unknowns", "provenance", "warnings"})
        self.assertEqual((body["schema_version"], body["state"], body["review_status"], body["publication_status"]),
                         ("owner-draft-v1", "review_required", "not_verified", "unpublished"))
        self.assertEqual(set(body["draft"]), {"title", "summary", "facts", "interpretations", "questions"})
        self.assertEqual(set(body["draft"]["facts"][0]), {"text", "citations", "qualifier"})
        self.assertEqual(body["draft"]["facts"][0]["citations"][0], {"evidence_id": version.packet.evidence[0].id, "source_version": version.packet.evidence[0].source_version, "quote": CURRENT})
        self.assertEqual(body["draft"]["interpretations"][0]["qualifier"], version.draft.interpretations[0].qualifier)
        self.assertEqual(body["sources"][0]["excerpt"], version.packet.evidence[0].excerpt)
        self.assertFalse(body["sources"][0]["permissions"]["excerpt_display"])
        self.assertFalse(body["sources"][0]["permissions"]["derivative_display"])
        self.assertIsNone(body["sources"][0]["permissions"]["expires_at"])
        self.assertEqual(set(body["sources"][0]), {"id", "source_version", "title", "url", "published_at", "retrieved_at", "excerpt", "acquisition", "permissions"})
        self.assertEqual(body["comparisons"][0]["result"], "20.00")
        self.assertEqual(body["comparisons"][0]["previous"]["scale"], "1000000")
        self.assertEqual(body["unknowns"], list(version.packet.unknowns))
        self.assertEqual(set(body["provenance"]), {"provider", "model", "policy_version", "packet_hash", "started_at", "completed_at", "input_tokens", "output_tokens", "measured_cost_usd"})
        self.assertEqual(body["provenance"]["measured_cost_usd"], "0.0001")
        self.assertEqual(body["provenance"]["packet_hash"], body["packet_hash"])
        self.assertNotIn("raw_output_json", json.dumps(body))
        self.assertNotIn(BASIS, json.dumps(body))
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertIn(b"X-Content-Type-Options: nosniff", headers)

    def test_private_reads_do_not_publish_export_mutate_or_create_a_cost_ledger(self):
        version = self.save(fixture())
        before = sha256(self.path.read_bytes()).hexdigest()
        for _ in range(3):
            self.assertEqual(request(self.service)[0], 200)
            self.assertEqual(request(self.service, detail_target(version))[0], 200)
        self.assertEqual(sha256(self.path.read_bytes()).hexdigest(), before)
        self.assertEqual(sorted(path.name for path in self.path.parent.iterdir()), [self.path.name])
        public = PublishedResearchService(DatabaseReader(self.path), exporter=export_brief, now=lambda: NOW)
        self.assertEqual(public.feed(["NVDA"], "live")["items"], [])
        with self.assertRaises(ReaderExportError): export_brief(version, company=api.COMPANY_BY_SYMBOL["NVDA"], now=NOW)
        with PilotStore(self.path, read_only=True) as store:
            self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM reviews").fetchone()[0], 0)
            self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM publications").fetchone()[0], 0)

    def test_listing_is_three_newest_stored_for_exact_company_with_truthful_more(self):
        versions = [self.save(fixture(event=str(index))) for index in range(5)]
        self.save(fixture(event="apple", symbol="AAPL"))
        status, body, _ = request(self.service)
        self.assertEqual(status, 200)
        self.assertEqual(set(body), {"schema_version", "inspected_at", "symbol", "items", "has_more", "warnings"})
        self.assertEqual([item["version_id"] for item in body["items"]], [v.id for v in reversed(versions[-3:])])
        self.assertTrue(body["has_more"])
        self.assertEqual(set(body["items"][0]), {"version_id", "event_id", "title", "generated_at", "state"})
        self.assertNotIn(CURRENT, json.dumps(body))
        self.assertFalse(request(self.service, "/owner/v1/drafts?symbol=AAPL")[1]["has_more"])
        self.assertEqual(request(self.service, "/owner/v1/drafts?symbol=MSFT")[1]["items"], [])

    def test_published_and_wrong_company_missing_ids_share_unavailable_response(self):
        version = self.save(fixture(display=True))
        with PilotStore(self.path) as store:
            review = ReviewReceipt("offline-fixture-review", version.id, version.packet.fingerprint, "2026-11-18T20:01:00Z", True, True, True, "Authored fixture receipt, not actual human source review.")
            store.publish(version.id, review, published_at="2026-11-18T20:02:00Z")
            self.assertEqual(store.get_version(version.id).state, "review_required")
        targets = (detail_target(version), detail_target(version, "AAPL"), "/owner/v1/draft?symbol=NVDA&version_id=research%3A" + "0" * 64)
        responses = [request(self.service, target)[:2] for target in targets]
        self.assertEqual(responses, [(404, {"error": "This private draft is unavailable.", "action": "open_company_sources"})]*3)
        self.assertEqual(request(self.service)[1]["items"], [])

    def test_expired_source_withholds_full_text_and_redacts_summary_title(self):
        version = self.save(fixture(expiry="2026-11-19T00:00:00Z"))
        status, body, _ = request(self.service, detail_target(version))
        self.assertEqual(status, 404)
        self.assertEqual(body["action"], "open_company_sources")
        self.assertNotIn(CURRENT, json.dumps(body))
        listed = request(self.service)[1]
        self.assertEqual(listed["items"][0]["title"], "Private draft unavailable")
        self.assertNotIn(version.draft.title, json.dumps(listed))

    def test_auth_and_browser_framing_guards_cannot_reach_repository_or_leak(self):
        class Never:
            def list_versions(self, *args, **kwargs): raise AssertionError("Repository accessed")
            def get_version(self, *args, **kwargs): raise AssertionError("Repository accessed")
        service = api.OwnerResearchService(Never(), owner_inspection=True)
        cases = (([], 401), (["Authorization: Bearer " + "b"*64], 401),
            (["Authorization: Bearer " + TOKEN, "Authorization: Bearer " + TOKEN], 401),
            (["Authorization: Bearer " + TOKEN, "Cookie: secret-session=must-not-reflect"], 401),
            (["Authorization: Bearer " + TOKEN, "Origin: https://attacker.invalid"], 403),
            (["Authorization: Bearer " + TOKEN, "Host: attacker.invalid"], 403),
            (["Authorization: Bearer " + TOKEN, "Content-Length: 1"], 400),
            (["Authorization: Bearer " + TOKEN, "Transfer-Encoding: chunked"], 400))
        for headers, expected in cases:
            with self.subTest(headers=headers), patch("sys.stderr", new_callable=io.StringIO) as logs:
                status, body, head = request(service, headers=headers)
                self.assertEqual(status, expected)
                raw = json.dumps(body) + head.decode() + logs.getvalue()
                for secret in (TOKEN, "must-not-reflect", "attacker.invalid", "Repository accessed"):
                    self.assertNotIn(secret, raw)

    def test_company_catalog_is_authenticated_closed_and_has_no_repository_dependency(self):
        class Never:
            def list_versions(self, *args, **kwargs): raise AssertionError("Repository accessed")
            def get_version(self, *args, **kwargs): raise AssertionError("Repository accessed")
        service = api.OwnerResearchService(Never(), owner_inspection=True)
        status, body, _ = request(service, "/owner/v1/companies")
        self.assertEqual(status, 200)
        self.assertEqual(body, {"schema_version": "owner-companies-v1", "companies": list(api.COMPANIES)})
        self.assertTrue(all(set(company) == {"symbol", "name", "cik"} for company in body["companies"]))
        self.assertEqual(request(service, "/owner/v1/companies", headers=[])[0], 401)
        self.assertEqual(request(service, "/owner/v1/companies?token="+TOKEN)[0], 400)

    def test_invalid_requests_and_write_public_routes_never_read_repository(self):
        class Never:
            def list_versions(self, *args, **kwargs): raise AssertionError("Repository accessed")
            def get_version(self, *args, **kwargs): raise AssertionError("Repository accessed")
        service = api.OwnerResearchService(Never(), owner_inspection=True)
        invalid = ("/owner/v1/drafts", "/owner/v1/drafts?symbol=UNKNOWN", "/owner/v1/drafts?symbol=NVDA&symbol=AAPL",
            "/owner/v1/drafts?symbol=NVDA&token="+TOKEN, "/owner/v1/draft?symbol=NVDA&version_id=bad",
            "/owner/v1/draft?symbol=NVDA&version_id=research:"+"A"*64, "/owner/v1/drafts?symbol=NVDA#fragment",
            "http://localhost:8788/owner/v1/drafts?symbol=NVDA", "/owner/v1/drafts?symbol=NVDA&x="+"x"*512)
        for target in invalid:
            self.assertEqual(request(service, target)[0], 400, target)
        for target in ("/v1/feed?symbols=NVDA&mode=live", "/generate", "/publish", "/review", "/health"):
            self.assertEqual(request(service, target)[0], 404)
        self.assertEqual(request(service, method="POST")[0], 405)

    def test_corrupt_snapshot_failure_is_sanitized_and_not_replaced(self):
        version = self.save(fixture())
        with PilotStore(self.path) as store:
            store.connection.execute("UPDATE research SET snapshot=? WHERE id=?", ('{"private":"/secret/operator-key"}', version.id))
        for target in ("/owner/v1/drafts?symbol=NVDA", detail_target(version)):
            status, body, _ = request(self.service, target)
            self.assertEqual(status, 503)
            self.assertNotIn("operator-key", json.dumps(body))
            self.assertNotIn(str(self.path), json.dumps(body))

    def test_unsupported_legacy_comparison_scope_is_explicitly_disclosed(self):
        version = fixture(comparison=False)
        calculation = comparable_change(*version.packet.facts)
        packet = replace(version.packet, calculations=(calculation,))
        # Regenerate a legitimate immutable version using this legacy packet.
        old = json.loads(version.provenance.raw_output_json)
        old["packet_hash"] = packet.fingerprint
        from backend.research import validate_draft, _hash
        draft = validate_draft(old, packet)
        provenance = replace(version.provenance, packet_hash=packet.fingerprint, raw_output_json=json.dumps(old))
        version = replace(version, packet=packet, draft=draft, provenance=provenance,
            id="research:"+_hash({"packet": packet.fingerprint, "draft": draft, "provenance": provenance}))
        self.save(version)
        status, body, _ = request(self.service, detail_target(version))
        self.assertEqual(status, 200)
        self.assertEqual(body["comparisons"], [])
        self.assertTrue(any("outside" in value for value in body["warnings"]))

    def test_legacy_generation_policy_is_preserved_in_owner_inspection(self):
        from backend.research import _hash
        version = fixture()
        provenance = replace(version.provenance, policy_version="research-core-v1")
        version = replace(version, provenance=provenance,
            id="research:"+_hash({"packet": version.packet.fingerprint, "draft": version.draft, "provenance": provenance}))
        self.save(version)
        status, body, _ = request(self.service, detail_target(version))
        self.assertEqual(status, 200)
        self.assertEqual(body["provenance"]["policy_version"], "research-core-v1")
        self.assertEqual(body["review_status"], "not_verified")

    def test_supported_comparison_tampering_and_source_retrieval_after_generation_refuse(self):
        version = fixture()
        # Frozen instances can be tampered by a malicious in-process caller;
        # the pure projection must independently recheck its packet arithmetic.
        object.__setattr__(version.packet.calculations[0], "result", Decimal("99"))
        with self.assertRaises(ValueError):
            projection.project_owner_draft(version, company=api.COMPANY_BY_SYMBOL["NVDA"], now=NOW)
        version = fixture()
        evidence = replace(version.packet.evidence[0], retrieved_at="2026-11-19T00:00:00Z")
        version = replace(version, packet=replace(version.packet, evidence=(evidence,)))
        with self.assertRaisesRegex(ValueError, "retrieval follows"):
            projection.project_owner_draft(version, company=api.COMPANY_BY_SYMBOL["NVDA"], now=NOW)

    def test_demo_test_provenance_future_generation_and_foreign_source_are_refused(self):
        versions = (fixture(demo=True), fixture(provider_test=True), fixture(clocks=("2026-11-20T20:00:00Z", "2026-11-20T20:00:01Z")))
        for version in versions:
            with self.assertRaises(ValueError):
                projection.project_owner_draft(version, company=api.COMPANY_BY_SYMBOL["NVDA"], now=NOW)
        version = fixture()
        for bad in (replace(version, provenance=replace(version.provenance, packet_hash="bad")),
                    replace(version, provenance=replace(version.provenance, policy_version="unknown")),
                    replace(version, packet=replace(version.packet, evidence=(replace(version.packet.evidence[0], acquisition="metadata_only"),))),
                    replace(version, packet=replace(version.packet, evidence=(replace(version.packet.evidence[0], url="https://www.sec.gov/Archives/edgar/data/320193/000104581026999999/fictional.htm"),)))):
            with self.assertRaises(ValueError):
                projection.project_owner_draft(bad, company=api.COMPANY_BY_SYMBOL["NVDA"], now=NOW)

    def test_response_bound_and_rate_limit_are_enforced_at_actual_handler(self):
        class Oversized:
            def drafts(self, symbol): return {"private": "x" * projection.MAX_OWNER_RESPONSE_BYTES}
        self.assertEqual(request(Oversized())[0], 503)
        limiter = RequestLimiter(RateLimits(peer_burst=1, global_burst=2))
        handler = api.make_handler(self.service, token=TOKEN, limiter=limiter)
        for expected in (200, 429):
            sock = Connection("/owner/v1/drafts?symbol=NVDA")
            handler(sock, ("127.0.0.1", 1), type("Server", (), {"server_port": 8788})())
            self.assertEqual(int(bytes(sock.output).split(b" ")[1]), expected)

    def test_startup_requires_assertion_and_dedicated_token_without_creating_database(self):
        missing = self.path.parent / "must-not-exist.sqlite3"
        for args, env in ((["--database", str(missing)], {}),
                          (["--database", str(missing), "--owner-inspection"], {}),
                          (["--database", str(missing), "--owner-inspection"], {api.TOKEN_ENV: "provider-key-should-not-print"}),
                          (["--database", str(missing), "--owner-inspection"], {api.TOKEN_ENV: TOKEN})):
            with patch.dict("os.environ", env, clear=True), patch("sys.stderr", new_callable=io.StringIO) as errors, self.assertRaises(SystemExit):
                api.main(args)
            self.assertFalse(missing.exists())
            self.assertNotIn("provider-key-should-not-print", errors.getvalue())
        with self.assertRaises(ValueError): api.OwnerResearchService(self.reader)
        for token in (None, "", "a"*63, "x"*64, "a"*65):
            with self.assertRaises(ValueError): api.make_handler(self.service, token=token)
        for limit in (0, 4, True):
            with self.assertRaises(ValueError): self.reader.list_versions("0001045810", limit=limit)

    def test_read_only_proxy_entrypoint_reopens_stored_research_without_assistant(self):
        version = self.save(fixture())
        original = self.path.read_bytes()
        host = "desk.example.invalid"
        authorization = "Authorization: Bearer " + TOKEN
        args = ["--database", str(self.path), "--owner-inspection", "--https-origin", "https://" + host]

        with patch.dict("os.environ", {api.TOKEN_ENV: TOKEN}, clear=True), \
             patch("sys.stdout", new_callable=io.StringIO), patch.object(api, "BoundedHTTPServer") as server:
            api.main(args)
            self.assertEqual(server.call_args.args[0], ("127.0.0.1", 8788))
            server.return_value.server_close.assert_called_once()
            handler = server.call_args.args[1]
            for target, method, authority, headers, expected in (
                (detail_target(version), "GET", host, [authorization], 200),
                (detail_target(version), "GET", host, [], 401),
                (detail_target(version), "GET", host, [authorization, "Origin: https://other.example.invalid"], 403),
                (detail_target(version), "GET", "localhost:8788", [authorization], 403),
                ("/assistant/v1/capabilities", "GET", host, [authorization], 404),
                ("/assistant/v1/research", "POST", host, [authorization], 405),
            ):
                with self.subTest(method=method, target=target, expected=expected):
                    connection = Connection(target, method=method, host=authority, headers=headers)
                    handler(connection, ("127.0.0.1", 123), type("Server", (), {"server_port": 8788})())
                    head, body = bytes(connection.output).split(b"\r\n\r\n", 1)
                    self.assertEqual(int(head.split(b" ")[1]), expected)
                    if expected == 200:
                        self.assertEqual(json.loads(body)["version_id"], version.id)
            with patch("sys.stderr", new_callable=io.StringIO), self.assertRaises(SystemExit):
                api.main(args[:-1] + ["https://" + host + "/"])
            server.assert_called_once()

        self.assertEqual(self.path.read_bytes(), original)
        self.assertEqual(list(self.path.parent.iterdir()), [self.path])


if __name__ == "__main__": unittest.main()

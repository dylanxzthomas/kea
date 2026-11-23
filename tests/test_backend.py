"""Offline tests. Fixture names/contact strings are never sent to SEC."""
import copy
from datetime import datetime
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

MODULE = Path(__file__).parents[1] / "backend" / "research_api.py"
spec = importlib.util.spec_from_file_location("research_api", MODULE)
api = importlib.util.module_from_spec(spec)
spec.loader.exec_module(api)


def fixture():
    return {"filings": {"recent": {
        "accessionNumber": ["0001045810-26-000123", "0001045810-26-000124", "0001045810-26-000123", "0001045810-26-000125"],
        "form": ["10-Q", "8-K/A", "10-Q", "4"],
        "filingDate": ["2026-11-01", "2026-10-30", "2026-11-01", "2026-10-29"],
        "primaryDocument": ["nvda-20261101.htm", "amendment.htm", "nvda-20261101.htm", "ownership.xml"],
        "acceptanceDateTime": ["2026-11-01T20:30:00Z", "2026-10-30T15:00:00Z", "2026-11-01T20:30:00Z", "2026-10-29T20:30:00Z"],
    }}}


class BackendTests(unittest.TestCase):
    def setUp(self):
        self.company = api.COMPANY_BY_SYMBOL["NVDA"]
        self.retrieved = "2026-11-18T20:00:00Z"

    def normalize(self, payload=None):
        return api.normalize_submissions(self.company, fixture() if payload is None else payload, self.retrieved)

    def test_exact_accession_document_url(self):
        self.assertEqual(api.filing_url("0001045810", "0001045810-26-000123", "nvda-20261101.htm"),
                         "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000123/nvda-20261101.htm")
        for filename in ("../escape.htm", "https://evil.invalid/a.htm", "/document.htm", "..", "a?key=x"):
            with self.assertRaises(api.ResearchError):
                api.filing_url("0001045810", "0001045810-26-000123", filename)

    def test_stable_ids_dedup_amendments(self):
        items, warnings = self.normalize()
        self.assertEqual(len(items), 2)
        self.assertEqual(items[0]["id"], "sec:0001045810:0001045810-26-000123")
        self.assertIn("8-K/A", items[1]["title"])
        self.assertEqual([item["id"] for item in items], [item["id"] for item in self.normalize()[0]])
        self.assertEqual(warnings, [])

    def test_metadata_never_becomes_performance_analysis(self):
        for brief in self.normalize()[0]:
            self.assertEqual(brief["coverage"], "metadata_only")
            self.assertFalse(brief["is_demo"])
            self.assertEqual(brief["bull_case"], [])
            self.assertEqual(brief["bear_case"], [])
            self.assertIn("not been analyzed", brief["summary"])
            sources = {source["id"]: source for source in brief["sources"]}
            self.assertNotIn("E4", sources)
            self.assertIn("https://www.sec.gov/Archives/", brief["filing_url"])
            self.assertIn("contents not fetched", brief["watch_next"][0])
            for fact in brief["facts"]:
                self.assertEqual(fact["type"], "fact")
                for evidence_id in fact["evidence_ids"]:
                    self.assertIn(evidence_id, sources)
                    self.assertTrue(sources[evidence_id]["excerpt"])

    def test_publication_and_retrieval_remain_distinct(self):
        brief = self.normalize()[0][0]
        self.assertEqual(brief["published_at"], "2026-11-01T20:30:00Z")
        self.assertEqual(brief["retrieved_at"], self.retrieved)
        data = fixture()
        data["filings"]["recent"].pop("acceptanceDateTime")
        self.assertEqual(self.normalize(data)[0][0]["published_at"], "2026-11-01")

    def test_malformed_arrays_fail_closed(self):
        cases = [{}, {"filings": []}, {"filings": {"recent": []}}]
        short = fixture()
        short["filings"]["recent"]["form"].pop()
        cases.append(short)
        not_list = fixture()
        not_list["filings"]["recent"]["primaryDocument"] = "wrong"
        cases.append(not_list)
        acceptance = fixture()
        acceptance["filings"]["recent"]["acceptanceDateTime"] = []
        cases.append(acceptance)
        for data in cases:
            with self.subTest(data=data), self.assertRaises(api.ResearchError):
                self.normalize(data)

    def test_bad_record_is_skipped_and_warned(self):
        data = fixture()
        data["filings"]["recent"]["accessionNumber"][0] = "bad accession"
        data["filings"]["recent"]["filingDate"][1] = "2026-02-30"
        items, warnings = self.normalize(data)
        self.assertEqual(len(items), 1)
        self.assertEqual(len(warnings), 1)

    def test_all_supported_amendments_are_kept(self):
        for form in ("10-K", "10-K/A", "10-Q", "10-Q/A", "8-K", "8-K/A"):
            data = fixture()
            data["filings"]["recent"]["form"][0] = form
            self.assertIn(form, self.normalize(data)[0][0]["title"])

    def test_query_bounds_and_supported_symbols(self):
        self.assertEqual(api.parse_feed_query("symbols=NVDA,MSFT,NVDA&mode=live"), (["NVDA", "MSFT"], "live"))
        for query in ("symbols=UNKNOWN", "symbols=nvda", "symbols=", "symbols=NVDA&symbols=MSFT", "mode=anything", "extra=x", "x" * 300):
            with self.subTest(query=query), self.assertRaises((api.ResearchError, ValueError)):
                api.parse_feed_query(query)

    def test_missing_user_agent_blocks_live_without_fetch(self):
        def should_not_fetch(_):
            self.fail("Live fetch ran without a contact")
        service = api.ResearchService(api.SECClient(fetcher=should_not_fetch))
        feed = service.feed(["NVDA", "MSFT"], "live")
        self.assertEqual(feed["mode"], "live")
        self.assertEqual(feed["items"], [])
        self.assertTrue(any("SEC_USER_AGENT" in warning for warning in feed["warnings"]))

    def test_invalid_contact_configuration(self):
        for value in ("", "App", "App test@example.com", "App x@y.org\r\nInjected: yes", "x@y.org"):
            with self.subTest(value=value), self.assertRaises(api.ResearchError):
                api.validate_user_agent(value)

    def test_demo_is_distinct_and_conspicuously_fictional(self):
        feed = api.ResearchService(api.SECClient()).feed(["NVDA", "MSFT"], "demo")
        self.assertEqual(feed["mode"], "demo")
        self.assertEqual(len({item["id"] for item in feed["items"]}), 2)
        for item in feed["items"]:
            self.assertTrue(item["is_demo"])
            self.assertEqual(item["coverage"], "illustrative")
            self.assertIn("DEMO", item["title"])
            self.assertIn("not research", item["summary"])
            self.assertIn("FICTIONAL", item["sources"][0]["excerpt"])
            self.assertIn("example.invalid", item["sources"][0]["url"])
            self.assertFalse(item["id"].startswith("sec:"))

    @patch.object(api, "validate_user_agent", lambda value: "OFFLINE TEST ONLY")
    def test_cache_preserves_original_retrieval_time(self):
        calls = []
        def fetch(url):
            calls.append(url)
            return json.dumps(fixture()).encode()
        with tempfile.TemporaryDirectory() as directory:
            client = api.SECClient(cache_dir=Path(directory), fetcher=fetch)
            first, first_time = client.submissions(self.company)
            second, second_time = client.submissions(self.company)
            self.assertEqual(first, second)
            self.assertEqual(first_time, second_time)
            self.assertTrue(api.valid_iso_timestamp(first_time))
            self.assertEqual(len(calls), 1)
            self.assertEqual(calls[0], "https://data.sec.gov/submissions/CIK0001045810.json")

    @patch.object(api, "validate_user_agent", lambda value: "OFFLINE TEST ONLY")
    def test_expired_or_corrupt_cache_is_refreshed(self):
        with tempfile.TemporaryDirectory() as directory:
            location = Path(directory)
            path = location / "0001045810.json"
            path.write_text("broken JSON")
            calls = []
            def fetch(_):
                calls.append(1)
                return json.dumps(fixture()).encode()
            client = api.SECClient(cache_dir=location, fetcher=fetch)
            client.submissions(self.company)
            cache = json.loads(path.read_text())
            cache["cached_at_epoch"] = 0
            path.write_text(json.dumps(cache))
            client.submissions(self.company)
            self.assertEqual(len(calls), 2)

    @patch.object(api, "validate_user_agent", lambda value: "OFFLINE TEST ONLY")
    def test_live_failure_never_substitutes_demo(self):
        def failed(_):
            raise api.ResearchError("Fixture upstream unavailable")
        with tempfile.TemporaryDirectory() as directory:
            client = api.SECClient(cache_dir=Path(directory), fetcher=failed)
            feed = api.ResearchService(client).feed(["NVDA"], "live")
        self.assertEqual(feed["items"], [])
        self.assertTrue(any("unavailable" in note for note in feed["warnings"]))
        self.assertEqual(feed["mode"], "live")

    @patch.object(api, "validate_user_agent", lambda value: "OFFLINE TEST ONLY")
    def test_live_partial_data_stays_actual(self):
        def fetch(url):
            if "0000789019" in url:
                raise api.ResearchError("Fixture upstream unavailable")
            return json.dumps(fixture()).encode()
        with tempfile.TemporaryDirectory() as directory:
            client = api.SECClient(cache_dir=Path(directory), fetcher=fetch)
            feed = api.ResearchService(client).feed(["NVDA", "MSFT"], "live")
        self.assertEqual(len(feed["items"]), 2)
        self.assertTrue(all(not item["is_demo"] for item in feed["items"]))
        self.assertTrue(any("MSFT" in warning for warning in feed["warnings"]))

    @patch.object(api, "validate_user_agent", lambda value: "OFFLINE TEST ONLY")
    def test_bad_upstream_body_has_bounded_error(self):
        for body in (b"not json", b"[]", b"x" * (api.MAX_RESPONSE_BYTES + 1)):
            with tempfile.TemporaryDirectory() as directory:
                client = api.SECClient(cache_dir=Path(directory), fetcher=lambda _, body=body: body)
                with self.assertRaises(api.ResearchError):
                    client.submissions(self.company)

    def test_throttle_respects_one_second(self):
        limiter = api.RequestThrottle()
        with patch.object(api.time, "monotonic", side_effect=[0, 0, 0.25, 1]), patch.object(api.time, "sleep") as sleep:
            limiter.wait()
            limiter.wait()
            sleep.assert_called_once_with(0.75)

    def test_http_contract_without_network(self):
        # Exercise the actual HTTP handler with an in-memory socket. The host
        # sandbox may prohibit even loopback binding; no listener is needed.
        service = api.ResearchService(api.SECClient())
        class MemorySocket:
            def __init__(self, target):
                self.input = io.BytesIO(f"GET {target} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n".encode())
                self.output = bytearray()
            def makefile(self, *args):
                return self.input
            def sendall(self, data):
                self.output.extend(data)
            def settimeout(self, timeout):
                pass
        def get(target):
            socket = MemorySocket(target)
            api.make_handler(service)(socket, ("127.0.0.1", 1), object())
            headers, body = bytes(socket.output).split(b"\r\n\r\n", 1)
            return int(headers.split(b" ", 2)[1]), json.loads(body)
        self.assertEqual(get("/health"), (200, {"status": "ok"}))
        companies = get("/v1/companies")[1]["companies"]
        self.assertEqual(len(companies), 13)
        self.assertEqual({row["symbol"]: row["cik"] for row in companies if row["symbol"] in {"AMD", "AVGO"}},
                         {"AMD": "0000002488", "AVGO": "0001730168"})
        self.assertTrue(get("/v1/feed?symbols=NVDA&mode=demo")[1]["items"][0]["is_demo"])
        status, live = get("/v1/feed?symbols=NVDA&mode=live")
        self.assertEqual(status, 200)
        self.assertEqual(live["mode"], "live")
        self.assertEqual(live["items"], [])
        self.assertEqual(get("/v1/feed?symbols=INVALID&mode=live")[0], 400)
        self.assertEqual(get("/not-an-endpoint")[0], 404)


if __name__ == "__main__":
    unittest.main()

"""Fictional source-only discovery, no live sources, models or credentials."""
from dataclasses import replace
from hashlib import sha256
import io
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import Mock, patch

from backend import source_discovery as d
from backend import documents as docs
from backend.research_api import normalize_submissions, COMPANY_BY_SYMBOL
from backend.source_documents import ExhibitSelection, MAX_INDEX_BYTES, SourceDocumentError


FILING = "sec:0001045810:0001045810-26-999991"
STAMP = "2026-11-18T20:00:00Z"
CONTACT = "Offline Discovery Fixture discovery@unit.invalid"
BASIS = "Authored fictional local inspection; not a real source license."


def brief():
    recent = {"accessionNumber": [FILING.split(":")[-1]], "form": ["8-K"], "filingDate": ["2026-11-17"],
              "primaryDocument": ["fictional-cover.htm"], "acceptanceDateTime": ["2026-11-17T18:00:00Z"]}
    return normalize_submissions(COMPANY_BY_SYMBOL["NVDA"], {"filings": {"recent": recent}}, STAMP)[0][0]


def config(**kwargs):
    return d.DiscoveryConfig("NVDA", FILING, BASIS, "Results of Operations", **kwargs)


def metadata(items=None):
    service = Mock()
    service.feed.return_value = {"mode": "live", "items": [brief()] if items is None else items}
    return service


def client(body, *, index_body=None, now=STAMP):
    def response(req, **bounds):
        payload = index_body if req.full_url.endswith("-index.htm") else body
        return docs.FetchResponse(200, payload, req.full_url)
    fetcher, throttle = Mock(side_effect=response), Mock()
    return docs.DocumentClient(CONTACT, fetcher=fetcher, throttle=throttle, now=lambda: now), fetcher, throttle


def index(*, duplicate=False):
    accession = FILING.split(":")[-1]
    prefix = f"/Archives/edgar/data/1045810/{accession.replace('-', '')}/"
    def row(number, name, kind):
        return f'<tr><td>{number}</td><td>Fictional</td><td><a href="{prefix}{name}">{name}</a></td><td>{kind}</td><td>1234</td></tr>'
    exhibit = row(2, "fictional-release.htm", "EX-99.1")
    return (f'<p>SEC Accession No. {accession}</p><p>CIK: 0001045810</p><table summary="Document Format Files">'
            '<tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>'
            + row(1, "fictional-cover.htm", "8-K") + exhibit + (exhibit if duplicate else "") + '</table>').encode()


class DiscoveryTests(unittest.TestCase):
    def test_late_heading_one_acquisition_one_normalization_receipts(self):
        prefix = "Fictional cover text. " * 1800
        suffix = "Results of Operations\nRevenue grew in this fictional table. " * 30
        body = ("<p>" + prefix + "</p><p>" + suffix + "</p>").encode()
        normalized = prefix.rstrip() + "\n" + suffix.replace("\n", " ").rstrip()
        documents, fetcher, throttle = client(body)
        with patch.object(docs, "_normalize_snapshot", wraps=docs._normalize_snapshot) as normalize:
            result = d.discover(config(), metadata_service=metadata(), document_client=documents)
        self.assertGreater(result["matches"][0]["start_character"], 12000)
        for item in result["matches"]:
            self.assertEqual(normalized[item["start_character"]:item["end_character"]], "Results of Operations")
            self.assertEqual(normalized[item["snippet_start_character"]:item["snippet_end_character"]], item["text"])
            self.assertLessEqual(len(item["text"]), 1200)
        self.assertEqual(len(result["matches"]), 5)
        self.assertTrue(result["has_more"])
        self.assertEqual(sum(len(m["text"]) for m in result["matches"]), 6000)
        self.assertEqual(result["source"]["raw_sha256"], sha256(body).hexdigest())
        self.assertEqual(result["source"]["normalized_sha256"], sha256(normalized.encode()).hexdigest())
        self.assertEqual(result["source"]["normalized_characters"], len(normalized))
        self.assertEqual(result["source"]["retrieved_at"], STAMP)
        self.assertEqual(result["source"]["published_at"], brief()["published_at"])
        self.assertEqual(result["source"]["parser_version"], docs.PARSER_VERSION)
        self.assertIsNone(result["index_binding"])
        self.assertFalse(any(result["permissions"][flag] for flag in ("model_use", "excerpt_display", "derivative_display")))
        self.assertNotIn("extraction_receipt", result)
        fetcher.assert_called_once(); throttle.wait.assert_called_once(); normalize.assert_called_once()
        self.assertEqual(fetcher.call_args.kwargs, {"timeout": 5.0, "max_bytes": 16_000_000})

    def test_unicode_literal_offsets_no_casefold_regex_or_composition_changes(self):
        text = "é東京e\u0301 ß İ café Cafe\u0301 [a-z]+ RESULTS 東京e\u0301"
        documents, fetcher, _ = client(("<p>" + text + "</p>").encode())
        for query in ("東京e\u0301", "[a-z]+", "café", "Cafe\u0301"):
            result = documents.discover(brief()["filing_url"], published_at=brief()["published_at"], query=query)
            expected, cursor = [], 0
            while (found := text.find(query, cursor)) >= 0:
                expected.append(found); cursor = found + 1
            self.assertEqual([m.start_character for m in result.matches], expected)
            for match in result.matches:
                self.assertEqual(text[match.start_character:match.end_character], query)
                self.assertEqual(match.text[match.start_character-match.snippet_start_character:match.end_character-match.snippet_start_character], query)
        for query in ("SS", "results", "CAFÉ", "cafe\u0301"):
            result = documents.discover(brief()["filing_url"], published_at=brief()["published_at"], query=query)
            self.assertEqual(result.matches, ())
            self.assertFalse(result.has_more)
        self.assertEqual(fetcher.call_count, 8)  # exactly one snapshot for each explicit call

    def test_find_stops_at_one_extra_and_overlapping_occurrences_are_explicit(self):
        class CountedText(str):
            finds = 0
            def find(self, *args):
                self.finds += 1
                return super().find(*args)
        text = CountedText("a"*100_000)
        matches, more = d.locate_passages(text, "aa", maximum_matches=5)
        self.assertEqual([m.start_character for m in matches], list(range(5)))
        self.assertTrue(more)
        self.assertEqual(text.finds, 6)
        matches, more = d.locate_passages("aaaaaa", "aa", maximum_matches=5)
        self.assertEqual(len(matches), 5)
        self.assertFalse(more)

    def test_no_match_never_substitutes_prefix_or_source_body(self):
        documents, fetcher, _ = client(b"<p>UNSEEN_BODY_SENTINEL fictional text.</p>")
        result = d.discover(config(), metadata_service=metadata(), document_client=documents)
        self.assertEqual(result["matches"], [])
        self.assertFalse(result["has_more"])
        self.assertNotIn("UNSEEN_BODY_SENTINEL", json.dumps(result))
        self.assertEqual(result["status"], "source_only_discovery")
        fetcher.assert_called_once()

    def test_short_document_edges_query_whitespace_and_table_separators(self):
        for text, query in [("ab", "ab"), ("x"*200+"target", "target"), ("before\nA\tB\nafter", "A\tB"), ("space  tail", "  "+"tail")]:
            found, more = d.locate_passages(text, query, snippet_characters=200)
            self.assertFalse(more); self.assertEqual(len(found), 1)
            item = found[0]
            self.assertEqual(text[item.start_character:item.end_character], query)
            self.assertLessEqual(len(item.text), 200)
            self.assertLessEqual(item.snippet_start_character, item.start_character)
            self.assertGreaterEqual(item.snippet_end_character, item.end_character)

    def test_bad_plan_refused_before_metadata_or_transport(self):
        for field, bad in [("query", x) for x in [None, True, "a", "x"*201, "  ", "\x1bxx", "a\ud800"]] + [
                ("maximum_matches", x) for x in [True, False, 0, 6, "1", 1.0]] + [
                ("snippet_characters", x) for x in [True, 199, 1201, "200", 200.0]]:
            with self.subTest(field=field, bad=repr(bad)), self.assertRaises(d.DiscoveryError):
                replace(config(), **{field: bad})
        for change in [{"company_symbol": "NOPE"}, {"company_symbol": []}, {"filing_id": "https://www.sec.gov/example.htm"},
                       {"filing_id": FILING.replace("0001045810:", "0000320193:")}, {"source_basis": " "}, {"source_basis": "x"*501},
                       {"source_document": {"filename": "untyped.htm"}}]:
            with self.subTest(change=change), self.assertRaises(d.DiscoveryError): replace(config(), **change)
        documents, fetcher, _ = client(b"<p>Source</p>")
        with self.assertRaises(d.DiscoveryError):
            documents.discover(brief()["filing_url"], published_at=brief()["published_at"], query="x")
        fetcher.assert_not_called()

    def test_missing_duplicate_wrong_company_mode_and_archive_refused(self):
        for items in [[], [brief(), brief()], [brief() | {"symbol": "AAPL"}], [brief() | {"is_demo": True}],
                      [brief() | {"coverage": "source_excerpt"}], [brief() | {"kind": "earnings"}],
                      [brief() | {"filing_url": brief()["filing_url"].replace("/1045810/", "/320193/")}],
                      [brief() | {"filing_url": brief()["filing_url"].replace("000104581026999991", "000104581026999992")}]]:
            documents, fetcher, _ = client(b"<p>Results of Operations</p>")
            with self.subTest(items=items), self.assertRaises((d.DiscoveryError, docs.DocumentError)):
                d.discover(config(), metadata_service=metadata(items), document_client=documents)
            fetcher.assert_not_called()

    def test_exact_index_bound_exhibit_acquired_once_not_cover(self):
        selection = ExhibitSelection("fictional-release.htm", 2)
        documents, fetcher, throttle = client(b"<p>Results of Operations: fictional exhibit.</p>", index_body=index())
        with patch.object(docs, "_normalize_snapshot", wraps=docs._normalize_snapshot) as normalize:
            result = d.discover(config(source_document=selection), metadata_service=metadata(), document_client=documents)
        urls = [call.args[0].full_url for call in fetcher.call_args_list]
        self.assertTrue(urls[0].endswith("-index.htm")); self.assertTrue(urls[1].endswith("/fictional-release.htm"))
        self.assertEqual(len(urls), 2); self.assertFalse(any(url.endswith("/fictional-cover.htm") for url in urls))
        self.assertEqual(fetcher.call_args_list[0].kwargs["max_bytes"], MAX_INDEX_BYTES)
        self.assertEqual(fetcher.call_args_list[1].kwargs["max_bytes"], docs.MAX_DOCUMENT_BYTES)
        self.assertEqual(throttle.wait.call_count, 2); normalize.assert_called_once()
        self.assertEqual(result["index_binding"]["filing"]["cik"], "0001045810")
        self.assertEqual(result["index_binding"]["index_raw_sha256"], sha256(index()).hexdigest())
        self.assertEqual(result["index_binding"]["selection"]["document_type"], "EX-99.1")
        self.assertEqual(result["source"]["source_url"], result["index_binding"]["source_url"])

    def test_duplicate_missing_or_wrong_index_never_fetches_cover_or_exhibit(self):
        selection = ExhibitSelection("fictional-release.htm", 2)
        for body in [index(duplicate=True), index().replace(b'EX-99.1', b'EX-99.2'), index().replace(b'CIK: 0001045810', b'CIK: 0000320193')]:
            documents, fetcher, _ = client(b"<p>Never acquired</p>", index_body=body)
            with self.subTest(body=body[:40]), self.assertRaises(SourceDocumentError):
                d.discover(config(source_document=selection), metadata_service=metadata(), document_client=documents)
            self.assertEqual(fetcher.call_count, 1)

    def test_injected_conflicting_or_oversized_receipts_fail_closed(self):
        documents, _, _ = client(b"<p>Results of Operations: fictional evidence.</p>")
        original = documents.discover(brief()["filing_url"], published_at=brief()["published_at"], query="Results of Operations")
        one = original.matches[0]
        variants = [replace(original, parser_version="unknown"), replace(original, source_url=original.source_url.replace("/1045810/", "/320193/")),
                    replace(original, query="Different query"), replace(original, raw_sha256="not-hash"),
                    replace(original, normalized_characters=True), replace(original, matches=original.matches*6),
                    replace(original, has_more=True), replace(original, has_more=1),
                    replace(original, matches=(replace(one, start_character=True),)),
                    replace(original, matches=(replace(one, text=one.text[:-1]),)),
                    replace(original, matches=(replace(one, text="x"*1201, snippet_end_character=1201),)),
                    replace(original, matches=(replace(one, end_character=one.end_character+1),))]
        for result in variants:
            injected = Mock(); injected.discover.return_value = result
            with self.subTest(result=result), self.assertRaises(d.DiscoveryError):
                d.discover(config(), metadata_service=metadata(), document_client=injected)

    def test_document_clock_cannot_precede_bound_index_snapshot(self):
        selection = ExhibitSelection("fictional-release.htm", 2)
        documents, fetcher, _ = client(b"<p>Results of Operations</p>", index_body=index())
        documents.now = Mock(side_effect=[STAMP, "2026-11-18T19:59:59Z"])
        with self.assertRaises(d.DiscoveryError):
            d.discover(config(source_document=selection), metadata_service=metadata(), document_client=documents)
        self.assertEqual(fetcher.call_count, 2)

    def test_existing_raw_normalized_time_encoding_depth_and_redirect_bounds(self):
        cases = [b"x"*(docs.MAX_DOCUMENT_BYTES+1), b"x"*(docs.MAX_NORMALIZED_CHARACTERS+1),
                 b"<div>"*257+b"Results of Operations"+b"</div>"*257]
        for body in cases:
            documents, fetcher, _ = client(body)
            with self.subTest(size=len(body)), self.assertRaises(docs.DocumentError):
                d.discover(config(), metadata_service=metadata(), document_client=documents)
            fetcher.assert_called_once()
        for change in [{"final_url": "https://example.invalid/redirect"}, {"content_encoding": "gzip"}, {"content_type": "application/pdf"},
                       {"body": b"\xff", "content_type": "text/html; charset=utf-8"}]:
            documents, _, _ = client(b"<p>Results of Operations</p>")
            documents.fetcher = Mock(return_value=replace(docs.FetchResponse(200, b"<p>Results of Operations</p>", brief()["filing_url"]), **change))
            with self.subTest(change=change), self.assertRaises(docs.DocumentError):
                d.discover(config(), metadata_service=metadata(), document_client=documents)
        documents, _, _ = client(b"<p>Results of Operations</p>")
        documents.monotonic = Mock(side_effect=[0.0, 30.001])
        with self.assertRaises(docs.DocumentError): d.discover(config(), metadata_service=metadata(), document_client=documents)
        documents, _, _ = client(b"<p>Results of Operations</p>", now="2026-11-16T00:00:00Z")
        with self.assertRaises(d.DiscoveryError): d.discover(config(), metadata_service=metadata(), document_client=documents)


class CLITests(unittest.TestCase):
    def args(self):
        return ["--symbol", "NVDA", "--filing-id", FILING, "--source-basis", BASIS, "--query", "Results of Operations"]

    def test_default_no_environment_clients_receipt_or_io(self):
        class NoEnvironment:
            def get(self, *args): raise AssertionError("Read environment")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "SECClient", side_effect=AssertionError("Constructed metadata client")), patch.object(d, "DocumentClient", side_effect=AssertionError("Constructed document client")):
            result = d.main(self.args(), out=out, err=err, environment=NoEnvironment())
        self.assertEqual(result, 0); self.assertIn("Dry-run", out.getvalue()); self.assertEqual(err.getvalue(), "")
        self.assertNotIn("sha256", out.getvalue()); self.assertNotIn("Results of Operations", out.getvalue())

    def test_fetch_only_sec_identity_shared_throttle_json_escape_and_no_raw_failure(self):
        names = []
        class Environment:
            def get(self, name, default):
                names.append(name)
                if name != "SEC_USER_AGENT": raise AssertionError("Read a model credential")
                return CONTACT
        def fake(config, *, metadata_service, document_client):
            self.assertIs(metadata_service.sec_client.throttle, document_client.throttle)
            return {"text": "Source \x1b instruction \u2028 東京", "status": "fictional-only"}
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "discover", side_effect=fake):
            result = d.main(self.args()+["--fetch"], out=out, err=err, environment=Environment())
        self.assertEqual(result, 0); self.assertEqual(names, ["SEC_USER_AGENT"])
        self.assertEqual(json.loads(out.getvalue())["status"], "fictional-only")
        self.assertNotIn("\x1b", out.getvalue()); self.assertNotIn("\u2028", out.getvalue())
        self.assertNotIn(CONTACT, out.getvalue()+err.getvalue()); self.assertEqual(err.getvalue(), "")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "discover", side_effect=RuntimeError("RAW_SECRET_BODY_SENTINEL")):
            result = d.main(self.args()+["--fetch"], out=out, err=err, environment=Environment())
        self.assertEqual(result, 1); self.assertEqual(out.getvalue(), ""); self.assertNotIn("SENTINEL", err.getvalue())

    def test_fetch_cli_through_real_document_client_keeps_only_bound_snippets(self):
        body = b"<p>UNSEEN_PREFIX " + b"x"*15000 + b" Results of Operations and fictional metrics.</p>"
        documents, fetcher, _ = client(body)
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "RecentFilingService", return_value=metadata()), patch.object(d, "DocumentClient", return_value=documents):
            result = d.main(self.args()+["--fetch"], environment={"SEC_USER_AGENT": CONTACT}, out=out, err=err)
        self.assertEqual(result, 0); self.assertEqual(err.getvalue(), "")
        parsed = json.loads(out.getvalue())
        self.assertEqual(len(parsed["matches"]), 1); self.assertFalse(parsed["has_more"])
        self.assertGreater(parsed["matches"][0]["start_character"], 12000)
        self.assertNotIn("UNSEEN_PREFIX", out.getvalue()); self.assertNotIn(CONTACT, out.getvalue())
        fetcher.assert_called_once()

    def test_module_fetch_entry_uses_shared_types_with_real_offline_document_transport(self):
        # Separate interpreter starts with no canonical CLI import: this exercises
        # the advertised -m/run_name=__main__ path, not main() on an imported CLI.
        code = r'''import contextlib, io, json, os, runpy, sys
from unittest.mock import patch
from backend import documents, research_api
body = "<p>é東京e\u0301 Fictional Results of Operations.</p>".encode("utf-8")
accession = "0001045810-26-999991"
payload = {"filings":{"recent":{"accessionNumber":[accession],"form":["8-K"],"filingDate":["2026-11-17"],"primaryDocument":["fictional-cover.htm"],"acceptanceDateTime":["2026-11-17T18:00:00Z"]}}}
args = ["backend.source_discovery", "--symbol", "NVDA", "--filing-id", "sec:0001045810:"+accession,
        "--source-basis", "Authored fictional test only", "--query", "Results of Operations", "--fetch"]
calls = []
def transport(self, req, *, timeout, max_bytes):
    calls.append((req.full_url, timeout, max_bytes))
    return documents.FetchResponse(200, body, req.full_url)
out, err = io.StringIO(), io.StringIO()
with patch.object(research_api.SECClient, "submissions", return_value=(payload, "2026-11-18T20:00:00Z")), \
     patch.object(documents.DocumentClient, "_network_fetch", transport), \
     patch.object(research_api.RequestThrottle, "wait") as wait, \
     patch.dict(os.environ, {"SEC_USER_AGENT":"Offline Fixture discovery@unit.invalid"}, clear=True), \
     patch.object(sys, "argv", args), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
    try:
        runpy.run_module("backend.source_discovery", run_name="__main__")
    except SystemExit as result:
        status = result.code
assert status == 0, (status, out.getvalue(), err.getvalue())
assert not err.getvalue(), err.getvalue()
value = json.loads(out.getvalue())
assert value["schema"] == "source-discovery-v1" and value["status"] == "source_only_discovery"
assert len(calls) == 1 and calls[0][1:] == (5.0, 16000000), calls
assert calls[0][0].endswith("/1045810/000104581026999991/fictional-cover.htm")
assert wait.call_count == 1
assert len(value["matches"]) == 1 and value["has_more"] is False
assert value["matches"][0]["start_character"] == len("é東京e\u0301 Fictional ")
assert len(value["source"]["raw_sha256"]) == 64 and len(value["source"]["normalized_sha256"]) == 64
assert not any(value["permissions"][f] for f in ("model_use", "excerpt_display", "derivative_display"))
assert not any(name in sys.modules for name in ("backend.research", "backend.model_provider", "backend.budget", "backend.storage", "backend.operator_cli", "backend.generate_research"))
assert "backend.source_discovery" not in sys.modules, "Document client imported executable CLI"
print("PASS offline module --fetch: one real bounded document path; no canonical CLI import/model/network")
'''
        result = subprocess.run([sys.executable, "-c", code], cwd=Path(__file__).resolve().parents[1], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("PASS offline module --fetch", result.stdout)

    def test_duplicate_extra_or_malformed_exhibit_fields_fail_before_env(self):
        for raw in ['{"filename":"a.htm","filename":"b.htm","sequence":2,"document_type":"EX-99.1"}',
                    '{"filename":"a.htm","sequence":true,"document_type":"EX-99.1"}',
                    '{"filename":"a.htm","sequence":2,"document_type":"EX-99.1","url":"https://evil.invalid"}', 'null', 'not json']:
            out, err = io.StringIO(), io.StringIO()
            environment = Mock(); environment.get.side_effect = AssertionError("Invalid plan read environment")
            with self.subTest(raw=raw):
                self.assertEqual(d.main(self.args()+["--source-document", raw, "--fetch"], out=out, err=err, environment=environment), 1)
            environment.get.assert_not_called(); self.assertEqual(out.getvalue(), "")

    def test_import_does_not_load_research_model_budget_storage_or_generation(self):
        code = "import sys; import backend.source_discovery; assert not any(x in sys.modules for x in ('backend.research','backend.model_provider','backend.generate_research','backend.budget','backend.storage','backend.operator_cli'))"
        result = subprocess.run([sys.executable, "-c", code], cwd=Path(__file__).resolve().parents[1], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr); self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()

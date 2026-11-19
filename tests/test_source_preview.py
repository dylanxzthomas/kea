"""Source-only preview checks use fictional HTML and injected transports only."""
from dataclasses import replace
from hashlib import sha256
import io
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import Mock, patch

from backend import source_preview as p
from backend.documents import DocumentClient, FetchResponse, extract_document
from backend.research_api import COMPANY_BY_SYMBOL, normalize_submissions


FILING = "sec:0001045810:0001045810-26-999991"
RETRIEVED = "2026-11-18T20:00:00Z"
BASIS = "Authored synthetic test source only; not real third-party permission."
CONTACT = "Offline Preview Fixture preview@unit.invalid"


def brief():
    payload = {"filings": {"recent": {"accessionNumber": ["0001045810-26-999991"], "form": ["10-Q"],
        "filingDate": ["2026-11-17"], "primaryDocument": ["synthetic-preview.htm"],
        "acceptanceDateTime": ["2026-11-17T18:00:00Z"]}}}
    return normalize_submissions(COMPANY_BY_SYMBOL["NVDA"], payload, RETRIEVED)[0][0]


def config(**kwargs):
    return p.PreviewConfig("NVDA", FILING, BASIS, **kwargs)


def metadata(items=None):
    service = Mock()
    service.feed.return_value = {"mode": "live", "items": [brief()] if items is None else items, "warnings": []}
    return service


def client(body):
    transport = Mock(side_effect=lambda req, **bounds: FetchResponse(200, body, req.full_url))
    throttle = Mock()
    documents = DocumentClient(CONTACT, fetcher=transport, throttle=throttle, now=lambda: RETRIEVED)
    return documents, transport, throttle


class PreviewTests(unittest.TestCase):
    def test_one_acquisition_later_selection_context_and_source_receipts(self):
        prefix = ("Fictional cover. " * 1000).rstrip()
        tail = "Fictional financial context. " * 20
        body = ("<p>" + prefix + "</p><p>" + tail + "</p>").encode()
        normalized = prefix + "\n" + tail.rstrip()
        start = len(prefix) + 1
        documents, transport, throttle = client(body)
        service = metadata()
        result = p.preview(config(start_character=start, maximum_characters=200, context_characters=20),
                           metadata_service=service, document_client=documents)
        self.assertGreater(start, 12000)
        self.assertEqual(result["chosen"], {"start_character": start, "end_character": start+200,
                                            "text": normalized[start:start+200]})
        self.assertEqual(result["surrounding"]["before"], normalized[start-20:start])
        self.assertEqual(result["surrounding"]["after"], normalized[start+200:start+220])
        self.assertEqual(result["source"]["raw_sha256"], sha256(body).hexdigest())
        self.assertEqual(result["source"]["normalized_sha256"], sha256(normalized.encode()).hexdigest())
        self.assertEqual(result["source"]["normalized_characters"], len(normalized))
        self.assertEqual(result["source"]["retrieved_at"], RETRIEVED)
        self.assertEqual(result["source"]["published_at"], brief()["published_at"])
        self.assertIn(f"[{start-20},{start+220})", result["surrounding"]["extraction_receipt"])
        self.assertTrue(any("cover page" in text for text in result["limitations"]))
        self.assertTrue(any("new snapshot" in text for text in result["warnings"]))
        self.assertNotIn("source_version", result["source"])
        transport.assert_called_once()
        throttle.wait.assert_called_once()
        service.feed.assert_called_once_with(["NVDA"], "live")

    def test_total_printed_text_cap_and_no_full_document_echo(self):
        normalized = "Before " * 3000 + "UNSEEN_END_MARKER"
        documents, transport, _ = client(("<p>"+normalized+"</p>").encode())
        result = p.preview(config(start_character=5000, maximum_characters=6000, context_characters=3000),
                           metadata_service=metadata(), document_client=documents)
        rendered = result["surrounding"]["before"] + result["chosen"]["text"] + result["surrounding"]["after"]
        self.assertEqual(rendered, normalized[2000:14000])
        self.assertEqual(len(rendered), 12000)
        self.assertNotIn("UNSEEN_END_MARKER", json.dumps(result))
        transport.assert_called_once()

    def test_unicode_offsets_zero_start_and_short_tail(self):
        normalized = "é東京e\u0301 " + "Fictional text. " * 20
        documents, _, _ = client(("<p>"+normalized+"</p>").encode())
        result = p.preview(config(start_character=3, maximum_characters=200, context_characters=2),
                           metadata_service=metadata(), document_client=documents)
        self.assertTrue(result["chosen"]["text"].startswith("e\u0301"))
        self.assertEqual(result["surrounding"]["before"], "東京")
        documents, _, _ = client(b"<p>Short fictional disclosure.</p>")
        result = p.preview(config(), metadata_service=metadata(), document_client=documents)
        self.assertEqual(result["chosen"]["end_character"], 27)
        self.assertEqual(result["surrounding"]["before"], "")
        self.assertEqual(result["surrounding"]["after"], "")

    def test_outside_choice_does_not_substitute_available_surrounding_prefix(self):
        documents, transport, _ = client(b"<p>Fictional text.</p>")
        with self.assertRaisesRegex(p.PreviewError, "outside"):
            p.preview(config(start_character=18, context_characters=10), metadata_service=metadata(), document_client=documents)
        transport.assert_called_once()  # context existed; chosen range did not

    def test_whitespace_choice_rejected_even_if_context_contains_words(self):
        body = ("<p>First</p><table><tr>" + "<td></td>"*300 + "</tr></table><p>Last</p>").encode()
        documents, _, _ = client(body)
        with self.assertRaisesRegex(p.PreviewError, "non-whitespace"):
            p.preview(config(start_character=6, maximum_characters=200, context_characters=10),
                      metadata_service=metadata(), document_client=documents)

    def test_config_strict_bounds_and_no_permission_grant(self):
        for field, values in (("start_character", [-1, True, False, 1.0, "1", None, 3000000]),
                              ("maximum_characters", [199, 6001, True, None]),
                              ("context_characters", [-1, 3001, False, 1.0])):
            for value in values:
                with self.subTest(field=field, value=value), self.assertRaises(p.PreviewError):
                    config(**{field: value})
        for changes in ({"company_symbol": "UNKNOWN"}, {"company_symbol": []}, {"filing_id": "https://example.invalid/a"},
                        {"filing_id": FILING.replace("0001045810:", "0000789019:")}, {"source_basis": " "}, {"source_basis": "x"*501}):
            with self.subTest(changes=changes), self.assertRaises(p.PreviewError):
                replace(config(), **changes)
        documents, _, _ = client(b"<p>Fictional disclosure.</p>")
        with patch.object(p, "adapt_document", wraps=p.adapt_document) as adapter:
            p.preview(config(), metadata_service=metadata(), document_client=documents)
        rights = adapter.call_args.kwargs["permissions"]
        self.assertFalse(rights.model_use or rights.excerpt_display or rights.derivative_display)

    def test_missing_duplicate_demo_wrong_company_or_coverage_never_fetch(self):
        for items in ([], [brief(), brief()], [brief() | {"is_demo": True}], [brief() | {"symbol": "MSFT"}],
                      [brief() | {"coverage": "illustrative"}], [brief() | {"kind": "earnings"}]):
            documents = Mock()
            with self.subTest(items=items), self.assertRaises(p.PreviewError):
                p.preview(config(), metadata_service=metadata(items), document_client=documents)
            documents.fetch_brief.assert_not_called()

    def test_malformed_or_conflicting_receipts_fail_closed(self):
        item = brief()
        original = extract_document(b"<p>Fictional disclosure.</p>", source_url=item["filing_url"],
                                    published_at=item["published_at"], retrieved_at=RETRIEVED)
        variants = [replace(original, limitations=original.limitations[:-1]),
                    replace(original, limitations=(*original.limitations, original.limitations[-1])),
                    replace(original, parser_version="unknown-parser"), replace(original, text=original.text[:-1]),
                    replace(original, raw_sha256="0"*64), replace(original, truncated=True)]
        for document in variants:
            documents = Mock()
            documents.fetch_brief.return_value = document
            with self.subTest(document=document), self.assertRaises(p.PreviewError):
                p.preview(config(), metadata_service=metadata(), document_client=documents)


class CLITests(unittest.TestCase):
    def args(self):
        return ["--symbol", "NVDA", "--filing-id", FILING, "--source-basis", BASIS]

    def test_default_validates_no_environment_network_receipt_or_client(self):
        class NoEnvironment:
            def get(self, *args):
                raise AssertionError("Read environment in dry-run")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(p, "SECClient", side_effect=AssertionError("Constructed SEC")), patch.object(p, "DocumentClient", side_effect=AssertionError("Constructed client")):
            status = p.main(self.args(), environment=NoEnvironment(), out=out, err=err)
        self.assertEqual(status, 0)
        self.assertIn("Dry-run", out.getvalue())
        self.assertNotIn("raw_sha256", out.getvalue())
        self.assertEqual(err.getvalue(), "")

    def test_fetch_reads_only_sec_identity_and_shares_throttle(self):
        names = []
        class Environment:
            def get(self, name, default):
                names.append(name)
                if name != "SEC_USER_AGENT":
                    raise AssertionError("Requested model credential")
                return CONTACT
        result = {"status": "fixture-only", "text": "Data with \u001b and 東京"}
        def fake_preview(config, *, metadata_service, document_client):
            self.assertIs(document_client.throttle, metadata_service.sec_client.throttle)
            return result
        out, err = io.StringIO(), io.StringIO()
        with patch.object(p, "preview", side_effect=fake_preview):
            status = p.main(self.args()+["--fetch"], environment=Environment(), out=out, err=err)
        self.assertEqual(status, 0)
        self.assertEqual(names, ["SEC_USER_AGENT"])
        self.assertEqual(json.loads(out.getvalue()), result)
        self.assertNotIn("\u001b", out.getvalue())
        self.assertNotIn(CONTACT, out.getvalue()+err.getvalue())
        self.assertEqual(err.getvalue(), "")

    def test_invalid_config_or_failed_fetch_prints_no_source_or_raw_error(self):
        class NoEnvironment:
            def get(self, *args):
                raise AssertionError("Invalid configuration read environment")
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(p.main(self.args()+["--start-character", "-1", "--fetch"],
                                environment=NoEnvironment(), out=out, err=err), 1)
        self.assertEqual(out.getvalue(), "")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(p, "preview", side_effect=RuntimeError("SECRET_OR_BODY_SENTINEL")):
            status = p.main(self.args()+["--fetch"], environment={"SEC_USER_AGENT": CONTACT}, out=out, err=err)
        self.assertEqual(status, 1)
        self.assertEqual(out.getvalue(), "")
        self.assertNotIn("SENTINEL", err.getvalue())

    def test_malformed_metadata_missing_fields_fails_cli_without_primary_fetch(self):
        for field in ("title", "filing_url", "published_at"):
            bad = brief()
            bad.pop(field)
            out, err, documents = io.StringIO(), io.StringIO(), Mock()
            with self.subTest(field=field), patch.object(p, "RecentFilingService", return_value=metadata([bad])), patch.object(p, "DocumentClient", return_value=documents):
                status = p.main(self.args()+["--fetch"], environment={"SEC_USER_AGENT": CONTACT}, out=out, err=err)
            self.assertEqual(status, 1)
            self.assertEqual(out.getvalue(), "")
            self.assertNotIn("Traceback", err.getvalue())
            documents.fetch_brief.assert_not_called()

    def test_import_does_not_load_model_provider_budget_storage_or_generate(self):
        code = "import sys; import backend.source_preview; assert not any(x in sys.modules for x in ('backend.model_provider', 'backend.generate_research', 'backend.budget', 'backend.storage'))"
        result = subprocess.run([sys.executable, "-c", code], cwd=Path(__file__).resolve().parents[1],
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()

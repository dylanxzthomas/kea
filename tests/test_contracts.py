"""Offline API contract checks; all SEC-shaped inputs here are synthetic."""
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def load_module(name, relative):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


contracts = load_module("reader_contract_checks", "scripts/check_contracts.py")
api = load_module("reader_contract_backend", "backend/research_api.py")


def fixture(name="live_metadata"):
    return contracts.load_fixture(ROOT / "contracts" / "fixtures" / f"{name}.json")


class ContractTests(unittest.TestCase):
    def reject(self, payload, message=None):
        with self.assertRaises(contracts.ContractError) as caught:
            contracts.validate_response(payload)
        if message:
            self.assertIn(message, str(caught.exception))

    def test_all_committed_fixture_wrappers_are_explicitly_synthetic(self):
        paths = sorted((ROOT / "contracts" / "fixtures").glob("*.json"))
        self.assertEqual(len(paths), 7)
        for path in paths:
            with self.subTest(path=path.name):
                wrapper = json.loads(path.read_text())
                self.assertEqual(set(wrapper), {"fixture_description", "payload"})
                self.assertIn("Synthetic", wrapper["fixture_description"])
                self.assertIn("not actual SEC data", wrapper["fixture_description"])
                contracts.validate_response(contracts.load_fixture(path))

    def test_schema_uses_published_draft_and_current_response_shapes(self):
        schema = json.loads((ROOT / "contracts" / "research-v1.schema.json").read_text())
        self.assertEqual(schema["$schema"], "https://json-schema.org/draft/2020-12/schema")
        definitions = schema["$defs"]
        self.assertEqual(set(definitions["feed"]["required"]), {"mode", "generated_at", "items", "warnings"})
        brief_keys = set(fixture()["items"][0])
        self.assertEqual(set(definitions["brief"]["properties"]), brief_keys | {"analysis", "comparisons"})
        self.assertNotIn("filing_url", definitions["brief"]["required"])
        self.assertNotIn("analysis", definitions["brief"]["required"])
        self.assertNotIn("comparisons", definitions["brief"]["required"])
        self.assertEqual(definitions["brief"]["properties"]["comparisons"]["maxItems"], 3)
        self.assertEqual(definitions["brief"]["allOf"][0]["then"]["properties"]["comparisons"], {"maxItems": 0})
        analysis = definitions["brief"]["properties"]["analysis"]
        self.assertEqual(analysis["type"], "array")
        self.assertEqual(analysis["maxItems"], 8)
        self.assertEqual(analysis["items"]["allOf"][1]["properties"], {"type": {"const": "interpretation"}, "text": {"maxLength": 2000}})
        self.assertEqual(definitions["brief"]["allOf"][0]["then"]["properties"]["analysis"], {"maxItems": 0})
        self.assertEqual(set(definitions["brief"]["properties"]["coverage"]["enum"]), {"metadata_only", "source_excerpt", "illustrative"})

    def test_comparison_semantics_are_wired_into_the_actual_reader_contract(self):
        data = fixture("reviewed_comparison")
        contracts.validate_response(data)
        for invalid in (None, {}, "comparison"):
            changed = copy.deepcopy(data)
            changed["items"][0]["comparisons"] = invalid
            self.reject(changed, "comparisons")
        changed = copy.deepcopy(data)
        changed["items"][0]["comparisons"][0]["result"] = "99.00"
        self.reject(changed, "comparisons")
        changed = copy.deepcopy(data)
        changed["items"][0]["coverage"] = "metadata_only"
        self.reject(changed, "comparisons")
        changed = copy.deepcopy(data)
        changed["items"][0]["symbol"] = "MSFT"
        self.reject(changed, "comparisons")
        # Existing snapshots/responses without the new field remain valid.
        data["items"][0].pop("comparisons")
        contracts.validate_response(data)

    def test_actual_backend_normalization_conforms_without_network(self):
        # Fake accessions/filenames deliberately cannot be mistaken for a test
        # that acquired a real source. The real normalization function runs.
        sec = {"filings": {"recent": {
            "accessionNumber": ["0001045810-26-999991", "0001045810-26-999992", "0001045810-26-999991"],
            "form": ["10-Q", "8-K/A", "10-Q"],
            "filingDate": ["2026-11-01", "2026-10-30", "2026-11-01"],
            "primaryDocument": ["fictional-quarter.htm", "fictional-amendment.htm", "fictional-quarter.htm"],
            "acceptanceDateTime": ["2026-11-01T20:30:00Z", "2026-10-30T15:00:00Z", "2026-11-01T20:30:00Z"],
        }}}
        actual, warnings = api.normalize_submissions(api.COMPANY_BY_SYMBOL["NVDA"], sec, "2026-11-18T19:55:00Z")
        response = {"mode": "live", "generated_at": "2026-11-18T20:00:00Z", "items": actual, "warnings": warnings}
        contracts.validate_response(response)
        self.assertEqual(actual, fixture()["items"])
        self.assertEqual(len(actual), 2)
        self.assertTrue(all(item["coverage"] == "metadata_only" for item in actual))

    def test_backend_demo_and_companies_health_conform(self):
        demo = api.demo_brief(api.COMPANY_BY_SYMBOL["MSFT"])
        response = {"mode": "demo", "generated_at": api.utc_now(), "items": [demo], "warnings": []}
        contracts.validate_response(response)
        contracts.validate_response({"companies": list(api.COMPANIES)})
        contracts.validate_response({"status": "ok"})

    def test_unknown_evidence_reference_fails(self):
        data = fixture()
        data["items"][0]["facts"][0]["evidence_ids"] = ["E999"]
        self.reject(data, "unknown evidence")

    def test_cross_brief_reference_is_not_global_evidence(self):
        data = fixture()
        data["items"][1]["sources"][0]["id"] = "OTHER_BRIEF_ONLY"
        data["items"][1]["facts"][0]["evidence_ids"] = ["OTHER_BRIEF_ONLY"]
        data["items"][0]["facts"][0]["evidence_ids"] = ["OTHER_BRIEF_ONLY"]
        self.reject(data, "unknown evidence")

    def test_missing_or_duplicate_citations_fail(self):
        for citations in ([], ["E1", "E1"], "E1", [1]):
            with self.subTest(citations=citations):
                data = fixture()
                data["items"][0]["facts"][0]["evidence_ids"] = citations
                self.reject(data)

    def test_duplicate_evidence_ids_fail(self):
        data = fixture()
        data["items"][0]["sources"][1]["id"] = "E1"
        self.reject(data, "duplicate evidence")

    def test_duplicate_brief_ids_fail(self):
        data = fixture()
        data["items"].append(copy.deepcopy(data["items"][0]))
        self.reject(data, "duplicate brief")

    def test_facts_must_not_be_typed_as_interpretations(self):
        data = fixture()
        data["items"][0]["facts"][0]["type"] = "interpretation"
        self.reject(data, "requires type=fact")

    def test_interpretations_must_not_be_typed_as_facts(self):
        for field in ("bull_case", "bear_case"):
            with self.subTest(field=field):
                data = fixture("source_excerpt")
                data["items"][0][field][0]["type"] = "fact"
                self.reject(data, "requires type=interpretation")

    def test_metadata_cannot_contain_bull_or_bear_analysis(self):
        for field in ("bull_case", "bear_case", "analysis"):
            with self.subTest(field=field):
                data = fixture()
                data["items"][0][field] = [{"text": "Unsupported interpretation", "evidence_ids": ["E1"], "type": "interpretation"}]
                self.reject(data, "metadata-only")

    def test_analysis_is_optional_array_and_null_is_invalid(self):
        data = fixture("reviewed_analysis")
        contracts.validate_response(data)
        data["items"][0].pop("analysis")
        contracts.validate_response(data)
        data["items"][0]["analysis"] = []
        contracts.validate_response(data)
        for invalid in (None, {}, "analysis"):
            data["items"][0]["analysis"] = invalid
            self.reject(data, "expected an array")
        metadata = fixture()
        metadata["items"][0]["analysis"] = []
        contracts.validate_response(metadata)

    def test_analysis_bounds_and_claim_bindings(self):
        data = fixture("reviewed_analysis")
        claim = data["items"][0]["analysis"][0]
        claim["text"] = "x" * 2000
        data["items"][0]["analysis"] = [copy.deepcopy(claim) for _ in range(8)]
        contracts.validate_response(data)
        data["items"][0]["analysis"].append(copy.deepcopy(claim))
        self.reject(data, "at most 8")
        for changes in ({"text": "x" * 2001}, {"text": "  "}, {"type": "fact"},
                        {"evidence_ids": []}, {"evidence_ids": ["E1", "E1"]},
                        {"evidence_ids": ["UNKNOWN"]}, {"evidence_ids": None}):
            with self.subTest(changes=changes):
                data = fixture("reviewed_analysis")
                data["items"][0]["analysis"][0].update(changes)
                self.reject(data)

    def test_live_feed_cannot_silently_contain_demo(self):
        data = fixture()
        data["items"].append(fixture("demo_illustrative")["items"][0])
        self.reject(data, "sample/live mixing")

    def test_demo_feed_cannot_contain_live_or_source_excerpt(self):
        data = fixture("demo_illustrative")
        data["items"] = fixture()["items"]
        self.reject(data, "sample/live mixing")
        data = fixture("demo_illustrative")
        data["items"][0]["coverage"] = "source_excerpt"
        self.reject(data, "illustrative")

    def test_demo_requires_a_visible_content_marker(self):
        data = fixture("demo_illustrative")
        data["items"][0]["title"] = "Company update"
        data["items"][0]["summary"] = "A source-backed report."
        self.reject(data, "visibly identify")

    def test_demo_flag_requires_actual_boolean(self):
        for value in (0, 1, "false", None):
            with self.subTest(value=value):
                data = fixture()
                data["items"][0]["is_demo"] = value
                self.reject(data, "expected a boolean")

    def test_live_evidence_requires_supported_official_https(self):
        for url in ("http://data.sec.gov/source", "https://sec.gov.evil.invalid/a", "https://evil.invalid/sec.gov/a", "https://user@data.sec.gov/source", "https://data.sec.gov:444/source", "https://data.sec.gov\n/source", "file:///source"):
            with self.subTest(url=url):
                data = fixture()
                data["items"][0]["sources"][0]["url"] = url
                self.reject(data)

    def test_filing_link_is_optional_but_validated_when_present(self):
        data = fixture()
        data["items"][0].pop("filing_url")
        contracts.validate_response(data)
        data["items"][0]["filing_url"] = "https://third-party.invalid/a"
        self.reject(data, "official SEC")

    def test_publication_date_can_be_date_only_and_is_actually_parsed(self):
        data = fixture()
        data["items"][0]["published_at"] = "2024-02-29"
        contracts.validate_response(data)
        data["items"][0]["published_at"] = "2026-02-29"
        self.reject(data, "calendar date")

    def test_timestamps_reject_bad_calendar_clock_and_missing_timezone(self):
        for stamp in ("2026-02-30T20:00:00Z", "2026-11-18T24:00:00Z", "2026-11-18T20:00:00", "2026-11-18", "2026-11-18T20:00:00+00:60", "2026-11-18T20:00:00+24:00", 123):
            with self.subTest(stamp=stamp):
                data = fixture()
                data["generated_at"] = stamp
                self.reject(data)

    def test_timezone_comparison_uses_instants_not_string_sort(self):
        data = fixture()
        data["generated_at"] = "2026-11-18T20:00:00Z"
        # Lexically later, but actually 19:00 UTC and therefore valid.
        data["items"][0]["retrieved_at"] = "2026-11-18T21:00:00+02:00"
        contracts.validate_response(data)
        # Lexically earlier, but actually 21:00 UTC and after generation.
        data["items"][0]["retrieved_at"] = "2026-11-18T18:00:00-03:00"
        self.reject(data, "later than feed generation")

    def test_source_retrieval_and_publication_are_checked(self):
        for field, value in (("published_at", "2026-11-19"), ("retrieved_at", "2026-11-19T00:00:00Z"), ("retrieved_at", "yesterday")):
            with self.subTest(field=field):
                data = fixture()
                data["items"][0]["sources"][0][field] = value
                self.reject(data)

    def test_partial_and_empty_errors_stay_live_and_keep_warnings(self):
        partial, empty = fixture("live_partial_errors"), fixture("live_empty_error")
        for data in (partial, empty):
            contracts.validate_response(data)
            self.assertEqual(data["mode"], "live")
            self.assertTrue(data["warnings"])
            self.assertTrue(all(not item["is_demo"] for item in data["items"]))
        self.assertTrue(partial["items"])
        self.assertFalse(empty["items"])

    def test_unknown_missing_fields_and_wrong_collection_types_fail(self):
        data = fixture()
        data["unexpected"] = True
        self.reject(data, "unknown fields")
        data = fixture()
        data["items"][0].pop("sources")
        self.reject(data, "missing fields")
        for field, value in (("items", {}), ("warnings", "offline"), ("mode", [])):
            data = fixture()
            data[field] = value
            self.reject(data)

    def test_company_identity_contract_and_health_failures(self):
        data = {"companies": list(copy.deepcopy(api.COMPANIES))}
        data["companies"][0]["cik"] = "1045810"
        self.reject(data, "10-digit CIK")
        data = {"companies": [api.COMPANIES[0], api.COMPANIES[0]]}
        self.reject(data, "duplicate company")
        self.reject({"status": "error"}, "expected ok")

    def test_fixture_metadata_is_never_an_api_response(self):
        wrapper = json.loads((ROOT / "contracts" / "fixtures" / "live_metadata.json").read_text())
        self.reject(wrapper, "unrecognized")

    def test_cli_reports_nonzero_for_unknown_citations(self):
        data = fixture()
        data["items"][0]["facts"][0]["evidence_ids"] = ["UNKNOWN"]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "bad.json"
            path.write_text(json.dumps(data))
            result = subprocess.run([sys.executable, str(ROOT / "scripts" / "check_contracts.py"), str(path)], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 1)
        self.assertIn("unknown evidence", result.stderr)
        self.assertNotIn("Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()

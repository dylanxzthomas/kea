"""Operator discovery uses one synthetic recent-submissions snapshot, never SEC."""
from dataclasses import replace
from decimal import Decimal
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend import source_selection as s
from backend import generate_research as g
from backend import source_preview as p
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.research_api import COMPANY_BY_SYMBOL, ResearchService
from backend.storage import PilotStore
from tests import test_generate_research as fixtures


RETRIEVED = "2026-11-18T18:00:00Z"
BASIS = "Authored synthetic fixtures; no external permission asserted."
CONTACT = "Offline selection fixture@unit.invalid"


def payload(count=6):
    return {"filings": {"recent": {
        "accessionNumber": [f"0001045810-26-{999991-index:06d}" for index in range(count)],
        "form": ["10-Q"] + ["8-K"] * (count-2) + (["10-Q"] if count > 1 else []),
        "filingDate": [f"2026-11-{17-index:02d}" for index in range(count)],
        "primaryDocument": [f"synthetic-{index}.htm" for index in range(count)],
        "acceptanceDateTime": [f"2026-11-{17-index:02d}T18:00:00Z" for index in range(count)],
    }}}


def filing(index):
    return f"sec:0001045810:0001045810-26-{999991-index:06d}"


class SEC:
    user_agent = CONTACT
    def __init__(self, value=None):
        self.payload, self.calls = payload() if value is None else value, []
    def submissions(self, company):
        self.calls.append(company)
        return self.payload, RETRIEVED


class SourceSelectionTests(unittest.TestCase):
    def test_exact_prior_source_beyond_public_three_retains_clocks_and_requested_order(self):
        sec = SEC()
        public = ResearchService(sec).feed(["NVDA"], "live")
        self.assertEqual([item["id"] for item in public["items"]], [filing(i) for i in range(3)])
        sec.calls.clear()
        result = s.RecentFilingService(sec, (filing(5), filing(0))).feed(["NVDA"], "live")
        self.assertEqual([item["id"] for item in result["items"]], [filing(5), filing(0)])
        self.assertEqual(len(sec.calls), 1)
        self.assertEqual(result["items"][0]["retrieved_at"], RETRIEVED)
        self.assertEqual(result["items"][0]["published_at"], "2026-11-12T18:00:00Z")
        self.assertIn("synthetic-5.htm", result["items"][0]["filing_url"])
        self.assertTrue(all(item["coverage"] == "metadata_only" for item in result["items"]))

    def test_requested_absent_and_duplicate_ids_fail_instead_of_returning_partial(self):
        missing = payload()
        with self.assertRaises(s.SelectionError):
            s.select_recent("NVDA", missing, RETRIEVED, filing_ids=(filing(0), filing(8)))
        duplicate = payload()
        for values in duplicate["filings"]["recent"].values():
            values.append(values[-1])
        with self.assertRaises(s.SelectionError):
            s.select_recent("NVDA", duplicate, RETRIEVED, filing_ids=(filing(5),))
        # A duplicate after the requested row is still detected by the full scan.
        duplicate["filings"]["recent"]["form"][-1] = "4"
        with self.assertRaises(s.SelectionError):
            s.select_recent("NVDA", duplicate, RETRIEVED, filing_ids=(filing(5),))

    def test_matching_malformed_or_unsupported_metadata_refused(self):
        for key, value in (("primaryDocument", "../bad.htm"), ("filingDate", "2026-02-30"),
                           ("form", "4"), ("form", [])):
            data = payload()
            data["filings"]["recent"][key][-1] = value
            with self.subTest(key=key, value=value), self.assertRaises(s.SelectionError):
                s.select_recent("NVDA", data, RETRIEVED, filing_ids=(filing(5),))

    def test_array_shape_row_ceiling_and_original_retrieval_required(self):
        data = payload()
        data["filings"]["recent"]["acceptanceDateTime"].pop()
        for malformed in ({}, {"filings": []}, data):
            with self.subTest(malformed=malformed), self.assertRaises(s.SelectionError):
                s.select_recent("NVDA", malformed, RETRIEVED)
        oversized = payload()
        for key, values in oversized["filings"]["recent"].items():
            oversized["filings"]["recent"][key] = [values[0]] * 5001
        with self.assertRaises(s.SelectionError):
            s.select_recent("NVDA", oversized, RETRIEVED)
        with self.assertRaises(s.SelectionError):
            s.select_recent("NVDA", {"filings": {"recent": {key: [] for key in ("accessionNumber", "form", "filingDate", "primaryDocument")}}}, "bad")

    def test_list_limit_is_explicit_and_malformed_rows_do_not_become_documents(self):
        data = payload()
        data["filings"]["recent"]["primaryDocument"][0] = "../bad.htm"
        result = s.list_filings(s.ListingConfig("NVDA", BASIS, 2), sec_client=SEC(data))
        self.assertEqual(result["status"], "metadata_only")
        self.assertEqual([item["filing_id"] for item in result["items"]], [filing(1), filing(2)])
        self.assertTrue(any("limit was reached" in text for text in result["warnings"]))
        self.assertTrue(any("malformed" in text for text in result["warnings"]))
        self.assertNotIn("excerpt", json.dumps(result))
        self.assertNotIn(BASIS, json.dumps(result))
        self.assertEqual(result["retrieved_at"], RETRIEVED)

    def test_list_duplicates_collapse_but_exact_selection_requires_unique_row(self):
        data = payload()
        for values in data["filings"]["recent"].values():
            values.append(values[0])
        result = s.select_recent("NVDA", data, RETRIEVED)
        self.assertEqual(len(result["items"]), 6)
        self.assertTrue(any("Duplicate" in text for text in result["warnings"]))

    def test_config_wrong_issuer_duplicates_and_bounds_fail_before_source_access(self):
        for symbol, ids in (("MSFT", (filing(0),)), ("UNKNOWN", ()),
                            ("NVDA", (filing(0), filing(0))), ("NVDA", [filing(0)]),
                            ("NVDA", tuple(filing(i) for i in range(3)))):
            sec = SEC()
            with self.subTest(symbol=symbol, ids=ids), self.assertRaises(s.SelectionError):
                s.RecentFilingService(sec, ids).feed([symbol], "live")
            self.assertEqual(sec.calls, [])
        for limit in (0, 101, True, "2"):
            with self.assertRaises(s.SelectionError):
                s.ListingConfig("NVDA", BASIS, limit)
        for symbols, mode in ((["NVDA", "MSFT"], "live"), (["NVDA"], "demo"), ([], "live")):
            sec = SEC()
            with self.assertRaises(s.SelectionError):
                s.RecentFilingService(sec, (filing(0),)).feed(symbols, mode)
            self.assertEqual(sec.calls, [])

    def test_cli_dry_run_does_not_read_env_create_client_or_print_fake_receipt(self):
        class NoEnvironment:
            def get(self, *args):
                raise AssertionError("environment was read")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(s, "SECClient", side_effect=AssertionError("client constructed")):
            result = s.main(["--symbol", "NVDA", "--source-basis", BASIS], environment=NoEnvironment(), out=out, err=err)
        self.assertEqual(result, 0)
        self.assertIn("Dry-run", out.getvalue())
        self.assertNotIn("recent-filing-list-v1", out.getvalue())
        self.assertEqual(err.getvalue(), "")

    def test_cli_fetch_reads_only_named_sec_identity_and_outputs_metadata(self):
        class Environment:
            names = []
            def get(self, name, default):
                self.names.append(name)
                return CONTACT
        environment, out, err = Environment(), io.StringIO(), io.StringIO()
        sec = SEC()
        with patch.object(s, "SECClient", return_value=sec):
            result = s.main(["--symbol", "NVDA", "--source-basis", BASIS, "--fetch"], environment=environment, out=out, err=err)
        self.assertEqual(result, 0)
        self.assertEqual(environment.names, ["SEC_USER_AGENT"])
        self.assertEqual(len(sec.calls), 1)
        items = json.loads(out.getvalue())["items"]
        self.assertEqual(len(items), 6)
        self.assertEqual([item["form"] for item in items], ["10-Q", "8-K", "8-K", "8-K", "8-K", "10-Q"])
        self.assertTrue(all(item["form"] in {"10-K", "10-K/A", "10-Q", "10-Q/A", "8-K", "8-K/A"} for item in items))
        self.assertNotIn(CONTACT, out.getvalue())
        self.assertNotIn(BASIS, out.getvalue())

    def test_failure_does_not_print_provider_error_or_claim_metadata_receipt(self):
        out, err = io.StringIO(), io.StringIO()
        with patch.object(s, "SECClient", side_effect=RuntimeError("PRIVATE SOURCE SENTINEL")):
            result = s.main(["--symbol", "NVDA", "--source-basis", BASIS, "--fetch"],
                            environment={"SEC_USER_AGENT": CONTACT}, out=out, err=err)
        self.assertEqual(result, 1)
        self.assertEqual(out.getvalue(), "")
        self.assertNotIn("SENTINEL", err.getvalue())

    def test_model_free_preview_can_open_exact_prior_filing_outside_feed(self):
        sec = SEC()
        calls = []
        def fetch(req, **bounds):
            calls.append(req.full_url)
            return FetchResponse(200, b"<p>Fictional earlier disclosure.</p>", req.full_url)
        documents = DocumentClient(CONTACT, fetcher=fetch, throttle=fixtures.Throttle(), now=lambda: RETRIEVED)
        result = p.preview(p.PreviewConfig("NVDA", filing(5), BASIS),
                           metadata_service=s.RecentFilingService(sec, (filing(5),)), document_client=documents)
        self.assertEqual(len(calls), 1)
        self.assertEqual(result["filing_id"], filing(5))
        self.assertEqual(result["chosen"]["text"], "Fictional earlier disclosure.")
        self.assertEqual(result["source"]["retrieved_at"], RETRIEVED)

    def test_two_source_generation_beyond_public_feed_saves_one_review_required_packet(self):
        with tempfile.TemporaryDirectory() as directory:
            config = replace(g.parse_config(fixtures.config_value()), maximum_excerpt_characters=2000,
                             baseline_source=g.BaselineSource(filing(5), 0, 2000))
            sec, provider = SEC(), fixtures.Provider()
            def fetch(req, **bounds):
                text = fixtures.BASELINE_QUOTE if "synthetic-5.htm" in req.full_url else fixtures.QUOTE
                return FetchResponse(200, ("<p>" + text + "</p>").encode(), req.full_url)
            documents = DocumentClient(CONTACT, fetcher=fetch, throttle=fixtures.Throttle(), now=lambda: RETRIEVED)
            with PilotStore(Path(directory)/"research.sqlite3") as store, PilotBudgetLedger(Path(directory)/"cost.sqlite3",
                    period_start=config.period_start, period_end=config.period_end, cap_usd=config.cap_usd,
                    now=lambda: fixtures.NOW) as budget:
                result = g.generate(config, metadata_service=s.RecentFilingService(sec, (config.filing_id, config.baseline_source.filing_id)),
                                    document_client=documents, provider=provider, budget=budget, store=store, now=lambda: fixtures.NOW)
                self.assertEqual(result.state, "review_required", result)
                self.assertEqual(len(sec.calls), 1)
                self.assertEqual(provider.calls, 1)
                version = store.get_version(result.version_id)
                self.assertEqual([item.excerpt for item in version.packet.evidence], [fixtures.QUOTE, fixtures.BASELINE_QUOTE])
                self.assertIsNone(store.get_published(version.id, at=fixtures.NOW))
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.005"))


if __name__ == "__main__":
    unittest.main()

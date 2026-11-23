"""Synthetic offline checks for catalog aliases and explicit filing notices."""
import copy
import unittest

from backend import research_api as api
from backend import source_selection
from scripts.check_contracts import validate_response


RETRIEVED = "2026-11-19T19:00:00Z"


def metadata(form="10-Q"):
    return {"filings": {"recent": {
        "accessionNumber": ["0001628280-26-999999"], "form": [form],
        "filingDate": ["2026-11-18"], "primaryDocument": ["synthetic.htm"],
        "acceptanceDateTime": ["2026-11-18T20:00:00Z"],
    }}}


class SEC:
    user_agent = "Offline Source Universe fixture@unit.invalid"

    def __init__(self, failure_cik=None):
        self.calls, self.failure_cik = [], failure_cik

    def submissions(self, company):
        self.calls.append(copy.deepcopy(company))
        if company["cik"] == self.failure_cik:
            raise api.ResearchError("Synthetic issuer unavailable")
        return metadata(), RETRIEVED


class SourceUniverseTests(unittest.TestCase):
    def test_verified_symbols_and_canonical_issuer_registry_preserve_legacy_alias(self):
        self.assertEqual(api.COMPANY_BY_SYMBOL["ANT"]["cik"], "0002130357")
        self.assertEqual(api.COMPANY_BY_SYMBOL["TSM"]["cik"], "0001046179")
        self.assertEqual(api.COMPANY_BY_SYMBOL["GOOG"]["cik"], "0001652044")
        self.assertEqual(api.COMPANY_BY_SYMBOL["GOOGL"],
                         {"symbol": "GOOGL", "name": "Alphabet", "cik": "0001652044"})
        aliases = api.COMPANIES_BY_CIK["0001652044"]
        self.assertIsInstance(aliases, tuple)
        self.assertEqual([item["symbol"] for item in aliases], ["GOOGL", "GOOG"])
        self.assertEqual(api.CANONICAL_COMPANY_BY_CIK["0001652044"], aliases[0])
        self.assertEqual(len(api.CANONICAL_COMPANY_BY_CIK), 12)
        self.assertEqual(api.CANONICAL_COMPANY_BY_CIK["0000002488"]["symbol"], "AMD")
        self.assertEqual(api.CANONICAL_COMPANY_BY_CIK["0001730168"]["symbol"], "AVGO")
        validate_response({"companies": list(api.COMPANIES)})
        self.assertEqual(api.parse_feed_query("symbols=NVDA,AAPL,TSM,GOOG,ANT&mode=live"),
                         (["NVDA", "AAPL", "TSM", "GOOG", "ANT"], "live"))

    def test_all_explicit_foreign_and_ipo_forms_remain_metadata_only(self):
        for symbol, forms in (("TSM", ("20-F", "6-K")),
                              ("ANT", ("S-1", "S-1/A", "424B4", "FWP", "8-A12B"))):
            for form in forms:
                with self.subTest(symbol=symbol, form=form):
                    company = api.COMPANY_BY_SYMBOL[symbol]
                    items, warnings = api.normalize_submissions(company, metadata(form), RETRIEVED)
                    self.assertEqual(warnings, [])
                    self.assertEqual(len(items), 1)
                    item = items[0]
                    self.assertEqual(item["symbol"], symbol)
                    self.assertEqual(item["sources"][0]["excerpt"], form)
                    self.assertEqual(item["coverage"], "metadata_only")
                    self.assertEqual(item["bull_case"], [])
                    self.assertEqual(item["bear_case"], [])
                    self.assertIn("Only filing metadata was retrieved", item["summary"])
                    self.assertIn("contents not fetched", item["watch_next"][0])
                    validate_response({"mode": "live", "generated_at": RETRIEVED,
                                       "items": items, "warnings": []})
                    selected = source_selection.select_recent(symbol, metadata(form), RETRIEVED,
                                                              filing_ids=(item["id"],))
                    self.assertEqual(selected["items"], items)
                    wrong_issuer = "NVDA" if symbol != "NVDA" else "MSFT"
                    with self.assertRaises(source_selection.SelectionError):
                        source_selection.select_recent(wrong_issuer, metadata(form), RETRIEVED,
                                                       filing_ids=(item["id"],))
        for form in ("S-8", "EFFECT", "CERT", "4", "s-1", "424B5"):
            with self.subTest(unsupported=form):
                items, _ = api.normalize_submissions(api.COMPANY_BY_SYMBOL["ANT"], metadata(form), RETRIEVED)
                self.assertEqual(items, [])

    def test_live_aliases_fetch_once_and_keep_first_requested_symbol_with_unique_ids(self):
        for symbols in (["GOOG", "GOOGL"], ["GOOGL", "GOOG"], ["GOOG"], ["GOOGL"]):
            with self.subTest(symbols=symbols):
                sec = SEC()
                feed = api.ResearchService(sec).feed(symbols, "live")
                self.assertEqual(len(sec.calls), 1)
                self.assertEqual(sec.calls[0]["symbol"], symbols[0])
                self.assertEqual([item["symbol"] for item in feed["items"]], [symbols[0]])
                self.assertEqual([item["id"] for item in feed["items"]],
                                 ["sec:0001652044:0001628280-26-999999"])
                warning = " ".join(feed["warnings"])
                self.assertIn("GOOGL, GOOG share issuer-level SEC filings", warning)
                self.assertIn("No share-class-specific price or performance", warning)
                validate_response(feed)

    def test_alias_failure_does_not_retry_same_issuer_or_fail_another_company(self):
        sec = SEC("0001652044")
        feed = api.ResearchService(sec).feed(["GOOG", "GOOGL", "AAPL"], "live")
        self.assertEqual([company["symbol"] for company in sec.calls], ["GOOG", "AAPL"])
        self.assertEqual([item["symbol"] for item in feed["items"]], ["AAPL"])
        self.assertTrue(any("GOOG: Synthetic issuer unavailable" in item for item in feed["warnings"]))
        self.assertTrue(all(item["is_demo"] is False for item in feed["items"]))
        validate_response(feed)

    def test_exact_operator_selection_retains_each_requested_alphabet_symbol(self):
        filing_id = "sec:0001652044:0001628280-26-999999"
        for symbol in ("GOOG", "GOOGL"):
            sec = SEC()
            selected = source_selection.RecentFilingService(sec, (filing_id,)).feed([symbol], "live")
            self.assertEqual(selected["items"][0]["symbol"], symbol)
            self.assertEqual(selected["items"][0]["id"], filing_id)
            self.assertEqual([company["symbol"] for company in sec.calls], [symbol])


if __name__ == "__main__":
    unittest.main()

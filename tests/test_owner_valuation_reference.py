import json
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.market_history import MarketHistory
from backend.financial_history import OwnerFinancialHistory
from backend.owner_api import OwnerResearchService
from backend.owner_listings import OwnerSECListings
from backend.owner_valuation_reference import VALUATION_REFERENCE_ROUTE, valuation_reference
from backend.research_api import COMPANY_BY_SYMBOL, SECClient
from tests.test_financial_history import REVENUE
from tests.test_owner_api import TOKEN, request
from tests.test_tsm_annual_cash_flow import RETRIEVED, valuation_response


NOW = "2026-11-23T12:00:00Z"
CIK = "0000320193"
ACCESSION = CIK + "-26-000026"
END = "2026-09-26"
START = "2025-09-28"
COMPANY = COMPANY_BY_SYMBOL["AAPL"]


def payload(*, paper=500, noncurrent=9_000, share_day=END, extra_debt=None, cik=CIK, adjustment=None):
    instant = {"accn": cik + "-26-000026", "form": "10-K", "filed": "2026-10-28", "end": END}
    interval = {**instant, "start": START}
    values = {
        REVENUE: ("USD", [{**interval, "val": 25_000}]),
        "NetCashProvidedByUsedInOperatingActivities": ("USD", [{**interval, "val": 5_000}]),
        "PaymentsToAcquirePropertyPlantAndEquipment": ("USD", [{**interval, "val": 1_000}]),
        "CashAndCashEquivalentsAtCarryingValue": ("USD", [{**instant, "val": 11_000}]),
        "LongTermDebtCurrent": ("USD", [{**instant, "val": 1_000}]),
        "LongTermDebtNoncurrent": ("USD", [{**instant, "val": noncurrent}]),
        "LongTermDebt": ("USD", [{**instant, "val": 10_000}]),
        "CommercialPaper": ("USD", [{**instant, "val": paper}] if paper is not None else []),
        "CommonStockSharesOutstanding": ("shares", [{**instant, "end": share_day, "val": 9_000_000}]),
    }
    if extra_debt is not None:
        values["LongTermDebt"][1].append({**instant, "val": extra_debt})
    if adjustment is not None:
        values["DebtInstrumentUnamortizedDiscountPremiumAndDebtIssuanceCostsNet"] = ("USD", [{**instant, "val": adjustment}])
    return json.dumps({"cik": int(cik), "facts": {"us-gaap": {key: {"units": {unit: rows}}
                       for key, (unit, rows) in values.items()}}}).encode()


class ValuationReferenceChecks(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.directory = Path(folder.name)
        self.archive = MarketHistory(self.directory / "history.sqlite3")

    def retain(self, **changes):
        self.archive.index_company_facts(CIK, payload(**changes), retrieved_at=NOW, now=NOW)

    def test_source_bound_annual_bridge_keeps_reported_inputs_and_formula(self):
        self.retain()
        from_archive = valuation_reference(self.archive, COMPANY, now=NOW)["report"]
        self.assertEqual((from_archive["period_start"], from_archive["period_end"], from_archive["accession"]), (START, END, ACCESSION))
        self.assertEqual((from_archive["free_cash_flow_proxy"], from_archive["net_debt_proxy"], from_archive["common_shares"]),
                         ("4000", "-500", "9000000"))
        self.assertEqual((from_archive["operating_cash_flow"], from_archive["capital_expenditure"], from_archive["commercial_paper"]),
                         ("5000", "1000", "500"))
        self.assertTrue(from_archive["filing_url"].endswith(ACCESSION + "-index.html"))

    def test_missing_and_unreconciled_inputs_never_become_zero(self):
        for index, changes in enumerate(({"paper": None}, {"noncurrent": 8_999}, {"share_day": "2026-10-04"}, {"extra_debt": 11_000})):
            with self.subTest(changes=changes):
                self.archive = MarketHistory(self.directory / f"broken-{index}.sqlite3")
                self.retain(**changes)
                self.assertIsNone(valuation_reference(self.archive, COMPANY, now=NOW)["report"])
        self.assertEqual(valuation_reference(self.archive, COMPANY_BY_SYMBOL["TSM"], now=NOW)["status"], "not_covered")

    def test_alphabet_reconciles_face_value_to_debt_carrying_value(self):
        company = COMPANY_BY_SYMBOL["GOOG"]
        cik = company["cik"]
        self.archive.index_company_facts(cik, payload(cik=cik, paper=0, noncurrent=8_500, adjustment=-500),
                                         retrieved_at=NOW, now=NOW)
        receipt = valuation_reference(self.archive, company, now=NOW)
        self.assertEqual((receipt["status"], receipt["symbol"], receipt["cik"]), ("available", "GOOG", cik))
        self.assertEqual((receipt["report"]["term_debt"], receipt["report"]["term_debt_adjustment"],
                          receipt["report"]["net_debt_proxy"]), ("10000", "-500", "-1500"))
        other_class = valuation_reference(self.archive, COMPANY_BY_SYMBOL["GOOGL"], now=NOW)
        self.assertEqual((other_class["symbol"], other_class["report"]), ("GOOGL", receipt["report"]))
        missing = MarketHistory(self.directory / "no-adjustment.sqlite3")
        missing.index_company_facts(cik, payload(cik=cik, paper=0), retrieved_at=NOW, now=NOW)
        self.assertEqual(valuation_reference(missing, company, now=NOW)["status"], "unavailable")

    def test_authentication_and_exact_ticker_identity_bypass_no_archive_checks(self):
        self.retain()
        fetch = Mock(side_effect=AssertionError("The DCF reference should only read retained data"))
        listings = OwnerSECListings(SECClient(cache_dir=self.directory, fetcher=fetch), history_archive=self.archive, now=lambda: NOW)
        owner = OwnerResearchService(Mock(), listings=listings, owner_inspection=True)
        route = VALUATION_REFERENCE_ROUTE + f"?symbol=AAPL&cik={CIK}"
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        self.assertEqual(request(owner, route.replace("AAPL", "NVDA"))[0], 404)
        self.assertEqual(request(owner, route + "&growth=5")[0], 400)
        self.assertEqual(request(owner, route)[1]["status"], "available")
        fetch.assert_not_called()

    def test_tsm_reference_negotiates_its_original_20f_and_preserves_the_earlier_contract(self):
        filing = valuation_response()
        financials = OwnerFinancialHistory(None, receipt_dir=self.directory.resolve(), now=lambda: NOW)
        financials.import_tsm_annual_cash_flow(filing.body, source_url=filing.final_url, retrieved_at=RETRIEVED,
                                              raw_sha256=sha256(filing.body).hexdigest())
        fetch = Mock(side_effect=AssertionError("The DCF reference should only read retained data"))
        listings = OwnerSECListings(SECClient(cache_dir=self.directory, fetcher=fetch), history_archive=self.archive, now=lambda: NOW)
        owner = OwnerResearchService(Mock(), listings=listings, financial_history=financials, owner_inspection=True)
        route = VALUATION_REFERENCE_ROUTE + "?symbol=TSM&cik=0001046179"
        support = ["Authorization: Bearer " + TOKEN, "Kea-Valuation-Reference: 2"]
        self.assertEqual(request(owner, route)[1]["status"], "not_covered")
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        result = request(owner, route, headers=support)[1]
        self.assertEqual(result["status"], "available")
        self.assertTrue(result["report"]["filing_url"].endswith("0001628280-26-025362-index.htm"))
        self.assertEqual(result["report"]["ordinary_shares_per_ads"], 5)
        self.assertEqual(result["report"]["unit"], "TWD")
        fetch.assert_not_called()

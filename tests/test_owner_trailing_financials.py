import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.market_history import MarketHistory
from backend.owner_api import OwnerResearchService
from backend.owner_listings import OwnerSECListings
from backend.owner_trailing_financials import TRAILING_FINANCIALS_ROUTE, trailing_financials
from backend.research_api import COMPANY_BY_SYMBOL, SECClient
from tests.test_financial_history import REVENUE
from tests.test_owner_api import request


NOW = "2026-11-23T12:00:00Z"
COMPANY = COMPANY_BY_SYMBOL["GOOG"]
CIK = COMPANY["cik"]
ANNUAL = CIK + "-26-000001"
INTERIM = CIK + "-26-000002"


def page(*, missing_prior=False, wrong_prior=False, bad_capex=False, include_interim=True):
    def filed(accession, form, filed_at, start, end):
        return {"accn": accession, "form": form, "filed": filed_at, "start": start, "end": end}

    annual = filed(ANNUAL, "10-K", "2026-02-18", "2025-01-01", "2025-12-31")
    quarter = filed(INTERIM, "10-Q", "2026-08-04", "2026-04-01", "2026-06-30")
    current = {**quarter, "start": "2026-01-01"}
    prior = {**quarter, "start": "2025-01-01", "end": "2025-06-30",
             "accn": CIK + "-25-000001" if wrong_prior else INTERIM}
    caps = 25 if not bad_capex else -25
    values = {
        REVENUE: (400, 150, 280, 170),
        "OperatingIncomeLoss": (95, 40, 70, None if missing_prior else 40),
        "NetIncomeLoss": (72, 20, 46, 48),
        "NetCashProvidedByUsedInOperatingActivities": (110, None, 84, 65),
        "PaymentsToAcquirePropertyPlantAndEquipment": (57, None, caps, 21),
    }
    bases = (annual, quarter, current, prior)
    return json.dumps({"cik": int(CIK), "facts": {"us-gaap": {
        tag: {"units": {"USD": [{**base, "val": value} for base, value in zip(bases, series, strict=True)
                                 if value is not None and (include_interim or base is annual)]}}
        for tag, series in values.items()
    }}}).encode()


class TrailingFinancialsChecks(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.directory = Path(folder.name)
        self.archive = MarketHistory(self.directory / "history.sqlite3")

    def retain(self, **changes):
        self.archive.index_company_facts(CIK, page(**changes), retrieved_at=NOW, now=NOW)

    def test_joins_the_two_year_to_date_periods_with_the_filed_annual_amount(self):
        self.retain()
        result = trailing_financials(self.archive, COMPANY, now=NOW)
        self.assertEqual(result["status"], "available")
        report = result["report"]
        self.assertEqual((report["period_start"], report["period_end"], report["method"]),
                         ("2025-07-01", "2026-06-30", "annual_plus_ytd"))
        self.assertEqual(report["interim_filing"]["period_start"], "2026-01-01")
        self.assertEqual(report["prior_ytd_end"], "2025-06-30")
        self.assertEqual((report["annual_filing"]["accession"], report["interim_filing"]["accession"]), (ANNUAL, INTERIM))
        self.assertEqual({row["id"]: row["trailing"] for row in report["metrics"]}, {
            "revenue": "510", "operating_income": "125", "net_income": "70",
            "operating_cash_flow": "129", "capital_expenditure": "61",
        })

    def test_latest_annual_amounts_stay_annual_when_no_quarter_was_observed(self):
        self.retain(include_interim=False)
        report = trailing_financials(self.archive, COMPANY, now=NOW)["report"]
        self.assertEqual((report["method"], report["period_end"], report["interim_filing"]), ("annual", "2025-12-31", None))
        self.assertTrue(all(row["trailing"] == row["annual"] and row["prior_ytd"] is None for row in report["metrics"]))

    def test_omits_broken_operands_and_refuses_prior_period_from_a_different_filing(self):
        self.retain(missing_prior=True, bad_capex=True)
        report = trailing_financials(self.archive, COMPANY, now=NOW)["report"]
        self.assertEqual([row["id"] for row in report["metrics"]], ["revenue", "net_income", "operating_cash_flow"])
        self.archive = MarketHistory(self.directory / "other-filing.sqlite3")
        self.retain(wrong_prior=True)
        self.assertEqual(trailing_financials(self.archive, COMPANY, now=NOW)["status"], "unavailable")

    def test_route_requires_authentication_and_exact_company_identity(self):
        self.retain()
        sec = SECClient(cache_dir=self.directory, fetcher=Mock(side_effect=AssertionError("No new financial filing read.")))
        listings = OwnerSECListings(sec, history_archive=self.archive, now=lambda: NOW)
        owner = OwnerResearchService(Mock(), listings=listings, owner_inspection=True)
        route = TRAILING_FINANCIALS_ROUTE + f"?symbol=GOOG&cik={CIK}"
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        self.assertEqual(request(owner, route.replace(CIK, "0000320193"))[0], 404)
        self.assertEqual(request(owner, route + "&raw=true")[0], 400)
        self.assertEqual(request(owner, route)[1]["report"]["period_end"], "2026-06-30")

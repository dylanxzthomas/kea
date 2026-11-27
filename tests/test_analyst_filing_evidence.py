import json
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.analyst.filing_evidence import ANALYST_EVIDENCE_ROUTE, filing_evidence
from backend.financial_history import OwnerFinancialHistory
from backend.market_history import MarketHistory
from backend.owner_api import OwnerResearchService
from backend.owner_annual_report import AnnualReportError, OwnerAnnualReport
from backend.owner_listings import OwnerSECListings
from backend.owner_quarter_report import OwnerQuarterReport
from backend.research_api import SECClient, filing_url
from tests.test_owner_api import request


CIK = "0001652044"
NOW = "2026-11-26T22:00:00Z"
ANNUAL = CIK + "-26-000001"
EARLIER = CIK + "-24-000001"
QUARTER = CIK + "-26-000002"
TAIL = CIK + "-26-000003"
REV = "RevenueFromContractWithCustomerExcludingAssessedTax"


def filed(accession, form, day, end, start=None):
    return {"accn": accession, "form": form, "filed": day, "end": end, **({"start": start} if start else {})}


def values(*rows):
    return [{**period, "val": amount} for period, amount in rows]


def concepts(unit_map):
    return {tag: {"units": units} for tag, units in unit_map.items()}


def local_facts():
    annual = filed(ANNUAL, "10-K", "2026-02-18", "2025-12-31", "2025-01-01")
    earlier = filed(EARLIER, "10-K", "2024-02-17", "2023-12-31", "2023-01-01")
    quarter = filed(QUARTER, "10-Q", "2026-08-04", "2026-06-30", "2026-04-01")
    late = filed(TAIL, "10-Q", "2026-11-29", "2026-09-30", "2026-07-01")
    misleading = {**annual, "end": "2023-12-31", "start": "2023-01-01"}
    annual_close = {key: value for key, value in annual.items() if key != "start"}
    quarter_close = {key: value for key, value in quarter.items() if key != "start"}
    return {"cik": int(CIK), "facts": {
        "us-gaap": concepts({
            REV: {"USD": values((annual, 400), (earlier, 200), (quarter, 150), (late, 999), (misleading, 888))},
            "SalesRevenueNet": {"USD": values((annual, 3), (quarter, 592))},
            "OperatingIncomeLoss": {"USD": values((annual, 95), (quarter, 40), (quarter, 999)),
                                    "EUR": values((quarter, 91))},
            "NetCashProvidedByUsedInOperatingActivities": {"USD": values((annual, 110), ({**quarter, "start": "2026-01-01"}, 84))},
            "PaymentsToAcquirePropertyPlantAndEquipment": {"USD": values((annual, 57))},
            "EarningsPerShareDiluted": {"USD": values((quarter, 123)), "USD/shares": values((annual, 6), (quarter, 2))},
            "WeightedAverageNumberOfDilutedSharesOutstanding": {"shares": values((annual, 66), (quarter, 72))},
            "CashAndCashEquivalentsAtCarryingValue": {"USD": values((annual_close, 90), (quarter_close, 115),
                                                                    ({**quarter_close, "end": "2025-12-31"}, 91))},
            "LongTermDebtNoncurrent": {"USD": values((annual_close, 18))},
            "PaymentsForRepurchaseOfCommonStock": {"USD": values((annual, 3))},
        }),
        "dei": concepts({"EntityCommonStockSharesOutstanding": {"shares": values(
            ({**quarter_close, "end": "2026-07-22"}, 65), ({**quarter_close, "end": "2026-09-01"}, 9))}}),
    }}


class FilingEvidenceTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.archive = MarketHistory(Path(directory.name) / "history.sqlite3")

    def retain(self, payload=None, *, received=NOW, cik=CIK):
        self.archive.index_company_facts(cik, json.dumps(payload or local_facts()).encode(), retrieved_at=received, now=NOW)

    def test_exact_current_and_prior_report_keep_units_and_sources(self):
        self.retain()
        packet = filing_evidence(self.archive, CIK, now=NOW)
        earlier, annual = packet["annual"]
        self.assertEqual((earlier["accession"], earlier["line_items"]["revenue"]["value"]), (EARLIER, "200"))
        self.assertEqual(annual["line_items"]["revenue"]["value"], "400")
        self.assertEqual(annual["filing_url"], filing_url(CIK, ANNUAL, ANNUAL + "-index.html"))
        prior_ratio = packet["calculated_annual"][-1]
        self.assertEqual(prior_ratio["free_cash_flow"], "53")
        self.assertIsNone(prior_ratio["revenue_growth"])  # Two-year gap between verified statements.
        self.assertIsNone(prior_ratio["total_debt"])
        self.assertIsNone(prior_ratio["buybacks_plus_dividends"])
        latest = packet["latest_report"]
        self.assertEqual((latest["accession"], latest["period_end"]), (QUARTER, "2026-06-30"))
        lines = latest["line_items"]
        self.assertEqual(lines["revenue"]["value"], "150")
        self.assertEqual(lines["eps_diluted"], {"value": "2", "unit": "USD/shares",
                                                "taxonomy": "us-gaap", "concept": "EarningsPerShareDiluted"})
        self.assertEqual(lines["diluted_shares"]["value"], "72")
        self.assertEqual((lines["shares_outstanding"]["value"], lines["shares_outstanding"]["as_of"]), ("65", "2026-07-22"))
        self.assertEqual(lines["cash"]["value"], "115")
        self.assertNotIn("operating_income", lines)  # Conflicting exact quarter values.
        self.assertNotIn("operating_cash_flow", lines)  # Only year-to-date values were filed.
        json.dumps(packet, allow_nan=False)

    def test_requires_observed_snapshot_and_revalidates_header_and_issuer(self):
        self.retain()
        self.assertIsNone(filing_evidence(self.archive, CIK, now="2026-11-26T21:59:59Z"))
        header, raw = self.archive.latest_snapshot(CIK, NOW)
        for invalid in (
            ({**header, "raw_sha256": "0" * 64}, raw),
            ({**header, "source_url": "https://example.invalid/"}, raw),
            ({**header, "retrieved_at": "2026-11-26T22:00:01Z"}, raw),
            (header, raw.replace(str(int(CIK)).encode(), b"320193", 1)),
        ):
            archive = Mock()
            archive.latest_snapshot.return_value = invalid
            self.assertIsNone(filing_evidence(archive, CIK, now=NOW))

    def test_prefers_newer_fiscal_coverage_and_keeps_source_versions_separate(self):
        self.retain(received="2026-11-26T20:00:00Z")
        header, _ = self.archive.latest_snapshot(CIK, NOW)
        extra = local_facts()
        later_quarter = extra["facts"]["us-gaap"][REV]["units"]["USD"][-2]
        later_quarter["filed"] = "2026-11-24"
        newer_raw = json.dumps(extra).encode()
        primary = Mock(return_value=({**header, "retrieved_at": "2026-11-26T19:59:00Z",
                                     "raw_sha256": sha256(newer_raw).hexdigest()}, newer_raw))
        selected = filing_evidence(self.archive, CIK, now=NOW, retained_snapshot=primary)
        self.assertEqual((selected["latest_report"]["accession"], selected["latest_report"]["period_end"]), (TAIL, "2026-09-30"))
        self.assertEqual(selected["snapshot"]["raw_sha256"], sha256(newer_raw).hexdigest())
        self.assertNotIn("eps_diluted", selected["latest_report"]["line_items"])
        primary.return_value = ({**header, "retrieved_at": "2026-11-26T21:00:00Z"}, newer_raw)
        fallback = filing_evidence(self.archive, CIK, now=NOW, retained_snapshot=primary)
        self.assertEqual(fallback["latest_report"]["accession"], QUARTER)

    def test_known_ifrs_reporting_currency_cannot_be_replaced_with_usd(self):
        cik = "0001046179"
        original = filed(cik + "-26-000001", "20-F", "2026-04-01", "2025-12-31", "2025-01-01")
        self.retain({"cik": int(cik), "facts": {"ifrs-full": concepts({
            "Revenue": {"TWD": values((original, 500)), "USD": values((original, 3))},
            "DilutedEarningsLossPerShare": {"TWD/shares": values((original, 25)), "USD/shares": values((original, 2))},
        })}}, cik=cik)
        result = filing_evidence(self.archive, cik, now=NOW)
        self.assertEqual((result["currency"], result["accounting_basis"]), ("TWD", "IFRS"))
        self.assertEqual(result["latest_report"]["line_items"]["eps_diluted"]["value"], "25")

    def test_resolves_other_reporting_currencies_only_when_unambiguous(self):
        original = filed(ANNUAL, "20-F", "2026-04-01", "2025-12-31", "2025-01-01")
        euro = {"cik": int(CIK), "facts": {"ifrs-full": concepts({"Revenue": {"EUR": values((original, 500))}})}}
        self.retain(euro, received="2026-11-26T21:00:00Z")
        self.assertEqual(filing_evidence(self.archive, CIK, now=NOW)["currency"], "EUR")
        euro["facts"]["ifrs-full"]["Revenue"]["units"]["USD"] = values((original, 525))
        self.retain(euro)
        self.assertIsNone(filing_evidence(self.archive, CIK, now=NOW))

    def test_issuer_specific_net_revenue_wins_over_generic_contract_revenue(self):
        cik = "0001818874"
        original = filed(cik + "-26-000001", "10-K", "2026-02-01", "2025-12-31", "2025-01-01")
        self.retain({"cik": int(cik), "facts": {"us-gaap": concepts({
            REV: {"USD": values((original, 12))},
            "RevenuesNetOfInterestExpense": {"USD": values((original, 150))},
        })}}, cik=cik)
        result = filing_evidence(self.archive, cik, now=NOW)
        self.assertEqual(result["revenue_concept"], "RevenuesNetOfInterestExpense")
        self.assertEqual(result["latest_report"]["line_items"]["revenue"]["value"], "150")

    def test_private_listing_route_flags_an_archived_release_newer_than_the_filed_figures(self):
        self.retain()
        archive = Mock()
        notice = {
            "event_id": f"sec:{CIK}:{TAIL}", "published_at": "2026-10-28",
            "reported_revenue": {"current": {"period_end": "2026-09-30"}, "exhibit_url": filing_url(CIK, TAIL, "earnings.htm")},
        }
        older = {
            "event_id": f"sec:{CIK}:{TAIL[:-1]}5", "published_at": "2026-07-28",
            "reported_revenue": {"current": {"period_end": "2026-06-30"},
                                 "exhibit_url": filing_url(CIK, TAIL[:-1] + "5", "earnings.htm")},
            "reported_eps": {"source_sha256": "a" * 64},
        }
        archive.history.return_value = [notice, older]
        sec = SECClient(cache_dir=self.archive.database.parent,
                        fetcher=Mock(side_effect=AssertionError("A retained evidence read must not fetch a company source.")))
        listings = OwnerSECListings(sec, history_archive=self.archive, earnings_archive=archive, now=lambda: NOW)
        listings._cached = (NOW, {("GOOG", CIK, "Nasdaq"): {"symbol": "GOOG", "name": "Alphabet Inc.", "cik": CIK, "exchange": "Nasdaq"}})
        owner = OwnerResearchService(Mock(), listings=listings, owner_inspection=True)
        route = ANALYST_EVIDENCE_ROUTE + f"?symbol=GOOG&cik={CIK}&exchange=Nasdaq"
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        self.assertEqual(request(owner, route.replace("Nasdaq", "NYSE"))[0], 404)
        self.assertEqual(request(owner, route + "&raw=1")[0], 400)
        code, packet, headers = request(owner, route)
        self.assertEqual(code, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(packet["status"], "newer_archived_earnings")
        self.assertEqual(packet["financials"]["latest_report"]["period_end"], "2026-06-30")
        self.assertEqual(packet["latest_archived_earnings"]["source_url"], notice["reported_revenue"]["exhibit_url"])
        self.assertEqual(packet["latest_archived_earnings"]["reported_revenue"], notice["reported_revenue"])
        self.assertEqual(packet["insider_history"]["status"], "unavailable")
        series = packet["archived_earnings_history"]
        self.assertEqual([item["period_end"] for item in series], ["2026-09-30", "2026-06-30"])
        self.assertEqual(series[0], packet["latest_archived_earnings"])
        self.assertEqual(series[1]["reported_eps"], older["reported_eps"])
        self.assertEqual(series[1]["source_url"], older["reported_revenue"]["exhibit_url"])
        self.assertNotIn("reported_eps", series[0])
        archive.history.assert_called_once_with(CIK)
        archive.history.return_value = []
        available = request(owner, route)[1]
        self.assertEqual(available["status"], "available")
        self.assertIsNone(available["latest_archived_earnings"])
        self.assertEqual(available["archived_earnings_history"], [])
        sec.fetcher.assert_not_called()

    def test_exact_tsm_and_anthropic_issuer_filings_keep_their_original_scope(self):
        tsm = "0001046179"
        ant = "0002130357"
        filed_annual = filed(tsm + "-26-000001", "20-F", "2026-04-01", "2025-12-31", "2025-01-01")
        self.retain({"cik": int(tsm), "facts": {"ifrs-full": concepts({
            "Revenue": {"TWD": values((filed_annual, 500))},
        })}}, cik=tsm)
        sec = SECClient(cache_dir=self.archive.database.parent, fetcher=Mock(side_effect=AssertionError("Read-only route.")))
        listings = OwnerSECListings(sec, history_archive=self.archive, now=lambda: NOW)
        listings._cached = (NOW, {(ticker, cik, venue): {"symbol": ticker, "cik": cik, "exchange": venue}
                                   for ticker, cik, venue in (("TSM", tsm, "NYSE"), ("ANT", ant, "Nasdaq"))})
        financials = Mock(spec=OwnerFinancialHistory)
        financials.retained_company_facts.return_value = None
        financials.retained_tsm_annual.return_value = {"reports": [{"period_end": "2025-12-31"}],
                                                      "ads_reference": {"ordinary_shares_per_ads": 5}}
        tsm_quarters = [{"current": {"period_end": "2026-09-30"}, "currency": "TWD"}]
        quarter_reader = Mock(spec=OwnerQuarterReport)
        quarter_reader.retained_reports.return_value = tsm_quarters
        quarter_reader.report.side_effect = AssertionError("Live quarter fetching must not run.")
        prospectus = Mock(spec=OwnerAnnualReport)
        prospectus.report.side_effect = AnnualReportError()
        prospectus.quarterly_prospectus.return_value = {"report": {
            "audit_status": "unaudited", "quarterly": [{"period_end": "2026-09-30"}],
        }}
        owner = OwnerResearchService(Mock(), listings=listings, owner_inspection=True,
                                     financial_history=financials, quarter_report=quarter_reader, annual_report=prospectus)
        q_tsm = ANALYST_EVIDENCE_ROUTE + f"?symbol=TSM&cik={tsm}&exchange=NYSE"
        q_ant = ANALYST_EVIDENCE_ROUTE + f"?symbol=ANT&cik={ant}&exchange=Nasdaq"
        tsm_result = request(owner, q_tsm)[1]
        self.assertEqual(tsm_result["status"], "newer_issuer_filing")
        self.assertEqual(tsm_result["financials"]["latest_report"]["period_end"], "2025-12-31")
        self.assertEqual(tsm_result["issuer_filings"]["interim_reports"], tsm_quarters)
        self.assertEqual(tsm_result["issuer_filings"]["audited_annual"]["ads_reference"]["ordinary_shares_per_ads"], 5)
        prospectus.quarterly_prospectus.assert_not_called()
        ant_result = request(owner, q_ant)[1]
        self.assertEqual(ant_result["status"], "issuer_filings_only")
        self.assertIsNone(ant_result["financials"])
        self.assertEqual(set(ant_result["issuer_filings"]), {"unaudited_prospectus_quarters"})
        self.assertEqual(quarter_reader.retained_reports.call_count, 1)
        self.assertEqual(request(owner, q_ant.replace(ant, tsm))[0], 404)
        quarter_reader.report.assert_not_called()
        sec.fetcher.assert_not_called()

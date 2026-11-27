"""Authored SEC directory, filings and financials checks. No source or model calls."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

from backend.documents import DocumentClient, DocumentError, FetchResponse
from backend.market_history import MarketHistory
from backend.owner_api import OwnerResearchService
from backend.owner_listings import (DETAIL_ROUTE, EARNINGS_ARCHIVE_ROUTE, HOLDINGS_FILINGS_ROUTE, LISTING_REPORT_ROUTE,
                                    LISTINGS_SOURCE, SEARCH_ROUTE, OwnerSECListings)
from backend.owner_market import LISTING_MARKET_ROUTE, LISTING_QUOTES_ROUTE, OwnerMarketData
from backend.research_api import MAX_COMPANY_FACTS_BYTES, ResearchError, SECClient, SECNotFound
from tests.test_owner_api import TOKEN, request


CIK = "0001321655"
SUBMISSIONS = f"https://data.sec.gov/submissions/CIK{CIK}.json"
FACTS = f"https://data.sec.gov/api/xbrl/companyfacts/CIK{CIK}.json"
DETAIL = f"{DETAIL_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq"
CATALOG = {"fields": ["ticker", "exchange", "name", "cik"], "data": [
    ["PLTR", "Nasdaq", "Palantir Technologies Inc.", 1321655],
    ["BRK-B", "NYSE", "Berkshire Hathaway Inc.", 1067983],
    ["OTCX", "OTC", "Palantir Similar", 333],
    ["PLTR-W", "Nasdaq", "Palantir Warrant", 1321655],
]}
FILING_ID = "0001321655-26-000001"
NOW = "2026-11-23T12:00:00Z"


def submission():
    return {"cik": CIK, "tickers": ["PLTR", "PLTR-W"], "filings": {"recent": {
        "accessionNumber": [FILING_ID, "0001321655-26-000002", "0001321655-26-000003", "0001321655-26-000004"],
        "form": ["10-K", "8-K", "10-Q", "4"],
        "filingDate": ["2026-02-01", "2026-11-01", "2026-12-10", "2026-11-11"],
        "primaryDocument": ["pltr.htm", "../unrelated.htm", "future.htm", "ownership.htm"],
    }}}


def facts():
    annual = {"start": "2025-01-01", "end": "2025-12-31", "filed": "2026-02-01", "accn": FILING_ID, "form": "10-K"}
    quarter = {"start": "2026-01-01", "end": "2026-03-31", "filed": "2026-04-10",
               "accn": "0001321655-26-000011", "form": "10-Q", "val": 222}
    return {"cik": int(CIK), "facts": {"us-gaap": {
        "RevenueFromContractWithCustomerExcludingAssessedTax": {"units": {"USD": [{**annual, "val": 1000}, quarter]}},
        "EarningsPerShareDiluted": {"units": {"USD/shares": [{**annual, "val": 1.125}]}},
    }}}


class SECListingTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.responses = {LISTINGS_SOURCE: CATALOG, SUBMISSIONS: submission(), FACTS: facts()}
        self.fetch = Mock(side_effect=self.fixture)
        self.now = NOW
        self.listings = self.new_service()
        self.owner = OwnerResearchService(Mock(), listings=self.listings, owner_inspection=True)

    def fixture(self, url, **_):
        response = self.responses[url]
        if isinstance(response, Exception):
            raise response
        return json.dumps(response).encode()

    def new_service(self, *, history_archive=None, earnings_archive=None, report_documents=None):
        return OwnerSECListings(SECClient("Authored Fixture contact@invalid.invalid", cache_dir=self.directory,
                                          fetcher=self.fetch), now=lambda: self.now, history_archive=history_archive,
                                earnings_archive=earnings_archive, report_documents=report_documents)

    def test_search_alias_limit_order_and_one_retained_acquisition(self):
        endpoint = SEARCH_ROUTE + "?q="
        self.assertEqual(request(self.owner, endpoint + "PLTR")[1]["listings"][0]["symbol"], "PLTR")
        self.assertEqual(request(self.owner, endpoint + "brk.b")[1]["listings"][0]["symbol"], "BRK-B")
        self.assertEqual([r["symbol"] for r in request(self.owner, endpoint + "palantir")[1]["listings"]], ["PLTR", "PLTR-W"])
        value = request(self.owner, endpoint + "internal+unmatched+company")[1]
        self.assertEqual((value["status"], value["listings"]), ("available", []))
        self.fetch.assert_called_once()
        self.now = "2026-11-26T12:00:00Z"
        self.responses[LISTINGS_SOURCE] = ResearchError("fixture outage")
        after_restart = self.new_service().search("pltr")
        self.assertEqual(after_restart["retrieved_at"], NOW)
        self.assertEqual(after_restart["listings"][0]["cik"], CIK)
        self.assertEqual(self.fetch.call_count, 2)

    def test_detail_verifies_listing_and_reports_originals_with_periods(self):
        status, payload, headers = request(self.owner, DETAIL)
        self.assertEqual(status, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(payload["listing"]["symbol"], "PLTR")
        self.assertEqual(len(payload["filings"]), 1)
        filing = payload["filings"][0]
        self.assertEqual(filing["accession"], FILING_ID)
        self.assertEqual(filing["document_url"],
                         "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000001/pltr.htm")
        revenue, eps = payload["annual_metrics"]
        self.assertEqual((revenue["unit"], revenue["accounting_basis"]), ("USD", "US GAAP"))
        self.assertEqual([p["value"] for p in revenue["points"]], ["1000"])
        self.assertEqual((eps["unit"], eps["points"][0]["value"]), ("USD/shares", "1.125"))
        self.assertTrue(eps["points"][0]["filing_url"].endswith(FILING_ID + "-index.html"))
        self.assertEqual([metric["id"] for metric in payload["quarterly_metrics"]], ["revenue"])
        quarter = payload["quarterly_metrics"][0]["points"][0]
        self.assertEqual((quarter["form"], quarter["period_end"], quarter["value"]), ("10-Q", "2026-03-31", "222"))
        self.assertEqual(self.fetch.call_args.kwargs["maximum_bytes"], MAX_COMPANY_FACTS_BYTES)

    def test_verified_listing_reads_its_retained_earnings_during_submissions_outage(self):
        cik = "0001571996"
        self.responses[LISTINGS_SOURCE] = {**CATALOG, "data": CATALOG["data"] + [
            ["DELL", "NYSE", "Dell Technologies Inc.", int(cik)],
            ["DELL", "Nasdaq", "Dell Technologies Inc.", int(cik)],
        ]}
        submissions = f"https://data.sec.gov/submissions/CIK{cik}.json"
        self.responses[submissions] = ResearchError("fixture outage")
        retained = [{"event_id": "sec:0001571996:0001571996-26-000050"}]
        archive = Mock()
        archive.releases.return_value = retained
        service = OwnerResearchService(Mock(), listings=self.new_service(earnings_archive=archive), owner_inspection=True)
        endpoint = f"{DETAIL_ROUTE}?symbol=DELL&cik={cik}&exchange="
        status, payload, _ = request(service, endpoint + "NYSE")
        self.assertEqual(status, 200)
        self.assertEqual(payload["earnings_releases"], retained)
        self.assertIsNone(payload["filings_retrieved_at"])
        self.assertEqual({call.args[0] for call in self.fetch.call_args_list}, {LISTINGS_SOURCE, submissions})
        self.assertNotIn("earnings_releases", request(service, endpoint + "Nasdaq")[1])
        archive.releases.assert_called_once_with(cik)

    def test_incorrect_listing_never_selects_other_sources(self):
        self.assertEqual(request(self.owner, DETAIL, headers=[])[0], 401)
        self.assertEqual(request(self.owner, DETAIL + "&symbol=BRK-B")[0], 400)
        self.assertEqual(request(self.owner, DETAIL, method="POST")[0], 405)
        self.fetch.assert_not_called()

    def test_batch_earnings_archive_reads_retained_evidence_without_source_io(self):
        cik = "0001571996"
        retained = [{"event_id": f"sec:{cik}:0001571996-26-000050"}]
        archive = Mock()
        archive.releases.side_effect = lambda issuer: retained if issuer == cik else []
        service = OwnerResearchService(Mock(), listings=self.new_service(earnings_archive=archive), owner_inspection=True)
        self.assertEqual(request(service, EARNINGS_ARCHIVE_ROUTE, headers=[])[0], 401)
        self.assertEqual(request(service, EARNINGS_ARCHIVE_ROUTE + "?symbols=DELL")[0], 400)
        archive.releases.assert_not_called()
        status, payload, _ = request(service, EARNINGS_ARCHIVE_ROUTE)
        self.assertEqual(status, 200)
        self.assertEqual(payload, {"schema_version": "sec-listed-earnings-v1", "releases": {f"{cik}:DELL:NYSE": retained}})
        self.fetch.assert_not_called()
        self.assertEqual(request(self.owner, DETAIL.replace(CIK, "0001067983"))[0], 404)
        self.assertEqual(request(self.owner, DETAIL.replace("Nasdaq", "NYSE"))[0], 404)
        self.fetch.assert_called_once()
        self.responses[SUBMISSIONS]["tickers"] = ["OTHER"]
        self.assertEqual(request(self.owner, DETAIL)[0], 404)
        self.assertNotIn(FACTS, [call.args[0] for call in self.fetch.call_args_list])

    def test_exact_statement_can_include_its_independently_retained_management_excerpt(self):
        original = {"form":"10-K", "accession":FILING_ID, "filed_at":"2026-02-01",
                    "document_url":"https://www.sec.gov/Archives/edgar/data/1321655/000132165526000001/pltr.htm"}
        context = {"schema_version":"sec-report-management-v1", "filing": original, "cik": CIK}
        self.listings._management = Mock()
        self.listings._management.read.return_value = context
        query = f"{LISTING_REPORT_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&accession={FILING_ID}"
        status, result, _ = request(self.owner, query)
        self.assertEqual(status, 200)
        self.assertEqual(result["status"], "no_comparable_period")
        self.assertEqual(result["management_context"], context)
        self.listings._management.read.assert_called_once_with(CIK, original, now=NOW)

    def test_profile_finds_an_original_annual_report_beyond_recent_filings(self):
        snapshot = self.responses[SUBMISSIONS]
        former = {"name": "Palantir Technologies Inc", "from": "2005-03-22T05:00:00.000Z", "to": "2011-09-07T04:00:00.000Z"}
        snapshot.update({"sic": "7372", "sicDescription": "Services-Prepackaged Software", "formerNames": [former, former,
                         {"name": "Invalid range", "from": "2005-01-01", "to": "2004-01-01"}, {"name": "\x00"}]})
        recent = snapshot["filings"]["recent"]
        for value in range(10, 25):
            recent["accessionNumber"].append(f"{CIK}-26-{value:06}")
            recent["form"].append("8-K" if value != 24 else "10-K/A")
            recent["filingDate"].append("2026-09-15")
            recent["primaryDocument"].append(f"update{value}.htm")
        result = request(self.owner, DETAIL)[1]
        self.assertEqual(len(result["filings"]), 12)
        self.assertFalse(any(row["form"] == "10-K" for row in result["filings"]))
        profile = result["company_profile"]
        self.assertEqual(profile["industry"], {"code": "7372", "name": "Services-Prepackaged Software"})
        self.assertEqual(profile["former_names"], [{"name": former["name"], "from": "2005-03-22", "to": "2011-09-07"}])
        self.assertEqual(profile["business_report"]["accession"], FILING_ID)
        self.assertEqual(profile["business_report"]["form"], "10-K")

    def test_wider_listing_reports_exact_balance_and_cash_flow_line_items(self):
        concepts = self.responses[FACTS]["facts"]["us-gaap"]
        report = concepts["RevenueFromContractWithCustomerExcludingAssessedTax"]["units"]["USD"][0]
        instant = {k: v for k, v in report.items() if k != "start"}
        concepts["Assets"] = {"units": {"USD": [{**instant, "val": 7850}]}}
        concepts["NetCashProvidedByUsedInOperatingActivities"] = {"units": {"USD": [{**report, "val": 720}]}}
        concepts["PaymentsToAcquirePropertyPlantAndEquipment"] = {"units": {"USD": [{**report, "val": 93}]}}
        item = request(self.owner, DETAIL)[1]
        balance = item["balance_sheets"]["annual"][0]
        self.assertEqual((balance["as_of"], balance["values"], balance["accession"]), ("2025-12-31", {"assets": "7850"}, FILING_ID))
        flow = item["cash_flow_statements"]["annual"][0]
        self.assertEqual((flow["period_start"], flow["period_end"], flow["accession"]), ("2025-01-01", "2025-12-31", FILING_ID))
        self.assertEqual(flow["values"], {"operating": "720", "capital_expenditure": "93"})
        self.assertEqual(balance["filing_url"], flow["filing_url"])

    def test_unavailable_facts_preserve_original_filings_and_clock(self):
        self.responses[FACTS]["cik"] = 123
        status, value, _ = request(self.owner, DETAIL)
        self.assertEqual((status, len(value["filings"]), value["annual_metrics"], value["financials_retrieved_at"]),
                         (200, 1, [], None))
        self.responses[FACTS] = SECNotFound("fixture no facts")
        self.assertEqual(request(self.owner, DETAIL)[1]["financials_retrieved_at"], NOW)
        self.responses[FACTS] = ResearchError("fixture outage")
        self.assertIsNone(request(self.owner, DETAIL)[1]["financials_retrieved_at"])

    def test_expanded_listing_retains_annual_and_quarterly_facts_after_restart(self):
        archive = MarketHistory(self.directory / "facts.sqlite3")
        original = self.new_service(history_archive=archive).detail("PLTR", CIK, "Nasdaq")
        self.assertEqual(archive.coverage(), [(CIK, 3, "2025-12-31", "2026-03-31", 2)])
        concept = "RevenueFromContractWithCustomerExcludingAssessedTax"
        observed = archive.series(CIK, "us-gaap", concept, "USD", through_filing_date="2026-11-23", known_by=NOW)
        self.assertEqual([row["value"] for row in observed], ["222", "1000"])
        self.assertEqual(archive.series(CIK, "us-gaap", concept, "USD", through_filing_date="2026-11-23",
                                        known_by="2026-11-22T12:00:00Z"), [])
        self.fetch.reset_mock()
        reused = self.new_service(history_archive=archive).detail("PLTR", CIK, "Nasdaq")
        self.assertEqual(reused["annual_metrics"], original["annual_metrics"])
        self.assertNotIn(FACTS, [call.args[0] for call in self.fetch.call_args_list])
        self.now = "2026-11-25T12:00:00Z"
        self.responses[FACTS] = ResearchError("fixture outage")
        fallback = self.new_service(history_archive=archive).detail("PLTR", CIK, "Nasdaq")
        self.assertIn(FACTS, [call.args[0] for call in self.fetch.call_args_list])
        self.assertEqual(fallback["annual_metrics"], original["annual_metrics"])
        self.assertEqual(fallback["financials_retrieved_at"], NOW)

    def test_portfolio_filing_batch_is_exact_and_keeps_partial_results(self):
        route = HOLDINGS_FILINGS_ROUTE + "?listing=PLTR%40Nasdaq&listing=PLTR%40NYSE"
        self.assertEqual(request(self.owner, route, headers=[])[0], 401)
        self.assertEqual(request(self.owner, route + "&listing=PLTR%40Nasdaq")[0], 400)
        self.assertEqual(request(self.owner, route + "&extra=private")[0], 400)
        self.fetch.assert_not_called()
        status, receipt, _ = request(self.owner, route)
        self.assertEqual((status, receipt["schema_version"]), (200, "sec-holdings-filings-v1"))
        known, unknown = receipt["results"]
        self.assertEqual((known["status"], known["listing"]["cik"], known["filings"][0]["accession"]), ("available", CIK, FILING_ID))
        self.assertEqual((unknown["status"], unknown["listing"], unknown["filings"]), ("unconfirmed", None, []))
        self.assertEqual([call.args[0] for call in self.fetch.call_args_list], [LISTINGS_SOURCE, SUBMISSIONS])

    def test_portfolio_titles_use_row_bound_current_report_metadata(self):
        filing = self.responses[SUBMISSIONS]["filings"]["recent"]
        filing["primaryDocument"][1] = "quarter-release.htm"
        filing["items"] = ["2.02", "2.02,9.01", "", ""]
        status, value, _ = request(self.owner, HOLDINGS_FILINGS_ROUTE + "?listing=PLTR%40Nasdaq")
        self.assertEqual(status, 200)
        recent, annual = value["results"][0]["filings"]
        self.assertEqual((recent["form"], recent["notice_kind"]), ("8-K", "earnings_release"))
        self.assertNotIn("notice_kind", annual)

    def test_new_filing_notice_kind_is_opt_in_for_company_and_portfolio_reads(self):
        recent = self.responses[SUBMISSIONS]["filings"]["recent"]
        recent["primaryDocument"][1] = "material-agreement.htm"
        recent["items"] = ["", "1.01,9.01", "", ""]
        authorization = "Authorization: Bearer " + TOKEN
        notice_header = "Kea-Listing-Notice-Kinds: 2"
        for route in (DETAIL, HOLDINGS_FILINGS_ROUTE + "?listing=PLTR%40Nasdaq"):
            def filings(headers):
                status, payload, _ = request(self.owner, route, headers=headers)
                self.assertEqual(status, 200)
                entry = payload["results"][0] if "results" in payload else payload
                return entry["filings"]

            with self.subTest(route=route):
                legacy = filings([authorization])
                modern = filings([authorization, notice_header])
                self.assertEqual(modern[0]["notice_kind"], "material_agreement")
                self.assertEqual(legacy[0]["document_url"], modern[0]["document_url"])
                self.assertNotIn("notice_kind", legacy[0])
                self.assertEqual(legacy[1:], modern[1:])
                self.assertEqual(filings([authorization, notice_header, notice_header]), legacy)

    def test_market_listing_rejects_wrong_identity_and_stale_catalog(self):
        route = f"{LISTING_MARKET_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&range=1M"
        self.assertEqual(request(self.owner, route, headers=[])[0], 401)
        self.assertEqual(request(self.owner, route.replace(CIK, "0000000001"))[0], 404)
        self.assertEqual(request(self.owner, route.replace("1M", "3Y"))[0], 400)
        status, receipt, _ = request(self.owner, route)
        self.assertEqual((status, receipt["schema_version"]), (200, "sec-listing-market-v1"))
        self.assertEqual((receipt["listing"]["cik"], receipt["market"]["status"]), (CIK, "not_configured"))
        self.now = "2026-11-25T12:00:00Z"
        self.responses[LISTINGS_SOURCE] = ResearchError("fixture outage")
        self.assertEqual(request(self.owner, route)[0], 503)

    def test_market_batch_uses_only_unique_verified_provider_symbols(self):
        client = Mock()
        client.get.return_value = {
            "PLTR": {"latestTrade": {"t": "2026-11-23T10:00:00Z", "p": 10}},
            "BRK-B": {"latestTrade": {"t": "2026-11-23T10:01:00Z", "p": 200}},
        }
        owner = OwnerResearchService(Mock(), listings=self.listings, owner_inspection=True,
                                     market_data=OwnerMarketData(client, now=lambda: self.now))
        route = LISTING_QUOTES_ROUTE + "?listing=PLTR%40Nasdaq&listing=PLTR%40NYSE&listing=BRK.B%40NYSE"
        status, receipt, _ = request(owner, route)
        self.assertEqual((status, receipt["schema_version"]), (200, "sec-listing-quotes-v1"))
        first, unknown, alias = receipt["results"]
        self.assertEqual((first["market"]["ticker"], first["market"]["price"]), ("PLTR", 10))
        self.assertEqual((unknown["status"], unknown["market"]), ("unconfirmed", None))
        self.assertEqual((alias["requested_symbol"], alias["market"]["ticker"], alias["market"]["price"]), ("BRK.B", "BRK-B", 200))
        client.get.assert_called_once_with("snapshots", {"symbols": "PLTR,BRK-B"})

    def test_market_refuses_ticker_ambiguity_even_for_exact_listing(self):
        self.responses[LISTINGS_SOURCE] = {**CATALOG, "data": [*CATALOG["data"], ["PLTR", "NYSE", "Unrelated fixture stock", 2]]}
        route = f"{LISTING_MARKET_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&range=1M"
        self.assertEqual(request(self.owner, route)[0], 404)
        receipt = request(self.owner, LISTING_QUOTES_ROUTE + "?listing=PLTR%40Nasdaq")[1]
        self.assertEqual((receipt["results"][0]["status"], receipt["results"][0]["market"]), ("unconfirmed", None))

    def test_reported_changes_compare_only_the_same_filing_metric_and_interval(self):
        example = facts()
        tags = example["facts"]["us-gaap"]
        revenue = tags["RevenueFromContractWithCustomerExcludingAssessedTax"]["units"]["USD"]
        prior_annual = {**revenue[0], "start": "2024-01-01", "end": "2024-12-31", "val": 700}
        prior_quarter = {**revenue[1], "start": "2025-01-01", "end": "2025-03-31", "val": 125}
        revenue.extend([prior_annual, prior_quarter,
                        {**prior_annual, "accn": "0001321655-25-000004", "filed": "2025-02-01", "val": 900},
                        {**prior_quarter, "start": "2024-10-01", "end": "2025-03-31", "val": 100}])
        self.responses[FACTS] = example
        status, payload, _ = request(self.owner, DETAIL)
        self.assertEqual(status, 200)
        annual, quarter = (payload["reported_changes"][period] for period in ("annual", "quarterly"))
        self.assertEqual((annual["accession"], annual["previous_end"], annual["metrics"][0]["previous"]), (FILING_ID, "2024-12-31", "700"))
        self.assertEqual((quarter["form"], quarter["previous_start"], quarter["metrics"][0]["current"], quarter["metrics"][0]["previous"]),
                         ("10-Q", "2025-01-01", "222", "125"))
        self.assertEqual([metric["id"] for metric in annual["metrics"]], ["revenue"])
        revenue.append({**prior_quarter, "val": 130})
        self.assertNotIn("quarterly", request(self.owner, DETAIL)[1]["reported_changes"])

    def test_exact_event_report_does_not_replace_older_comparison_with_current_report(self):
        earlier = "0001321655-25-000012"
        recent = self.responses[SUBMISSIONS]["filings"]["recent"]
        for column, value in (("accessionNumber", earlier), ("form", "10-K"),
                              ("filingDate", "2025-02-01"), ("primaryDocument", "earlier.htm")):
            recent[column].append(value)
        tags = self.responses[FACTS]["facts"]["us-gaap"]
        revenue = tags["RevenueFromContractWithCustomerExcludingAssessedTax"]["units"]["USD"]
        for start, end, value in [("2024-01-01", "2024-12-31", 800), ("2023-01-01", "2023-12-31", 780)]:
            revenue.append({"start": start, "end": end, "val": value, "form": "10-K", "accn": earlier, "filed": "2025-02-01"})
        route = f"{LISTING_REPORT_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&accession="
        self.assertEqual(request(self.owner, route + earlier, headers=[])[0], 401)
        self.assertEqual(request(self.owner, route + "other")[0], 400)
        self.assertEqual(request(self.owner, route + "0001321655-26-000002")[0], 404)
        status, item, _ = request(self.owner, route + earlier)
        self.assertEqual((status, item["schema_version"], item["status"]), (200, "sec-listing-report-v1", "available"))
        self.assertEqual(item["filing"]["accession"], earlier)
        pair = item["comparison"]
        self.assertEqual((pair["accession"], pair["period_end"], pair["previous_end"]), (earlier, "2024-12-31", "2023-12-31"))
        self.assertEqual((pair["metrics"][0]["current"], pair["metrics"][0]["previous"]), ("800", "780"))
        self.assertTrue(pair["filing_url"].endswith(f"/{earlier}-index.html"))
        self.assertTrue(item["filing"]["document_url"].endswith("/earlier.htm"))
        # An unrelated attachment can be in the same accession folder. Never publish its figures as the statement.
        sibling_source = item["filing"]["document_url"].replace("/earlier.htm", "/exhibit.htm")
        with patch.object(self.listings, "_reported_financial_fields", return_value={
            "financials_retrieved_at": NOW, "reported_changes": {"annual": {**pair, "filing_url": sibling_source}},
        }):
            status, mismatched, _ = request(self.owner, route + earlier)
            self.assertEqual((status, mismatched["status"], mismatched["comparison"]), (200, "no_comparable_period", None))
        status, later, _ = request(self.owner, route + FILING_ID)
        self.assertEqual((status, later["status"], later["comparison"]), (200, "no_comparable_period", None))

    def test_exact_report_acquires_management_before_any_watch_and_reuses_the_receipt(self):
        note = "Total revenue increased in the fiscal year due to demand for annual subscriptions and hosting."
        lines = ["Item 7. Management's Discussion and Analysis",
                 note, *(["The filed discussion continues with the issuer's full annual context."] * 36),
                 "Item 8. Financial Statements"]
        html = ("<html><body><p>" + "</p><p>".join(lines) + "</p></body></html>").encode()
        transport = Mock(side_effect=lambda req, **bounds: FetchResponse(200, html, req.full_url))
        throttle = Mock()
        documents = DocumentClient("Authored Fixture contact@invalid.invalid", throttle=throttle, fetcher=transport, now=lambda: self.now)
        self.owner.listings = self.new_service(report_documents=documents)
        route = f"{LISTING_REPORT_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&accession="
        self.assertEqual(request(self.owner, route + FILING_ID, headers=[])[0], 401)
        self.assertEqual(request(self.owner, route + "0001321655-26-000002")[0], 404)
        transport.assert_not_called()
        status, report, _ = request(self.owner, route + FILING_ID)
        self.assertEqual((status, report["status"]), (200, "no_comparable_period"))
        self.assertEqual(report["management_context"]["notes"][0]["text"], note)
        self.assertEqual(report["management_context"]["filing"], report["filing"])
        self.assertEqual(transport.call_args.args[0].full_url, report["filing"]["document_url"])
        self.assertIsNotNone(throttle.wait.call_args.kwargs["deadline"])
        self.assertEqual(request(self.owner, route + FILING_ID)[1], report)
        self.assertEqual(request(self.owner, route.replace("PLTR", "OTHER") + FILING_ID)[0], 404)
        transport.assert_called_once()

    def test_an_unreadable_original_leaves_comparison_and_does_not_refetch_on_reopen(self):
        documents = Mock()
        documents._acquire.side_effect = DocumentError("SEC unavailable")
        self.owner.listings = self.new_service(report_documents=documents)
        route = f"{LISTING_REPORT_ROUTE}?symbol=PLTR&cik={CIK}&exchange=Nasdaq&accession={FILING_ID}"
        for _ in range(2):
            status, report, _ = request(self.owner, route)
            self.assertEqual((status, report["status"], report["filing"]["accession"]), (200, "no_comparable_period", FILING_ID))
            self.assertNotIn("management_context", report)
        documents._acquire.assert_called_once()

    def test_extended_listing_history_is_negotiated_and_keeps_the_short_shape(self):
        quarterly_ranges = (("01-01", "03-31", "05-01"), ("04-01", "06-30", "08-01"), ("07-01", "09-30", "11-01"))
        rows = [{"start": f"{year}-01-01", "end": f"{year}-12-31", "filed": f"{year + 1}-02-01",
                 "accn": f"0001321655-{(year + 1) % 100:02d}-000004", "form": "10-K", "val": 1000 + year}
                for year in range(2012, 2026)]
        for year in range(2012, 2027):
            for quarter, (start, end, filed) in enumerate(quarterly_ranges, 1):
                rows.append({"start": f"{year}-{start}", "end": f"{year}-{end}", "filed": f"{year}-{filed}",
                             "accn": f"0001321655-{year % 100:02d}-00000{quarter}", "form": "10-Q", "val": year * quarter})
        tags = self.responses[FACTS]["facts"]["us-gaap"]
        tags["RevenueFromContractWithCustomerExcludingAssessedTax"]["units"]["USD"] = rows
        recent = request(self.owner, DETAIL)[1]
        self.assertNotIn("financials_depth", recent)
        self.assertEqual((len(recent["annual_metrics"][0]["points"]), len(recent["quarterly_metrics"][0]["points"])), (5, 12))
        status, extended, _ = request(self.owner, DETAIL, headers=["Authorization: Bearer " + TOKEN, "Kea-Listing-History: 2"])
        self.assertEqual(status, 200)
        self.assertEqual(extended["financials_depth"], "extended")
        self.assertEqual((len(extended["annual_metrics"][0]["points"]), len(extended["quarterly_metrics"][0]["points"])), (10, 40))
        self.assertEqual(extended["quarterly_metrics"][0]["points"][:12], recent["quarterly_metrics"][0]["points"])

    def test_reporting_currency_is_preserved_and_ambiguous_currency_is_withheld(self):
        tags = self.responses[FACTS]["facts"]["us-gaap"]
        units = tags["RevenueFromContractWithCustomerExcludingAssessedTax"]["units"]
        units["EUR"] = units.pop("USD")
        tags["EarningsPerShareDiluted"]["units"]["EUR/shares"] = tags["EarningsPerShareDiluted"]["units"].pop("USD/shares")
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Listing-Currency: 2"]
        self.assertEqual(request(self.owner, DETAIL)[1]["annual_metrics"], [])
        result = request(self.owner, DETAIL, headers=headers)[1]
        self.assertEqual([row["unit"] for row in result["annual_metrics"]], ["EUR", "EUR/shares"])
        self.assertEqual([row["unit"] for row in result["quarterly_metrics"]], ["EUR"])
        units["USD"] = units["EUR"]
        self.assertEqual(request(self.owner, DETAIL, headers=headers)[1]["annual_metrics"], [])

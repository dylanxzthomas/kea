"""Offline SEC Company Facts projection and private routing tests."""
from decimal import Decimal
from hashlib import sha256
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

from backend.financial_history import (
    SUPPLEMENTAL_METRICS, FinancialHistoryBusy, FinancialHistoryUnavailable, OwnerFinancialHistory, _metric_history, _projection, _verified_bytes,
)
from backend.nvda_annual_cash_flow import NVDA_FY2026_URL
from backend.owner_api import OwnerResearchService
from backend.research_api import (
    CACHE_TTL_SECONDS, MAX_COMPANY_FACTS_BYTES, ResearchError, SECClient, SECNotFound, company_facts_url,
)
from tests.test_owner_api import TOKEN, request
from tests.test_nvda_annual_cash_flow import filing as nvda_filing, totals as nvda_totals
from tests.test_tsm_annual_cash_flow import (
    FILING, RETRIEVED, REVENUE as TSM_REVENUE, fact as tsm_fact, response as tsm_filing, totals as tsm_totals,
)


NVDA = "0001045810"
TSM = "0001046179"
NOW = "2026-11-22T12:00:00Z"
TARGET = "/owner/v1/financials?symbol=NVDA"
REVENUE = "RevenueFromContractWithCustomerExcludingAssessedTax"


def fact(value, *, start="2025-01-01", end="2025-12-31", filed="2026-02-01", form="10-K", suffix="000001"):
    return {"val": value, "start": start, "end": end, "filed": filed,
            "form": form, "accn": "0001045810-26-" + suffix,
            # A comparison reported later can assign this observation the filing's FY label.
            "fy": 2026, "fp": "FY", "frame": "CY2025"}


def payload(cik=NVDA, *, us_gaap=None, ifrs=None):
    return json.dumps({"cik": int(cik), "facts": {
        "us-gaap": us_gaap or {}, "ifrs-full": ifrs or {},
    }}).encode()


class FinancialHistoryTests(unittest.TestCase):
    def test_kla_chart_uses_one_share_basis_without_hiding_older_original_reports(self):
        cik = "0000319201"
        eps = next(metric for metric in SUPPLEMENTAL_METRICS if metric.identifier == "diluted_eps")
        prior_accession = cik + "-26-000010"
        originals = [
            {"val": Decimal("9.12"), "start": "2026-01-01", "end": "2026-03-31", "filed": "2026-04-30", "form": "10-Q", "accn": prior_accession},
            {"val": Decimal("1.18"), "start": "2026-07-01", "end": "2026-09-30", "filed": "2026-10-29", "form": "10-Q", "accn": cik + "-26-000034"},
            {"val": Decimal("0.85"), "start": "2025-07-01", "end": "2025-09-30", "filed": "2026-10-29", "form": "10-Q", "accn": cik + "-26-000034"},
        ]
        source = {"us-gaap": {"EarningsPerShareDiluted": {"units": {"USD/shares": originals}}}}
        for when, expected in (("2026-05-01", ["9.12"]), ("2026-11-24", ["1.18", "0.85"])):
            chart = _metric_history(eps, source, cik, when)
            self.assertEqual([point["value"] for point in chart["quarterly"]], expected)
        earlier = _metric_history(eps, source, cik, "2026-11-24", accession=prior_accession)
        self.assertEqual([point["value"] for point in earlier["quarterly"]], ["9.12"])

    def test_nvda_cash_generation_is_issuer_only_and_survives_cache_reopen(self):
        raw = nvda_filing(*nvda_totals()).body
        public_facts = Mock(spec=SECClient)
        public_facts.monotonic = lambda: 1
        public_facts.company_facts.side_effect = lambda cik, **_: payload(cik, us_gaap={
            REVENUE: {"units": {"USD": [fact(100)]}},
        })
        with TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            history = OwnerFinancialHistory(public_facts, receipt_dir=root, now=lambda: NOW)
            baseline = history.history("NVDA")
            with self.assertRaises(FinancialHistoryUnavailable):
                history.import_nvda_annual_cash_generation(raw, source_url=NVDA_FY2026_URL, retrieved_at=NOW, raw_sha256="0" * 64)
            adopted = history.import_nvda_annual_cash_generation(raw, source_url=NVDA_FY2026_URL,
                                                                 retrieved_at=NOW, raw_sha256=sha256(raw).hexdigest())
            adopted[0]["values"].clear()
            restored = OwnerFinancialHistory(public_facts, receipt_dir=root, now=lambda: NOW)
            service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=restored)
            for tail in ("", "&history=extended"):
                status, record, _ = request(service, TARGET + tail)
                self.assertEqual(status, 200)
                self.assertEqual(record["metrics"], baseline["metrics"])
                report, = record["issuer_free_cash_flow"]
                self.assertEqual(report["values"]["financed_asset_principal"], "5000000")
                self.assertEqual(report["source_url"], NVDA_FY2026_URL)
            self.assertNotIn("issuer_free_cash_flow", restored.history("AAPL"))
            self.assertEqual(public_facts.company_facts.call_count, 2)

    def test_tsm_primary_filing_receipt_is_isolated_and_restored_by_the_private_route(self):
        raw = tsm_filing(*tsm_totals(), tsm_fact(TSM_REVENUE, "10.875")).body
        url = FILING.document_url(FILING.primary_filename)
        received = "2026-11-23T11:37:00Z"
        annual = fact(100, form="20-F")
        public_facts = payload(TSM, ifrs={"Revenue": {"units": {"TWD": [annual]}}})
        with TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            client = Mock(spec=SECClient)
            client.monotonic = lambda: 1
            client.company_facts.return_value = public_facts
            history = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: received)
            baseline = history.history("TSM")
            with self.assertRaises(FinancialHistoryUnavailable):
                history.import_tsm_annual_cash_flow(raw, source_url=url, retrieved_at=RETRIEVED, raw_sha256="0" * 64)
            with self.assertRaises(FinancialHistoryUnavailable):
                history.import_tsm_annual_cash_flow(raw, source_url=FILING.index_url, retrieved_at=RETRIEVED,
                                                   raw_sha256=sha256(raw).hexdigest())
            reports = history.import_tsm_annual_cash_flow(raw, source_url=url, retrieved_at=RETRIEVED,
                                                         raw_sha256=sha256(raw).hexdigest())
            self.assertEqual(reports[0]["retrieved_at"], RETRIEVED)
            self.assertEqual(reports[0]["values"]["operating"], "2074800000")
            reports[0]["values"].clear()
            restored = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: received)
            retained = restored.retained_tsm_annual()
            self.assertEqual(retained["source_sha256"], sha256(raw).hexdigest())
            self.assertEqual(retained["reports"][0]["values"]["operating"], "2074800000")
            service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=restored)
            for search in ("symbol=TSM", "symbol=TSM&history=extended"):
                status, record, _ = request(service, f"/owner/v1/financials?{search}")
                self.assertEqual(status, 200)
                self.assertEqual(record["metrics"], baseline["metrics"])
                self.assertEqual(record["retrieved_at"], received)
                self.assertEqual(record["filed_cash_flow_statements"][0]["document_url"], url)
                self.assertEqual(record["filed_cash_flow_statements"][0]["values"]["operating"], "2074800000")
                self.assertEqual(record["filed_cash_flow_statements"][0]["annual_revenue"], "10875000")
            self.assertEqual(client.company_facts.call_count, 1)
            receipt = root / "tsm-annual-cash-flow.receipt"
            receipt.chmod(0o600)
            with receipt.open("ab") as stream:
                stream.write(b"changed")
            receipt.chmod(0o400)
            self.assertEqual(restored.history("TSM"), baseline)

    def test_balance_sheets_anchor_instants_to_current_form_and_date(self):
        annual = fact(100)
        quarter = fact(36, start="2026-01-01", end="2026-03-31", form="10-Q", filed="2026-05-03", suffix="000002")

        def instant(row, value, **changes):
            return {key: val for key, val in (row | {"val": value} | changes).items() if key != "start"}

        wrong = instant(quarter, 77, end="2025-12-31")
        raw = payload(us_gaap={
            REVENUE: {"units": {"USD": [annual, quarter]}},
            "Assets": {"units": {"USD": [instant(annual, 300), instant(quarter, 350), wrong, quarter],
                                 "TWD": [instant(quarter, 756)]}},
            "Liabilities": {"units": {"USD": [instant(annual, 100), instant(quarter, 120), instant(quarter, 119)]}},
            "StockholdersEquity": {"units": {"USD": [instant(annual, -54)]}},
            "CashAndCashEquivalentsAtCarryingValue": {"units": {"USD": [instant(quarter, 0)]}},
        })
        result = _projection(NVDA, raw, NOW)["balance_sheets"]
        self.assertEqual(len(result["annual"]), 1)
        self.assertEqual(len(result["quarterly"]), 1)
        year, q = result["annual"][0], result["quarterly"][0]
        self.assertEqual(year["values"], {"assets": "300", "liabilities": "100", "parent_equity": "-54"})
        self.assertEqual(q["values"], {"assets": "350", "cash": "0"})
        self.assertEqual((q["as_of"], q["form"], q["accession"]), ("2026-03-31", "10-Q", quarter["accn"]))
        self.assertTrue(q["filing_url"].endswith(quarter["accn"] + "-index.html"))
        stale_anchor = payload(us_gaap={REVENUE: {"units": {"USD": [quarter]}},
                                        "Assets": {"units": {"USD": [instant(quarter, 100), instant(quarter, 200, end="2026-04-01")]}}})
        self.assertNotIn("balance_sheets", _projection(NVDA, stale_anchor, NOW))

    def test_cash_flows_keep_current_filing_interval_unit_and_signed_totals(self):
        annual = fact(100)
        quarter = fact(60, start="2026-04-01", end="2026-06-30", form="10-Q", filed="2026-08-03", suffix="000002")
        year_to_date = quarter | {"start": "2026-01-01"}
        old_comparison = year_to_date | {"start": "2025-01-01", "end": "2025-06-30"}
        raw = payload(us_gaap={
            REVENUE: {"units": {"USD": [annual, quarter]}},
            "NetCashProvidedByUsedInOperatingActivities": {"units": {"USD": [annual | {"val": 118},
                quarter | {"val": 40}, year_to_date | {"val": 66}, old_comparison | {"val": 999}]}},
            "NetCashProvidedByUsedInInvestingActivities": {"units": {"USD": [year_to_date | {"val": -22}],
                                                                        "TWD": [year_to_date | {"val": 999}]}},
            "NetCashProvidedByUsedInFinancingActivities": {"units": {"USD": [year_to_date | {"val": -9},
                                                                          year_to_date | {"val": -10}]}},
            "PaymentsToAcquirePropertyPlantAndEquipment": {"units": {"USD": [annual | {"val": 10},
                                                                            quarter | {"val": 2}]}},
            "PaymentsOfDividends": {"units": {"USD": [year_to_date | {"val": 4}]}},
            "PaymentsForRepurchaseOfCommonStock": {"units": {"USD": [year_to_date | {"val": -4}]}},
        })
        history = _projection(NVDA, raw, NOW)["cash_flow_statements"]
        self.assertEqual(history["annual"][0]["values"], {"operating": "118", "capital_expenditure": "10"})
        self.assertEqual(len(history["quarterly"]), 1)
        interim = history["quarterly"][0]
        self.assertEqual((interim["period_start"], interim["period_end"], interim["unit"], interim["accounting_basis"]),
                         ("2026-01-01", "2026-06-30", "USD", "US GAAP"))
        self.assertEqual(interim["values"], {"operating": "66", "investing": "-22", "dividends_paid": "4"})
        self.assertTrue(interim["filing_url"].endswith(quarter["accn"] + "-index.html"))

    def test_ifrs_cash_flow_uses_presentation_currency_and_standard_tags(self):
        annual = fact(100, form="20-F")
        raw = payload(TSM, ifrs={
            "Revenue": {"units": {"TWD": [annual]}},
            "CashFlowsFromUsedInOperatingActivities": {"units": {"TWD": [annual | {"val": 76}]}},
            "CashFlowsFromUsedInInvestingActivities": {"units": {"TWD": [annual | {"val": -34}], "USD": [annual]}},
            "CashFlowsFromUsedInFinancingActivities": {"units": {"TWD": [annual | {"val": -10}]}},
        })
        statement = _projection(TSM, raw, NOW)["cash_flow_statements"]["annual"][0]
        self.assertEqual(statement["unit"], "TWD")
        self.assertEqual(statement["accounting_basis"], "IFRS")
        self.assertEqual(statement["values"], {"operating": "76", "investing": "-34", "financing": "-10"})

    def test_supplemental_financials_keep_per_share_units_and_source(self):
        raw = payload(us_gaap={
            REVENUE: {"units": {"USD": [fact(100)]}},
            "GrossProfit": {"units": {"USD": [fact(70)]}},
            "EarningsPerShareDiluted": {"units": {"USD/shares": [fact(2.35)], "USD": [fact(999)]}},
            "CommonStockDividendsPerShareDeclared": {"units": {"USD": [fact(999)]}},
        })
        result = _projection(NVDA, raw, NOW)
        gross_profit, eps = result["supplemental_metrics"]
        self.assertEqual((gross_profit["id"], gross_profit["unit"]), ("gross_profit", "USD"))
        self.assertEqual((eps["id"], eps["unit"]), ("diluted_eps", "USD/shares"))
        self.assertEqual(eps["annual"][0]["value"], "2.35")
        self.assertEqual(eps["annual"][0]["filing_url"], gross_profit["annual"][0]["filing_url"])
        self.assertEqual(len(result["metrics"]), 4)

    def test_keeps_latest_exact_original_filing_per_reported_period(self):
        raw = payload(us_gaap={REVENUE: {"units": {"USD": [
            fact(101),
            fact(112.125, filed="2026-02-10", form="10-K/A", suffix="000002"),
            fact(210, start="2026-01-01", end="2026-03-31", filed="2026-04-01", form="10-Q"),
            fact(560, start="2026-01-01", end="2026-06-30", filed="2026-08-01", form="10-Q"),
            fact(900, start="2025-10-01", end="2025-12-31", filed="2026-02-01", form="10-K"),
            fact(1000, filed="2026-12-12"),
        ], "EUR": [fact(500)]}}})
        result = _projection(NVDA, raw, NOW)
        self.assertEqual(result["source_url"], f"https://data.sec.gov/api/xbrl/companyfacts/CIK{NVDA}.json")
        self.assertEqual(result["retrieved_at"], NOW)
        self.assertEqual(result["status"], "available")
        revenue, operating_income, net_income, cash_flow = result["metrics"]
        self.assertEqual([metric["id"] for metric in result["metrics"]],
                         ["revenue", "operating_income", "net_income", "operating_cash_flow"])
        self.assertEqual(revenue, {
            "id": "revenue", "label": "Revenue", "status": "available", "accounting_basis": "US GAAP",
            "taxonomy": "us-gaap", "concept": REVENUE, "unit": "USD",
            "annual": [{
                "value": "112.125", "period_start": "2025-01-01", "period_end": "2025-12-31",
                "form": "10-K/A", "filed_at": "2026-02-10", "accession": "0001045810-26-000002",
                "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000002/0001045810-26-000002-index.html",
            }],
            "quarterly": [{
                "value": "210", "period_start": "2026-01-01", "period_end": "2026-03-31",
                "form": "10-Q", "filed_at": "2026-04-01", "accession": "0001045810-26-000001",
                "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000001/0001045810-26-000001-index.html",
            }],
        })
        for metric in (operating_income, net_income, cash_flow):
            self.assertEqual(metric["status"], "unavailable")
            self.assertIsNone(metric["unit"])
            self.assertEqual((metric["annual"], metric["quarterly"]), ([], []))

    def test_excludes_conflicts_and_never_splices_legacy_concepts_or_currencies(self):
        raw = payload(TSM, ifrs={
            "Revenue": {"units": {"TWD": [
                fact(1_550_000),
                fact(1_300_000, start="2024-01-01", end="2024-12-31", filed="2025-03-01", form="20-F"),
                fact(1_250_000, start="2024-01-01", end="2024-12-31", filed="2025-03-01", form="20-F", suffix="000002"),
                fact(1_150_000, start="2023-01-01", end="2023-12-31", filed="2024-03-01", form="20-F"),
            ], "USD": [fact(100_000)]}}
        }, us_gaap={REVENUE: {"units": {"TWD": [fact(615, start="2022-01-01", end="2022-12-31")]}}})
        result = _projection(TSM, raw, NOW)
        revenue = result["metrics"][0]
        self.assertEqual((revenue["accounting_basis"], revenue["concept"], revenue["unit"]),
                         ("IFRS", "Revenue", "TWD"))
        self.assertEqual([point["value"] for point in revenue["annual"]], ["1550000", "1150000"])
        self.assertEqual(revenue["quarterly"], [])

    def test_bounds_each_series_and_rejects_bad_fact_metadata(self):
        rows = [fact(year, start=f"{year}-01-01", end=f"{year}-12-31", filed=f"{year + 1}-02-01")
                for year in range(2010, 2026)]
        rows.extend([
            {**fact(800), "accn": "../untrusted"},
            {**fact("900"), "filed": "2026-02-20"},
            {**fact(True), "filed": "2026-02-21"},
        ])
        result = _projection(NVDA, payload(us_gaap={REVENUE: {"units": {"USD": rows}}}), NOW)
        self.assertEqual([item["value"] for item in result["metrics"][0]["annual"]],
                         ["2025", "2024", "2023", "2022", "2021"])

    @patch("backend.financial_history.utc_now", return_value=NOW)
    def test_real_client_receives_bounded_request_and_sec_aliases_share_a_cache(self, _now):
        clock = [20.0]
        raw = payload("0001652044", us_gaap={REVENUE: {"units": {"USD": [fact(0)]}}})
        fetcher = Mock(return_value=raw)
        client = SECClient("Authored Test Operator operator@sample.org", fetcher=fetcher, monotonic=lambda: clock[0])
        history = OwnerFinancialHistory(client)
        goog = history.history("GOOG")
        self.assertEqual(goog["metrics"][0]["annual"][0]["value"], "0")
        goog["metrics"].clear()
        googl = history.history("GOOGL")
        self.assertEqual(googl["symbol"], "GOOGL")
        self.assertEqual(googl["retrieved_at"], NOW)
        self.assertEqual(len(googl["metrics"]), 4)
        fetcher.assert_called_once_with("https://data.sec.gov/api/xbrl/companyfacts/CIK0001652044.json",
                                       deadline=32.0, maximum_bytes=MAX_COMPANY_FACTS_BYTES)
        clock[0] += CACHE_TTL_SECONDS
        history.history("GOOG")
        self.assertEqual(fetcher.call_count, 2)

    def test_extended_annual_quarterly_windows_share_one_retained_acquisition(self):
        annual = [fact(year, start=f"{year}-01-01", end=f"{year}-12-31", filed=f"{year+1}-02-01",
                       suffix=f"{year:06}") for year in range(2012, 2026)]
        quarter = [fact(100 + number, start=f"{year}-{start}", end=f"{year}-{end}", filed=f"{year}-{filed}",
                        suffix=f"{year}{number:02}", form="10-Q")
                   for year in range(2011, 2026)
                   for number, (start, end, filed) in enumerate([("01-01", "03-31", "05-01"),
                                                                  ("04-01", "06-30", "08-01"),
                                                                  ("07-01", "09-30", "11-01")], start=1)]
        amounts = annual + quarter
        raw = payload(us_gaap={REVENUE: {"units": {"USD": amounts}},
                               "GrossProfit": {"units": {"USD": amounts}},
                               "NetCashProvidedByUsedInOperatingActivities": {"units": {"USD": amounts}},
                               "Assets": {"units": {"USD": [{k: v for k, v in r.items() if k != "start"} for r in amounts]}}})
        fetch = Mock(return_value=raw)
        client = SECClient("Test Operator operator@sample.org", fetcher=fetch)
        with TemporaryDirectory() as scratch:
            def service():
                provider = OwnerFinancialHistory(client, receipt_dir=Path(scratch).resolve(), now=lambda: NOW)
                return OwnerResearchService(Mock(), owner_inspection=True, financial_history=provider)
            live = service()
            short_status, brief, _ = request(live, TARGET)
            long_status, extended, _ = request(live, TARGET + "&history=extended")
            deep_headers = ["Authorization: Bearer " + TOKEN, "Kea-Financial-History: 2"]
            deep_status, deep, _ = request(live, TARGET + "&history=extended", headers=deep_headers)
            self.assertEqual((short_status, long_status, deep_status), (200, 200, 200))
            self.assertEqual(set(brief), set(extended))
            self.assertEqual(set(extended), set(deep))
            windows = [(brief["metrics"][0], extended["metrics"][0], deep["metrics"][0]),
                       (brief["supplemental_metrics"][0], extended["supplemental_metrics"][0], deep["supplemental_metrics"][0]),
                       (brief["balance_sheets"], extended["balance_sheets"], deep["balance_sheets"]),
                       (brief["cash_flow_statements"], extended["cash_flow_statements"], deep["cash_flow_statements"])]
            for short, full, archival in windows:
                self.assertEqual((len(full["annual"]), len(full["quarterly"])), (10, 20))
                self.assertEqual(short["annual"], full["annual"][:5])
                self.assertEqual(short["quarterly"], full["quarterly"][:8])
                self.assertEqual(archival["annual"], full["annual"])
                self.assertEqual(len(archival["quarterly"]), 40)
                self.assertEqual(archival["quarterly"][:20], full["quarterly"])
            self.assertEqual(request(service(), TARGET + "&history=extended")[:2], (200, extended))
            self.assertEqual(request(live, TARGET, headers=deep_headers)[:2], (200, brief))
            self.assertEqual(fetch.call_count, 1)
            for history in ("", "long", "extended&history=extended"):
                self.assertEqual(request(live, TARGET + "&history=" + history)[0], 400)

    @patch("backend.financial_history.utc_now", return_value=NOW)
    def test_distinguishes_no_coverage_from_bad_provider_response_and_busy(self, _now):
        client = Mock()
        client.monotonic.return_value = 20.0
        history = OwnerFinancialHistory(client)
        service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=history)
        client.company_facts.side_effect = SECNotFound()
        status, body, _ = request(service, TARGET)
        self.assertEqual(status, 200)
        self.assertEqual(set(body), {"schema_version", "cik", "symbol", "status", "source_url", "retrieved_at", "metrics"})
        self.assertEqual((body["schema_version"], body["status"], body["retrieved_at"], body["symbol"]),
                         ("financial-history-v1", "unavailable", None, "NVDA"))
        self.assertTrue(all(row["status"] == "unavailable" for row in body["metrics"]))
        client.company_facts.side_effect = None
        client.company_facts.return_value = payload(NVDA)
        status, body, _ = request(service, "/owner/v1/financials?symbol=AAPL")
        self.assertEqual((status, body), (503, {"error": "SEC financial history is temporarily unavailable."}))
        client.company_facts.return_value = payload("0000320193")
        status, body, _ = request(service, "/owner/v1/financials?symbol=AAPL")
        self.assertEqual((status, body["status"], body["retrieved_at"]), (200, "unavailable", NOW))
        with patch.object(history, "history", side_effect=FinancialHistoryBusy):
            status, _, headers = request(service, TARGET)
        self.assertEqual(status, 503)
        self.assertIn(b"Retry-After: 1", headers)

    def test_gate_rejects_unauthorized_or_noncanonical_route_before_source_reads(self):
        client = Mock()
        service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=OwnerFinancialHistory(client))
        self.assertEqual(request(service, TARGET, headers=[])[0], 401)
        for query in ("", "?symbol=nvda", "?symbol=UNKNOWN", "?symbol=NVDA&symbol=AAPL", "?symbol=NVDA&x=1"):
            self.assertEqual(request(service, "/owner/v1/financials" + query)[0], 400)
        self.assertEqual(request(service, TARGET, method="POST")[0], 405)
        client.company_facts.assert_not_called()
        self.assertEqual(request(OwnerResearchService(Mock(), owner_inspection=True), TARGET)[0], 503)


class FinancialReceiptTests(unittest.TestCase):
    def setUp(self):
        self.scratch = TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.directory = Path(self.scratch.name).resolve()
        self.clock = 25.0
        self.utc = NOW
        self.raw = payload(us_gaap={REVENUE: {"units": {"USD": [fact(123)]}}})
        self.fetcher = Mock(return_value=self.raw)
        self.client = SECClient("Authored Test Operator operator@sample.org",
                                fetcher=self.fetcher, monotonic=lambda: self.clock)

    def start(self):
        return OwnerFinancialHistory(self.client, receipt_dir=self.directory, now=lambda: self.utc)

    def install(self, raw=None, **overrides):
        raw = self.raw if raw is None else raw
        fields = {"source_url": company_facts_url(NVDA), "retrieved_at": NOW, "raw_sha256": sha256(raw).hexdigest()}
        return self.start().import_verified("NVDA", raw, **(fields | overrides))

    @property
    def path(self):
        return self.directory / f"company-facts-{NVDA}.receipt"

    def test_background_refresh_and_cold_restart_preserve_original_retrieval(self):
        first = self.start().prewarm("NVDA")
        self.fetcher.assert_called_once_with(company_facts_url(NVDA), deadline=115.0,
                                           maximum_bytes=MAX_COMPANY_FACTS_BYTES)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o400)
        self.utc = "2026-11-23T12:00:00Z"
        self.fetcher.side_effect = ResearchError()
        cold = self.start()
        service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=cold)
        self.assertEqual(request(service, TARGET)[:2], (200, first))
        self.clock += CACHE_TTL_SECONDS
        self.assertEqual(cold.history("NVDA"), first)
        self.assertEqual(self.fetcher.call_count, 1)
        with self.assertRaises(FinancialHistoryUnavailable):
            cold.prewarm("NVDA")
        self.assertEqual(cold.history("NVDA")["retrieved_at"], NOW)
        self.assertEqual(self.fetcher.call_count, 2)

    def test_foreground_cold_acquisition_keeps_twelve_second_bound(self):
        first = self.start().history("NVDA")
        self.fetcher.assert_called_once_with(company_facts_url(NVDA), deadline=37.0,
                                           maximum_bytes=MAX_COMPANY_FACTS_BYTES)
        self.assertEqual(self.start().history("NVDA"), first)
        self.assertEqual(self.fetcher.call_count, 1)

    def test_operator_import_rejects_unverified_bytes_and_foreign_receipts(self):
        for changes in (
            {"source_url": company_facts_url("0000320193")},
            {"retrieved_at": "2026-11-22T12:00:01Z"},
            {"retrieved_at": "2026-13-22T12:00:00Z"},
            {"raw_sha256": "0" * 64},
            {"raw": payload("0000320193", us_gaap={REVENUE: {"units": {"USD": [fact(999)]}}})},
        ):
            with self.subTest(changes=changes.keys()), self.assertRaises(FinancialHistoryUnavailable):
                self.install(**changes)
            self.assertFalse(self.path.exists())
        self.install()
        apple = self.directory / "company-facts-0000320193.receipt"
        apple.write_bytes(self.path.read_bytes())
        apple.chmod(0o400)
        self.fetcher.side_effect = ResearchError()
        with self.assertRaises(FinancialHistoryUnavailable):
            self.start().history("AAPL")
        self.assertEqual(self.start().history("NVDA")["metrics"][0]["annual"][0]["value"], "123")

    def test_corrupt_or_public_receipts_cannot_restore_financial_figures(self):
        self.install()
        original = self.path.read_bytes()
        self.fetcher.side_effect = ResearchError()
        for stored, mode in (
            (original.replace(b"123", b"456"), 0o400),
            (original.replace(NOW.encode(), b"2026-11-21T12:00:00Z"), 0o400),
            (original, 0o444),
        ):
            self.path.chmod(0o600)
            self.path.write_bytes(stored)
            self.path.chmod(mode)
            with self.assertRaises(FinancialHistoryUnavailable):
                self.start().history("NVDA")

    def test_older_import_never_replaces_a_newer_verifiable_snapshot(self):
        first = self.install()
        older_bytes = payload(us_gaap={REVENUE: {"units": {"USD": [fact(999)]}}})
        result = self.install(older_bytes, retrieved_at="2026-11-21T12:00:00Z")
        self.assertEqual(result, first)
        self.assertEqual(self.start().history("NVDA"), first)
        self.fetcher.assert_not_called()

    def test_unchanged_receipt_skips_verification_after_memory_ttl(self):
        first = self.install()
        cold = self.start()
        with patch("backend.financial_history._verified_bytes", wraps=_verified_bytes) as verify:
            self.assertEqual(cold.history("NVDA"), first)
            self.clock += CACHE_TTL_SECONDS
            self.assertEqual(cold.history("NVDA"), first)
            verify.assert_called_once()
        self.fetcher.assert_not_called()

    def test_atomic_replacement_is_reverified_after_memory_ttl(self):
        self.install()
        owner = self.start()
        original = owner.history("NVDA")
        original_inode = self.path.stat().st_ino
        self.utc = "2026-11-22T12:00:01Z"
        updated = self.install(self.raw.replace(b"123", b"503"), retrieved_at=self.utc)
        self.assertNotEqual(self.path.stat().st_ino, original_inode)
        self.assertNotEqual(updated, original)

        with patch("backend.financial_history._verified_bytes", wraps=_verified_bytes) as verify:
            self.clock += CACHE_TTL_SECONDS
            self.assertEqual(owner.history("NVDA"), updated)
            self.clock += CACHE_TTL_SECONDS
            self.assertEqual(owner.history("NVDA"), updated)
            verify.assert_called_once()
        self.fetcher.assert_not_called()

    def test_changed_bytes_with_restored_mtime_still_fail_checksum(self):
        self.install()
        reader = self.start()._receipts
        self.assertIsNotNone(reader.read(NVDA, self.utc))
        initial = self.path.stat()
        original = self.path.read_bytes()
        self.path.chmod(0o600)
        self.path.write_bytes(original.replace(b"123", b"503"))
        self.path.chmod(0o400)
        os.utime(self.path, ns=(initial.st_atime_ns, initial.st_mtime_ns))
        changed = self.path.stat()
        self.assertEqual((initial.st_ino, initial.st_mtime_ns, initial.st_size),
                         (changed.st_ino, changed.st_mtime_ns, changed.st_size))
        with patch("backend.financial_history._verified_bytes", wraps=_verified_bytes) as verify:
            self.assertIsNone(reader.read(NVDA, self.utc))
            verify.assert_called_once()

    def test_memo_hit_still_requires_private_single_link_and_valid_clock(self):
        self.install()
        reader = self.start()._receipts
        self.assertIsNotNone(reader.read(NVDA, self.utc))
        with patch("backend.financial_history._verified_bytes", wraps=_verified_bytes) as verify:
            self.assertIsNone(reader.read(NVDA, "2026-11-22T11:59:59Z"))
            hardlink = self.directory / "linked.receipt"
            os.link(self.path, hardlink)
            self.assertIsNone(reader.read(NVDA, self.utc))
            hardlink.unlink()
            self.path.chmod(0o444)
            self.assertIsNone(reader.read(NVDA, self.utc))
            self.path.chmod(0o400)
            self.path.rename(hardlink)
            self.path.symlink_to(hardlink.name)
            self.assertIsNone(reader.read(NVDA, self.utc))
            verify.assert_not_called()

"""Authored archive tests, including data gaps and exact SEC identity."""

import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock

from backend.market_history import MarketHistory
from backend.owner_api import OwnerResearchService
from backend.owner_industry import SCREEN_INDUSTRIES_ROUTE, SECIndustryIndex
from backend.owner_listings import LISTINGS_SOURCE, OwnerSECListings
from backend.owner_stock_screen import STOCK_SCREEN_ROUTE, read_reported_screen
from backend.research_api import SECClient
from tests.test_financial_history import REVENUE, payload
from tests.test_owner_api import TOKEN, request


NOW = "2026-11-23T15:00:00Z"
PLTR = "0001321655"
BRK = "0001067983"
ASML = "0000937966"
UNLISTED = "0000000009"
OPERATING_INCOME = "OperatingIncomeLoss"
CATALOG = {"fields": ["ticker", "exchange", "name", "cik"], "data": [
    ["PLTR", "Nasdaq", "Authored Palantir", int(PLTR)], ["PLTR-W", "Nasdaq", "Authored Warrant", int(PLTR)],
    ["BRK-B", "NYSE", "Authored Berkshire", int(BRK)], ["ASML", "Nasdaq", "Authored ASML", int(ASML)],
]}


def observation(cik, value, *, start="2026-07-01", end="2026-09-30", form="10-Q", filed="2026-11-03", filing="000001"):
    return {"accn": cik + "-26-" + filing, "val": value, "form": form, "filed": filed, "start": start, "end": end}


class ReportedStockScreenTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.archive = MarketHistory(self.directory / "source.sqlite3")

        def fetch(url, **_):
            self.assertEqual(url, LISTINGS_SOURCE)
            return json.dumps(CATALOG).encode()

        self.fetch = Mock(side_effect=fetch)
        sec = SECClient("Authored Fixture contact@invalid.invalid", cache_dir=self.directory, fetcher=self.fetch)
        listings = OwnerSECListings(sec, now=lambda: NOW, history_archive=self.archive)
        self.owner = OwnerResearchService(Mock(), listings=listings, owner_inspection=True)

    def _retain(self, cik, **groups):
        self.archive.index_company_facts(cik, payload(cik, **groups), retrieved_at=NOW, now=NOW)

    def _route(self, metric, period="quarterly"):
        return STOCK_SCREEN_ROUTE + f"?metric={metric}&period={period}"

    def test_uses_consolidated_revenue_for_insurer_and_bank_instead_of_component(self):
        oscar, capital_one = "0001568651", "0000927628"
        catalog = {symbol: {"symbol": symbol, "exchange": "NYSE", "name": name, "cik": cik}
                   for symbol, name, cik in [("OSCR", "Oscar Health", oscar), ("COF", "Capital One", capital_one)]}
        self._retain(oscar, us_gaap={
            REVENUE: {"units": {"USD": [observation(oscar, 6_295_000)]}},
            "Revenues": {"units": {"USD": [observation(oscar, 5_139_298_000)]}},
            OPERATING_INCOME: {"units": {"USD": [observation(oscar, 178_018_000)]}},
        })
        annual = dict(start="2025-01-01", end="2025-12-31", form="10-K", filed="2026-02-19")
        self._retain(capital_one, us_gaap={
            REVENUE: {"units": {"USD": [observation(capital_one, 8_062_000_000, **annual)]}},
            "Revenues": {"units": {"USD": [observation(capital_one, 53_434_000_000, **annual)]}},
            "NetCashProvidedByUsedInOperatingActivities": {"units": {"USD": [observation(capital_one, 26_500_000_000, **annual)]}},
            "PaymentsToAcquirePropertyPlantAndEquipment": {"units": {"USD": [observation(capital_one, 359_000_000, **annual)]}},
        })
        insurer, = read_reported_screen(self.archive, (NOW, catalog), metric="operating_margin", period="quarterly", now=NOW)["results"]
        self.assertEqual((insurer["revenue"], insurer["revenue_concept"], insurer["percent"]), ("5139298000", "Revenues", "3.463858"))
        self.assertNotIn("revenue_net_of_interest", insurer)
        bank, = read_reported_screen(self.archive, (NOW, catalog), metric="free_cash_flow_margin", period="annual", now=NOW,
                                     expanded=True)["results"]
        self.assertEqual((bank["revenue"], bank["revenue_concept"], bank["revenue_net_of_interest"]), ("53434000000", "Revenues", True))

    def test_stock_screen_keeps_the_earlier_reader_compatible_with_corrected_amounts(self):
        capital_one = {"listing": {"cik": "0000927628"}, "revenue": "53434000000", "revenue_concept": "Revenues",
                       "revenue_net_of_interest": True}
        oscar = {"listing": {"cik": "0001568651"}, "revenue": "5139298000", "revenue_concept": "Revenues"}
        sofi = {"listing": {"cik": "0001818874"}, "revenue": "1385099000", "revenue_concept": "RevenuesNetOfInterestExpense"}
        self.owner.listings.stock_screen = Mock(return_value={"results": [capital_one, oscar, sofi]})
        route = self._route("revenue_growth")
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 2"]
        status, earlier, _ = request(self.owner, route, headers=headers)
        self.assertEqual(status, 200)
        self.assertEqual([row["revenue"] for row in earlier["results"]], ["53434000000", "5139298000", "1385099000"])
        self.assertTrue(all("revenue_concept" not in row for row in earlier["results"][:2]))
        self.assertNotIn("revenue_net_of_interest", earlier["results"][0])
        self.assertEqual(earlier["results"][2], sofi)
        status, current, _ = request(self.owner, route, headers=headers + ["Kea-Revenue-Concepts: 2"])
        self.assertEqual(status, 200)
        self.assertEqual(current["results"], [capital_one, oscar, sofi])
        self.assertIs(current["results"][0]["revenue_net_of_interest"], True)

    def test_gross_and_net_margins_filter_industry_and_require_same_filing(self):
        index = SECIndustryIndex(self.archive.database)
        for cik, scope, revenue, gross, net in [(PLTR, "7372", 100, 70, -20), (BRK, "6331", 200, 90, 50),
                                              (ASML, "7372", 80, 40, 30)]:
            current = observation(cik, revenue)
            correct = cik != ASML
            profit = {**current, "accn": current["accn"] if correct else cik + "-26-000002"}
            self._retain(cik, us_gaap={REVENUE: {"units": {"USD": [current]}},
                                      "GrossProfit": {"units": {"USD": [{**profit, "val": gross}]}},
                                      "NetIncomeLoss": {"units": {"USD": [{**profit, "val": net}]}}})
            index.retain(cik, SimpleNamespace(payload={"cik": int(cik), "sic": scope, "sicDescription": f"Authored {scope}"},
                                              retrieved_at=NOW, acquisition="network"), now=NOW)
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 7"]
        gross = self._route("gross_margin")
        self.assertEqual(request(self.owner, gross)[0], 400)
        self.assertEqual(request(self.owner, self._route("operating_margin"), headers=headers)[0], 400)
        status, report, _ = request(self.owner, gross + "&industry=7372", headers=headers)
        self.assertEqual((status, report["schema_version"], report["industry_code"]), (200, "sec-reported-screen-v7", "7372"))
        row, = report["results"]
        self.assertEqual((row["revenue"], row["reported_gross_profit"], row["percent"]), ("100", "70", "70.000000"))
        self.assertEqual(row["industry_assignment"]["code"], "7372")
        net = request(self.owner, self._route("net_margin"), headers=headers)[1]
        self.assertEqual([(row["listing"]["symbol"], row["reported_net_income"], row["percent"]) for row in net["results"]],
                         [("BRK-B", "50", "25.000000"), ("PLTR", "-20", "-20.000000")])
        self.assertTrue(all("reported_gross_profit" not in row for row in net["results"]))

    def test_industry_scope_composes_with_filed_criteria_and_keeps_original_assignment(self):
        index = SECIndustryIndex(self.archive.database)
        for cik, code, checked in [(PLTR, "7372", NOW), (BRK, "6331", NOW), (ASML, "7372", "2025-11-01T16:00:00Z"),
                                   (UNLISTED, "7372", NOW)]:
            dates = observation(cik, 200), observation(cik, 100, start="2025-07-01", end="2025-09-30")
            self._retain(cik, us_gaap={REVENUE: {"units": {"USD": list(dates)}},
                                      OPERATING_INCOME: {"units": {"USD": [{**dates[0], "val": 40}]}}})
            snapshot = SimpleNamespace(payload={"cik": int(cik), "sic": code, "sicDescription": f"Authored {code}"},
                                       retrieved_at=checked, acquisition="network")
            index.retain(cik, snapshot, now=NOW)
        self.assertEqual(request(self.owner, SCREEN_INDUSTRIES_ROUTE, headers=[])[0], 401)
        self.assertEqual(request(self.owner, SCREEN_INDUSTRIES_ROUTE + "?industry=7372")[0], 400)
        status, catalog, _ = request(self.owner, SCREEN_INDUSTRIES_ROUTE)
        self.assertEqual(status, 200)
        self.assertEqual([(group["code"], group["archived_listings"]) for group in catalog["industries"]], [("6331", 1), ("7372", 1)])

        base = self._route("operating_margin") + "&industry=7372"
        criteria = "&minimum_growth=75&minimum_margin=10"
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 4"]
        for invalid in (base.replace("7372", "7a72"), base + "&industry=6331", base + "&minimum_growth=10"):
            self.assertEqual(request(self.owner, invalid, headers=headers)[0], 400)
        self.assertEqual(request(self.owner, base)[0], 400)
        status, screen, _ = request(self.owner, base + criteria, headers=headers)
        self.assertEqual(status, 200)
        self.assertEqual((screen["schema_version"], screen["industry_code"], screen["matched"]), ("sec-reported-screen-v4", "7372", 1))
        result, = screen["results"]
        self.assertEqual((result["listing"]["symbol"], result["percent"], result["revenue_growth_percent"]), ("PLTR", "20.000000", "100.000000"))
        self.assertEqual(result["industry_assignment"]["source_url"], f"https://data.sec.gov/submissions/CIK{PLTR}.json")
        self.assertEqual(request(self.owner, base.replace("7372", "9999"), headers=headers)[1]["results"], [])

    def test_liabilities_screen_joins_statement_date_and_exact_filing(self):
        for cik, liabilities in ((PLTR, 50), (BRK, 110), (ASML, 1)):
            revenue = observation(cik, 40)
            instant = {key: value for key, value in revenue.items() if key != "start"}
            liability = {**instant, "val": liabilities}
            if cik == ASML:
                liability["accn"] = cik + "-26-000002"
            self._retain(cik, us_gaap={
                REVENUE: {"units": {"USD": [revenue]}},
                "Assets": {"units": {"USD": [{**instant, "val": 100}]}},
                "Liabilities": {"units": {"USD": [liability, {**instant, "end": "2025-12-31", "val": 1}]}},
            })

        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 6"]
        route = self._route("liabilities_to_assets")
        self.assertEqual(request(self.owner, route)[0], 400)
        self.assertEqual(request(self.owner, self._route("operating_margin"), headers=headers)[0], 400)
        self.assertEqual(request(self.owner, route + "&minimum_growth=10&minimum_margin=10", headers=headers)[0], 400)
        status, body, _ = request(self.owner, route, headers=headers)
        self.assertEqual((status, body["schema_version"], body["matched"]), (200, "sec-reported-screen-v6", 2))
        readings = [(row["listing"]["symbol"], row["percent"], row["reported_liabilities"], row["reported_assets"])
                    for row in body["results"]]
        self.assertEqual(readings, [("PLTR", "50.000000", "50", "100"), ("BRK-B", "110.000000", "110", "100")])
        self.assertTrue(body["results"][0]["source_url"].endswith(f"{PLTR}-26-000001-index.html"))

    def test_exact_period_growth_with_an_archive_only_data_read(self):
        current = observation(PLTR, 180)
        prior = observation(PLTR, 120, start="2025-07-01", end="2025-09-30")
        other_filing = observation(PLTR, 10, start="2025-07-01", end="2025-09-30", filing="000002")
        cumulative = observation(PLTR, 1000, start="2026-01-01")
        self._retain(PLTR, us_gaap={REVENUE: {"units": {"USD": [current, prior, other_filing, cumulative]}}})
        self._retain(UNLISTED, us_gaap={REVENUE: {"units": {"USD": [observation(UNLISTED, 300)]}}})
        url = self._route("revenue_growth")
        self.assertEqual(request(self.owner, url, headers=[])[0], 401)
        self.assertEqual(request(self.owner, url + "&period=annual")[0], 400)
        self.assertEqual(request(self.owner, self._route("buy"))[0], 400)
        self.fetch.assert_not_called()
        status, data, headers = request(self.owner, url)
        self.assertEqual(status, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(data["schema_version"], "sec-reported-screen-v1")
        self.assertEqual((data["archived_issuers"], data["considered_issuers"], data["evaluated_listed"], data["matched"]), (2, 2, 1, 1))
        row, = data["results"]
        self.assertEqual(row["listing"]["symbol"], "PLTR")
        self.assertEqual((row["percent"], row["revenue"], row["previous_revenue"]), ("50.000000", "180", "120"))
        self.assertEqual((row["accession"], row["previous_end"], row["period_end"]), (current["accn"], "2025-09-30", "2026-09-30"))
        self.assertTrue(row["source_url"].endswith(current["accn"] + "-index.html"))
        self.assertIsNone(row["operating_income"])
        self.fetch.assert_called_once()

    def test_margin_change_ranks_two_same_filing_periods_in_percentage_points(self):
        for cik, current, prior in ((PLTR, 50, -10), (BRK, -20, 10), (ASML, 25, 10)):
            now = observation(cik, 200)
            before = observation(cik, 100, start="2025-07-01", end="2025-09-30")
            # ASML has the earlier amount only in a different filing.
            earlier_income = {**before, "val": prior}
            if cik == ASML:
                earlier_income["accn"] = cik + "-26-000002"
            self._retain(cik, us_gaap={REVENUE: {"units": {"USD": [now, before]}},
                                      OPERATING_INCOME: {"units": {"USD": [{**now, "val": current}, earlier_income]}}})
            SECIndustryIndex(self.archive.database).retain(cik, SimpleNamespace(
                payload={"cik": int(cik), "sic": "7372" if cik == PLTR else "6331", "sicDescription": "Authored industry"},
                retrieved_at=NOW, acquisition="network"), now=NOW)

        path = self._route("operating_margin_change")
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 5"]
        self.assertEqual(request(self.owner, path)[0], 400)
        self.assertEqual(request(self.owner, path, headers=[])[0], 401)
        self.assertEqual(request(self.owner, path + "&minimum_growth=10", headers=headers)[0], 400)
        self.assertEqual(request(self.owner, self._route("operating_margin"), headers=headers)[0], 400)
        status, receipt, _ = request(self.owner, path, headers=headers)
        self.assertEqual((status, receipt["schema_version"]), (200, "sec-reported-screen-v5"))
        self.assertEqual([(row["listing"]["symbol"], row["percent"], row["previous_operating_income"])
                          for row in receipt["results"]], [("PLTR", "35.000000", "-10"), ("BRK-B", "-20.000000", "10")])
        self.assertEqual(receipt["results"][0]["accession"], PLTR + "-26-000001")
        self.assertEqual(receipt["results"][0]["previous_end"], "2025-09-30")
        self.assertNotIn("industry_code", receipt)
        status, scoped, _ = request(self.owner, path + "&industry=7372", headers=headers)
        self.assertEqual((status, scoped["schema_version"], scoped["industry_code"], scoped["matched"]),
                         (200, "sec-reported-screen-v5", "7372", 1))
        self.assertEqual(scoped["results"][0]["industry_assignment"]["code"], "7372")

    def test_annual_ifrs_and_us_gaap_rank_with_exact_signs_and_currency(self):
        for cik, value, op, taxonomy, unit in [(BRK, 200, -20, "us_gaap", "USD"), (ASML, 150, 60, "ifrs", "EUR")]:
            form = "10-K" if taxonomy == "us_gaap" else "20-F"
            revenue = observation(cik, value, form=form, start="2025-01-01", end="2025-12-31", filed="2026-02-25")
            tags = [REVENUE, OPERATING_INCOME] if taxonomy == "us_gaap" else ["Revenue", "ProfitLossFromOperatingActivities"]
            inputs = {tags[0]: {"units": {unit: [revenue]}}, tags[1]: {"units": {unit: [{**revenue, "val": op}]}}}
            self._retain(cik, **{taxonomy: inputs})
        result = request(self.owner, self._route("operating_margin", "annual"))[1]
        self.assertEqual(result["matched"], 2)
        self.assertEqual([(row["listing"]["symbol"], row["percent"], row["basis"], row["unit"], row["operating_income"])
                          for row in result["results"]], [("ASML", "40.000000", "IFRS", "EUR", "60"),
                                                           ("BRK-B", "-10.000000", "US GAAP", "USD", "-20")])
        self.assertTrue(all(row["previous_revenue"] is None for row in result["results"]))

    def test_missing_comparison_and_mixed_currency_are_not_ranked(self):
        current = observation(PLTR, 180)
        prior = observation(PLTR, 120, start="2025-07-01", end="2025-09-30", filing="000002")
        self._retain(PLTR, us_gaap={REVENUE: {"units": {"USD": [current, prior]}},
                                  OPERATING_INCOME: {"units": {"USD": [{**current, "accn": prior["accn"], "val": 10}]}}})
        brk = observation(BRK, 200)
        self._retain(BRK, us_gaap={REVENUE: {"units": {"USD": [brk], "EUR": [{**brk, "val": 185}]}},
                                 OPERATING_INCOME: {"units": {"USD": [{**brk, "val": 120}]}}})
        for metric in ("revenue_growth", "operating_margin"):
            result = request(self.owner, self._route(metric))[1]
            self.assertEqual((result["evaluated_listed"], result["matched"], result["results"]), (2, 0, []))

    def test_annual_cash_margins_bind_all_operands_to_the_same_original_filing(self):
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 2"]
        annual = {"start": "2025-01-01", "end": "2025-12-31", "form": "10-K", "filed": "2026-02-25"}
        operating_tag = "NetCashProvidedByUsedInOperatingActivities"
        investment_tag = "PaymentsToAcquirePropertyPlantAndEquipment"
        base = observation(PLTR, 100, **annual)
        self._retain(PLTR, us_gaap={REVENUE: {"units": {"USD": [base]}},
                                  operating_tag: {"units": {"USD": [{**base, "val": 38}]}},
                                  investment_tag: {"units": {"USD": [{**base, "val": 15}]}}})
        base = observation(BRK, 200, **annual)
        self._retain(BRK, us_gaap={REVENUE: {"units": {"USD": [base]}},
                                 operating_tag: {"units": {"USD": [{**base, "val": -6}]}},
                                 investment_tag: {"units": {"USD": [{**base, "val": 8, "accn": BRK + "-26-000002"}]}}})
        self.assertEqual(request(self.owner, self._route("free_cash_flow_margin", "annual"))[0], 400)
        self.assertEqual(request(self.owner, self._route("cash_flow_margin"), headers=headers)[0], 400)
        reply = request(self.owner, self._route("cash_flow_margin", "annual"), headers=headers)[1]
        self.assertEqual(reply["schema_version"], "sec-reported-screen-v2")
        self.assertEqual([(row["percent"], row["operating_cash_flow"]) for row in reply["results"]],
                         [("38.000000", "38"), ("-3.000000", "-6")])
        fcf = request(self.owner, self._route("free_cash_flow_margin", "annual"), headers=headers)[1]
        row, = fcf["results"]
        self.assertEqual((row["listing"]["symbol"], row["percent"], row["free_cash_flow"], row["capital_expenditure"]),
                         ("PLTR", "23.000000", "23", "15"))
        self.assertIsNone(row["operating_income"])

    def test_wider_archive_explicitly_negotiates_its_issuer_limit(self):
        source = Mock()
        source.screen_inputs.return_value = (400, [])
        for expanded, limit in ((False, 150), (True, 350)):
            result = read_reported_screen(source, (NOW, {}), metric="revenue_growth", period="quarterly", now=NOW, expanded=expanded)
            self.assertEqual(result["considered_issuers"], limit)
            self.assertEqual(source.screen_inputs.call_args.kwargs["limit"], limit)

    def test_combined_growth_and_margin_use_three_figures_from_one_filing(self):
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 3"]
        for cik, revenue, earlier, operating in [(PLTR, 120, 100, 30), (BRK, 150, 100, 7), (ASML, 123, 100, 40)]:
            current = observation(cik, revenue)
            prior = observation(cik, earlier, start="2025-07-01", end="2025-09-30")
            # A separate accession can't lend its operating figure to the revenue observation.
            op = {**current, "val": operating, **({"accn": cik + "-26-000002"} if cik == ASML else {})}
            self._retain(cik, us_gaap={REVENUE: {"units": {"USD": [current, prior]}},
                                       OPERATING_INCOME: {"units": {"USD": [op]}}})
        criteria = "&minimum_growth=20&minimum_margin=25"
        for metric, display in [("revenue_growth", "20.000000"), ("operating_margin", "25.000000")]:
            result = request(self.owner, self._route(metric) + criteria, headers=headers)[1]
            self.assertEqual(result["schema_version"], "sec-reported-screen-v3")
            self.assertEqual(result["criteria"], {"minimum_growth": 20, "minimum_margin": 25})
            self.assertEqual((result["matched"], result["evaluated_listed"]), (1, 3))
            row, = result["results"]
            self.assertEqual((row["listing"]["symbol"], row["percent"]), ("PLTR", display))
            self.assertEqual((row["revenue"], row["previous_revenue"], row["operating_income"]), ("120", "100", "30"))
            self.assertEqual((row["revenue_growth_percent"], row["operating_margin_percent"]), ("20.000000", "25.000000"))
            self.assertTrue(row["source_url"].endswith(PLTR + "-26-000001-index.html"))
        older = request(self.owner, self._route("revenue_growth"))[1]
        self.assertEqual(older["schema_version"], "sec-reported-screen-v1")
        self.assertNotIn("criteria", older)
        self.assertTrue(all("operating_margin_percent" not in row for row in older["results"]))

    def test_filters_apply_before_rounding_and_require_version_and_both_parameters(self):
        headers = ["Authorization: Bearer " + TOKEN, "Kea-Stock-Screen: 3"]
        current = observation(PLTR, 10_000_000_000)
        prior = observation(PLTR, 5_000_000_000, start="2025-07-01", end="2025-09-30")
        self._retain(PLTR, us_gaap={REVENUE: {"units": {"USD": [current, prior]}},
                                  OPERATING_INCOME: {"units": {"USD": [{**current, "val": 2_499_999_999}]}}})
        path = self._route("operating_margin")
        self.assertEqual(request(self.owner, path + "&minimum_growth=10&minimum_margin=25", headers=headers)[1]["matched"], 0)
        self.assertEqual(request(self.owner, path + "&minimum_growth=10&minimum_margin=24", headers=headers)[1]["matched"], 1)
        for extra in ["", "&minimum_growth=20", "&minimum_growth=0&minimum_margin=spurious",
                      "&minimum_growth=-101&minimum_margin=0", "&minimum_growth=0&minimum_margin=101",
                      "&minimum_growth=10&minimum_margin=1.1", "&minimum_growth=0&minimum_margin=0&minimum_margin=1"]:
            self.assertEqual(request(self.owner, path + extra, headers=headers)[0], 400)
        pair = "&minimum_growth=0&minimum_margin=0"
        self.assertEqual(request(self.owner, path + pair)[0], 400)
        self.assertEqual(request(self.owner, self._route("cash_flow_margin", "annual") + pair, headers=headers)[0], 400)

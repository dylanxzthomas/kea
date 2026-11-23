from dataclasses import replace
import unittest

from backend.documents import FetchResponse
from backend.source_documents import FilingIdentity
from backend.tsm_annual_cash_flow import TSMAnnualCashFlowError, extract_tsm_annual_cash_flow


FILING = FilingIdentity("0001046179", "0001628280-26-025362", "20-F", "tsm-20251231.htm", "2026-04-16")
RETRIEVED = "2026-11-23T11:36:17Z"
OPERATING = "CashFlowsFromUsedInOperatingActivities"
INVESTING = "CashFlowsFromUsedInInvestingActivities"
FINANCING = "CashFlowsFromUsedInFinancingActivities"
CAPEX = "PurchaseOfPropertyPlantAndEquipmentClassifiedAsInvestingActivities"
DIVIDENDS = "DividendsPaidClassifiedAsFinancingActivities"


def context(key, year, *, cik=FILING.cik, start=None, extra=""):
    return (f'<xbrli:context id="{key}"><xbrli:entity><xbrli:identifier scheme="http://www.sec.gov/CIK">'
            f'{cik}</xbrli:identifier>{extra}</xbrli:entity><xbrli:period>'
            f'<xbrli:startDate>{start or f"{year}-01-01"}</xbrli:startDate>'
            f'<xbrli:endDate>{year}-12-31</xbrli:endDate></xbrli:period></xbrli:context>')


def fact(concept, value, *, unit="twd", key="current", sign="", scale="6"):
    sign = f' sign="{sign}"' if sign else ""
    return (f'<ix:nonFraction name="ifrs-full:{concept}" contextRef="{key}" unitRef="{unit}" '
            f'format="ixt:num-dot-decimal" scale="{scale}"{sign}>{value}</ix:nonFraction>')


def response(*facts, contexts=None):
    html = ('<html xmlns:xbrli="http://www.xbrl.org/2003/instance" '
            'xmlns:iso4217="http://www.xbrl.org/2003/iso4217" xmlns:ix="http://www.xbrl.org/2013/inlineXBRL" '
            'xmlns:ifrs-full="https://xbrl.ifrs.org/taxonomy/2025-03-27/ifrs-full"><body>'
            '<xbrli:unit id="twd"><xbrli:measure>iso4217:TWD</xbrli:measure></xbrli:unit>'
            '<xbrli:unit id="usd"><xbrli:measure>iso4217:USD</xbrli:measure></xbrli:unit>'
            + (context("current", 2025) if contexts is None else contexts) + "".join(facts) + "</body></html>")
    return FetchResponse(200, html.encode(), FILING.document_url(FILING.primary_filename))


def totals(key="current", unit="twd"):
    return (fact(OPERATING, "2,074.8", key=key, unit=unit), fact(INVESTING, "790.4", sign="-", key=key, unit=unit),
            fact(FINANCING, "300", sign="-", key=key, unit=unit))


class TSMAnnualCashFlowTests(unittest.TestCase):
    def extract(self, downloaded, filing=FILING, retrieved=RETRIEVED):
        return extract_tsm_annual_cash_flow(downloaded, filing=filing, fiscal_year=2025, retrieved_at=retrieved)

    def test_preserve_consolidated_intervals_signed_values_and_same_filing(self):
        reports = self.extract(response(*totals(), *totals("prior"), *totals(unit="usd"),
                                        fact(CAPEX, "400.25"), fact(CAPEX, "400.25"), fact(DIVIDENDS, "132.7"),
                                        contexts=context("current", 2025) + context("prior", 2024)))
        self.assertEqual([row["period_end"] for row in reports], ["2025-12-31", "2024-12-31"])
        self.assertEqual(reports[0]["values"], {"operating": "2074800000", "investing": "-790400000",
                         "financing": "-300000000", "capital_expenditure": "400250000", "dividends_paid": "132700000"})
        self.assertEqual(reports[1]["period_start"], "2024-01-01")
        self.assertEqual(reports[0]["unit"], "TWD")
        self.assertEqual(reports[0]["accounting_basis"], "IFRS")
        self.assertEqual(reports[0]["filing_url"], FILING.index_url)
        self.assertEqual(reports[0]["document_url"], FILING.document_url(FILING.primary_filename))
        self.assertEqual(reports[0]["retrieved_at"], RETRIEVED)

    def test_refuse_usd_wrong_issuer_dimensional_and_short_duration_figures(self):
        variants = [response(*totals(unit="usd")), response(*totals(), contexts=context("current", 2025, cik="0000000001")),
                    response(*totals(), contexts=context("current", 2025, start="2025-10-01")),
                    response(*totals(), contexts=context("current", 2025, extra="<xbrli:segment>unit</xbrli:segment>")),
                    response(*totals("prior"), contexts=context("prior", 2024))]
        for variant in variants:
            with self.subTest(variant=variant.body[:24]), self.assertRaises(TSMAnnualCashFlowError):
                self.extract(variant)

    def test_contradictory_required_total_blocks_report_and_optional_fields_drop(self):
        with self.assertRaises(TSMAnnualCashFlowError):
            self.extract(response(*totals(), fact(OPERATING, "241.1")))
        reports = self.extract(response(*totals(), fact(CAPEX, "20.6"), fact(CAPEX, "21.6"),
                                        fact(DIVIDENDS, "2.1", sign="-")))
        self.assertNotIn("capital_expenditure", reports[0]["values"])
        self.assertNotIn("dividends_paid", reports[0]["values"])

    def test_reject_wrong_filing_source_clock_and_namespace(self):
        actual = response(*totals())
        with self.assertRaises(TSMAnnualCashFlowError):
            self.extract(replace(actual, final_url="https://www.sec.gov/another.htm"))
        with self.assertRaises(TSMAnnualCashFlowError):
            self.extract(actual, retrieved="2026-04-15T23:00:00Z")
        with self.assertRaises(TSMAnnualCashFlowError):
            self.extract(replace(actual, body=actual.body.replace(b"xbrl.ifrs.org", b"example.com")))


if __name__ == "__main__":
    unittest.main()

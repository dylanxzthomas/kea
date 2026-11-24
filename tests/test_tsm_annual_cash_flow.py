from dataclasses import replace
import unittest

from backend.documents import FetchResponse
from backend.source_documents import FilingIdentity
from backend.tsm_annual_cash_flow import TSMAnnualCashFlowError, extract_tsm_annual_cash_flow, tsm_valuation_inputs


FILING = FilingIdentity("0001046179", "0001628280-26-025362", "20-F", "tsm-20251231.htm", "2026-04-16")
RETRIEVED = "2026-11-23T11:36:17Z"
OPERATING = "CashFlowsFromUsedInOperatingActivities"
INVESTING = "CashFlowsFromUsedInInvestingActivities"
FINANCING = "CashFlowsFromUsedInFinancingActivities"
CAPEX = "PurchaseOfPropertyPlantAndEquipmentClassifiedAsInvestingActivities"
DIVIDENDS = "DividendsPaidClassifiedAsFinancingActivities"
REVENUE = "RevenueFromContractsWithCustomers"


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


def valuation_response():
    end = context("end", 2025).replace("<xbrli:startDate>2025-01-01</xbrli:startDate>", "")
    end = end.replace("xbrli:endDate", "xbrli:instant")
    amounts = [fact(concept, value, key="end") for concept, value in [
        ("CashAndCashEquivalents", "3500"), ("CurrentBondsIssuedAndCurrentPortionOfNoncurrentBondsIssued", "100"),
        ("NoncurrentPortionOfNoncurrentBondsIssued", "450"), ("CurrentPortionOfLongtermBorrowings", "200"),
        ("LongtermBorrowings", "250"),
    ]]
    shares = fact("EntityCommonStockSharesOutstanding", "25,000,000,003", unit="shares", key="end", scale="0")
    shares = shares.replace("ifrs-full:", "dei:")
    ratio = "<p>Each ADS represents five (5) common shares.</p>"
    unit = '<xbrli:unit id="shares"><xbrli:measure>xbrli:shares</xbrli:measure></xbrli:unit>'
    raw = response(*totals(), fact(CAPEX, "400.25"), *amounts, shares, ratio, contexts=context("current", 2025) + end + unit)
    return replace(raw, body=raw.body.replace(b"<html ", b'<html xmlns:dei="http://xbrl.sec.gov/dei/2025" '))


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
        self.assertNotIn("annual_revenue", reports[0])

    def test_revenue_retains_exact_report_period_and_reconciles_repeated_tags(self):
        contexts = (context("current", 2025) + context("prior", 2024) + context("earliest", 2023)
                    + context("other", 2025, cik="0000000001") + context("quarter", 2025, start="2025-10-01")
                    + context("segment", 2025, extra="<xbrli:segment>foundry</xbrli:segment>"))
        reports = self.extract(response(*totals(), *totals("prior"), *totals("earliest"),
                                        fact(REVENUE, "12.3456"), fact(REVENUE, "12,345.6", scale="3"),
                                        fact(REVENUE, "7.6543", key="prior"), fact(REVENUE, "3.21", key="earliest"),
                                        fact(REVENUE, "85", unit="usd"), fact(REVENUE, "4", key="other"),
                                        fact(REVENUE, "3", key="segment"), fact(REVENUE, "2", key="quarter"),
                                        fact("RevenueFromInterest", "8"), contexts=contexts))
        self.assertEqual([(r["period_end"], r["annual_revenue"]) for r in reports],
                         [("2025-12-31", "12345600"), ("2024-12-31", "7654300"), ("2023-12-31", "3210000")])
        for report in reports:
            self.assertNotIn("annual_revenue", report["values"])
            self.assertEqual(report["accession"], FILING.accession)
            self.assertEqual(report["document_url"], FILING.document_url(FILING.primary_filename))

    def test_ambiguous_missing_or_nonpositive_revenue_preserves_cash_only_report(self):
        contexts = context("current", 2025) + context("prior", 2024)
        variants = [(fact(REVENUE, "4"), fact(REVENUE, "3")), (fact(REVENUE, "6", sign="-"),),
                    (fact(REVENUE, "0"),), (fact("Revenue", "7"),), (fact(REVENUE, "6", unit="usd"),)]
        for facts in variants:
            with self.subTest(facts=facts):
                current, prior = self.extract(response(*totals(), *totals("prior"), *facts,
                                                       fact(REVENUE, "3.21", key="prior"), contexts=contexts))
                self.assertNotIn("annual_revenue", current)
                self.assertIn("operating", current["values"])
                self.assertEqual(prior["annual_revenue"], "3210000")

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

    def test_tsm_valuation_requires_same_original_year_end_twd_shares_and_ads_ratio(self):
        raw = valuation_response()
        report = tsm_valuation_inputs(raw, self.extract(raw)[0])
        self.assertEqual((report["unit"], report["accounting_basis"], report["ordinary_shares_per_ads"]), ("TWD", "IFRS", 5))
        self.assertEqual((report["common_shares"], report["free_cash_flow_proxy"], report["net_debt_proxy"]),
                         ("25000000003", "1674550000", "-2500000000"))
        for old, new in [
                (b"five (5)", b"four (4)"), (b"<xbrli:instant>2025-12-31", b"<xbrli:instant>2024-12-31"),
                (b"unitRef=\"shares\"", b"unitRef=\"twd\""), (b"xmlns:dei=", b"xmlns:unknown="),
                (b">25,000,000,003<", b">25,000,000,003.5<")]:
            with self.subTest(new=new):
                different = replace(raw, body=raw.body.replace(old, new))
                existing = self.extract(different)[0]
                self.assertIsNone(tsm_valuation_inputs(different, existing))
                self.assertEqual(existing["unit"], "TWD")


if __name__ == "__main__":
    unittest.main()

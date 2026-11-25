from dataclasses import replace
from hashlib import sha256
from html import escape
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.annual_revenue_mix import (
    EXPANDED_MIX_SYMBOLS, QUARTERLY_INLINE_MIX, QUARTERLY_REVENUE_FILES, REVENUE_MIX_LAYOUTS, _ALPHABET_Q3, extract_annual_revenue_mix,
    _ADI_Q4_PERIODS, _APPLE_GEOGRAPHY, _HPE_Q4_EXHIBIT, _HPE_Q4_FILING, _MICROSOFT_PRODUCTS, _analog_devices_market_periods,
    extract_apple_geographic_revenue, extract_apple_product_service_profit,
    extract_hpe_revenue_mix, extract_microsoft_product_revenue, extract_quarterly_revenue_mix,
)
from backend.documents import FetchResponse
from backend.financial_history import FinancialHistoryUnavailable, OwnerFinancialHistory
from backend.owner_api import OwnerResearchService
from backend.source_documents import ExhibitSelection, IndexedDocument
from tests.test_earnings_headline import _amount_row, _apple_statement, _response, _row
from tests.test_financial_history import REVENUE, fact, payload
from tests.test_owner_api import TOKEN, request
from tests.test_tsm_quarter import BASIS as TSM_BASIS, HEADER as TSM_HEADER, table as tsm_income_table


NOW = "2026-11-23T16:00:00Z"


def source(symbol, *, include_prior=False, mutation=None, layout=None, all_periods=False):
    layout = layout or REVENUE_MIX_LAYOUTS[symbol]
    contexts, facts = [], []
    for year, start, end in layout.periods if all_periods else layout.periods[:2 if include_prior else 1]:
        inputs = [(name, member, layout.member_concept, 30) for name, member in layout.components]
        total = sum(entry[3] for entry in inputs)
        if layout.hedging:
            inputs.append(("hedging", None, "us-gaap:RevenueNotFromContractWithCustomer", -7))
            total -= 7
        inputs.append(("total", None, layout.total_concept, total))
        for label, member, tag, value in inputs:
            identifier = f"{label}-{year}"
            second_axis = ""
            if layout.required_dimension:
                axis, related = layout.required_dimension
                second_axis = f'<xbrldi:explicitMember dimension="{axis}">{related}</xbrldi:explicitMember>'
            dimensions = (f'<xbrli:segment><xbrldi:explicitMember dimension="{layout.axis}">{member}'
                          f'</xbrldi:explicitMember>{second_axis}</xbrli:segment>') if member else ""
            contexts.append(f'<xbrli:context id="{identifier}"><xbrli:entity>'
                            f'<xbrli:identifier scheme="http://www.sec.gov/CIK">{layout.filing.cik}</xbrli:identifier>{dimensions}'
                            f'</xbrli:entity><xbrli:period><xbrli:startDate>{start}</xbrli:startDate>'
                            f'<xbrli:endDate>{end}</xbrli:endDate></xbrli:period></xbrli:context>')
            fmt = '' if label in layout.plain else ' format="ixt:num-dot-decimal"'
            sign = ' sign="-"' if value < 0 else ''
            facts.append(f'<ix:nonFraction name="{tag}" contextRef="{identifier}" unitRef="usd" scale="{layout.scale}"'
                         f'{fmt}{sign}>{abs(value)}</ix:nonFraction>')
    doc = ('<html xmlns:xbrli="http://www.xbrl.org/2003/instance" xmlns:xbrldi="http://xbrl.org/2006/xbrldi" '
           'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL" xmlns:iso4217="http://www.xbrl.org/2003/iso4217" '
           'xmlns:us-gaap="http://fasb.org/us-gaap/2025" xmlns:srt="http://fasb.org/srt/2025" '
           f'{layout.issuer_namespace}><body>'
           '<xbrli:unit id="usd"><xbrli:measure>iso4217:USD</xbrli:measure></xbrli:unit>'
           + ''.join(contexts) + ''.join(facts) + '</body></html>')
    return FetchResponse(200, (mutation(doc) if mutation else doc).encode(), layout.source_url)


def apple_exhibit(*, mutate=lambda html: html):
    filing, url = QUARTERLY_REVENUE_FILES["AAPL"]
    indexed = IndexedDocument(filing, ExhibitSelection(url.rsplit("/", 1)[1], 2), url, filing.index_url, "a" * 64, NOW, 100)
    categories = (
        _row((0, 3, "(1) Net sales by category:")),
        _amount_row("iPhone", ("6,000", "5,000", "25,000", "24,000"), dollars=True),
        _amount_row("Mac", ("1,000", "1,000", "3,000", "3,000"), dollars=False),
        _amount_row("iPad", ("1,000", "1,000", "3,000", "3,000"), dollars=False),
        _amount_row("Wearables, Home and Accessories", ("1,000", "800", "3,000", "3,000"), dollars=False),
        _amount_row("Services", ("3,000", "2,200", "12,000", "9,000"), dollars=False),
        _amount_row("Total net sales", ("12,000", "10,000", "46,000", "42,000"), dollars=True),
    )
    return _response(indexed, mutate(_apple_statement().replace("</table>", "".join(categories) + "</table>")))


def nvidia_exhibit():
    _, url = QUARTERLY_REVENUE_FILES["NVDA"]
    rows = (
        ("Revenue by Market Platform",),
        ("($ in billions)", "Q3 FY27", "Q2 FY27", "Q3 FY26", "Q/Q*", "Y/Y*"),
        ("Data Center", "$40.0", "$32.0", "$20.0", "25", "%", "100", "%"),
        ("Hyperscale", "27.0", "22.0", "16.0", "23", "%", "69", "%"),
        ("AI Clouds, Industrial, & Enterprise", "13.0", "10.0", "4.0", "30", "%", "225", "%"),
        ("Edge Computing", "6.0", "5.0", "5.0", "20", "%", "21", "%"),
        ("Total", "$46.0", "$37.0", "$25.0", "24", "%", "84", "%"),
        ("*Q/Q and Y/Y calculated based on $ in millions",),
    )
    table = ''.join('<tr>' + ''.join(f'<td>{escape(value)}</td>' for value in row) + '</tr>' for row in rows)
    fixture = ('<DOCUMENT>\n<TYPE>EX-99.2\n<SEQUENCE>3\n<FILENAME>q3fy27cfocommentary.htm\n'
               '<DESCRIPTION>EX-99.2\n<TEXT>\n<html><body>'
               '<div>CFO Commentary on Third Quarter Fiscal 2027 Results</div><div>Q3 Fiscal 2027 Summary</div>'
               f'<table>{table}</table></body></html>\n</TEXT>\n</DOCUMENT>\n')
    return FetchResponse(200, fixture.encode(), url)


def tsm_exhibit():
    filing, url = QUARTERLY_REVENUE_FILES["TSM"]
    indexed = IndexedDocument(filing, ExhibitSelection(url.rsplit("/", 1)[1], 2), url, filing.index_url, "a" * 64, NOW, 100)
    rows = [_row((1, 4, "Three Months Ended September 30"), (5, 8, "Nine Months Ended September 30"), width=8)]

    def row(label, values):
        first = [(0, 1, label)] if label else []
        return _row(*first, *((column, column + 1, value) for column, value in zip((1, 3, 5, 7), values)), width=8)

    rows += [row(label, values) for label, values in (
        ("Platform", ("2026", "2025", "2026", "2025")),
        ("High Performance Computing", ("$800", "$550", "$5,000", "$3,000")),
        ("Smartphone", ("300", "300", "2,000", "1,400")),
        ("Internet of Things", ("100", "80", "700", "500")),
        ("Automotive", ("100", "75", "500", "300")),
        ("Digital Consumer Electronics", ("50", "40", "350", "150")),
        ("Others", ("48", "32", "220", "99")),
        (None, ("$1,398", "$1,077", "$8,770", "$5,449")),
    )]
    statement = tsm_income_table().replace(">2026<", ">2025<").replace(">2027<", ">2026<")
    disclosure = ("<p>The Company categorized the net revenue mainly based on the countries where the customers are headquartered.</p>"
                  "<table>" + ''.join(rows) + "</table>")
    return _response(indexed, TSM_HEADER + statement + TSM_BASIS + disclosure)


class AnnualRevenueMixTests(unittest.TestCase):
    def test_apple_regions_require_operating_segment_context_and_matching_quarter_columns(self):
        annual = source("AAPL", layout=_APPLE_GEOGRAPHY, all_periods=True)
        result = extract_apple_geographic_revenue(annual, retrieved_at=NOW)
        self.assertEqual(len(result["periods"]), 3)
        self.assertEqual(result["periods"][0]["components"]["greater_china"], "30000000")
        for dimension in ("us-gaap:ConsolidatedEntitiesMember", ""):
            wrong = replace(annual, body=annual.body.replace(b"us-gaap:OperatingSegmentsMember", dimension.encode()))
            with self.assertRaises(ValueError):
                extract_apple_geographic_revenue(wrong, retrieved_at=NOW)

        regional_rows = _row((0, 3, "(1) Net sales by reportable segment:")) + "".join(
            _amount_row(label, amounts, dollars=i == 0) for i, (label, amounts) in enumerate((
                ("Americas", ("6,000", "5,000", "25,000", "24,000")),
                ("Europe", ("1,000", "1,000", "3,000", "3,000")),
                ("Greater China", ("1,000", "1,000", "3,000", "3,000")),
                ("Japan", ("1,000", "800", "3,000", "3,000")),
                ("Rest of Asia Pacific", ("3,000", "2,200", "12,000", "9,000")),
            ))
        ) + _amount_row("Total net sales", ("12,000", "10,000", "46,000", "42,000"), dollars=True)
        marker = _row((0, 3, "(1) Net sales by category:"))
        quarter = apple_exhibit(mutate=lambda html: html.replace(marker, regional_rows + marker))
        result = extract_apple_geographic_revenue(quarter, retrieved_at=NOW, quarterly=True)
        self.assertEqual([p["total"] for p in result["periods"]], ["12000000000", "10000000000"])
        self.assertEqual(result["periods"][0]["components"]["americas"], "6000000000")
        self.assertEqual(result["source_sha256"], sha256(quarter.body).hexdigest())
        altered = replace(quarter, body=quarter.body.replace(b"Greater China", b"Other country"))
        with self.assertRaises(ValueError):
            extract_apple_geographic_revenue(altered, retrieved_at=NOW, quarterly=True)

        costs = _row((0, 3, "Cost of sales:")) + "".join(
            _amount_row(label, amounts, dollars=False) for label, amounts in (
                ("Products", ("4,000", "3,000", "27,000", "25,000")),
                ("Services", ("1,000", "800", "3,000", "3,000")),
                ("Total cost of sales", ("5,000", "3,800", "30,000", "28,000")),
                ("Gross margin", ("7,000", "6,200", "16,000", "14,000")),
            )
        )
        quarter_with_cost = apple_exhibit(mutate=lambda html: html.replace(marker, costs + regional_rows + marker))
        profit = extract_apple_product_service_profit(quarter_with_cost, retrieved_at=NOW, quarterly=True)
        self.assertEqual(profit["periods"][0]["services_cost"], "1000000000")
        self.assertEqual(profit["periods"][1]["gross_profit"], "6200000000")
        self.assertEqual(len(profit["periods"]), 2)
        unbalanced = replace(quarter_with_cost, body=quarter_with_cost.body.replace(b">6,200<", b">6,201<"))
        with self.assertRaises(ValueError):
            extract_apple_product_service_profit(unbalanced, retrieved_at=NOW, quarterly=True)

    def test_microsoft_products_require_both_columns_on_the_product_axis(self):
        original = source("MSFT", layout=_MICROSOFT_PRODUCTS, include_prior=True)
        actual = extract_microsoft_product_revenue(original, retrieved_at=NOW)
        self.assertEqual(actual["kind"], "microsoft_product_offerings")
        self.assertEqual(actual["source_sha256"], sha256(original.body).hexdigest())
        self.assertEqual([period["total"] for period in actual["periods"]], ["240000000", "240000000"])
        self.assertEqual(actual["periods"][0]["components"]["azure"], "30000000")
        segments = source("MSFT", layout=QUARTERLY_INLINE_MIX["MSFT"][1], include_prior=True)
        with self.assertRaises(ValueError):
            extract_microsoft_product_revenue(segments, retrieved_at=NOW)
        with self.assertRaises(ValueError):
            extract_microsoft_product_revenue(source("MSFT", layout=_MICROSOFT_PRODUCTS), retrieved_at=NOW)

    def test_workday_uses_matching_standalone_revenue_sources(self):
        _, layout = QUARTERLY_INLINE_MIX["WDAY"]
        checked = "2026-11-25T13:00:00Z"
        response = source("WDAY", include_prior=True, layout=layout)
        report = extract_quarterly_revenue_mix("WDAY", response, retrieved_at=checked)
        self.assertEqual(report["source_sha256"], sha256(response.body).hexdigest())
        self.assertEqual([row["period_start"] for row in report["periods"]], ["2026-08-01", "2025-08-01"])
        self.assertEqual(report["periods"][0]["components"], {"subscription_services": "30000000", "professional_services": "30000000"})
        year_to_date = source("WDAY", include_prior=True, layout=layout,
                              mutation=lambda html: html.replace("2026-08-01", "2026-02-01"))
        with self.assertRaises(ValueError):
            extract_quarterly_revenue_mix("WDAY", year_to_date, retrieved_at=checked)

    def test_hpe_reconciles_quarterly_and_annual_segments_independently(self):
        filing = _HPE_Q4_FILING
        exhibit = ExhibitSelection(_HPE_Q4_EXHIBIT, 2)
        bound = IndexedDocument(filing, exhibit, filing.document_url(exhibit.filename), filing.index_url, "a" * 64, NOW, 100)
        issuer = "HEWLETT PACKARD ENTERPRISE COMPANY AND SUBSIDIARIES"

        def tables(heading, dates, consolidated, networking, cloud, corporate, total):
            period = ("(Unaudited)", heading, dates)
            return [issuer, "Condensed Consolidated Statements of Earnings", *period, "In millions, except per share amounts",
                    "Net revenue " + consolidated, "Costs and Expenses:",
                    issuer, "Segment Information", *period, "In millions", "Net Revenue(5):",
                    "Networking", networking, "Cloud & AI " + cloud, "Corporate Investments and Other " + corporate,
                    "Total segment net revenue " + total, "Earnings Before Taxes(5):"]

        lines = tables("For the three months ended", "October 31, 2026 July 31, 2026 October 31, 2025", "$ 14,547 $ 12,213 $ 9,679",
                       "$ 3,056 $ 2,893 $ 2,722", "11,257 9,042 6,676", "234 278 281", "14,547 12,213 9,679")
        lines += tables("Year Ended", "October 31, 2026 October 31, 2025", "$ 46,739 $ 34,296", "$ 11,345 $ 6,536",
                        "34,340 26,670", "1,054 1,090", "46,739 34,296")
        original = "".join(f"<p>{escape(line)}</p>" for line in lines)
        result = extract_hpe_revenue_mix(bound, _response(bound, original), retrieved_at=NOW)
        self.assertEqual([row["total"] for row in result["quarterly"]["periods"]], ["14547000000", "9679000000"])
        self.assertEqual([row["total"] for row in result["annual"]["periods"]], ["46739000000", "34296000000"])
        self.assertEqual(result["quarterly"]["periods"][0]["components"]["cloud_and_ai"], "11257000000")
        self.assertEqual(result["annual"]["periods"][1]["components"]["networking"], "6536000000")
        self.assertEqual(result["quarterly"]["source_sha256"], result["annual"]["source_sha256"])
        for old, new in (("9,042", "9,043"), ("34,296", "34,297"), ("July 31, 2026", "June 30, 2026"),
                         ("<p>In millions</p>", "<p>In thousands</p>"), (">Networking<", ">Unverified<")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                extract_hpe_revenue_mix(bound, _response(bound, original.replace(old, new, 1)), retrieved_at=NOW)

    def test_analog_devices_market_columns_reconcile_to_the_income_statement(self):
        table = ("Oct. 31, 2026 Nov. 1, 2025 Revenue % of revenue* Y/Y % Revenue % of revenue* "
                 "Industrial $ 2,193,592 50% 55% $ 1,418,811 46% Automotive 1,043,711 24% 21% 864,658 28% "
                 "Communications 706,763 16% 81% 391,438 13% Consumer 429,354 10% 7% 401,210 13% "
                 "Total revenue $ 4,373,420 100% 42% $ 3,076,117 100%")
        totals = (4_373_420, 3_076_117)
        first, prior = _analog_devices_market_periods(table, _ADI_Q4_PERIODS, totals)
        self.assertEqual(first["components"]["industrial"], "2193592000")
        self.assertEqual(prior["total"], "3076117000")
        for changed in (table.replace("55%", "54%"), table.replace("2,193,592", "2,193,591"),
                        table.replace("Nov. 1, 2025", "Oct. 31, 2025"), table + " Industrial 999"):
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                _analog_devices_market_periods(changed, _ADI_Q4_PERIODS, totals)
        with self.assertRaises(ValueError):
            _analog_devices_market_periods(table, _ADI_Q4_PERIODS, (totals[0], totals[1] + 1))

    def test_tsm_platforms_reconcile_to_exact_twd_statement_and_are_client_compatible(self):
        source = tsm_exhibit()
        report = extract_quarterly_revenue_mix("TSM", source, retrieved_at=NOW)
        self.assertEqual((report["unit"], report["kind"], report["fiscal_quarter"]), ("TWD", "sales_platforms", 3))
        self.assertEqual([row["total"] for row in report["periods"]], ["1398000", "1077000"])
        self.assertEqual([row["components"]["hpc"] for row in report["periods"]], ["800000", "550000"])
        for before, after in ((b"$800", b"$801"), (b"$5,000", b"$5,001"), (b"$1,398", b"$1,399"),
                              (b">Platform<", b">Geography<"), (b"<SEQUENCE>2", b"<SEQUENCE>3"),
                              (b"New Taiwan Dollars", b"US Dollars")):
            with self.subTest(before=before), self.assertRaises(ValueError):
                extract_quarterly_revenue_mix("TSM", replace(source, body=source.body.replace(before, after, 1)), retrieved_at=NOW)

        with TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            sec = Mock()
            sec.monotonic = lambda: 1
            sec.company_facts.return_value = payload("0001046179")
            history = OwnerFinancialHistory(sec, receipt_dir=root, now=lambda: NOW)
            history.import_quarterly_revenue_mix("TSM", source.body, source_url=source.final_url,
                                                retrieved_at=NOW, raw_sha256=sha256(source.body).hexdigest())
            owner = OwnerResearchService(Mock(), owner_inspection=True, financial_history=history)
            route = "/owner/v1/financials?symbol=TSM"
            status, legacy, _ = request(owner, route)
            self.assertEqual(status, 200)
            self.assertNotIn("quarterly_revenue_mix", legacy)
            status, compatible, _ = request(owner, route, headers=["Authorization: Bearer " + TOKEN, "Kea-Revenue-Breakdown: 2"])
            self.assertEqual(status, 200)
            self.assertEqual(compatible.pop("quarterly_revenue_mix"), report)
            self.assertEqual(compatible, legacy)

    def test_nvidia_quarter_preserves_reported_rates_and_bound_hierarchy(self):
        report = extract_quarterly_revenue_mix("NVDA", nvidia_exhibit(), retrieved_at=NOW)
        self.assertEqual((report["kind"], report["fiscal_quarter"]), ("market_platforms", 3))
        latest, prior = report["periods"]
        self.assertEqual((latest["total"], prior["total"]), ("46000000000", "25000000000"))
        self.assertEqual(latest["components"]["data_center"], "40000000000")
        self.assertEqual(latest["reported_growth_percent"]["edge_computing"], "21")
        self.assertNotIn("reported_growth_percent", prior)
        raw = nvidia_exhibit()
        for source, target in (
            (b"Q3 FY26", b"Q2 FY26"), (b">6.0<", b">6.1<"), (b"$40.0", b"$41.0"),
            (b"<TYPE>EX-99.2", b"<TYPE>EX-99.1"), (b">69<", b">0.69<"),
        ):
            with self.subTest(source=source), self.assertRaises(ValueError):
                extract_quarterly_revenue_mix("NVDA", replace(raw, body=raw.body.replace(source, target, 1)), retrieved_at=NOW)

    def test_apple_quarter_uses_categories_and_ignores_cumulative_amounts(self):
        report = extract_quarterly_revenue_mix("AAPL", apple_exhibit(), retrieved_at=NOW)
        self.assertEqual(report["fiscal_quarter"], 4)
        self.assertEqual([row["total"] for row in report["periods"]], ["12000000000", "10000000000"])
        self.assertEqual(report["periods"][0]["components"]["iphone"], "6000000000")
        for mutation in (
            lambda html: html.replace(">6,000<", ">6,001<", 1),
            lambda html: html.replace("Three Months Ended", "Nine Months Ended"),
            lambda html: html.replace("25,000", "25,100"),
            lambda html: html.replace("September 26,", "September 25,"),
        ):
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                extract_quarterly_revenue_mix("AAPL", apple_exhibit(mutate=mutation), retrieved_at=NOW)

    def test_exact_periods_and_only_the_intended_disclosed_categories(self):
        expected = {"NVDA": ("end_markets", "150000000"), "AAPL": ("products_and_services", "150000000"),
                    "GOOG": ("business_segments", "83000000")}
        for symbol, (kind, total) in expected.items():
            with self.subTest(symbol=symbol):
                report = extract_annual_revenue_mix(symbol, source(symbol, include_prior=True), retrieved_at=NOW)
                self.assertEqual((report["kind"], report["periods"][0]["total"]), (kind, total))
                self.assertEqual([p["period_end"] for p in report["periods"]], [p[2] for p in REVENUE_MIX_LAYOUTS[symbol].periods[:2]])
                self.assertEqual(report["source_url"], REVENUE_MIX_LAYOUTS[symbol].source_url)
                self.assertEqual(report["retrieved_at"], NOW)
                if symbol == "GOOG":
                    self.assertEqual(report["periods"][0]["components"]["hedging"], "-7000000")

    def test_wrong_issuer_dimension_currency_or_nonreconciling_values_fail(self):
        for mutation in (
            lambda html: html.replace("0000320193", "0001045810"),
            lambda html: html.replace("srt:ProductOrServiceAxis", "srt:ProductOrServiceAxisWrong"),
            lambda html: html.replace("iso4217:USD", "iso4217:TWD"),
            lambda html: html.replace(">150</ix:nonFraction>", ">151</ix:nonFraction>"),
            lambda html: html.replace("aapl:IPhoneMember</xbrldi:explicitMember>",
                                      'aapl:IPhoneMember</xbrldi:explicitMember><xbrldi:explicitMember dimension="custom">US</xbrldi:explicitMember>'),
        ):
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                extract_annual_revenue_mix("AAPL", source("AAPL", mutation=mutation), retrieved_at=NOW)
        with self.assertRaises(ValueError):
            extract_annual_revenue_mix("GOOG", replace(source("GOOG"), final_url="https://www.sec.gov/"), retrieved_at=NOW)

    def test_lam_research_uses_filed_thousands_and_requires_the_comparable_quarter(self):
        quarter, layout = QUARTERLY_INLINE_MIX["LRCX"]
        original = source("LRCX", include_prior=True, layout=layout)
        report = extract_quarterly_revenue_mix("LRCX", original, retrieved_at=NOW)
        self.assertEqual(report["fiscal_quarter"], quarter)
        self.assertEqual(report["source_sha256"], sha256(original.body).hexdigest())
        self.assertEqual(report["periods"][0]["components"], {"system_sales": "30000", "customer_support_and_other": "30000"})
        self.assertEqual([period["total"] for period in report["periods"]], ["60000", "60000"])
        for damaged in (source("LRCX", layout=layout),
                        replace(original, body=original.body.replace(b'scale="3"', b'scale="6"')),
                        replace(original, body=original.body.replace(b'>60</ix:nonFraction>', b'>61</ix:nonFraction>', 1))):
            with self.assertRaises(ValueError):
                extract_quarterly_revenue_mix("LRCX", damaged, retrieved_at=NOW)

    def test_additional_breakdowns_require_the_same_fiscal_quarter(self):
        issuers = {"ANET": {"products", "services"}, "MRVL": {"data_center", "communications_and_other"},
                   "ARM": {"license_and_other", "royalties"}, "CLS": {"connectivity_and_cloud", "advanced_technology"}}
        for symbol, fields in issuers.items():
            quarter, layout = QUARTERLY_INLINE_MIX[symbol]
            original = source(symbol, include_prior=True, layout=layout)
            report = extract_quarterly_revenue_mix(symbol, original, retrieved_at=NOW)
            self.assertEqual(report["fiscal_quarter"], quarter)
            self.assertEqual(report["source_sha256"], sha256(original.body).hexdigest())
            self.assertEqual(set(report["periods"][0]["components"]), fields)
            self.assertEqual([period["total"] for period in report["periods"]], ["60000000", "60000000"])
            bad_period = original.body.replace(layout.periods[1][1].encode(), b"2025-01-01")
            wrong_amount = original.body.replace(b">30</ix:nonFraction>", b">31</ix:nonFraction>", 1)
            for body in (bad_period, wrong_amount):
                with self.subTest(symbol=symbol), self.assertRaises(ValueError):
                    extract_quarterly_revenue_mix(symbol, replace(original, body=body), retrieved_at=NOW)

    def test_financial_history_retains_the_original_receipt_across_reopen(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            client = Mock()
            client.monotonic.return_value = 0
            client.company_facts.side_effect = lambda cik, **_: payload(cik, us_gaap={REVENUE: {"units": {"USD": [fact(42)]}}})
            service = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: NOW)
            exhibit = source("GOOG")
            with self.assertRaises(FinancialHistoryUnavailable):
                service.import_annual_revenue_mix("GOOG", exhibit.body, source_url=exhibit.final_url, retrieved_at=NOW, raw_sha256="0" * 64)
            original = sha256(exhibit.body).hexdigest()
            service.import_annual_revenue_mix("GOOG", exhibit.body, source_url=exhibit.final_url, retrieved_at=NOW, raw_sha256=original)
            quarter = source("GOOG", layout=_ALPHABET_Q3, include_prior=True)
            service.import_quarterly_revenue_mix("GOOG", quarter.body, source_url=quarter.final_url, retrieved_at=NOW,
                                                 raw_sha256=sha256(quarter.body).hexdigest())
            restored = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: NOW)
            primary = restored.history("GOOG")
            alias = restored.history("GOOGL", extended=True)
            self.assertEqual(primary["annual_revenue_mix"], alias["annual_revenue_mix"])
            self.assertEqual(primary["quarterly_revenue_mix"], alias["quarterly_revenue_mix"])
            self.assertEqual(primary["quarterly_revenue_mix"]["fiscal_quarter"], 3)
            self.assertEqual([line["period_end"] for line in primary["quarterly_revenue_mix"]["periods"]], ["2026-09-30", "2025-09-30"])
            self.assertNotIn("quarterly_revenue_mix", restored.history("AAPL"))

    def test_expanded_mix_uses_exact_segment_basis_and_does_not_reach_old_readers(self):
        with TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            client = Mock()
            client.monotonic.return_value = 0
            client.company_facts.side_effect = lambda cik, **_: payload(cik, us_gaap={REVENUE: {"units": {"USD": [fact(42)]}}})
            history = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: NOW)
            legacy_headers = ["Authorization: Bearer " + TOKEN, "Kea-Revenue-Breakdown: 2"]
            modern_headers = [*legacy_headers, "Kea-Company-Revenue-Mix: 3"]
            for symbol in sorted(EXPANDED_MIX_SYMBOLS):
                annual = source(symbol, include_prior=True)
                quarter_number, quarter_layout = QUARTERLY_INLINE_MIX[symbol]
                quarter = source(symbol, layout=quarter_layout, include_prior=True)
                for retain, original in ((history.import_annual_revenue_mix, annual), (history.import_quarterly_revenue_mix, quarter)):
                    retain(symbol, original.body, source_url=original.final_url, retrieved_at=NOW, raw_sha256=sha256(original.body).hexdigest())
                restored = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: NOW)
                owner = OwnerResearchService(Mock(), owner_inspection=True, financial_history=restored)
                route = "/owner/v1/financials?symbol=" + symbol
                status, legacy, _ = request(owner, route, headers=legacy_headers)
                self.assertEqual(status, 200)
                self.assertNotIn("annual_revenue_mix", legacy)
                self.assertNotIn("quarterly_revenue_mix", legacy)
                status, modern, _ = request(owner, route, headers=modern_headers)
                self.assertEqual(status, 200)
                annual_mix, quarter_mix = modern.pop("annual_revenue_mix"), modern.pop("quarterly_revenue_mix")
                self.assertEqual(modern, legacy)
                self.assertEqual(annual_mix["source_url"], annual.final_url)
                self.assertEqual(quarter_mix["source_url"], quarter.final_url)
                self.assertEqual(quarter_mix["fiscal_quarter"], quarter_number)
                self.assertEqual([period["fiscal_year"] for period in quarter_mix["periods"]], [p[0] for p in quarter_layout.periods])
                if symbol == "MSFT":
                    self.assertEqual(set(quarter_mix["periods"][0]["components"]), {"agents_and_infra", "devices_and_consumer"})
                    self.assertEqual(set(annual_mix["periods"][0]["components"]),
                                     {"productivity_and_business_processes", "intelligent_cloud", "more_personal_computing"})

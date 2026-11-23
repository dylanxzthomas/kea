from dataclasses import replace
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.annual_revenue_mix import REVENUE_MIX_LAYOUTS, extract_annual_revenue_mix
from backend.documents import FetchResponse
from backend.financial_history import FinancialHistoryUnavailable, OwnerFinancialHistory
from tests.test_financial_history import REVENUE, fact, payload


NOW = "2026-11-23T16:00:00Z"


def source(symbol, *, include_prior=False, mutation=None):
    layout = REVENUE_MIX_LAYOUTS[symbol]
    contexts, facts = [], []
    for year, start, end in layout.periods[:2 if include_prior else 1]:
        inputs = [(name, member, layout.member_concept, 30) for name, member in layout.components]
        total = sum(entry[3] for entry in inputs)
        if layout.hedging:
            inputs.append(("hedging", None, "us-gaap:RevenueNotFromContractWithCustomer", -7))
            total -= 7
        inputs.append(("total", None, layout.total_concept, total))
        for label, member, tag, value in inputs:
            identifier = f"{label}-{year}"
            dimensions = (f'<xbrli:segment><xbrldi:explicitMember dimension="{layout.axis}">{member}'
                          '</xbrldi:explicitMember></xbrli:segment>') if member else ""
            contexts.append(f'<xbrli:context id="{identifier}"><xbrli:entity>'
                            f'<xbrli:identifier scheme="http://www.sec.gov/CIK">{layout.filing.cik}</xbrli:identifier>{dimensions}'
                            f'</xbrli:entity><xbrli:period><xbrli:startDate>{start}</xbrli:startDate>'
                            f'<xbrli:endDate>{end}</xbrli:endDate></xbrli:period></xbrli:context>')
            fmt = '' if label in layout.plain else ' format="ixt:num-dot-decimal"'
            sign = ' sign="-"' if value < 0 else ''
            facts.append(f'<ix:nonFraction name="{tag}" contextRef="{identifier}" unitRef="usd" scale="6"'
                         f'{fmt}{sign}>{abs(value)}</ix:nonFraction>')
    doc = ('<html xmlns:xbrli="http://www.xbrl.org/2003/instance" xmlns:xbrldi="http://xbrl.org/2006/xbrldi" '
           'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL" xmlns:iso4217="http://www.xbrl.org/2003/iso4217" '
           'xmlns:us-gaap="http://fasb.org/us-gaap/2025" xmlns:srt="http://fasb.org/srt/2025" '
           f'{layout.issuer_namespace}><body>'
           '<xbrli:unit id="usd"><xbrli:measure>iso4217:USD</xbrli:measure></xbrli:unit>'
           + ''.join(contexts) + ''.join(facts) + '</body></html>')
    return FetchResponse(200, (mutation(doc) if mutation else doc).encode(), layout.source_url)


class AnnualRevenueMixTests(unittest.TestCase):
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
            restored = OwnerFinancialHistory(client, receipt_dir=root, now=lambda: NOW)
            self.assertEqual(restored.history("GOOG")["annual_revenue_mix"], restored.history("GOOGL", extended=True)["annual_revenue_mix"])
            self.assertNotIn("annual_revenue_mix", restored.history("AAPL"))

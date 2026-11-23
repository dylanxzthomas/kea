from dataclasses import replace
from decimal import Decimal
import unittest

from backend.documents import FetchResponse
from backend.nvda_annual_cash_flow import NVDA_FY2026, NVDA_FY2026_URL, extract_nvda_annual_cash_generation


RETRIEVED = "2026-11-23T15:13:55Z"
REVENUE = "us-gaap:Revenues"
OPERATING = "us-gaap:NetCashProvidedByUsedInOperatingActivities"
PURCHASES = "us-gaap:PaymentsToAcquireProductiveAssets"
PRINCIPAL = "nvda:PaymentsForFinancedPropertyPlantAndEquipmentAndIntangibleAssetsFinancingActivities"


def context(key="current", *, cik=NVDA_FY2026.cik, start="2025-01-27", end="2026-01-25", dimensions=""):
    return (f'<xbrli:context id="{key}"><xbrli:entity><xbrli:identifier scheme="http://www.sec.gov/CIK">'
            f'{cik}</xbrli:identifier>{dimensions}</xbrli:entity><xbrli:period>'
            f'<xbrli:startDate>{start}</xbrli:startDate><xbrli:endDate>{end}</xbrli:endDate>'
            '</xbrli:period></xbrli:context>')


def fact(name, amount, *, key="current", unit="usd", scale="6", format_field="ixt:num-dot-decimal", sign=""):
    format_attr = f' format="{format_field}"' if format_field else ""
    sign_attr = f' sign="{sign}"' if sign else ""
    return (f'<ix:nonFraction name="{name}" contextRef="{key}" unitRef="{unit}"'
            f' scale="{scale}"{sign_attr}{format_attr}>{amount}</ix:nonFraction>')


def totals(key="current"):
    return (fact(REVENUE, "500", key=key), fact(OPERATING, "200", key=key), fact(PURCHASES, "35", key=key),
            fact(PRINCIPAL, "5", key=key, format_field=None))


def filing(*facts, contexts=None):
    html = ('<html xmlns:xbrli="http://www.xbrl.org/2003/instance" '
            'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL" xmlns:iso4217="http://www.xbrl.org/2003/iso4217" '
            'xmlns:nvda="http://www.nvidia.com/20260125" xmlns:us-gaap="http://fasb.org/us-gaap/2025"><body>'
            '<xbrli:unit id="usd"><xbrli:measure>iso4217:USD</xbrli:measure></xbrli:unit>'
            '<xbrli:unit id="cad"><xbrli:measure>iso4217:CAD</xbrli:measure></xbrli:unit>'
            + (context() if contexts is None else contexts) + "".join(facts) + "</body></html>")
    return FetchResponse(200, html.encode(), NVDA_FY2026_URL)


class NVDAAnnualCashFlowTests(unittest.TestCase):
    def extract(self, response):
        return extract_nvda_annual_cash_generation(response, retrieved_at=RETRIEVED)

    def test_exact_intervals_consolidated_currency_and_issuer_definition(self):
        contexts = (context() + context("prior", start="2024-01-29", end="2025-01-26")
                    + context("segment", dimensions="<xbrli:segment>Data center</xbrli:segment>")
                    + context("quarter", start="2025-10-26") + context("other", cik="0000000001"))
        source = filing(*totals(), *totals("prior"), fact(REVENUE, "777", unit="cad"), fact(REVENUE, "777", key="segment"),
                        fact(REVENUE, "777", key="other"), fact(REVENUE, "777", key="quarter"), contexts=contexts)
        current, prior = self.extract(source)
        self.assertEqual([current["period_end"], prior["period_end"]], ["2026-01-25", "2025-01-26"])
        self.assertEqual(current["method"], "nvidia-free-cash-flow-fy2026")
        self.assertEqual(current["source_url"], NVDA_FY2026_URL)
        self.assertEqual(current["retrieved_at"], RETRIEVED)
        self.assertEqual(current["unit"], "USD")
        values = {k: Decimal(v) for k, v in current["values"].items()}
        self.assertEqual(values["revenue"], 500_000_000)
        self.assertEqual(values["operating_cash_flow"] - values["purchases_of_property_equipment_and_intangible_assets"]
                         - values["financed_asset_principal"], 160_000_000)

    def test_omits_conflicted_prior_and_rejects_missing_or_invalid_current_principal(self):
        source = filing(*totals(), *totals("prior"), fact(REVENUE, "4", key="prior"),
                        contexts=context() + context("prior", start="2024-01-29", end="2025-01-26"))
        self.assertEqual(len(self.extract(source)), 1)
        for extra in ((), (fact(PRINCIPAL, "5", unit="cad"),), (fact(PRINCIPAL, "5", scale="0"),),
                      (fact(PRINCIPAL, "5", sign="-"),), (fact(PRINCIPAL, "5,000", format_field=None),)):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                self.extract(filing(*totals()[:3], *extra))

    def test_rejects_source_binding_ambiguity(self):
        valid = filing(*totals())
        for response in (replace(valid, final_url=NVDA_FY2026.index_url), replace(valid, status=403),
                         filing(*totals(), contexts=context() * 2),
                         replace(valid, body=valid.body.replace(b"www.nvidia.com", b"www.example.org"))):
            with self.subTest(response=response.body[:20]), self.assertRaises(ValueError):
                self.extract(response)

    def test_check_requires_distinct_principal_even_if_capex_is_present(self):
        with self.assertRaises(ValueError):
            self.extract(filing(*totals()[:3], fact("us-gaap:PaymentsOfFinanceLeaseLiability", "5")))

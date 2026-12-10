"""Strategy lenses: rule math, edges, the numeric-figures contract, caching and the route. No network."""
import json
import unittest

from backend.analyst import lenses
from backend.analyst.desk import AnalystDesk
from tests.test_analyst_desk import FakeBudget
from tests.test_assistant_api import AssistantFixture, request

NOW = "2026-12-03T12:00:00Z"


def year(y, **values):
    base = {"fiscal_year_end": f"{y}-12-31", "revenue": 100.0, "operating_income": 30.0, "income_tax": 5.0, "net_income": 20.0,
            "equity": 100.0, "long_term_debt": 20.0, "current_debt": 0.0, "cash": 10.0, "short_term_investments": 0.0,
            "depreciation_and_amortization": 5.0, "dividends_paid": 6.0, "dividends_per_share": 1.0, "diluted_shares": 10.0}
    base.update(values)
    return base


def evidence(annual, growth=None, fcf=20.0, ticker="TEST", cik="0000000001"):
    growth = growth if growth is not None else [0.05] * len(annual)
    ratios = [{"fiscal_year_end": row["fiscal_year_end"], "revenue_growth": g, "free_cash_flow": fcf} for row, g in zip(annual, growth)]
    return {"company": {"cik": cik, "ticker": ticker, "short_name": ticker.title(), "name": ticker},
            "annual_figures": annual, "annual_ratios_calculated_by_code": ratios}


class QualityTests(unittest.TestCase):
    def test_roic_after_tax_over_invested_capital(self):
        # tax rate 5/25 = 20%; NOPAT 24; capital 100 + 20 - 10 = 110
        self.assertAlmostEqual(lenses.roic_by_year([year(2025)])[0]["roic"], 24 / 110)

    def test_tax_rate_clamped_and_defaulted(self):
        self.assertAlmostEqual(lenses.roic_by_year([year(2025, income_tax=50.0, net_income=10.0)])[0]["roic"], 30 * 0.65 / 110)
        self.assertAlmostEqual(lenses.roic_by_year([year(2025, income_tax=None)])[0]["roic"], 30 * 0.79 / 110)

    def test_negative_capital_and_missing_debt(self):
        row = lenses.roic_by_year([year(2025, equity=-200.0)])[0]
        self.assertEqual(row["roic"], float("inf"))
        missing = lenses.roic_by_year([year(2025, long_term_debt=None, current_debt=None)])[0]
        self.assertIsNone(missing["roic"])
        self.assertIn("debt not filed", missing["note"])

    def test_passes_and_near_miss(self):
        annual = [year(y) for y in range(2019, 2026)]
        q = lenses.quality(evidence(annual))
        self.assertEqual(q["failed"], [])
        weak = lenses.quality(evidence(annual, growth=[0.05, -0.1, -0.1, 0.05, -0.1, 0.05, 0.05]))
        self.assertEqual(weak["failed"], ["growth"])
        self.assertIn("only 3 of 5", lenses.quality_reason("Test", weak))

    def test_leverage(self):
        self.assertAlmostEqual(lenses.net_debt_to_ebitda(year(2025, long_term_debt=80.0))[0], 70 / 35)
        self.assertLessEqual(lenses.net_debt_to_ebitda(year(2025, long_term_debt=0.0))[0], 0)
        self.assertIsNone(lenses.net_debt_to_ebitda(year(2025, operating_income=-10.0, depreciation_and_amortization=1.0))[0])
        self.assertIsNone(lenses.net_debt_to_ebitda(year(2025, long_term_debt=None, current_debt=None))[0])


class DividendTests(unittest.TestCase):
    def test_streak_payout_and_split(self):
        annual = [year(2016 + i, dividends_per_share=1.0 + i * 0.1) for i in range(10)]
        d = lenses.dividends(evidence(annual))
        self.assertEqual((d["failed"], d["raises"], d["steps"]), ([], 9, 9))
        self.assertAlmostEqual(d["payout"], 6 / 20)
        # A 4-for-1 split in 2020 (shares x4, dividend /4) is not a cut.
        split = [year(2016 + i, dividends_per_share=(1.0 + i * 0.1) / (4 if i >= 4 else 1),
                      diluted_shares=40.0 if i >= 4 else 10.0) for i in range(10)]
        self.assertEqual(lenses.dividends(evidence(split))["failed"], [])

    def test_gaps_cut_the_run_and_short_history(self):
        annual = [year(2016 + i, dividends_per_share=None if i == 6 else 1.0 + i * 0.1) for i in range(10)]
        d = lenses.dividends(evidence(annual))
        self.assertEqual(d["years"], 3)
        self.assertEqual(d["failed"], ["streak"])
        self.assertIn("only have 3 years", lenses.dividend_reason("Test", d))

    def test_missing_paid_is_estimated_and_non_payers_skipped(self):
        annual = [year(2016 + i, dividends_per_share=1.0 + i * 0.1, dividends_paid=None) for i in range(10)]
        d = lenses.dividends(evidence(annual))
        self.assertTrue(d["estimated"])
        self.assertAlmostEqual(d["payout"], 1.9 * 10 / 20)
        self.assertIsNone(lenses.dividends(evidence([year(2025, dividends_per_share=None)])))
        self.assertEqual(lenses.dividends(evidence(annual, fcf=-1.0))["failed"], ["payout"])

    def test_payout_cap(self):
        annual = [year(2016 + i, dividends_per_share=1.0 + i * 0.1, dividends_paid=15.0) for i in range(10)]
        self.assertEqual(lenses.dividends(evidence(annual))["failed"], ["payout"])


class ValueTests(unittest.TestCase):
    def row(self, **values):
        base = {"ticker": "TEST", "company": "Test", "cik": "0000000001", "label": "Buy", "implied_annual_return": 0.11,
                "required_return": 0.07, "current_price": 100.0, "buy_below": 90.0}
        base.update(values)
        return base

    def test_gap_below_and_near(self):
        self.assertTrue(lenses.value(self.row())["passes"])
        self.assertTrue(lenses.value(self.row(implied_annual_return=0.08, current_price=80.0))["passes"])
        near = lenses.value(self.row(implied_annual_return=0.08, current_price=93.0))
        self.assertFalse(near["passes"])
        self.assertIn("within 5%", lenses.value_reason("Test", near))
        self.assertIsNone(lenses.value(self.row(implied_annual_return=0.07, current_price=120.0)))
        self.assertIsNone(lenses.value(self.row(implied_annual_return=None)))


class ComputeTests(unittest.TestCase):
    def test_shape_and_numeric_figures(self):
        ev = {"0000000001": evidence([year(y) for y in range(2016, 2026)])}
        desk_rows = [{"ticker": "TEST", "company": "Test", "cik": "0000000001", "label": "Buy", "implied_annual_return": 0.11,
                      "required_return": 0.07, "current_price": 100.0, "buy_below": 90.0}]
        result = lenses.compute(desk_rows, ev, generated_at=NOW)
        self.assertEqual(result["schema_version"], "analyst-lenses-v1")
        self.assertEqual([l["key"] for l in result["lenses"]], ["quality_compounder", "deep_value", "dividend_growth"])
        for lens in result["lenses"]:
            self.assertTrue(lens["title"] and lens["rule"])
            for company in lens["companies"]:
                self.assertIsInstance(company["passes"], bool)
                self.assertTrue(company["reason"])
                self.assertTrue(all(isinstance(v, float) for v in company["figures"].values()), company["figures"])
                self.assertEqual(company["call"]["label"], "Buy")
        json.dumps(result, allow_nan=False)

    def test_cached_for_a_day(self):
        import tempfile
        from pathlib import Path
        root = Path(tempfile.mkdtemp())
        calls = []

        class Desk:
            def desk(self):
                calls.append(1)
                return {"companies": []}
        clock = ["2026-12-03T08:00:00Z"]
        lens = lenses.Lenses(root, desk=Desk(), evidence_dirs=[root / "none"], now=lambda: clock[0])
        lens.read(); lens.read()
        self.assertEqual(len(calls), 1)
        clock[0] = "2026-12-04T08:00:00Z"
        lens.read()
        self.assertEqual(len(calls), 2)


class LensesRouteTests(AssistantFixture):
    def setUp(self):
        super().setUp()
        desk = AnalystDesk(self.root / "desk", budget=FakeBudget(), pipeline=lambda *a: None, now=lambda: NOW, start_worker=False)
        self.service.analyst_desk = desk

    def test_route(self):
        self.assertEqual(request(self.service, "/owner/v1/analyst-lenses")[0], 404)
        desk = self.service.analyst_desk
        desk.lenses = lenses.Lenses(self.root / "desk", desk=desk, evidence_dirs=[self.root / "none"], now=lambda: NOW)
        status, body, _ = request(self.service, "/owner/v1/analyst-lenses")
        self.assertEqual((status, body["schema_version"]), (200, "analyst-lenses-v1"))
        self.assertTrue(any(l["key"] == "deep_value" for l in body["lenses"]))
        self.assertEqual(request(self.service, "/owner/v1/analyst-lenses?x=1")[0], 400)
        self.assertEqual(request(self.service, "/owner/v1/analyst-lenses", authorization=False)[0], 401)


if __name__ == "__main__":
    unittest.main()

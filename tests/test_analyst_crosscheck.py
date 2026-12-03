import json
import tempfile
import unittest
from pathlib import Path

from backend.analyst import crosscheck


def evidence(ocf=100.0, capex=20.0, sbc=10.0, shares=10.0, debt=50.0, cash=30.0):
    return {"annual_figures": [{"fiscal_year_end": "2025-12-31", "operating_cash_flow": ocf, "capital_expenditure": capex,
                                "stock_based_compensation": sbc, "diluted_shares": shares}],
            "latest_balance_sheet_items": {"long_term_debt": {"as_of": "2025-12-31", "value": debt},
                                           "cash": {"as_of": "2025-12-31", "value": cash}}}


def memo(price=100.0, required=0.08, implied=0.09, base=0.10, cik="0000000001"):
    return {"ticker": "TEST", "cik": cik, "share_price": price, "required_return": required, "implied_annual_return": implied,
            "cases": [{"name": "bear", "earnings_growth": 0.0}, {"name": "base", "earnings_growth": base}]}


class PresentValueTests(unittest.TestCase):
    def test_zero_growth_is_a_known_answer(self):
        # Zero growth for ten years then 2.5% forever, at 8%.
        expected = sum(1 / 1.08 ** t for t in range(1, 11)) + (1.025 / (0.08 - 0.025)) / 1.08 ** 10
        self.assertAlmostEqual(crosscheck.present_value(1.0, 0.0, 0.08), expected, places=9)

    def test_implied_growth_inverts_present_value(self):
        target = crosscheck.present_value(80.0, 0.07, 0.09)
        self.assertAlmostEqual(crosscheck.implied_growth(target, 80.0, 0.09), 0.07, places=3)

    def test_no_solution_for_non_positive_cash_flow(self):
        self.assertIsNone(crosscheck.implied_growth(1000.0, 0.0, 0.08))
        self.assertIsNone(crosscheck.implied_growth(1000.0, -5.0, 0.08))

    def test_rate_must_exceed_terminal_growth(self):
        self.assertIsNone(crosscheck.implied_growth(1000.0, 10.0, 0.02))
        with self.assertRaises(ValueError):
            crosscheck.present_value(1.0, 0.0, 0.02)


class CrossCheckTests(unittest.TestCase):
    def test_inputs_use_operating_cash_flow_minus_capex_and_net_debt(self):
        checks = crosscheck.cross_checks(memo(), evidence())
        self.assertEqual(checks["fcf_used"], 80.0)
        self.assertEqual(checks["inputs"]["market_value"], 1000)
        self.assertEqual(checks["inputs"]["net_debt"], 20.0)
        self.assertEqual(checks["inputs"]["target_value"], 1020)
        self.assertEqual(checks["owner_earnings_yield"], 0.07)
        target = crosscheck.present_value(80.0, checks["reverse_dcf_growth"], 0.08)
        self.assertAlmostEqual(target, 1020, delta=1.0)

    def test_negative_free_cash_flow_says_so(self):
        checks = crosscheck.cross_checks(memo(), evidence(ocf=10.0, capex=30.0))
        self.assertIsNone(checks["reverse_dcf_growth"])
        self.assertIsNone(checks["agrees"])
        self.assertIn("negative", checks["note"])

    def test_missing_inputs(self):
        checks = crosscheck.cross_checks(memo(), evidence(ocf=None))
        self.assertIsNone(checks["fcf_used"])
        self.assertIn("can't run", checks["note"])
        self.assertIsNone(crosscheck.cross_checks(memo(), None))
        self.assertIsNone(crosscheck.cross_checks(memo(price=None), evidence())["inputs"]["market_value"])

    def test_opposed_views_disagree(self):
        # The call says cheap (implied well above required) but the price needs far more growth than the base case.
        checks = crosscheck.cross_checks(memo(implied=0.12, base=0.01), evidence(ocf=30.0, capex=10.0))
        self.assertEqual(checks["multiple_view"], "cheap")
        self.assertEqual(checks["cash_flow_view"], "rich")
        self.assertFalse(checks["agrees"])
        self.assertIn("conviction lower", checks["note"])

    def test_adjacent_views_count_as_agreeing(self):
        checks = crosscheck.cross_checks(memo(implied=0.081), evidence())
        self.assertEqual(checks["multiple_view"], "fair")
        self.assertTrue(checks["agrees"])

    def test_attach_reads_evidence_by_cik_and_leaves_memo_unchanged(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "0000000001.json").write_text(json.dumps(evidence()))
            original = memo()
            served = crosscheck.attach(original, directory=Path(folder))
            self.assertIn("cross_checks", served)
            self.assertNotIn("cross_checks", original)
            self.assertIs(crosscheck.attach(memo(cik="0000000002"), directory=Path(folder))["ticker"], "TEST")


if __name__ == "__main__":
    unittest.main()

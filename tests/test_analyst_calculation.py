"""Offline tests for the analyst calculation layer. No model, network or storage."""
import unittest

from backend.analyst import figures, ratings, risk, value_model

K = 0.07


def cases(*rows):
    return {"earnings_basis": "reported",
            "cases": [{"name": n, "weight": w, "earnings_growth": g, "return_on_new_investment": r, "advantage_years": y}
                      for n, w, g, r, y in rows]}


class ImpliedReturnTests(unittest.TestCase):
    ROWS = (("bear", 0.3, 0.02, 0.10, 3), ("base", 0.5, 0.10, 0.30, 8), ("bull", 0.2, 0.18, 0.40, 12))

    def evaluate(self, price, required):
        return ratings.evaluate(cases(*self.ROWS), share_price=price, required_return=required,
                                reported_earnings_per_share=5.0, revenue_per_share=None)

    def test_a_stock_at_its_warranted_multiple_implies_the_rate_used(self):
        multiple = value_model.warranted_multiple(0.08, 0.25, 10, K)
        self.assertAlmostEqual(value_model.implied_return(multiple, [(1, 0.08, 0.25, 10)]), K, places=3)

    def test_a_higher_price_implies_a_lower_return(self):
        rows = [(w, g, r, y) for _, w, g, r, y in self.ROWS]
        returns = [value_model.implied_return(m, rows) for m in (10, 20, 40)]
        self.assertEqual(returns, sorted(returns, reverse=True))

    def test_it_does_not_depend_on_the_required_return(self):
        low, high = self.evaluate(100, 0.06), self.evaluate(100, 0.09)
        self.assertEqual(low["implied_annual_return"], high["implied_annual_return"])
        # ... so the gap moves by exactly the change in the required return.
        self.assertAlmostEqual(low["implied_minus_required"] - high["implied_minus_required"], 0.03, places=4)

    def test_the_holding_period_gap_moves_by_more_than_the_change(self):
        low, high = self.evaluate(100, 0.06), self.evaluate(100, 0.09)
        swing = (low["expected_annual_return"] - 0.06) - (high["expected_annual_return"] - 0.09)
        self.assertGreater(swing, 0.03)

    def test_the_price_that_offers_a_return_is_consistent_with_the_implied_return(self):
        out = self.evaluate(100, 0.07)
        at_required = out["price_that_offers"]["required_return"]
        self.assertAlmostEqual(self.evaluate(at_required, 0.07)["implied_annual_return"], 0.07, places=3)
        prices = [out["price_that_offers"]["investor_targets"][t] for t in sorted(out["price_that_offers"]["investor_targets"])]
        self.assertEqual(prices, sorted(prices, reverse=True))   # a higher target needs a lower price

    def test_no_cases_or_a_bad_multiple(self):
        self.assertIsNone(value_model.implied_return(0, [(1, 0.05, 0.2, 5)]))
        self.assertIsNone(value_model.implied_return(15, []))


class ValueModelTests(unittest.TestCase):
    def test_no_advantage_gives_the_steady_state_multiple(self):
        self.assertAlmostEqual(value_model.warranted_multiple(0.10, 0.30, 0, K), 1 / K)

    def test_growth_at_the_required_return_adds_nothing(self):
        # Growth only creates value when new money earns more than it costs. The first
        # year's growth is already paid for, so every later year is worth the same as one.
        one_year = value_model.warranted_multiple(0.05, K, 1, K)
        self.assertAlmostEqual(one_year, 1.05 / K, places=6)
        self.assertAlmostEqual(value_model.warranted_multiple(0.05, K, 15, K), one_year, places=6)

    def test_more_years_of_a_real_advantage_are_worth_more(self):
        values = [value_model.warranted_multiple(0.10, 0.30, years, K) for years in (0, 5, 10, 20)]
        self.assertEqual(values, sorted(values))
        self.assertGreater(values[-1], values[0])

    def test_a_higher_return_on_new_investment_is_worth_more(self):
        self.assertGreater(value_model.warranted_multiple(0.10, 0.40, 10, K), value_model.warranted_multiple(0.10, 0.15, 10, K))

    def test_growth_that_outruns_returns_must_be_paid_for(self):
        self.assertGreater(value_model.reinvestment_rate(0.30, 0.10), 1)
        self.assertLess(value_model.warranted_multiple(0.30, 0.10, 5, K), value_model.warranted_multiple(0.30, 0.60, 5, K))

    def test_fractional_years_fall_between_whole_years(self):
        low, mid, high = (value_model.warranted_multiple(0.10, 0.30, y, K) for y in (7, 7.5, 8))
        self.assertTrue(low < mid < high)

    def test_implied_years_inverts_the_warranted_multiple(self):
        multiple = value_model.warranted_multiple(0.10, 0.30, 12, K)
        self.assertAlmostEqual(value_model.implied_years(multiple, 0.10, 0.30, K), 12, delta=0.11)

    def test_implied_years_explains_when_there_is_no_number(self):
        self.assertTrue(str(value_model.implied_years(10, 0.10, 0.30, K)).startswith("none"))
        self.assertTrue(str(value_model.implied_years(30, 0.10, 0.05, K)).startswith("never"))
        self.assertTrue(str(value_model.implied_years(5000, 0.02, 0.08, K)).startswith("more than"))

    def test_a_fairly_priced_stock_returns_the_required_return_for_any_hold(self):
        fair = value_model.warranted_multiple(0.09, 0.25, 14, K)
        for holding in (1, 3, 5, 10):
            with self.subTest(holding=holding):
                self.assertAlmostEqual(value_model.holding_return(fair, 0.09, 0.25, 14, K, holding)["annual_return"], K, places=3)

    def test_paying_more_lowers_the_return(self):
        fair = value_model.warranted_multiple(0.09, 0.25, 14, K)
        cheap = value_model.holding_return(fair * 0.8, 0.09, 0.25, 14, K, 3)["annual_return"]
        dear = value_model.holding_return(fair * 1.2, 0.09, 0.25, 14, K, 3)["annual_return"]
        self.assertTrue(cheap > K > dear)

    def test_a_longer_hold_dilutes_a_mispricing(self):
        dear = value_model.warranted_multiple(0.09, 0.25, 14, K) * 1.3
        three = value_model.holding_return(dear, 0.09, 0.25, 14, K, 3)["annual_return"]
        ten = value_model.holding_return(dear, 0.09, 0.25, 14, K, 10)["annual_return"]
        self.assertTrue(three < ten < K)


class RiskTests(unittest.TestCase):
    def test_the_market_is_fairly_priced_at_its_own_required_return(self):
        k = risk.market_required_return(25.4)
        self.assertAlmostEqual(value_model.warranted_multiple(0.06, 0.18, 20, k), 25.4, places=1)

    def test_assuming_a_shorter_advantage_lowers_the_required_return(self):
        self.assertLess(risk.market_required_return(25.4, advantage_years=10), risk.market_required_return(25.4, advantage_years=20))

    def test_a_steady_company_gets_no_premium(self):
        out = risk.risk_premium([5, 6, 7, 8, 9, 10], [0.30, 0.31, 0.30, 0.29, 0.30, 0.31], [0.05] * 6, total_debt=10, operating_income=20)
        self.assertEqual(out["premium"], -0.005)
        self.assertEqual(len(out["reasons"]), 1)

    def test_losses_unstable_margins_and_debt_add_up(self):
        out = risk.risk_premium([-3, -2, 1, -4, 2, -1], [-0.3, -0.1, 0.05, -0.2, 0.1, -0.05], [0.2, -0.15, 0.3, 0.1, 0.0, 0.1],
                                total_debt=50, operating_income=-5)
        self.assertEqual(out["premium"], 0.035)   # capped at four points, less the half point
        self.assertGreaterEqual(len(out["reasons"]), 4)

    def test_a_lender_is_not_judged_on_debt(self):
        out = risk.risk_premium([5, 6, 7, 8, 9], [0.3] * 5, [0.05] * 5, total_debt=10_000, operating_income=1, is_lender=True)
        self.assertEqual(out["premium"], 0.0)

    def test_missing_values_are_ignored(self):
        out = risk.risk_premium([None, 5, None, 7], [None, 0.3], [None, 0.05], total_debt=None, operating_income=None)
        self.assertEqual(out["premium"], -0.005)


class RatingTests(unittest.TestCase):
    def setUp(self):
        self.fair = value_model.warranted_multiple(0.09, 0.25, 14, K)
        self.scenarios = cases(("base", 1.0, 0.09, 0.25, 14))

    def evaluate(self, price, scenarios="default", **kwargs):
        defaults = dict(share_price=price, required_return=K, reported_earnings_per_share=1.0, revenue_per_share=10.0)
        return ratings.evaluate(self.scenarios if scenarios == "default" else scenarios, **{**defaults, **kwargs})

    def test_a_fair_price_is_a_hold_at_every_holding_period(self):
        out = self.evaluate(self.fair)
        self.assertEqual(out["rating"], "Hold")
        self.assertEqual({v["rating"] for v in out["by_holding_years"].values()}, {"Hold"})

    def test_ratings_follow_the_price(self):
        self.assertIn(self.evaluate(self.fair * 0.7)["rating"], ("Buy", "Strong Buy"))
        self.assertIn(self.evaluate(self.fair * 1.4)["rating"], ("Avoid", "Strong Avoid"))

    def test_thresholds(self):
        self.assertEqual([ratings.rating_for(g) for g in (0.06, 0.02, 0.0, -0.02, -0.021, -0.06, -0.0601)],
                         ["Strong Buy", "Buy", "Hold", "Hold", "Avoid", "Avoid", "Strong Avoid"])

    def test_price_levels_are_ordered_and_consistent(self):
        levels = self.evaluate(self.fair)["price_levels"]
        self.assertTrue(levels["buy_below"] < levels["priced_about_right_at"] < levels["avoid_above"])
        self.assertAlmostEqual(levels["priced_about_right_at"], self.fair, delta=self.fair * 0.002)
        # Buying exactly at the buy-below price earns two points more than required.
        self.assertAlmostEqual(self.evaluate(levels["buy_below"])["expected_annual_return"], K + 0.02, places=3)

    def test_weights_blend_the_cases(self):
        blend = cases(("bear", 0.5, 0.03, 0.10, 4), ("bull", 0.5, 0.15, 0.40, 20))
        low = self.evaluate(self.fair, cases(("bear", 1, 0.03, 0.10, 4)))["expected_annual_return"]
        high = self.evaluate(self.fair, cases(("bull", 1, 0.15, 0.40, 20)))["expected_annual_return"]
        self.assertAlmostEqual(self.evaluate(self.fair, blend)["expected_annual_return"], (low + high) / 2, places=3)

    def test_investor_targets(self):
        out = self.evaluate(self.fair * 0.7)["by_holding_years"][3]
        self.assertTrue(out["clears_investor_target"][0.06])
        self.assertFalse(self.evaluate(self.fair * 1.4)["by_holding_years"][3]["clears_investor_target"][0.10])

    def test_the_one_year_view_carries_a_caution(self):
        out = self.evaluate(self.fair)["by_holding_years"]
        self.assertIn("caution", out[1])
        self.assertNotIn("caution", out[3])

    def test_a_normal_margin_replaces_reported_earnings(self):
        scenarios = {**self.scenarios, "earnings_basis": "normal_margin", "normal_net_margin": 0.2}
        out = self.evaluate(40.0, scenarios, reported_earnings_per_share=-3.0)
        self.assertEqual(out["earnings_per_share_used"], 2.0)
        self.assertEqual(out["multiple_today"], 20.0)

    def test_unusable_cases_are_refused_with_a_reason(self):
        bad = [
            (None, {}),
            (self.scenarios, {"reported_earnings_per_share": -1.0}),
            ({**self.scenarios, "earnings_basis": "normal_margin"}, {}),
            ({**self.scenarios, "earnings_basis": "guess"}, {}),
            ({"cases": []}, {}),
            (cases(("base", 1, "fast", 0.2, 10)), {}),
            (cases(("base", 1, 0.1, -0.2, 10)), {}),
            (cases(("base", 0, 0.1, 0.2, 10)), {}),
            (self.scenarios, {"share_price": 0}),
        ]
        for scenarios, overrides in bad:
            with self.subTest(scenarios=scenarios, overrides=overrides):
                with self.assertRaises(ratings.CaseError):
                    self.evaluate(overrides.pop("share_price", 20.0), scenarios, **overrides)


class FigureCheckTests(unittest.TestCase):
    TABLES = (("annual_figures", "fiscal_year_end"), ("quarters", "quarter_end"))
    EVIDENCE = {
        "annual_figures": [{"fiscal_year_end": "2025-12-31", "net_income": 57_000.0, "revenue": 180_000.0}],
        "quarters": [{"quarter_end": "2025-12-31", "net_income": 12_977.0}],
        "valuation": {"market_value": 849_800.0},
    }

    def check(self, *items):
        return figures.check_figures(list(items), self.EVIDENCE, self.TABLES)

    def test_a_date_that_is_both_a_year_end_and_a_quarter_end_matches_either(self):
        out = self.check({"field": "net_income", "period": "2025-12-31", "value": 57_000},
                         {"field": "net_income", "period": "2025-12-31", "value": 12_977})
        self.assertEqual(out["counts"]["exact"], 2)

    def test_a_value_that_differs_is_wrong(self):
        out = self.check({"field": "revenue", "period": "2025-12-31", "value": 190_000})
        self.assertEqual(out["counts"]["wrong"], 1)
        self.assertEqual(out["problems"][0]["expected"], [180_000.0])

    def test_small_rounding_is_allowed(self):
        self.assertEqual(self.check({"field": "revenue", "period": "2025-12-31", "value": 180_500})["counts"]["exact"], 1)

    def test_a_value_found_elsewhere_is_loose(self):
        self.assertEqual(self.check({"field": "market_value", "period": "latest", "value": 849_800})["counts"]["loose"], 1)

    def test_an_invented_value_is_untraceable(self):
        out = self.check({"field": "market_value", "period": "latest", "value": 123}, {"field": "x", "period": "y", "value": "big"}, "nonsense")
        self.assertEqual(out["counts"]["untraceable"], 3)
        self.assertEqual(out["total"], 3)

    def test_nothing_cited(self):
        self.assertEqual(self.check()["total"], 0)
        self.assertEqual(figures.check_figures(None, self.EVIDENCE, self.TABLES)["total"], 0)


if __name__ == "__main__":
    unittest.main()

"""Offline tests for the analyst evidence shaping."""
import unittest

from backend.analyst import evidence, ratings, risk, value_model


def year(end, revenue, net_income, **extra):
    row = {"fiscal_year_end": end, "revenue": revenue, "net_income": net_income, "operating_income": net_income * 1.3,
           "operating_cash_flow": net_income * 1.2, "capital_expenditure": net_income * 0.3, "stock_based_compensation": net_income * 0.1,
           "equity": net_income * 4, "total_assets": revenue * 1.5, "total_liabilities": revenue * 0.9, "diluted_shares": 100.0,
           "eps_diluted": net_income / 100.0, "dividends_paid": net_income * 0.2, "buybacks": net_income * 0.3,
           "long_term_debt": net_income * 0.5, "current_debt": 0.0}
    row.update(extra)
    return row


STEADY = [year(f"20{20 + i}-12-31", 1000.0 * 1.08 ** i, 100.0 * 1.08 ** i) for i in range(6)]


class RatioTests(unittest.TestCase):
    def test_growth_margins_and_cash_flow(self):
        ratios = evidence.annual_ratios(STEADY)
        self.assertIsNone(ratios[0]["revenue_growth"])
        self.assertAlmostEqual(ratios[1]["revenue_growth"], 0.08, places=4)
        self.assertAlmostEqual(ratios[-1]["net_margin"], 0.10, places=4)
        self.assertAlmostEqual(ratios[-1]["return_on_equity"], 0.25, places=4)
        last = STEADY[-1]["net_income"]
        self.assertAlmostEqual(ratios[-1]["free_cash_flow"], last * 0.9)
        self.assertAlmostEqual(ratios[-1]["free_cash_flow_after_stock_based_compensation"], last * 0.8)
        self.assertAlmostEqual(ratios[-1]["total_debt"], last * 0.5)

    def test_missing_values_give_none_not_errors(self):
        ratios = evidence.annual_ratios([{"fiscal_year_end": "2025-12-31", "revenue": None, "net_income": -5.0},
                                         {"fiscal_year_end": "2026-12-31", "revenue": 10.0, "net_income": -1.0, "equity": -3.0}])
        self.assertIsNone(ratios[1]["revenue_growth"])
        self.assertIsNone(ratios[1]["return_on_equity"])
        self.assertIsNone(ratios[1]["free_cash_flow"])
        self.assertIsNone(ratios[1]["cash_conversion_ocf_over_net_income"])
        self.assertEqual(evidence.annual_ratios([]), [])


class ValuationTests(unittest.TestCase):
    def setUp(self):
        self.ratios = evidence.annual_ratios(STEADY)
        self.block = evidence.valuation(30.0, STEADY, self.ratios, shares=100.0,
                                        balance={"cash": 50.0, "long_term_debt": 80.0, "equity": 600.0})

    def test_market_value_and_multiples(self):
        earnings = STEADY[-1]["eps_diluted"]
        self.assertEqual(self.block["market_value"], 3000)
        self.assertEqual(self.block["enterprise_value"], 3030)
        self.assertAlmostEqual(self.block["per_share"]["earnings_per_share"]["value"], round(earnings, 4))
        self.assertAlmostEqual(self.block["per_share"]["earnings_per_share"]["multiple"], round(30.0 / round(earnings, 4), 4))
        self.assertAlmostEqual(self.block["per_share"]["book_value_per_share"]["value"], 6.0)
        self.assertAlmostEqual(self.block["growth_delivered"]["revenue_annual_growth_last_5_years"], 0.08, places=4)

    def test_trailing_figures_take_priority(self):
        block = evidence.valuation(30.0, STEADY, self.ratios, shares=100.0, trailing={"eps_diluted": 2.0, "revenue": 1600.0})
        self.assertEqual(block["per_share"]["earnings_per_share"]["value"], 2.0)
        self.assertEqual(block["per_share"]["revenue_per_share"]["value"], 16.0)

    def test_a_loss_has_no_earnings_multiple(self):
        loss = [year("2026-12-31", 500.0, -40.0)]
        block = evidence.valuation(10.0, loss, evidence.annual_ratios(loss), shares=100.0)
        self.assertIsNone(block["per_share"]["earnings_per_share"]["multiple"])
        self.assertEqual(block["per_share"]["revenue_per_share"]["multiple"], 2.0)

    def test_no_price_or_no_shares(self):
        self.assertIsNone(evidence.valuation(None, STEADY, self.ratios, shares=100.0))
        self.assertIn("note", evidence.valuation(30.0, STEADY, self.ratios, shares=None))


class MultipleModelTests(unittest.TestCase):
    def setUp(self):
        self.ratios = evidence.annual_ratios(STEADY)
        self.block = evidence.valuation(30.0, STEADY, self.ratios, shares=100.0, balance={"equity": 600.0})
        self.model = evidence.multiple_model(self.block, STEADY, self.ratios, market_multiple=25.4)

    def test_a_steady_company_gets_the_market_return_less_half_a_point(self):
        self.assertAlmostEqual(self.model["required_return"], risk.market_required_return(25.4) - 0.005, places=4)
        self.assertAlmostEqual(self.model["steady_state_multiple"], round(1 / self.model["required_return"], 1))

    def test_the_table_agrees_with_the_value_model(self):
        multiple, required = self.model["multiple_of_reported_earnings_today"], self.model["required_return"]
        self.assertEqual(self.model["years_of_advantage_the_price_pays_for"][0.10][0.35],
                         value_model.implied_years(multiple, 0.10, 0.35, required))

    def test_a_riskier_record_raises_the_required_return(self):
        rough = [year(f"20{20 + i}-12-31", 1000.0, n) for i, n in enumerate((-50.0, 20.0, -30.0, 40.0, -10.0, 15.0))]
        ratios = evidence.annual_ratios(rough)
        block = evidence.valuation(30.0, rough, ratios, shares=100.0)
        self.assertGreater(evidence.multiple_model(block, rough, ratios, market_multiple=25.4)["required_return"], self.model["required_return"])

    def test_a_loss_maker_has_no_table_but_still_has_a_required_return(self):
        loss = [year("2026-12-31", 500.0, -40.0)]
        ratios = evidence.annual_ratios(loss)
        model = evidence.multiple_model(evidence.valuation(10.0, loss, ratios, shares=100.0), loss, ratios, market_multiple=25.4)
        self.assertIsNone(model["years_of_advantage_the_price_pays_for"])
        self.assertIsNone(model["reported_earnings_per_share"])
        self.assertEqual(model["revenue_per_share"], 5.0)

    def test_no_valuation_means_no_model(self):
        self.assertIsNone(evidence.multiple_model(None, STEADY, self.ratios, market_multiple=25.4))
        self.assertIsNone(evidence.multiple_model({"share_price_usd": 30.0, "note": "no shares"}, STEADY, self.ratios, market_multiple=25.4))

    def test_the_model_feeds_the_rating_calculation(self):
        scenarios = {"earnings_basis": "reported", "cases": [
            {"name": "base", "weight": 1, "earnings_growth": 0.08, "return_on_new_investment": 0.25, "advantage_years": 10}]}
        out = ratings.evaluate(scenarios, share_price=self.model["share_price_usd"], required_return=self.model["required_return"],
                               reported_earnings_per_share=self.model["reported_earnings_per_share"],
                               revenue_per_share=self.model["revenue_per_share"])
        self.assertIn(out["rating"], ratings.RATINGS)
        self.assertEqual(out["multiple_today"], self.model["multiple_of_reported_earnings_today"])


if __name__ == "__main__":
    unittest.main()

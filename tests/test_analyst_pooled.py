import unittest

from backend.analyst import pooled


def cases(growth, roi, years=8.0, weights=(0.3, 0.5, 0.2)):
    return [{"name": n, "weight": w, "earnings_growth": g, "return_on_new_investment": r, "advantage_years": years}
            for n, w, g, r in zip(("bear", "base", "bull"), weights, growth, roi)]


class PooledTests(unittest.TestCase):
    def test_inputs_are_averaged_by_case_name(self):
        a = cases((0.02, 0.18, 0.25), (0.03, 0.10, 0.18))
        b = list(reversed(cases((0.04, 0.13, 0.23), (0.04, 0.15, 0.25), weights=(0.3, 0.45, 0.25))))
        out = {c["name"]: c for c in pooled.average_cases([a, b])}
        self.assertAlmostEqual(out["base"]["earnings_growth"], 0.155)
        self.assertAlmostEqual(out["base"]["return_on_new_investment"], 0.125)
        self.assertAlmostEqual(out["bull"]["weight"], 0.225)
        self.assertAlmostEqual(sum(c["weight"] for c in out.values()), 1.0)

    def test_one_run_is_returned_unchanged(self):
        a = cases((0.02, 0.1, 0.2), (0.1, 0.2, 0.3))
        self.assertEqual(pooled.average_cases([a]), a)

    def test_runs_with_different_cases_are_refused(self):
        a = cases((0.02, 0.1, 0.2), (0.1, 0.2, 0.3))
        with self.assertRaises(pooled.PoolError):
            pooled.average_cases([a, a[:2]])
        with self.assertRaises(pooled.PoolError):
            pooled.average_cases([])

    def test_starting_earnings(self):
        self.assertAlmostEqual(pooled.average_starting_earnings([0.2241, 0.3585]), 0.2913)
        with self.assertRaises(pooled.PoolError):
            pooled.average_starting_earnings([1.0, -0.5])

    def test_runs_agree_within_the_spread(self):
        self.assertTrue(pooled.runs_agree([0.0707, 0.0705], 0.0112)["agree"])
        out = pooled.runs_agree([0.0496, 0.0678], 0.0112)
        self.assertFalse(out["agree"])
        self.assertEqual(out["largest_difference"], 0.0182)

    def test_disagreement_lowers_conviction(self):
        base = {"level": "high", "failed": [], "checks": {"growth is funded by the business's own returns": True, "every cited figure traced to the evidence": True}}
        self.assertEqual(pooled.with_agreement(base, {"agree": True})["level"], "high")
        out = pooled.with_agreement(base, {"agree": False})
        self.assertEqual(out["level"], "medium")
        self.assertEqual(out["failed"], ["separate runs of the analysis agree within the calibration spread"])
        fragile = {"level": "low", "failed": ["growth is funded by the business's own returns"], "checks": {"growth is funded by the business's own returns": False}}
        self.assertEqual(pooled.with_agreement(fragile, {"agree": True})["level"], "low")

    def one_run(self, growth, roi, earnings=1.0, lead=None):
        return {"cases": cases(growth, roi), "earnings_per_share": earnings, "figure_problems": 0, "lead": lead}

    def test_publish_from_one_run_matches_the_single_calculation(self):
        from backend.analyst import ratings
        one = self.one_run((0.03, 0.10, 0.15), (0.12, 0.25, 0.35))
        out = pooled.publish([one], share_price=20.0, required_return=0.07, calibration_spread=0.0112)
        alone = ratings.evaluate({"earnings_basis": "reported", "cases": one["cases"]}, share_price=20.0, required_return=0.07,
                                 reported_earnings_per_share=1.0, revenue_per_share=None)
        self.assertEqual(out["implied_annual_return"], alone["implied_annual_return"])
        self.assertEqual(out["single_run_implied_returns"], [alone["implied_annual_return"]])
        self.assertTrue(out["runs_agree"]["agree"])

    def test_publish_averages_and_reports_disagreement(self):
        low = self.one_run((0.00, 0.06, 0.10), (0.12, 0.25, 0.35), earnings=0.8)
        high = self.one_run((0.06, 0.16, 0.24), (0.12, 0.25, 0.35), earnings=1.2)
        out = pooled.publish([low, high], share_price=20.0, required_return=0.07, calibration_spread=0.0112)
        self.assertEqual(out["runs"], 2)
        self.assertAlmostEqual(out["earnings_per_share"], 1.0)
        self.assertAlmostEqual(next(c for c in out["cases"] if c["name"] == "base")["earnings_growth"], 0.11)
        a, b = out["single_run_implied_returns"]
        self.assertTrue(a < out["implied_annual_return"] < b)
        self.assertFalse(out["runs_agree"]["agree"])
        self.assertIn("separate runs of the analysis agree within the calibration spread", out["conviction"]["failed"])
        self.assertNotEqual(out["conviction"]["level"], "high")

    def test_publish_uses_the_averaged_lead_for_the_challenger_check(self):
        lead = {"cases": cases((0.03, 0.10, 0.15), (0.12, 0.25, 0.35)), "earnings_per_share": 1.0}
        moved = self.one_run((0.10, 0.20, 0.28), (0.12, 0.25, 0.35), lead=lead)
        out = pooled.publish([moved, moved], share_price=20.0, required_return=0.07, calibration_spread=0.0112)
        self.assertFalse(out["conviction"]["checks"]["the challengers moved the implied return by less than the calibration spread"])
        without = pooled.publish([self.one_run((0.10, 0.20, 0.28), (0.12, 0.25, 0.35))], share_price=20.0, required_return=0.07, calibration_spread=0.0112)
        self.assertNotIn("the challengers moved the implied return by less than the calibration spread", without["conviction"]["checks"])

    def test_publish_refuses_no_runs(self):
        with self.assertRaises(pooled.PoolError):
            pooled.publish([], share_price=20.0, required_return=0.07, calibration_spread=0.0112)


if __name__ == "__main__":
    unittest.main()

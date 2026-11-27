"""Offline tests for analyst labels and conviction."""
import unittest

from backend.analyst import conviction


def case(name, growth, roi, gap):
    return {"name": name, "earnings_growth": growth, "return_on_new_investment": roi, "annual_return_minus_required": gap}


SOUND = [case("bear", 0.03, 0.15, -0.04), case("base", 0.08, 0.25, 0.05), case("bull", 0.12, 0.30, 0.12)]


class RelativeLabelTests(unittest.TestCase):
    def test_quotas(self):
        labels = conviction.relative_labels({i: i / 100 for i in range(30)})
        counts = [list(labels.values()).count(name) for name in conviction.LABELS]
        self.assertEqual(counts, [3, 6, 12, 6, 3])

    def test_the_best_gap_gets_the_best_label(self):
        labels = conviction.relative_labels({"low": -0.2, "mid": 0.0, "high": 0.3, **{i: 0.01 * i for i in range(1, 8)}})
        self.assertEqual(labels["high"], "Strong Buy")
        self.assertEqual(labels["low"], "Strong Avoid")

    def test_labels_do_not_change_when_every_gap_shifts(self):
        gaps = {i: (i * 7 % 30) / 100 for i in range(30)}
        shifted = {k: v - 0.05 for k, v in gaps.items()}   # what a different market calibration does, roughly
        self.assertEqual(conviction.relative_labels(gaps), conviction.relative_labels(shifted))

    def test_a_small_set_still_labels_everyone(self):
        labels = conviction.relative_labels({"a": 0.1, "b": -0.1, "c": 0.0})
        self.assertEqual(set(labels), {"a", "b", "c"})
        self.assertEqual(conviction.relative_labels({}), {})


class SpearmanTests(unittest.TestCase):
    def test_same_order_and_reversed_order(self):
        a = {i: i for i in range(10)}
        self.assertEqual(conviction.spearman(a, {i: i * 3 + 1 for i in range(10)}), 1.0)
        self.assertEqual(conviction.spearman(a, {i: -i for i in range(10)}), -1.0)

    def test_only_shared_companies_count(self):
        self.assertEqual(conviction.spearman({"a": 1, "b": 2, "c": 3}, {"a": 5, "b": 6, "z": 0}), 1.0)


class ConvictionTests(unittest.TestCase):
    def assess(self, **overrides):
        args = dict(labels_by_calibration=["Buy", "Buy", "Buy"], cases=SOUND, expected_minus_required=0.045, figure_problems=0)
        return conviction.conviction(**{**args, **overrides})

    def test_every_check_passing_is_high(self):
        out = self.assess()
        self.assertEqual(out["level"], "high")
        self.assertEqual(out["failed"], [])

    def test_one_failed_check_is_medium(self):
        self.assertEqual(self.assess(labels_by_calibration=["Buy", "Hold", "Buy"])["level"], "medium")
        self.assertEqual(self.assess(figure_problems=2)["level"], "medium")

    def test_two_failed_checks_are_low(self):
        self.assertEqual(self.assess(labels_by_calibration=["Buy", "Hold", "Buy"], figure_problems=1)["level"], "low")

    def test_growth_that_outruns_returns_is_fragile_and_never_better_than_low(self):
        fragile = [case("base", 0.40, 0.10, 0.05)]
        self.assertTrue(conviction.fragile(fragile))
        self.assertFalse(conviction.fragile(SOUND))
        self.assertEqual(self.assess(cases=fragile)["level"], "low")

    def test_a_base_case_pointing_the_other_way_fails_a_check(self):
        cases = [case("bear", 0.03, 0.15, -0.20), case("base", 0.08, 0.25, -0.03), case("bull", 0.30, 0.50, 0.60)]
        self.assertIn("the base case alone points the same way as the weighted result", self.assess(cases=cases)["failed"])

    def test_near_the_required_return_direction_is_not_tested(self):
        cases = [case("base", 0.08, 0.25, -0.01)]
        self.assertEqual(self.assess(cases=cases, expected_minus_required=0.01)["level"], "high")

    def test_a_rating_the_challengers_moved_far_loses_conviction(self):
        self.assertEqual(self.assess(lead_label="Strong Avoid", label="Buy")["level"], "medium")
        self.assertEqual(self.assess(lead_label="Hold", label="Buy")["level"], "high")


if __name__ == "__main__":
    unittest.main()

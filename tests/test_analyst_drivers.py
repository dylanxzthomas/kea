"""Offline tests for verifying driver readings, testing them against history and checking a memo is built on them."""
import unittest

from backend.analyst import drivers

RELEASE = "Data Center revenue was a record $51.2 billion, up 66% from a year ago.\nGAAP gross margin was 73.4%."


class VerifyTests(unittest.TestCase):
    def test_keeps_a_reading_found_in_its_quote_and_release(self):
        out = drivers.verify_readings([{"driver": "data center revenue", "period_end": "2026-10-25", "value": 51.2,
                                        "quote": "Data Center revenue was a record $51.2 billion, up 66% from a year ago."}], RELEASE)
        self.assertEqual(len(out["kept"]), 1)

    def test_rejects_a_wrong_figure_an_invented_quote_and_a_missing_number(self):
        out = drivers.verify_readings([
            {"driver": "d", "period_end": "p", "value": 52.1, "quote": "Data Center revenue was a record $51.2 billion, up 66% from a year ago."},
            {"driver": "d", "period_end": "p", "value": 51.2, "quote": "Data Center revenue reached an all-time high of $51.2 billion this quarter."},
            {"driver": "d", "period_end": "p", "value": None, "quote": "GAAP gross margin was 73.4%."}], RELEASE)
        self.assertEqual([r["why"] for r in out["rejected"]], ["figure not found in its quote", "quote not found in the release", "no number"])
        self.assertEqual(out["kept"], [])


class SeriesTests(unittest.TestCase):
    def test_orders_by_period_and_keeps_the_later_reading_of_a_period(self):
        readings = [{"driver": "a", "period_end": "2026-06-30", "value": 2}, {"driver": "a", "period_end": "2026-03-31", "value": 1},
                    {"driver": "a", "period_end": "2026-06-30", "value": 3}, {"driver": "b", "period_end": "2026-06-30", "value": 9}]
        self.assertEqual(drivers.series(readings, "a"), [{"period_end": "2026-03-31", "value": 1.0}, {"period_end": "2026-06-30", "value": 3.0}])


def quarters(n):
    out = []
    for i in range(n):
        year, month = 2024 + i // 4, (i % 4) * 3 + 3
        out.append(f"{year}-{month:02d}-28")
    return out


class HistoryTests(unittest.TestCase):
    def run_test(self, values, growth, ends=None):
        ends = ends or quarters(len(values))
        return drivers.history_test([{"period_end": e, "value": v} for e, v in zip(ends, values) if v is not None],
                                    [{"quarter_end": e, "revenue_growth_vs_year_ago": g, "operating_margin": 0.3} for e, g in zip(quarters(len(growth)), growth)])

    def test_a_driver_that_moved_with_revenue_growth_in_level_and_change(self):
        values = [10, 12, 11, 15, 14, 18, 17, 22, 20, 26, 24, 30]
        out = self.run_test(values, [v / 100 for v in values])
        self.assertEqual(out["verdict"], "moved with results, in level and in quarter-to-quarter change")
        self.assertEqual(out["strongest_in_changes"]["when"], "same quarter")
        self.assertGreater(out["strongest_in_changes"]["correlation"], 0.99)

    def test_a_shared_trend_alone_is_labelled_as_level_only(self):
        values = [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21]
        wobble = [0.004, -0.004, 0.004, 0.004, -0.004, -0.004, 0.004, -0.004, -0.004, 0.004, 0.004, -0.004]
        out = self.run_test(values, [v / 100 + w for v, w in zip(values, wobble)])
        self.assertEqual(out["verdict"], "moved with results in level only, which a shared trend could explain")

    def test_a_driver_unrelated_to_results_is_flagged(self):
        out = self.run_test([5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6], [0.10, 0.12, 0.15, 0.13, 0.10, 0.08, 0.09, 0.13, 0.16, 0.14, 0.11, 0.09])
        self.assertEqual(out["verdict"], "did not move with results in the record")

    def test_a_missing_quarter_gives_no_change_across_the_gap(self):
        values = [20, 17, 15, None, 22, None, 21, None, None, None, -6, -6, -9, None, -5]
        growth = [0.30, 0.27, 0.25, 0.21, 0.34, 0.45, 0.39, 0.27, 0.17, 0.12, 0.08, 0.09, 0.07, 0.06, 0.05]
        out = self.run_test(values, growth)
        changes = [t for t in out["tests"] if t["comparing"] == "changes" and t["when"] == "same quarter" and t["result"] == "revenue_growth_vs_year_ago"][0]
        self.assertEqual(changes["quarters_compared"], 4)      # only the adjacent pairs
        self.assertIsNone(changes["correlation"])              # too few to calculate
        self.assertIn("level", out["verdict"])                 # the levels still agree

    def test_too_few_quarters_is_said_plainly(self):
        out = drivers.history_test([{"period_end": e, "value": 1.0} for e in quarters(5)], [])
        self.assertEqual(out["verdict"], "too few quarters to test")

    def test_quarter_ends_a_few_days_apart_still_match(self):
        values = [10, 13, 12, 17, 15, 21, 19, 25, 22, 29]
        shifted = [e[:-2] + "25" for e in quarters(10)]
        out = drivers.history_test([{"period_end": e, "value": v} for e, v in zip(shifted, values)],
                                   [{"quarter_end": e, "revenue_growth_vs_year_ago": v / 100} for e, v in zip(quarters(10), values)])
        self.assertEqual(out["strongest_in_levels"]["quarters_compared"], 10)

    def test_correlation_edge_cases(self):
        self.assertIsNone(drivers.correlation([1, 1, 1], [1, 2, 3]))
        self.assertIsNone(drivers.correlation([1, 2], [1, 2]))
        self.assertEqual(drivers.correlation([1, 2, 3], [3, 2, 1]), -1.0)


class StructureTests(unittest.TestCase):
    def memo(self):
        names = ["demand", "margin", "share"]
        ds = [{"name": n, "current_reading": {"citations": ["RR-1"]}} for n in names]
        cases = [{"name": c, "driver_settings": [{"driver": n, "setting": "x"} for n in names]} for c in ("bear", "base", "bull")]
        conditions = [{"condition": "c", "driver": "demand"}]
        return ds, cases, conditions

    def test_a_memo_built_on_its_drivers_passes(self):
        out = drivers.check_structure(*self.memo(), known_ids={"RR-1"})
        self.assertTrue(all(v for k, v in out.items() if k != "detail"))

    def test_a_driver_without_a_known_source_fails_unless_declared_unknowable(self):
        ds, cases, conditions = self.memo()
        ds[0]["current_reading"] = {"citations": ["XX-9"]}
        out = drivers.check_structure(ds, cases, conditions, known_ids={"RR-1"})
        self.assertFalse(out["every driver has a sourced reading or is declared unknowable"])
        ds[0].update(unknowable=True, why_unknowable="No one reports orders.")
        self.assertTrue(drivers.check_structure(ds, cases, conditions, known_ids={"RR-1"})["every driver has a sourced reading or is declared unknowable"])

    def test_a_case_that_skips_a_driver_and_a_condition_tied_to_nothing_fail(self):
        ds, cases, conditions = self.memo()
        cases[1]["driver_settings"].pop()
        conditions.append({"condition": "loose", "driver": "weather"})
        out = drivers.check_structure(ds, cases, conditions, known_ids={"RR-1"})
        self.assertFalse(out["every case sets every driver"])
        self.assertFalse(out["every change condition names a driver"])
        self.assertEqual(out["detail"]["cases_missing_drivers"], [{"case": "base", "drivers_not_set": ["share"]}])
        self.assertEqual(out["detail"]["conditions_without_a_driver"], ["loose"])


if __name__ == "__main__":
    unittest.main()

"""Offline tests for bringing trailing figures up to date from a results release."""
import unittest

from backend.analyst import latest

RELEASE = ("Revenue of $115.8 billion, up 103% from a year ago\n"
           "Revenue $ 115,800 $ 96,221 $ 57,006\n"
           "Net income $ 65,300 $ 59,688 $ 31,910\n"
           "Net income per share: Diluted $ 2.70 $ 2.46 $ 1.30\n"
           "Weighted average shares used in per share computation: Diluted 24,190 24,285 24,483")
QUARTERS = [
    {"quarter_end": "2025-10-26", "revenue": 57.0e9, "net_income": 31.9e9, "eps_diluted": 1.30},
    {"quarter_end": "2026-01-25", "revenue": 68.0e9, "net_income": 43.0e9, "eps_diluted": 1.76},
    {"quarter_end": "2026-04-26", "revenue": 81.7e9, "net_income": 58.3e9, "eps_diluted": 2.39},
    {"quarter_end": "2026-07-26", "revenue": 96.2e9, "net_income": 59.7e9, "eps_diluted": 2.46},
]
TRAILING = {"four_quarters_ending": "2026-07-26", "revenue": 302.9e9, "net_income": 192.9e9, "eps_diluted": 7.91}


def extracted(**changes):
    base = {
        "period_end": "2026-10-25",
        "revenue": {"value": 115.8e9, "quote": "Revenue $ 115,800 $ 96,221 $ 57,006"},
        "net_income": {"value": 65.3e9, "quote": "Net income $ 65,300 $ 59,688 $ 31,910"},
        "eps_diluted": {"value": 2.70, "quote": "Net income per share: Diluted $ 2.70 $ 2.46 $ 1.30"},
        "diluted_shares": {"value": 24.19e9, "quote": "Weighted average shares used in per share computation: Diluted 24,190 24,285 24,483"},
    }
    base.update(changes)
    return base


class FigureInQuoteTests(unittest.TestCase):
    def test_found_in_billions_and_in_a_table_in_millions(self):
        self.assertTrue(latest.figure_in_quote(115.8e9, "Revenue of $115.8 billion, up 103%"))
        self.assertTrue(latest.figure_in_quote(115.8e9, "Revenue $ 115,800 $ 96,221"))
        self.assertTrue(latest.figure_in_quote(2.70, "Diluted $ 2.70 $ 2.46"))

    def test_a_number_inside_a_longer_number_is_not_found(self):
        self.assertFalse(latest.figure_in_quote(15.8e9, "Revenue of $115.8 billion"))
        self.assertFalse(latest.figure_in_quote(5.8e9, "Revenue $ 115,800"))

    def test_a_different_number_is_not_found(self):
        self.assertFalse(latest.figure_in_quote(116.8e9, "Revenue of $115.8 billion"))
        self.assertFalse(latest.figure_in_quote(2.46, "Diluted $ 2.70"))

    def test_rounding_that_loses_too_much_does_not_count(self):
        self.assertTrue(latest.figure_in_quote(115.8e9, "about $116 billion"))   # within half a percent
        self.assertFalse(latest.figure_in_quote(1.3e9, "1 billion"))
        self.assertFalse(latest.figure_in_quote(120.0e9, "about $116 billion"))

    def test_bad_values(self):
        for value in (None, 0, True, "115.8"):
            self.assertFalse(latest.figure_in_quote(value, "115.8"))


class VerifyTests(unittest.TestCase):
    def test_sound_extraction_is_kept(self):
        result = latest.verify_latest_quarter(extracted(), RELEASE)
        self.assertEqual(result["rejected"], {})
        self.assertEqual(result["figures"]["revenue"], 115.8e9)

    def test_a_quote_not_in_the_release_is_rejected(self):
        result = latest.verify_latest_quarter(extracted(revenue={"value": 115.8e9, "quote": "Revenue was a record $115.8 billion this quarter"}), RELEASE)
        self.assertEqual(result["rejected"]["revenue"], "quote not found in the release")

    def test_a_figure_not_in_its_quote_is_rejected(self):
        result = latest.verify_latest_quarter(extracted(revenue={"value": 125.8e9, "quote": "Revenue $ 115,800 $ 96,221 $ 57,006"}), RELEASE)
        self.assertEqual(result["rejected"]["revenue"], "figure not found in its quote")

    def test_the_wrong_column_is_caught_by_the_cross_check(self):
        # Last quarter's earnings per share taken from the right row: found in the quote, but it does not fit.
        result = latest.verify_latest_quarter(extracted(eps_diluted={"value": 1.30, "quote": "Net income per share: Diluted $ 2.70 $ 2.46 $ 1.30"}), RELEASE)
        self.assertIn("eps_diluted", result["rejected"])
        self.assertNotIn("net_income", result["figures"])
        self.assertIn("revenue", result["figures"])


class RollForwardTests(unittest.TestCase):
    def figures(self):
        return latest.verify_latest_quarter(extracted(), RELEASE)["figures"]

    def test_adds_the_new_quarter_and_drops_the_year_ago_one(self):
        out = latest.roll_forward(TRAILING, QUARTERS, "2026-10-25", self.figures())
        self.assertEqual(out["four_quarters_ending"], "2026-10-25")
        self.assertAlmostEqual(out["revenue"], 302.9e9 - 57.0e9 + 115.8e9)
        self.assertAlmostEqual(out["eps_diluted"], 7.91 - 1.30 + 2.70)

    def test_refuses_a_quarter_that_does_not_follow_directly(self):
        self.assertIsNone(latest.roll_forward(TRAILING, QUARTERS, "2027-01-31", self.figures()))
        self.assertIsNone(latest.roll_forward(TRAILING, QUARTERS, "2026-07-26", self.figures()))

    def test_refuses_without_the_year_ago_quarter(self):
        self.assertIsNone(latest.roll_forward(TRAILING, QUARTERS[1:], "2026-10-25", self.figures()))

    def test_refuses_when_a_figure_was_rejected(self):
        figures = self.figures()
        del figures["eps_diluted"]
        self.assertIsNone(latest.roll_forward(TRAILING, QUARTERS, "2026-10-25", figures))

    def test_refuses_bad_dates(self):
        self.assertIsNone(latest.roll_forward(TRAILING, QUARTERS, "not a date", self.figures()))


if __name__ == "__main__":
    unittest.main()

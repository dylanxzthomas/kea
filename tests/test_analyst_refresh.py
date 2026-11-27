"""Offline tests for deciding when a memo is redone and what changed."""
import unittest

from backend.analyst import refresh

READ = [
    {"doc_id": "annual-report-1", "kind": "annual-report", "filed": "2026-02-25"},
    {"doc_id": "quarterly-report-3", "kind": "quarterly-report", "filed": "2026-08-26"},
    {"doc_id": "results-release-9", "kind": "results-release", "filed": "2026-11-17"},
    {"doc_id": "earnings-call-x", "kind": "earnings-call", "filed": None},
]
CONDITIONS = [
    {"condition": "Results fall short", "measure": "Q4 revenue", "threshold": "Below $126 billion", "check_by": "2027-03-05"},
    {"condition": "Export rules tighten", "measure": "China revenue", "threshold": "Zero", "check_by": "2027-06-30"},
]


def decide(**changes):
    args = {"last_price": 100.0, "documents_read": READ, "change_conditions": CONDITIONS,
            "price_now": 102.0, "today": "2026-12-10", "filings_now": READ}
    args.update(changes)
    return refresh.decide(**args)


class DecideTests(unittest.TestCase):
    def test_nothing_new_and_a_small_move_means_nothing_to_do(self):
        out = decide()
        self.assertEqual(out["action"], refresh.NONE)
        self.assertEqual(out["reasons"], [])
        self.assertEqual(out["price_move"], 0.02)

    def test_a_price_move_over_ten_percent_is_arithmetic_only(self):
        self.assertEqual(decide(price_now=111.0)["action"], refresh.RECALCULATE)
        self.assertEqual(decide(price_now=89.0)["action"], refresh.RECALCULATE)
        self.assertIn("below", decide(price_now=89.0)["reasons"][0])

    def test_exactly_ten_percent_does_not_trigger(self):
        self.assertEqual(decide(price_now=110.0)["action"], refresh.NONE)

    def test_a_new_quarterly_report_means_research(self):
        new = {"doc_id": "quarterly-report-4", "kind": "quarterly-report", "filed": "2026-11-20"}
        out = decide(filings_now=READ + [new])
        self.assertEqual(out["action"], refresh.RESEARCH)
        self.assertEqual(out["new_documents"], ["quarterly-report-4"])

    def test_research_outranks_a_price_move(self):
        new = {"doc_id": "results-release-10", "kind": "results-release", "filed": "2027-02-24"}
        self.assertEqual(decide(filings_now=[new], price_now=150.0, today="2027-02-25")["action"], refresh.RESEARCH)

    def test_an_older_unread_filing_is_not_new(self):
        old = {"doc_id": "quarterly-report-2", "kind": "quarterly-report", "filed": "2026-05-27"}
        self.assertEqual(decide(filings_now=READ + [old])["action"], refresh.NONE)

    def test_other_kinds_of_filing_do_not_trigger(self):
        other = {"doc_id": "proxy-1", "kind": "proxy-statement", "filed": "2026-12-01"}
        self.assertEqual(decide(filings_now=READ + [other])["action"], refresh.NONE)

    def test_a_kind_never_read_counts_as_new(self):
        new = {"doc_id": "quarterly-report-4", "kind": "quarterly-report", "filed": "2026-11-20"}
        self.assertEqual(decide(documents_read=READ[:1], filings_now=[new])["action"], refresh.RESEARCH)

    def test_a_condition_that_has_come_due_means_research(self):
        out = decide(today="2027-03-05")
        self.assertEqual(out["action"], refresh.RESEARCH)
        self.assertEqual([c["check_by"] for c in out["conditions_due"]], ["2027-03-05"])
        self.assertIn("Q4 revenue", out["reasons"][0])

    def test_bad_dates_and_missing_prices_do_not_crash(self):
        out = decide(price_now=None, change_conditions=[{"condition": "x", "check_by": "soon"}], today="2027-01-01")
        self.assertEqual(out["action"], refresh.NONE)
        self.assertIsNone(out["price_move"])
        self.assertEqual(refresh.conditions_due(CONDITIONS, "not a date"), [])


class WhatChangedTests(unittest.TestCase):
    BEFORE = {"label": "Buy", "conviction": "high", "implied_annual_return": 0.09, "rank": 8, "share_price": 100.0}

    def test_a_price_move_that_changes_nothing_is_not_news(self):
        after = dict(self.BEFORE, implied_annual_return=0.085, share_price=112.0, rank=9)
        out = refresh.what_changed(self.BEFORE, after)
        self.assertFalse(out["tell_the_reader"])
        self.assertEqual(out["implied_return_change"], -0.005)

    def test_a_downgrade_is_reported_with_its_direction(self):
        out = refresh.what_changed(self.BEFORE, dict(self.BEFORE, label="Hold"))
        self.assertTrue(out["tell_the_reader"])
        self.assertEqual(out["label"], {"from": "Buy", "to": "Hold", "direction": "down"})
        self.assertIsNone(out["conviction"])

    def test_an_upgrade_and_a_conviction_change(self):
        out = refresh.what_changed(dict(self.BEFORE, conviction="low"), dict(self.BEFORE, label="Strong Buy"))
        self.assertEqual(out["label"]["direction"], "up")
        self.assertEqual(out["conviction"], {"from": "low", "to": "high", "direction": "up"})

    def test_unknown_words_are_not_reported_as_a_change(self):
        self.assertIsNone(refresh.what_changed(self.BEFORE, dict(self.BEFORE, label="Maybe"))["label"])


if __name__ == "__main__":
    unittest.main()

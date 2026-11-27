"""Offline tests for freezing calls and scoring them later."""
import unittest

from backend.analyst import track_record


def memo(ticker, label, price=100.0, conviction="high", implied=0.09, required=0.07, day="2026-11-26"):
    return {"ticker": ticker, "written_on": day, "share_price": price, "price_date": day, "label": label, "rank": 1,
            "ranked_among": 60, "conviction": conviction, "implied_annual_return": implied, "required_return": required,
            "reasons": [{"text": "not part of the call"}]}


class FreezeTests(unittest.TestCase):
    def test_keeps_the_call_and_drops_the_prose(self):
        record = track_record.freeze(memo("NVDA", "Strong Buy"))
        self.assertNotIn("reasons", record)
        self.assertEqual(record["label"], "Strong Buy")
        self.assertTrue(track_record.intact(record))

    def test_any_later_edit_breaks_the_fingerprint(self):
        record = track_record.freeze(memo("NVDA", "Strong Buy"))
        for field, value in (("label", "Hold"), ("share_price", 90.0), ("written_on", "2026-12-01")):
            self.assertFalse(track_record.intact({**record, field: value}))

    def test_refuses_a_memo_that_is_not_a_call(self):
        broken = memo("NVDA", "Buy")
        del broken["share_price"]
        with self.assertRaises(ValueError):
            track_record.freeze(broken)


class OutcomeTests(unittest.TestCase):
    def test_return_includes_dividends_and_is_set_against_the_market(self):
        records = [track_record.freeze(memo("AAA", "Buy"))]
        out = track_record.outcomes(records, prices_later={"AAA": 118.0}, market_return=0.10, dividends={"AAA": 2.0})
        self.assertEqual(out["scored"][0]["return"], 0.20)
        self.assertEqual(out["scored"][0]["over_market"], 0.10)

    def test_missing_prices_and_altered_records_are_reported_not_dropped(self):
        good = track_record.freeze(memo("AAA", "Buy"))
        no_price = track_record.freeze(memo("BBB", "Hold"))
        altered = {**track_record.freeze(memo("CCC", "Avoid")), "label": "Strong Buy"}
        out = track_record.outcomes([good, no_price, altered], prices_later={"AAA": 110.0, "CCC": 50.0}, market_return=0.0)
        self.assertEqual([r["ticker"] for r in out["scored"]], ["AAA"])
        self.assertEqual(out["unscored"], ["BBB"])
        self.assertEqual(out["altered"], ["CCC"])

    def test_calls_from_different_days_are_not_scored_together(self):
        records = [track_record.freeze(memo("AAA", "Buy")), track_record.freeze(memo("BBB", "Buy", day="2026-12-26"))]
        with self.assertRaises(ValueError):
            track_record.outcomes(records, prices_later={"AAA": 1.0, "BBB": 1.0}, market_return=0.0)


class SummaryTests(unittest.TestCase):
    def result(self, n=25):
        records, prices = [], {}
        for i in range(n):   # favoured companies rise more the wider their gap
            records.append(track_record.freeze(memo(f"B{i}", "Buy", implied=0.08 + i / 1000)))
            prices[f"B{i}"] = 110.0 + i
            records.append(track_record.freeze(memo(f"A{i}", "Avoid", conviction="low", implied=0.06 - i / 1000)))
            prices[f"A{i}"] = 95.0 - i
        return track_record.outcomes(records, prices_later=prices, market_return=0.05)

    def test_every_label_is_reported_including_empty_ones(self):
        out = track_record.summary(self.result())
        self.assertEqual(list(out["by_label"]), ["Strong Buy", "Buy", "Hold", "Avoid", "Strong Avoid"])
        self.assertEqual(out["by_label"]["Hold"]["calls"], 0)
        self.assertEqual(out["by_label"]["Buy"]["calls"], 25)
        self.assertEqual(out["by_label"]["Buy"]["share_that_beat_the_market"], 1.0)
        self.assertEqual(out["by_label"]["Avoid"]["share_that_beat_the_market"], 0.0)

    def test_the_spread_and_the_rank_correlation(self):
        out = track_record.summary(self.result())
        self.assertGreater(out["favoured_minus_disfavoured"], 0.15)
        self.assertTrue(out["favoured_minus_disfavoured_enough_to_judge"])
        self.assertEqual(out["rank_correlation"], 1.0)

    def test_a_bad_record_is_shown_as_bad(self):
        records = [track_record.freeze(memo(f"B{i}", "Buy")) for i in range(20)]
        out = track_record.summary(track_record.outcomes(records, prices_later={f"B{i}": 80.0 for i in range(20)}, market_return=0.10))
        self.assertEqual(out["by_label"]["Buy"]["average_over_market"], -0.30)
        self.assertEqual(out["by_label"]["Buy"]["share_that_beat_the_market"], 0.0)

    def test_small_groups_are_marked_too_few_to_judge(self):
        out = track_record.summary(self.result(n=5))
        self.assertFalse(out["by_label"]["Buy"]["enough_to_judge"])
        self.assertFalse(out["favoured_minus_disfavoured_enough_to_judge"])
        self.assertIsNone(out["rank_correlation"])


if __name__ == "__main__":
    unittest.main()

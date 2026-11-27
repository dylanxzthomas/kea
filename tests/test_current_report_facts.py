from copy import deepcopy
from datetime import datetime, timezone
import unittest

from backend.current_report_facts import filing_candidate, verified_current_report


class CurrentReportEquityPlacementTest(unittest.TestCase):
    def setUp(self):
        url = "https://www.sec.gov/Archives/edgar/data/2130357/000162828026099999/ant-20261119.htm"
        self.now = datetime(2026, 11, 27, tzinfo=timezone.utc)
        self.item = {"symbol": "ANT", "event_id": "sec:0002130357:0001628280-26-099999", "form": "8-K",
                     "source_url": url, "published_at": "2026-11-25", "notice_kind": "material_agreement"}
        self.fact = {"schema_version": "sec-current-report-facts-v1", "kind": "ipo_private_placement_closed",
                     "currency": "USD", "source_url": url, "source_sha256": "a" * 64,
                     "retrieved_at": "2026-11-26T16:00:00Z", "activity_date": "2026-11-20", "amount": "15000000000",
                     "equity_placement": {"private_shares": "200000000", "price_per_share": "75.00",
                                          "public_shares": "81000000", "issuer_public_shares": "75000000",
                                          "seller_public_shares": "6000000", "combined_gross": "21100000000"}}

    def test_valid_notice_and_exact_source_project(self):
        self.assertIsNotNone(filing_candidate(self.item))
        self.assertEqual(verified_current_report(self.item, self.fact, read_at=self.now), self.fact)

    def test_mismatched_event_and_inconsistent_numbers_are_withheld(self):
        for key, value in (("seller_public_shares", "12000000"), ("price_per_share", "74"),
                           ("private_shares", "0081000000"), ("combined_gross", "19000000000")):
            with self.subTest(key=key):
                bad = deepcopy(self.fact)
                bad["equity_placement"][key] = value
                self.assertIsNone(verified_current_report(self.item, bad, read_at=self.now))
        for key, value in (("activity_date", "2026-11-26"), ("retrieved_at", "2026-11-23T19:00:00Z"),
                           ("source_url", self.item["source_url"].replace("ant-", "other-")), ("currency", "CAD")):
            with self.subTest(key=key):
                self.assertIsNone(verified_current_report(self.item, {**self.fact, key: value}, read_at=self.now))
        self.assertIsNone(verified_current_report({**self.item, "notice_kind": "earnings_release"}, self.fact, read_at=self.now))


class CurrentReportLeadershipTest(unittest.TestCase):
    def test_named_roles_need_the_matching_form_and_effective_date(self):
        url = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026099999/nvda-20261122.htm"
        item = {"symbol": "NVDA", "event_id": "sec:0001045810:0001045810-26-099999", "form": "8-K",
                "source_url": url, "published_at": "2026-11-23T13:57:54Z", "notice_kind": "director_or_officer_notice"}
        now = datetime(2026, 11, 27, tzinfo=timezone.utc)
        fact = {"schema_version": "sec-current-report-facts-v1", "kind": "ceo_reinstatement", "source_url": url,
                "source_sha256": "b" * 64, "retrieved_at": "2026-11-26T16:00:00Z", "activity_date": "2026-11-22",
                "leadership": {"chief_executive": "Jen-Hsun Huang", "chief_financial_officer": "Colette M. Kress"}}
        self.assertEqual(verified_current_report(item, fact, read_at=now), fact)
        wrong_topic = {**item, "notice_kind": "earnings_release"}
        self.assertIsNone(filing_candidate(wrong_topic))
        self.assertIsNone(verified_current_report(wrong_topic, fact, read_at=now))
        for change in ({"activity_date": "2026-11-21"}, {"activity_date": "20261122"}, {"amount": "250000"},
                       {"leadership": {"chief_executive": "Jen-Hsun Huang", "chief_financial_officer": "Unknown"}}):
            with self.subTest(change=change):
                self.assertIsNone(verified_current_report(item, {**fact, **change}, read_at=now))

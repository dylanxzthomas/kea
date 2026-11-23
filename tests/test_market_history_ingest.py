"""Exact listing selection and repeated source checks without paid or network calls."""

import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.market_history import MarketHistory, SEC_FACTS_BASE
from backend.market_history_ingest import ingest_listed_history
from backend.owner_listings import LISTINGS_SOURCE
from backend.research_api import SECClient
from tests.test_financial_history import REVENUE, fact, payload


CIK = "0000051143"
TODAY = "2026-11-23T19:00:00Z"
TOMORROW = "2026-11-24T19:00:00Z"


class ListedHistoryIngestTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.archive = MarketHistory(root / "history.sqlite3")
        self.clock = TODAY
        self.raw = payload(CIK, us_gaap={REVENUE: {"units": {"USD": [fact(12)]}}})

        def resource(url, **_):
            if url == LISTINGS_SOURCE:
                return json.dumps({"fields":["ticker", "exchange", "name", "cik"], "data":[
                    ["IBM", "NYSE", "Issuer", int(CIK)], ["IBM-A", "NYSE", "Issuer", int(CIK)],
                    ["SAME", "NYSE", "First issuer", 10], ["SAME", "Nasdaq", "Other issuer", 11],
                ]}).encode()
            self.assertEqual(url, f"{SEC_FACTS_BASE}{CIK}.json")
            return self.raw

        self.fetch = Mock(side_effect=resource)
        self.sec = SECClient("Kea authored check contact@example.invalid", cache_dir=root, fetcher=self.fetch)

    def run_batch(self, *symbols):
        return list(ingest_listed_history(self.archive, self.sec, symbols, now=lambda: self.clock))

    def test_exact_issuer_dedup_preserves_first_observation_and_updates_recheck_clock(self):
        first = self.run_batch("IBM", "IBM-A", "IBM", "SAME", "NONE")
        self.assertEqual([(row["symbol"], row["status"]) for row in first],
                         [("IBM", "indexed"), ("IBM-A", "indexed"), ("SAME", "unconfirmed"), ("NONE", "unconfirmed")])
        self.assertEqual(self.fetch.call_count, 2)
        self.assertEqual(self.archive.last_verified_at(CIK), TODAY)
        self.assertEqual(self.run_batch("IBM")[0]["status"], "recently_verified")
        self.assertEqual(self.fetch.call_count, 2)
        self.clock = TOMORROW
        self.assertEqual(self.run_batch("IBM")[0]["status"], "verified_unchanged")
        self.assertEqual(self.archive.last_verified_at(CIK), TOMORROW)
        self.assertEqual(self.archive.latest_snapshot(CIK, TOMORROW)[0]["retrieved_at"], TODAY)
        self.assertEqual(self.run_batch("IBM")[0]["status"], "recently_verified")
        self.assertEqual(self.fetch.call_count, 3)  # One-day catalog cached; two fact reads.

    def test_wrong_issuer_is_not_retained(self):
        self.raw = payload("0000000009", us_gaap={REVENUE: {"units": {"USD": [fact(12)]}}})
        self.assertEqual(self.run_batch("IBM")[0]["status"], "unavailable")
        self.assertIsNone(self.archive.last_verified_at(CIK))

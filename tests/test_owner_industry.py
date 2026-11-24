from contextlib import closing
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock

from backend.owner_api import OwnerResearchService
from backend.owner_industry import INDUSTRY_PEERS_ROUTE, SECIndustryIndex
from backend.owner_listings import OwnerSECListings
from tests.test_owner_api import request


NOW = "2026-11-24T01:00:00Z"
CHECKED = "2026-11-23T19:00:00Z"
NVDA, AMD, TSM, APPLE, INTC = "0001045810", "0000002488", "0001046179", "0000320193", "0000050863"


def source(cik, code="3674", label="Semiconductors and related devices", at=CHECKED, acquisition="network"):
    return SimpleNamespace(payload={"cik": int(cik), "sic": code, "sicDescription": label}, retrieved_at=at, acquisition=acquisition)


def listing(symbol, name, cik, exchange="Nasdaq"):
    return {"symbol": symbol, "name": name, "cik": cik, "exchange": exchange}


class IndustryPeerTests(TestCase):
    def setUp(self):
        self.temporary = TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name) / "history.sqlite3"
        self.index = SECIndustryIndex(self.path)
        self.first = listing("NVDA", "NVIDIA", NVDA)
        values = (self.first, listing("AMD", "Advanced Micro Devices", AMD), listing("AMD.A", "AMD Class A", AMD),
                  listing("TSM", "Taiwan Semiconductor", TSM, "NYSE"), listing("AAPL", "Apple", APPLE), listing("INTC", "Intel", INTC))
        self.catalog = {(item["symbol"], item["cik"], item["exchange"]): item for item in values}
        with closing(sqlite3.connect(self.path)) as con, con:
            con.execute("CREATE TABLE sec_company_snapshot (cik TEXT, retrieved_at TEXT)")
            con.executemany("INSERT INTO sec_company_snapshot VALUES (?,?)", [(cik, CHECKED) for cik in (NVDA, AMD, APPLE, INTC)])

    def test_selects_only_archived_same_code_one_listing_per_other_issuer(self):
        for cik, record in [(NVDA, source(NVDA)), (AMD, source(AMD)), (TSM, source(TSM)), (APPLE, source(APPLE, "3571")),
                            (INTC, source(INTC, at="2025-11-23T09:00:00Z"))]:
            self.index.retain(cik, record, now=NOW)
        result = self.index.peers(self.first, self.catalog, now=NOW)
        self.assertEqual((result["status"], result["classification"]["code"]), ("available", "3674"))
        self.assertEqual(result["classification"]["source_url"], f"https://data.sec.gov/submissions/CIK{NVDA}.json")
        suggestion, = result["candidates"]
        self.assertEqual((suggestion["listing"]["symbol"], suggestion["assignment"]["code"]), ("AMD", "3674"))
        self.assertEqual(suggestion["assignment"]["source_url"], f"https://data.sec.gov/submissions/CIK{AMD}.json")

    def test_latest_authoritative_unclassified_status_cannot_be_overwritten_by_old_or_wrong_data(self):
        self.assertEqual(self.index.peers(self.first, self.catalog, now=NOW)["status"], "unavailable")
        self.index.retain(NVDA, source(NVDA), now=NOW)
        self.index.retain(NVDA, source(NVDA, "0000", "none", NOW), now=NOW)
        self.index.retain(NVDA, source(NVDA), now=NOW)
        self.assertEqual(self.index.peers(self.first, self.catalog, now=NOW)["status"], "unclassified")
        for spoof in (source(AMD), source(NVDA, at="2026-12-01T00:00:00Z"), source(NVDA, acquisition="fixture")):
            with self.assertRaises(ValueError):
                self.index.retain(NVDA, spoof, now=NOW)

    def test_exact_listing_api_is_authenticated_and_never_suggests_for_a_wrong_exchange(self):
        fake = Mock(cache_dir=self.path.parent)
        fake.monotonic.return_value = 0
        listings = OwnerSECListings(fake, now=lambda: NOW, history_archive=SimpleNamespace(database=self.path))
        listings._current = Mock(return_value=(CHECKED, self.catalog))
        self.index.retain(NVDA, source(NVDA), now=NOW)
        api = OwnerResearchService(Mock(), owner_inspection=True, listings=listings)
        path = f"{INDUSTRY_PEERS_ROUTE}?symbol=NVDA&cik={NVDA}&exchange=Nasdaq"
        self.assertEqual(request(api, path, headers=[])[0], 401)
        listings._current.assert_not_called()
        self.assertEqual(request(api, path.replace("Nasdaq", "NYSE"))[0], 404)
        self.assertEqual(request(api, path + "&sector=3674")[0], 400)
        status, result, _ = request(api, path)
        self.assertEqual((status, result["status"], result["candidates"]), (200, "available", []))

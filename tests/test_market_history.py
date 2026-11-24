"""Historical index integrity and as-filed revision checks with authored receipts."""
from contextlib import closing
from hashlib import sha256
import json
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import warnings
from zipfile import ZipFile

from backend.financial_history import OwnerFinancialHistory, US_GAAP_ISSUER_REVENUE
from backend.market_history import MarketHistory, SEC_FACTS_BULK
from backend.owner_listings import _issuer_financials
from backend.owner_stock_screen import read_reported_screen
from backend.research_api import SECClient, company_facts_url
from tests.test_financial_history import NVDA, REVENUE, fact, payload


class MarketHistoryTests(unittest.TestCase):
    def test_reindex_retained_net_revenue_and_screen_use_the_issuer_total(self):
        clock = "2026-11-24T12:00:00Z"
        cik, concept = "0001818874", "RevenuesNetOfInterestExpense"
        listing = {"cik": cik, "symbol": "SOFI", "exchange": "Nasdaq", "name": "SoFi Technologies, Inc."}
        source = {"cik": int(cik), "facts": {"us-gaap": {
            REVENUE: {"units": {"USD": [fact(41), fact(40, start="2024-01-01", end="2024-12-31")]}},
            concept: {"units": {"USD": [fact(280), fact(200, start="2024-01-01", end="2024-12-31")]}},
        }}}
        raw = json.dumps(source).encode()
        with TemporaryDirectory() as scratch:
            archive = MarketHistory(Path(scratch) / "facts.sqlite3")
            with patch.dict(US_GAAP_ISSUER_REVENUE, clear=True):
                archive.index_company_facts(cik, raw, retrieved_at=clock, now=clock)
            self.assertEqual(archive.series(cik, "us-gaap", concept, "USD", through_filing_date=clock[:10]), [])
            self.assertEqual(archive.reindex_issuer(cik, now=clock), 1)
            self.assertEqual(archive.reindex_issuer(cik, now=clock), 1)
            self.assertEqual(archive.last_verified_at(cik), clock)
            series = archive.series(cik, "us-gaap", concept, "USD", through_filing_date=clock[:10])
            self.assertEqual([(row["value"], row["observed_at"], row["snapshot_sha256"]) for row in series],
                             [("280", clock, sha256(raw).hexdigest()), ("200", clock, sha256(raw).hexdigest())])
            detail = _issuer_financials(listing, source, clock, as_reported=True)
            revenue = detail["annual_metrics"][0]
            self.assertEqual((revenue["revenue_concept"], revenue["points"][0]["value"]), (concept, "280"))
            screen = read_reported_screen(archive, (clock, {("SOFI", cik, "Nasdaq"): listing}),
                                          metric="revenue_growth", period="annual", now=clock)
            row, = screen["results"]
            self.assertEqual((row["revenue_concept"], row["revenue"], row["previous_revenue"], row["percent"]),
                             (concept, "280", "200", "40.000000"))

    def test_bulk_import_retains_source_identity_and_replays_without_duplicates(self):
        clock = "2026-11-23T12:00:00Z"
        retained, duplicate, mismatch, missing = "0001321655", "0001067983", "0000059478", "0001000000"
        with TemporaryDirectory() as scratch:
            path = Path(scratch)
            archive = MarketHistory(path / "facts.sqlite3")
            source = path / "companyfacts.zip"
            raw = json.dumps({"cik": retained, "facts": {"us-gaap": {REVENUE: {"units": {"USD": [fact(125)]}}}}}).encode()
            with ZipFile(source, "w") as package, warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                package.writestr(f"CIK{retained}.json", raw)
                package.writestr(f"CIK{duplicate}.json", raw)
                package.writestr(f"CIK{duplicate}.json", raw)
                package.writestr(f"CIK{mismatch}.json", raw)
                package.writestr("docs/note.txt", "Unrelated content")
            report = archive.index_bulk_zip(source, retrieved_at=clock, ciks=[retained, duplicate, mismatch, missing], now=clock)
            self.assertEqual(report["indexed"], [retained])
            self.assertEqual(report["invalid"], sorted([duplicate, mismatch]))
            self.assertEqual(report["missing"], [missing])
            self.assertEqual(report["source_url"], SEC_FACTS_BULK)
            self.assertEqual(report["archive_sha256"], sha256(source.read_bytes()).hexdigest())
            self.assertEqual(archive.latest_snapshot(retained, clock)[1], raw)
            second = archive.index_bulk_zip(source, retrieved_at=clock, ciks=[retained], now=clock)
            self.assertEqual(second["indexed"], [])
            self.assertEqual(second["already_indexed"], [retained])
            with closing(sqlite3.connect(archive.database)) as connection:
                proof = connection.execute("SELECT * FROM sec_bulk_fact_receipt").fetchall()
            self.assertEqual(proof, [(report["archive_sha256"], retained, sha256(raw).hexdigest(), clock)])
            with self.assertRaises(ValueError):
                archive.index_bulk_zip(source, retrieved_at="2026-11-24T12:00:00Z", now=clock)

    def test_versioned_observations_keep_exact_units_and_source_dates(self):
        first = "2026-03-01T10:00:00Z"
        next_capture = "2026-05-01T10:00:00Z"
        original = fact(100)
        revision = fact(60, filed="2026-04-01", form="10-K/A", suffix="000002")
        cumulative = fact(20, start="2026-01-01", end="2026-03-31", filed="2026-04-15", form="10-Q", suffix="000003")
        balance = {k: v for k, v in original.items() if k != "start"}
        with TemporaryDirectory() as scratch:
            directory = Path(scratch).resolve()
            archive = MarketHistory(directory / "facts.sqlite3")
            history = OwnerFinancialHistory(SECClient(), receipt_dir=directory, now=lambda: next_capture)

            def publish(retrieved_at, revenue):
                raw = payload(us_gaap={
                    REVENUE: {"units": {"USD": revenue, "EUR": [original]}},
                    "Assets": {"units": {"USD": [balance]}},
                    "Expenses": {"units": {"USD": [original]}},
                })
                history.import_verified("NVDA", raw, source_url=company_facts_url(NVDA), retrieved_at=retrieved_at,
                                        raw_sha256=sha256(raw).hexdigest())

            publish(first, [original, {**original, "val": 100.0}])
            self.assertEqual(archive.index_receipts(directory, now=first)["indexed"], [NVDA])
            self.assertEqual(archive.index_receipts(directory, now=first)["indexed"], [])
            publish(next_capture, [original, revision, cumulative])
            archive.index_receipts(directory, now=next_capture)
            self.assertEqual(archive.coverage(), [(NVDA, 5, "2025-12-31", "2026-03-31", 3)])

            def observations(by_file, *, known_by=None, unit="USD", concept=REVENUE):
                return archive.series(NVDA, "us-gaap", concept, unit,
                                      through_filing_date=by_file, known_by=known_by)

            self.assertEqual([row["value"] for row in observations("2026-03-01")], ["100"])
            self.assertEqual([row["value"] for row in observations("2026-04-15")], ["20", "60", "100"])
            self.assertEqual([row["value"] for row in observations("2026-04-15", known_by=first)], ["100"])
            restated = observations("2026-04-15")[1]
            self.assertEqual(restated["form"], "10-K/A")
            self.assertEqual(restated["observed_at"], next_capture)
            self.assertTrue(restated["filing_url"].endswith("0001045810-26-000002-index.html"))
            self.assertEqual(observations("2026-04-15", unit="EUR")[0]["value"], "100")
            self.assertEqual(observations("2026-04-15", concept="Assets")[0]["period_start"], "")
            self.assertEqual(observations("2026-04-15", concept="Expenses"), [])
            with self.assertRaises(ValueError):
                observations("2026-04-15", known_by="2026-05-01T10:00:00+01:00")
            (directory / f"company-facts-{NVDA}.receipt").unlink()
            def unexpected_network(*_args, **_kwargs):
                self.fail("Archived Company Facts should serve without a source refresh")
            restored = OwnerFinancialHistory(SECClient(fetcher=unexpected_network), receipt_dir=directory,
                                             now=lambda: next_capture, archive_lookup=archive.latest_snapshot)
            response = restored.history("NVDA", extended=True, deep=True)
            self.assertEqual(response["retrieved_at"], next_capture)
            self.assertEqual(response["metrics"][0]["annual"][0]["value"], "60")

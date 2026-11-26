from datetime import date
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

from backend.documents import FetchResponse
from backend.earnings_headline import EarningsHeadline, ReportedDilutedEPS, ReportedQuarterEPS, ReportedQuarterRevenue
from backend.owner_listing_watch import LISTING_WATCH_BATCH_ROUTE, LISTING_WATCH_ROUTE, MAX_FOLLOWS, ListingWatchFull, OwnerListingWatch
from backend.owner_listings import ListingNotFound
from backend.research_api import ResearchError
from tests.test_assistant_api import AssistantFixture, request
from tests.test_source_documents import index, row


LISTING = {"symbol": "PLTR", "cik": "0001321655", "exchange": "Nasdaq"}
PUBLIC_LISTING = {**LISTING, "name": "Palantir Technologies Inc."}
BASELINE = {"form": "10-Q", "accession": "0001321655-26-000046", "filed_at": "2026-08-07",
            "document_url": "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000046/quarter.htm"}
NEW_REPORT = {"form": "8-K", "accession": "0001321655-26-000064", "filed_at": "2026-11-23",
              "document_url": "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000064/results.htm",
              "notice_kind": "earnings_release"}
EXHIBIT_ROOT = NEW_REPORT["document_url"].rsplit("/", 1)[0] + "/"
EXHIBIT_INDEX = EXHIBIT_ROOT + NEW_REPORT["accession"] + "-index.htm"
EXHIBIT_URL = EXHIBIT_ROOT + "official-release.htm"


class ListingWatchTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "watch.sqlite3"
        self.now = "2026-11-23T20:00:00Z"
        self.listings = Mock()
        self.listings.confirmed_listing.return_value = PUBLIC_LISTING
        self.watch = OwnerListingWatch(self.path, self.listings, now=lambda: self.now)

    def test_only_explicit_follows_create_state_and_survive_restart(self):
        self.assertEqual(self.watch.snapshot()["results"], [])
        self.watch.tick()
        self.assertFalse(self.path.exists())
        first = self.watch.set_followed({**LISTING, "followed": True})
        self.assertEqual(first["results"][0]["status"], "starting")
        self.assertEqual(first["results"][0]["listing"], PUBLIC_LISTING)
        self.assertEqual(first, self.watch.set_followed({**LISTING, "followed": True}))
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        self.listings.watched_filings.assert_not_called()
        reopened = OwnerListingWatch(self.path, self.listings, now=lambda: self.now)
        self.assertEqual(reopened.snapshot(), first)
        self.assertEqual(reopened.set_followed({**LISTING, "followed": False})["results"], [])
        self.assertEqual(reopened.set_followed({**LISTING, "followed": False})["results"], [])

    def test_filings_check_is_bounded_dated_and_retained_through_outage(self):
        self.watch.set_followed({**LISTING, "followed": True})
        self.listings.watched_filings.return_value = (self.now, [BASELINE])
        self.watch.tick()
        self.assertEqual(self.watch.snapshot()["results"][0]["filings"], [BASELINE])
        self.watch.tick()
        self.listings.watched_filings.assert_called_once()
        self.now = "2026-11-23T20:30:00Z"
        self.listings.watched_filings.return_value = (self.now, [NEW_REPORT])
        self.watch.tick()
        self.assertEqual(self.watch.snapshot()["results"][0]["filings"], [NEW_REPORT, BASELINE])
        self.now = "2026-11-23T21:00:00Z"
        self.listings.watched_filings.side_effect = ResearchError("temporary outage")
        self.watch.tick()
        older = self.watch.snapshot()["results"][0]
        self.assertEqual(older["status"], "unavailable")
        self.assertEqual(older["filings_retrieved_at"], "2026-11-23T20:30:00Z")
        self.assertEqual(older["filings"], [NEW_REPORT, BASELINE])
        self.now = "2026-11-23T21:05:00Z"
        self.listings.watched_filings.side_effect = ListingNotFound()
        self.watch.tick()
        self.assertEqual(self.watch.snapshot()["results"][0]["status"], "unconfirmed")

    def test_statement_preview_enriches_one_exact_report_and_preserves_source_receipt(self):
        self.watch.set_followed({**LISTING, "followed": True})
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [BASELINE])
        original = {"financials_retrieved_at": self.now, "comparison": {"accession": BASELINE["accession"]}}
        self.watch.financial_preview = Mock(return_value=original)
        self.watch.tick()
        state = self.watch.snapshot()["results"][0]
        self.assertEqual(state["statement_preview"], original)
        self.assertEqual(state["filings"], [BASELINE])
        self.now = "2026-11-23T20:30:00Z"
        self.watch.tick()
        self.watch.financial_preview.assert_called_once()
        current = {**BASELINE, "accession": "0001321655-26-000061", "filed_at": "2026-11-18"}
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [current, BASELINE])
        self.watch.financial_preview.return_value = None
        self.now = "2026-11-23T21:00:00Z"
        self.watch.tick()
        self.assertEqual(self.watch.financial_preview.call_count, 2)
        self.assertNotIn("statement_preview", self.watch.snapshot()["results"][0])
        self.now = "2026-11-23T21:30:00Z"
        self.watch.tick()
        self.assertEqual(self.watch.financial_preview.call_count, 2)

    def test_concurrent_unfollow_and_refollow_cannot_restore_old_observation(self):
        self.watch.set_followed({**LISTING, "followed": True})

        def fetch(*identity):
            self.watch.set_followed({**LISTING, "followed": False})
            self.watch.set_followed({**LISTING, "followed": True})
            return self.now, [NEW_REPORT]

        self.listings.watched_filings.side_effect = fetch
        self.watch.tick()
        entry = self.watch.snapshot()["results"][0]
        self.assertEqual((entry["status"], entry["filings"]), ("starting", []))

    def test_new_statement_reuses_exact_management_context_on_read_and_during_outage(self):
        self.watch.set_followed({**LISTING, "followed": True})
        self.watch.documents = Mock()
        self.watch.financial_preview = Mock(return_value={"comparison": {"accession": BASELINE["accession"]}})
        retained = {"filing": BASELINE, "notes": [{"topic": "revenue", "text": "Authored test excerpt"}]}
        self.watch.read_management = Mock(return_value=None)

        def retain(cik, filing, documents):
            self.assertEqual((cik, filing, documents), (LISTING["cik"], BASELINE, self.watch.documents))
            self.assertEqual(self.watch.snapshot()["results"][0]["filings"], [BASELINE])
            self.watch.read_management.side_effect = lambda issuer, original: retained if (issuer, original) == (cik, filing) else None

        self.watch.management = Mock(side_effect=retain)
        self.listings.watched_filings.return_value = (self.now, [BASELINE])
        self.watch.tick()
        initial = self.watch.snapshot()["results"][0]
        self.assertEqual(initial["management_context"], retained)
        self.assertIn("statement_preview", initial)
        self.watch.financial_preview.assert_called_once()
        self.watch.management.assert_called_once()
        self.watch.documents._acquire.assert_not_called()

        self.now = "2026-11-23T20:30:00Z"
        self.listings.watched_filings.side_effect = ResearchError("SEC temporarily unavailable")
        old = self.watch.snapshot()["results"][0]
        self.watch.tick()
        unavailable = self.watch.snapshot()["results"][0]
        self.assertEqual(unavailable["status"], "unavailable")
        self.assertEqual(unavailable["filings_retrieved_at"], old["filings_retrieved_at"])
        self.assertEqual(unavailable["management_context"], retained)

        self.now = "2026-11-23T20:35:00Z"
        self.listings.watched_filings.side_effect = ListingNotFound()
        self.watch.tick()
        self.assertNotIn("management_context", self.watch.snapshot()["results"][0])

    def _exhibit_index(self, *, url=EXHIBIT_URL, extra=""):
        path = url.removeprefix("https://www.sec.gov")
        rows = row(1, "results.htm", "8-K", href=NEW_REPORT["document_url"].removeprefix("https://www.sec.gov"))
        rows += row(2, "official-release.htm", "EX-99.1", href=path) + extra
        return FetchResponse(200, index(rows=rows, cik=LISTING["cik"], accession=NEW_REPORT["accession"]), EXHIBIT_INDEX)

    def test_earnings_link_comes_from_exact_index_and_is_retained_without_refetch(self):
        self.watch.documents = Mock()
        self.watch.set_followed({**LISTING, "followed": True})
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [BASELINE, NEW_REPORT])

        def acquire(url, **options):
            self.assertEqual(options["published_at"], NEW_REPORT["filed_at"])
            self.assertEqual(self.watch.snapshot()["results"][0]["filings"], [NEW_REPORT, BASELINE])
            if url == EXHIBIT_INDEX:
                return self._exhibit_index(), self.now
            self.assertEqual(url, EXHIBIT_URL)
            return FetchResponse(200, b"Unrecognized exhibit", url), self.now

        self.watch.documents._acquire.side_effect = acquire
        self.watch.tick()
        filings = [{**NEW_REPORT, "earnings_exhibit_url": EXHIBIT_URL}, BASELINE]
        self.assertEqual(self.watch.snapshot()["results"][0]["filings"], filings)
        self.now = "2026-11-23T20:30:00Z"
        self.watch.tick()
        self.assertEqual(self.watch.snapshot()["results"][0]["filings"], filings)
        self.assertEqual([call.args[0] for call in self.watch.documents._acquire.call_args_list], [EXHIBIT_INDEX, EXHIBIT_URL])
        self.assertNotIn("earnings_release", self.watch.snapshot()["results"][0])

    def test_supported_listing_polls_earnings_figures_once_and_keeps_exact_receipts(self):
        listing = {"symbol": "ZS", "cik": "0001713683", "exchange": "Nasdaq"}
        accession = "0001193125-26-470942"
        directory = "https://www.sec.gov/Archives/edgar/data/1713683/000119312526470942/"
        original, exhibit = directory + "results.htm", directory + "official-release.htm"
        filing = {"form": "8-K", "accession": accession, "filed_at": "2026-11-23",
                  "document_url": original, "notice_kind": "earnings_release"}
        self.listings.confirmed_listing.return_value = {**listing, "name": "Zscaler, Inc."}
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [filing])
        self.watch.documents = Mock()
        rows = row(1, "results.htm", "8-K", href=original.removeprefix("https://www.sec.gov"))
        rows += row(2, "official-release.htm", "EX-99.1", href=exhibit.removeprefix("https://www.sec.gov"))
        index_response = FetchResponse(200, index(rows=rows, cik=listing["cik"], accession=accession),
                                       directory + accession + "-index.htm")
        self.watch.documents._acquire.return_value = (index_response, self.now)

        def read(bound, documents):
            self.assertEqual((bound.source_url, documents), (exhibit, self.watch.documents))
            current, prior = date(2026, 10, 31), date(2025, 10, 31)
            return EarningsHeadline(bound, self.now, "a" * 64, "Revenue", "Three Months Ended",
                                    ReportedQuarterRevenue(current, Decimal("949.326")),
                                    ReportedQuarterRevenue(prior, Decimal("788.112")), 1_000_000, "USD", "thousands",
                                    ReportedDilutedEPS(ReportedQuarterEPS(current, Decimal("-0.17")),
                                                       ReportedQuarterEPS(prior, Decimal("-0.07")), "USD"))

        with patch("backend.owner_listing_watch.read_earnings_exhibit", side_effect=read) as extract:
            self.watch.set_followed({**listing, "followed": True})
            self.watch.tick()
            observation = self.watch.snapshot()["results"][0]
            reported = observation["earnings_release"]
            self.assertEqual(observation["filings"], [{**filing, "earnings_exhibit_url": exhibit}])
            self.assertEqual(reported["event_id"], "sec:0001713683:" + accession)
            self.assertEqual(reported["reported_eps"]["current"]["amount_per_share"], "-0.17")
            self.now = "2026-11-23T20:30:00Z"
            self.watch.tick()
            self.assertEqual(self.watch.snapshot()["results"][0]["earnings_release"], reported)
            self.now = "2026-11-23T21:00:00Z"
            self.listings.watched_filings.side_effect = ResearchError("temporary outage")
            self.watch.tick()
            self.assertEqual(self.watch.snapshot()["results"][0]["earnings_release"], reported)
            extract.assert_called_once()

    def test_ambiguous_or_cross_filing_exhibit_is_skipped_without_losing_filings(self):
        self.watch.documents = Mock()
        self.watch.set_followed({**LISTING, "followed": True})
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [BASELINE, NEW_REPORT])
        self.watch.documents._acquire.side_effect = [
            (self._exhibit_index(url=EXHIBIT_URL.replace("1321655/", "123456/")), self.now),
            (self._exhibit_index(extra=row(3, "another.htm", "EX-99.1")), "2026-11-24T20:00:00Z"),
        ]
        self.watch.tick()
        self.now = "2026-11-23T20:30:00Z"
        self.watch.tick()
        self.watch.documents._acquire.assert_called_once()
        self.now = "2026-11-24T20:00:00Z"
        self.watch.tick()
        self.assertEqual(self.watch.documents._acquire.call_count, 2)
        entry = self.watch.snapshot()["results"][0]
        self.assertEqual((entry["status"], entry["filings"]), ("watching", [NEW_REPORT, BASELINE]))

    def test_watch_prefers_the_most_recent_original_and_limits_to_one_enrichment_at_a_time(self):
        self.watch.documents, self.watch.management = Mock(), Mock()
        self.watch.insider = Mock(side_effect=ResearchError("separate ownership source outage"))
        self.watch.set_followed({**LISTING, "followed": True})
        self.listings.watched_filings.side_effect = lambda *_: (self.now, [BASELINE, NEW_REPORT])
        self.watch.documents._acquire.return_value = (self._exhibit_index(), self.now)
        self.watch.tick()
        self.watch.management.assert_not_called()
        self.now = "2026-11-23T20:30:00Z"
        self.watch.tick()
        self.watch.management.assert_called_once_with(LISTING["cik"], BASELINE, self.watch.documents)
        self.assertEqual([call.args[0] for call in self.watch.documents._acquire.call_args_list], [EXHIBIT_INDEX, EXHIBIT_URL])
        self.watch.insider.assert_not_called()
        self.now = "2026-11-23T21:00:00Z"
        self.watch.tick()
        self.assertEqual(self.watch.management.call_count, 1)
        self.watch.insider.assert_called_once_with(LISTING["symbol"], LISTING["cik"], LISTING["exchange"])
        current = self.watch.snapshot()["results"][0]
        self.assertEqual(current["status"], "watching")
        self.assertEqual(current["filings"], [{**NEW_REPORT, "earnings_exhibit_url": EXHIBIT_URL}, BASELINE])

    def test_exact_identity_cap_and_no_unknown_post_fields(self):
        for index in range(MAX_FOLLOWS):
            identity = {**LISTING, "symbol": f"LIST{index}"}
            self.watch.set_followed({**identity, "followed": True})
        with self.assertRaises(ListingWatchFull):
            self.watch.set_followed({**LISTING, "followed": True})
        with self.assertRaises(ValueError):
            self.watch.set_followed({**LISTING, "extra": "sensitive", "followed": True})
        with self.assertRaises(ValueError):
            self.watch.set_followed({**LISTING, "cik": "0000000000", "followed": True})
        self.assertEqual(len(self.watch.snapshot()["results"]), MAX_FOLLOWS)

    def test_batch_is_idempotent_retains_existing_and_is_atomic_on_bad_identity(self):
        apple = {"symbol": "AAPL", "cik": "0000320193", "exchange": "Nasdaq"}
        nvidia = {"symbol": "NVDA", "cik": "0001045810", "exchange": "Nasdaq"}
        def confirm(symbol, cik, exchange):
            if symbol == "NVDA":
                raise ListingNotFound()
            return {"symbol": symbol, "cik": cik, "exchange": exchange, "name": symbol}
        self.listings.confirmed_listing.side_effect = confirm
        initial = self.watch.set_followed({**LISTING, "followed": True})
        with self.assertRaises(ListingNotFound):
            self.watch.follow_batch({"listings": [apple, nvidia]})
        self.assertEqual(self.watch.snapshot(), initial)
        self.listings.confirmed_listing.reset_mock()
        for rows in ([apple, apple], [{**apple, "quantity": "4"}], []):
            with self.assertRaises(ValueError):
                self.watch.follow_batch({"listings": rows})
        self.listings.confirmed_listing.assert_not_called()
        added = self.watch.follow_batch({"listings": [apple, LISTING]})
        self.assertEqual([row["listing"]["symbol"] for row in added["results"]], ["AAPL", "PLTR"])
        self.assertEqual(self.watch.follow_batch({"listings": [apple]}), added)

    def test_batch_capacity_does_not_admit_a_partial_selection(self):
        for index in range(MAX_FOLLOWS - 1):
            self.watch.set_followed({**LISTING, "symbol": f"LIST{index}", "followed": True})
        baseline = self.watch.snapshot()
        with self.assertRaises(ListingWatchFull):
            self.watch.follow_batch({"listings": [LISTING, {**LISTING, "symbol": "OTHER"}]})
        self.assertEqual(self.watch.snapshot(), baseline)
        self.assertEqual(len(self.watch.follow_batch({"listings": [LISTING, {**LISTING, "symbol": "LIST0"}]})["results"]), MAX_FOLLOWS)


class ListingWatchHTTPTests(AssistantFixture):
    def test_listing_watch_keeps_original_filings_for_existing_clients(self):
        with TemporaryDirectory() as directory:
            listings = Mock()
            listings.confirmed_listing.return_value = PUBLIC_LISTING
            listings.watched_filings.return_value = ("2026-11-24T12:00:00Z", [{**NEW_REPORT, "notice_kind": "material_agreement"}])
            watch = OwnerListingWatch(Path(directory) / "watch.sqlite3", listings, now=lambda: "2026-11-24T12:00:00Z")
            self.service.listing_watch = watch
            body = {**LISTING, "followed": True}
            watch.set_followed(body)
            watch.tick()
            cases = ((LISTING_WATCH_ROUTE, {}), (LISTING_WATCH_ROUTE, {"method": "POST", "body": body}),
                     (LISTING_WATCH_BATCH_ROUTE, {"method": "POST", "body": {"listings": [LISTING]}}))
            for route, arguments in cases:
                with self.subTest(route=route, method=arguments.get("method", "GET")):
                    status, legacy, _ = request(self.service, route, **arguments)
                    new_status, modern, _ = request(self.service, route, **arguments, extra_headers=("Kea-Listing-Notice-Kinds: 2",))
                    self.assertEqual((status, new_status), (200, 200))
                    original = legacy["results"][0]["filings"][0]
                    labeled = modern["results"][0]["filings"][0]
                    self.assertEqual(original["document_url"], NEW_REPORT["document_url"])
                    self.assertNotIn("notice_kind", original)
                    self.assertEqual(labeled["notice_kind"], "material_agreement")
            self.assertEqual(self.provider.calls, 0)

    def test_authenticated_batch_updates_only_explicit_listing_identities(self):
        with TemporaryDirectory() as directory:
            listings = Mock()
            listings.confirmed_listing.return_value = PUBLIC_LISTING
            self.service.listing_watch = OwnerListingWatch(Path(directory) / "watch.sqlite3", listings)
            data = {"listings": [LISTING]}
            self.assertEqual(request(self.service, LISTING_WATCH_BATCH_ROUTE, method="POST", body=data, authorization=False)[0], 401)
            listings.confirmed_listing.assert_not_called()
            status, response, _ = request(self.service, LISTING_WATCH_BATCH_ROUTE, method="POST", body=data)
            self.assertEqual((status, response["results"][0]["listing"]), (200, PUBLIC_LISTING))
            self.assertEqual(self.provider.calls, 0)
            self.assertIsNone(self.jobs.claim())

    def test_authenticated_optional_read_and_write_does_not_enqueue_or_call_model(self):
        assert request(self.service, LISTING_WATCH_ROUTE)[0] == 404
        listings = Mock()
        listings.confirmed_listing.return_value = PUBLIC_LISTING
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.service.listing_watch = OwnerListingWatch(Path(temp.name) / "watch.sqlite3", listings)
        body = {**LISTING, "followed": True}
        self.assertEqual(request(self.service, LISTING_WATCH_ROUTE, authorization=False)[0], 401)
        self.assertEqual(request(self.service, LISTING_WATCH_ROUTE, method="POST", body=body, authorization=False)[0], 401)
        listings.confirmed_listing.assert_not_called()
        for alias in ["/" + LISTING_WATCH_ROUTE, LISTING_WATCH_ROUTE + "?x=1"]:
            self.assertEqual(request(self.service, alias, method="POST", body=body)[0], 400)
        status, snapshot, headers = request(self.service, LISTING_WATCH_ROUTE, method="POST", body=body)
        self.assertEqual(status, 200)
        self.assertEqual(snapshot["results"][0]["status"], "starting")
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(request(self.service, LISTING_WATCH_ROUTE)[1], snapshot)
        self.assertEqual(request(self.service, LISTING_WATCH_ROUTE, method="POST",
                                 body={**body, "followed": False})[1]["results"], [])
        self.assertEqual(self.provider.calls, 0)
        self.assertIsNone(self.jobs.claim())

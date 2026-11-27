"""Exercise the durable watch with ordinary jobs and authored SEC receipts."""
from dataclasses import replace
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch
from uuid import uuid4

from backend.assistant_api import PrivateAssistantService
from backend.documents import DocumentError, FetchResponse
from backend.earnings_headline import EarningsHeadline, ReportedDilutedEPS, ReportedQuarterEPS, ReportedQuarterRevenue, earnings_figures
from backend.owner_api import DatabaseOwnerReader, OwnerResearchService
from backend.owner_filing_watch import OwnerFilingWatch, PEER_WATCH_SYMBOLS, VISIBLE_ITEMS, WATCH_SYMBOLS, _stamp, _verified_eps
from backend.owner_jobs import MAX_QUEUED, JobStore
from backend.research import _instant
from backend.research_api import COMPANY_BY_SYMBOL
from backend.source_documents import ExhibitSelection, FilingIdentity, IndexedDocument
from backend.storage import PilotStore
from backend.tsm_monthly_revenue import ReportedMonthRevenue, TSMMonthlyRevenue
from tests.test_assistant_api import request
from tests.test_disclosure_check import BASIS, SEC
from tests.test_filing_watch import AAPL, NVDA, filing_id, fixture, watched
from tests.test_owner_api import fixture as draft_fixture
from tests.test_tsm_monthly_revenue import _report, _response


MONITORED_SYMBOLS = (*WATCH_SYMBOLS, *PEER_WATCH_SYMBOLS)


class OwnerFilingWatchTests(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.path, self.research = root / "watch.json", root / "research.sqlite3"
        with PilotStore(self.research):
            pass
        self.clock = _instant("2026-11-18T20:00:00Z")
        self.sec, self.balance = SEC(), Decimal("1")
        self.owner = Mock()
        self.owner.drafts.return_value = {"items": []}
        self.jobs = JobStore(root / "jobs.sqlite3", now=self.now)
        self.generation = Mock()
        self.generation.submit.side_effect = self.submit
        self.service = PrivateAssistantService(self.owner, self.jobs, generation=self.generation, now=self.now)

    def now(self):
        return _stamp(self.clock)

    def test_diluted_eps_must_keep_the_supported_issuer_and_exact_exhibit(self):
        for symbol in ("NVDA", "GOOG", "AAPL", "AMD", "AVGO", "TSM"):
            with self.subTest(symbol=symbol):
                cik = COMPANY_BY_SYMBOL[symbol]["cik"]
                parent = FilingIdentity(cik, f"{cik}-26-000009", "8-K", "cover.htm", "2026-11-17")
                row = {"symbol": symbol, "form": "8-K", "event_id": parent.filing_id,
                       "source_url": parent.document_url(parent.primary_filename), "published_at": parent.published_at}
                common = {"exhibit_url": parent.document_url("release.htm"), "source_sha256": "a" * 64,
                          "retrieved_at": self.now(), "currency": None}
                revenue = {"schema_version": "sec-earnings-revenue-v1", **common}
                eps = {"schema_version": "sec-earnings-diluted-eps-v1", "unit_label": "reported dollars per diluted share", **common}
                for label, end in (("current", "2026-10-25"), ("prior", "2025-10-26")):
                    revenue[label] = {"period_end": end, "amount_millions": "100"}
                    eps[label] = {"period_end": end, "amount_per_share": "1.20"}
                self.assertEqual(_verified_eps(row, revenue, eps, self.clock), None if symbol == "TSM" else eps)
                other = dict(row, event_id=filing_id(NVDA if symbol != "NVDA" else AAPL, 9))
                self.assertIsNone(_verified_eps(other, revenue, eps, self.clock))
                self.assertIsNone(_verified_eps(row, revenue, dict(eps, exhibit_url=row["source_url"]), self.clock))

    def test_exhausted_ai_budget_can_show_figures_for_the_exact_archived_filing(self):
        self.first()
        self.balance = Decimal(0)
        self.clock += timedelta(minutes=30)
        published = "2026-11-18T20:20:00Z"
        filing = FilingIdentity(NVDA, filing_id(NVDA, 2).split(":")[-1], "8-K", "cover.htm", published)
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol,
                              [(2, "8-K", published, "cover.htm")] if symbol == "NVDA" else [], retrieved=self.now())
                              for symbol in MONITORED_SYMBOLS}
        watch = self.watch(policy=watched("NVDA", form="8-K"))
        watch.tick(self.service)
        base = watch.snapshot(self.service)["items"][0]
        self.assertEqual(base["status"], "budget_exhausted")
        self.assertNotIn("reported_revenue", base)
        selection = ExhibitSelection("earnings.htm", 2)
        source = IndexedDocument(filing, selection, filing.document_url(selection.filename), filing.index_url,
                                 "a" * 64, self.now(), 5000)
        current, prior = date(2026, 10, 25), date(2025, 10, 26)
        eps = ReportedDilutedEPS(ReportedQuarterEPS(current, Decimal("2.70")), ReportedQuarterEPS(prior, Decimal("1.30")), None)
        report = EarningsHeadline(source, self.now(), "b" * 64, "Revenue", "Three Months Ended",
                                  ReportedQuarterRevenue(current, Decimal(120)), ReportedQuarterRevenue(prior, Decimal(90)),
                                  1_000_000, None, "In millions", eps)
        values = earnings_figures(report)
        archived = {key: base[key] for key in ("symbol", "event_id", "form", "published_at", "source_url")}
        archived.update(reported_revenue=values["revenue"], reported_eps=values["eps"])
        watch.read_earnings_archive = lambda cik: [archived] if cik == NVDA else []
        result = watch.snapshot(self.service)["items"][0]
        self.assertEqual(result["status"], "budget_exhausted")
        self.assertEqual(result["reported_revenue"], values["revenue"])
        self.assertEqual(result["reported_eps"], values["eps"])
        archived["source_url"] = filing.document_url("other.htm")
        self.assertEqual(watch.snapshot(self.service)["items"][0], base)
        self.generation.submit.assert_not_called()

    def test_verified_debt_offering_is_retained_without_submitting_research(self):
        self.first()
        self.clock += timedelta(minutes=30)
        new_item = (2, "8-K", "2026-11-18T20:20:00Z", "primary.htm")
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(
            symbol, [new_item] if symbol == "GOOG" else [], retrieved=self.now()) for symbol in MONITORED_SYMBOLS}
        watch = self.watch(policy=watched("GOOG", form="8-K"))
        documents = Mock()
        watch.current_report_documents = documents
        body = b"""<html><body><h2>Item 8.01. Other Events.</h2><h3>Alphabet Inc. Canadian Dollar Senior Notes Offering</h3>
            <p>On November 18, 2026, Alphabet Inc. (Alphabet) closed its underwritten public offering of C$2.5 billion
            aggregate principal amount of Canadian dollar-denominated senior notes.</p></body></html>"""
        documents._acquire.side_effect = lambda url, **_: (FetchResponse(200, body, url), self.now())
        self.balance = Decimal(0)
        watch.tick(self.service)
        notice = watch.snapshot(self.service)["items"][0]
        self.assertEqual(notice["status"], "filing_available")
        self.assertEqual(notice["reported_current_event"]["amount"], "2500000000.0")
        self.assertEqual(notice["reported_current_event"]["source_url"], notice["source_url"])
        self.assertNotIn("current_report", notice)
        self.assertNotIn("current_report_attempts", notice)
        watch.snapshot(self.service)
        documents._acquire.assert_called_once()
        self.generation.submit.assert_not_called()

        state = watch._load()
        state["items"][0]["current_report"]["facts"]["source_url"] += "?different"
        watch._save(state)
        self.assertNotIn("reported_current_event", watch.snapshot(self.service)["items"][0])

    def tick_at(self, minutes, rows, *, acquisition="network"):
        self.clock += timedelta(minutes=minutes)
        self.sec.snapshots = {
            COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, rows if symbol == "NVDA" else [],
                                                        retrieved=self.now(), acquisition=acquisition)
            for symbol in MONITORED_SYMBOLS
        }
        self.watch().tick(self.service)

    def watch(self, *, policy=None):
        return OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                source_basis=BASIS, policies=(policy or watched("NVDA"),), now=self.now,
                                budget_snapshot=lambda: {"remaining_usd": self.balance})

    def submit(self, **work):
        return self.jobs.submit(request_id=work["request_id"], kind="research", symbol=work["symbol"],
                                version_id=work["previous_version_id"], payload={"filing_id": work["filing_id"]},
                                fingerprint="a" * 64)

    def first(self):
        self.tick_at(0, [(1, "10-Q", "2026-11-18T19:00:00Z", "old.htm")])

    def routine_window(self, *, stamp="2026-11-18T20:28:00Z"):
        return [(i, "8-K", stamp, f"notice{i}.htm") for i in range(100, 200)]

    def test_baseline_quiet_and_restart_with_two_prior_unseen_filings(self):
        self.first()
        self.assertEqual([item["status"] for item in self.watch().snapshot(self.service)["items"]],
                         ["filing_available"])
        self.assertFalse(self.generation.submit.called)
        self.tick_at(30, [(2, "10-Q", "2026-11-18T20:05:00Z", "new.htm"),
                          (3, "10-Q", "2026-11-18T20:15:00Z", "also-new.htm"),
                          (4, "8-K", "2026-11-18T20:20:00Z", "notice.htm")])
        self.assertEqual(self.generation.submit.call_count, 2)
        viewed = self.watch().snapshot(self.service)
        self.assertEqual([item["status"] for item in viewed["items"]], ["filing_available", "queued", "queued", "filing_available"])
        self.assertEqual(viewed["last_checked_at"], self.now())
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        self.tick_at(30, [(2, "10-Q", "2026-11-18T20:05:00Z", "new.htm"),
                          (3, "10-Q", "2026-11-18T20:15:00Z", "also-new.htm")])
        self.assertEqual(self.generation.submit.call_count, 2)
        self.assertEqual(self.watch().snapshot(self.service)["issuers"][0]["state"], "quiet")

    def test_cached_observation_does_not_advance_baseline(self):
        self.first()
        new = [(2, "10-Q", "2026-11-18T20:05:00Z", "new.htm")]
        self.tick_at(30, new, acquisition="cached_snapshot")
        self.assertEqual(self.watch().snapshot(self.service)["status"], "check_failed")
        self.assertFalse(self.generation.submit.called)
        self.tick_at(15, new)
        self.assertEqual(self.generation.submit.call_count, 1)

    def test_first_verified_check_never_admits_recent_historical_filings(self):
        self.tick_at(0, [(9, "10-Q", "2026-11-18T20:00:00Z", "same-second.htm"),
                         (8, "10-Q", "2026-11-18T19:00:00Z", "before-monitor.htm")])
        watch = self.watch()
        self.assertEqual(watch.snapshot(self.service)["issuers"][0]["state"], "baseline")
        self.assertEqual([item["status"] for item in watch.snapshot(self.service)["items"]], ["filing_available"] * 2)
        self.assertNotIn("first_check_gaps", watch._load())
        self.generation.submit.assert_not_called()

    def test_upgrade_adds_peer_baselines_and_automatic_notices_without_admitting_research(self):
        self.first()
        watch = self.watch()
        checkpoint = watch._load()
        peers = {symbol: COMPANY_BY_SYMBOL[symbol]["cik"] for symbol in PEER_WATCH_SYMBOLS}
        checkpoint["issuers"] = [row for row in checkpoint["issuers"] if row["cik"] not in peers.values()]
        for table in ("baseline", "last_verified_checks"):
            for cik in peers.values():
                checkpoint[table].pop(cik)
        watch._save(checkpoint)
        self.assertGreater(checkpoint["next_check_at"], self.now())
        for symbol, cik in peers.items():
            self.sec.snapshots[cik] = fixture(symbol, [(1, "10-Q", "2026-11-18T19:30:00Z", "old.htm")], retrieved=self.now())
        watch.tick(self.service)
        upgraded = watch._load()
        self.assertEqual(upgraded["started_at"], checkpoint["started_at"])
        self.assertEqual({cik: upgraded["baseline"][cik] for cik in checkpoint["baseline"]}, checkpoint["baseline"])
        self.assertEqual({row["symbols"][0] for row in upgraded["issuers"]}, set(MONITORED_SYMBOLS))
        self.assertEqual({row["state"] for row in upgraded["issuers"] if row["cik"] in peers.values()}, {"baseline"})
        self.assertEqual({item["symbol"] for item in upgraded["items"]}, {"NVDA", *PEER_WATCH_SYMBOLS})
        self.generation.submit.assert_not_called()

        self.clock += timedelta(minutes=30)
        self.sec.snapshots = {
            COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(
                symbol, [(2, "8-K", "2026-11-18T20:20:00Z", "results.htm")] if symbol in peers else [], retrieved=self.now())
            for symbol in MONITORED_SYMBOLS
        }
        for cik in peers.values():
            self.sec.snapshots[cik].payload["filings"]["recent"]["items"] = ["2.02,9.01"]
        self.watch().tick(self.service)
        notices = {row["symbol"]: row for row in self.watch().snapshot(self.service)["items"]
                   if row.get("notice_kind") == "earnings_release"}
        self.assertEqual(set(notices), set(peers))
        for symbol, cik in peers.items():
            self.assertEqual(notices[symbol]["event_id"], filing_id(cik, 2))
            self.assertEqual(notices[symbol]["status"], "filing_available")
            self.assertIsNone(notices[symbol]["version_id"])
            self.assertTrue(notices[symbol]["source_url"].startswith(f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/"))
        self.generation.submit.assert_not_called()

    def test_curated_filing_outside_first_100_recovers_once_after_cached_poll(self):
        self.first()
        first_clock = self.now()
        watch = self.watch()
        old_checkpoint = watch._load()
        del old_checkpoint["last_verified_checks"]
        watch._save(old_checkpoint)
        routine = self.routine_window()
        rows = routine + [(3, "10-Q", "2026-11-18T20:25:00Z", "exact-quarter.htm"),
                          (2, "10-Q", "2026-11-18T19:58:00Z", "never-new.htm")]
        self.tick_at(30, rows, acquisition="cached_snapshot")
        self.assertEqual(self.watch()._load()["last_verified_checks"][NVDA], first_clock)
        self.generation.submit.assert_not_called()
        self.tick_at(15, rows)
        state = self.watch()._load()
        self.assertEqual(state["last_verified_checks"][NVDA], self.now())
        self.assertEqual(state["baseline"][NVDA], [filing_id(NVDA, number) for number, *_ in routine])
        self.assertEqual(len(state["items"]), 100)
        self.assertEqual(next(issuer for issuer in state["issuers"] if issuer["cik"] == NVDA)["state"], "requires_source_verification")
        queued, = self.jobs.research_for_filing(filing_id(NVDA, 3))
        self.assertEqual(queued.state, "queued")
        self.assertEqual(self.generation.submit.call_args.kwargs["watch_filing"]["source_url"].rsplit("/", 1)[-1], "exact-quarter.htm")
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 2)), ())
        self.tick_at(30, rows)
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 3)), (queued,))
        self.generation.submit.assert_called_once()
        self.assertEqual(len(self.sec.calls), len(MONITORED_SYMBOLS) * 4)

    def test_first_full_snapshot_does_not_backfill_eligible_overflow(self):
        routine = self.routine_window(stamp="2026-11-18T19:55:00Z")
        rows = routine + [(2, "10-Q", "2026-11-18T19:57:00Z", "past-quarter.htm")]
        self.tick_at(0, rows)
        self.tick_at(30, rows)
        self.generation.submit.assert_not_called()
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 2)), ())

    def test_first_gap_can_catch_a_proven_new_filing_outside_first_100(self):
        self.tick_at(0, [], acquisition="cached_snapshot")
        rows = self.routine_window(stamp="2026-11-18T20:13:00Z") + [
            (2, "10-Q", "2026-11-18T19:59:59Z", "old-quarter.htm"),
            (3, "10-Q", "2026-11-18T20:10:00Z", "first-gap-quarter.htm")]
        self.tick_at(15, rows)
        self.assertEqual(self.generation.submit.call_args.kwargs["filing_id"], filing_id(NVDA, 3))
        self.generation.submit.assert_called_once()
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 2)), ())

    def test_overflow_must_follow_strict_baseline_and_match_notice_and_source_identity(self):
        policy = watched("NVDA", form="8-K")
        watch = OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                 source_basis=BASIS, policies=(policy,), now=self.now,
                                 budget_snapshot=lambda: {"remaining_usd": self.balance})
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, [], retrieved=self.now()) for symbol in MONITORED_SYMBOLS}
        watch.tick(self.service)
        self.clock += timedelta(minutes=30)
        first_100 = self.routine_window()
        overflow = [(3, "8-K", "2026-11-18T20:28:00Z", "unrelated-officer.htm"),
                    (4, "8-K", "2026-11-18T20:27:00Z", "unsupported-pdf.pdf"),
                    (5, "8-K", "2026-11-18T20:25:00Z", "verified-earnings.htm"),
                    (6, "8-K", "2026-11-18T20:00:00Z", "equal-boundary.htm"),
                    (7, "8-K", "2026-11-18", "date-only.htm")]
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, first_100 + overflow if symbol == "NVDA" else [], retrieved=self.now())
                              for symbol in MONITORED_SYMBOLS}
        self.sec.snapshots[NVDA].payload["filings"]["recent"]["items"] = ["5.02"] * 101 + ["2.02,9.01"] * 4
        watch.tick(self.service)
        self.generation.submit.assert_called_once()
        self.assertEqual(self.generation.submit.call_args.kwargs["filing_id"], filing_id(NVDA, 5))

    def test_startup_outage_recovers_only_proven_new_filings_across_restarts(self):
        def watch():
            return OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec, source_basis=BASIS,
                                    policies=(watched("NVDA"), watched("AAPL")), now=self.now,
                                    budget_snapshot=lambda: {"remaining_usd": self.balance})

        def poll(nvda, aapl):
            self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, [], retrieved=self.now()) for symbol in MONITORED_SYMBOLS}
            self.sec.snapshots[NVDA], self.sec.snapshots[AAPL] = nvda, aapl
            watch().tick(self.service)

        early = [(1, "10-Q", "2026-11-18T19:59:59Z", "historic.htm")]
        gap = self.now()
        poll(RuntimeError("offline fixture first SEC outage"), fixture("AAPL", [], retrieved=gap))
        first = watch()._load()
        self.assertEqual(first["first_check_gaps"], {NVDA: gap})
        self.assertNotIn(NVDA, first["baseline"])
        self.assertIn(AAPL, first["baseline"])

        self.clock += timedelta(minutes=15)
        sibling = [(3, "10-Q", "2026-11-18T20:06:00Z", "healthy-sibling.htm")]
        poll(fixture("NVDA", early, retrieved="2026-11-18T20:13:00Z"), fixture("AAPL", sibling, retrieved=self.now()))
        self.assertEqual(watch()._load()["first_check_gaps"], {NVDA: gap})
        first_jobs = self.jobs.research_for_filing(filing_id(AAPL, 3))
        self.assertEqual(len(first_jobs), 1)
        self.assertEqual(watch().snapshot(self.service)["issuers"][0]["state"], "unverified_observation")

        self.clock += timedelta(minutes=15)
        rows = early + [(2, "10-Q", "2026-11-18T20:00:00Z", "boundary.htm"),
                        (3, "10-Q", "2026-11-18", "date-only.htm"),
                        (4, "10-Q", "2026-11-18T20:09:00Z", "caught-up.htm")]
        poll(fixture("NVDA", rows, retrieved=self.now()), fixture("AAPL", sibling, retrieved=self.now()))
        projected = {item["event_id"]: item for item in watch().snapshot(self.service)["items"]}
        self.assertEqual(projected[filing_id(NVDA, 4)]["status"], "queued")
        for number in (1, 2, 3):
            self.assertEqual(projected[filing_id(NVDA, number)]["status"], "filing_available")
            self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, number)), ())
        self.assertNotIn("first_check_gaps", watch()._load())
        caught_up, = self.jobs.research_for_filing(filing_id(NVDA, 4))
        self.clock += timedelta(minutes=30)
        poll(fixture("NVDA", rows, retrieved=self.now()), fixture("AAPL", sibling, retrieved=self.now()))
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 4)), (caught_up,))
        self.assertEqual(self.jobs.research_for_filing(filing_id(AAPL, 3)), first_jobs)
        self.assertEqual(self.generation.submit.call_count, 2)

    def test_first_gap_recovery_respects_available_ai_balance(self):
        self.tick_at(0, [], acquisition="cached_snapshot")
        self.balance = Decimal(0)
        self.tick_at(15, [(4, "10-Q", "2026-11-18T20:09:00Z", "source-link.htm")])
        displayed = self.watch().snapshot(self.service)["items"][0]
        self.assertEqual((displayed["event_id"], displayed["status"]), (filing_id(NVDA, 4), "budget_exhausted"))
        self.generation.submit.assert_not_called()

    def test_known_failure_and_exhausted_balance_are_visible_without_retry(self):
        self.first()
        job = self.submit(request_id=str(uuid4()), symbol="NVDA", filing_id=filing_id(NVDA, 2), previous_version_id=None)
        self.jobs.claim(job.job_id)
        self.jobs.finish(job.job_id, state="blocked", error_code="needs_source_selection")
        self.balance = Decimal("0.001")
        self.tick_at(30, [(2, "10-Q", "2026-11-18T20:05:00Z", "known.htm"),
                          (3, "10-Q", "2026-11-18T20:06:00Z", "unfunded.htm")])
        response = self.watch().snapshot(self.service)
        self.assertEqual(response["budget_status"], "exhausted")
        self.assertEqual([item["status"] for item in response["items"]],
                         ["budget_exhausted", "needs_source_selection", "filing_available"])
        self.assertFalse(self.generation.submit.called)

    def test_crash_after_admission_finds_existing_job_on_restart(self):
        self.first()
        self.clock += timedelta(minutes=30)
        self.sec.snapshots[NVDA] = fixture("NVDA", [(2, "10-Q", "2026-11-18T20:05:00Z", "new.htm")],
                                          retrieved=self.now())
        watch = self.watch()
        state = watch._checked(watch._load())
        watch._save(state)
        self.assertEqual(watch._admit(self.service, state["items"][0]), "admitted")
        self.watch().tick(self.service)
        self.assertEqual(self.generation.submit.call_count, 1)
        self.assertEqual(self.watch().snapshot(self.service)["items"][0]["status"], "queued")

    def test_private_http_snapshot_never_starts_a_check(self):
        self.service.filing_watch = self.watch()
        path = "/owner/v1/filing-watch"
        self.assertEqual(request(self.service, path, authorization=False)[0], 401)
        status, payload, _ = request(self.service, path)
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "starting")
        self.assertEqual(self.sec.calls, [])
        self.assertFalse(self.generation.submit.called)

    def test_notice_burst_keeps_newest_readable_brief_and_figure_in_the_bounded_feed(self):
        self.clock += timedelta(minutes=10)
        watch = OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                source_basis=BASIS, policies=(watched("NVDA"), watched("AAPL", form="8-K")),
                                now=self.now, budget_snapshot=lambda: {"remaining_usd": self.balance})
        owner = OwnerResearchService(DatabaseOwnerReader(self.research), owner_inspection=True, now=self.now)
        service = PrivateAssistantService(owner, self.jobs, generation=self.generation, now=self.now, filing_watch=watch)

        def filing(symbol, number, form, published):
            cik = COMPANY_BY_SYMBOL[symbol]["cik"]
            parent = FilingIdentity(cik, filing_id(cik, number).split(":")[-1], form, "filing.htm", published)
            return parent, {"symbol": symbol, "event_id": parent.filing_id, "form": form, "published_at": published,
                            "source_url": parent.document_url(parent.primary_filename), "status": "filing_available"}

        notices = [filing("NVDA", 100 + i, "8-K", _stamp(_instant("2026-11-18T19:00:00Z") + timedelta(minutes=i)))[1]
                   for i in range(VISIBLE_ITEMS + 5)]
        stale_parent, stale = filing("NVDA", 5, "10-Q", "2026-11-18T18:59:00Z")
        expired_parent, expired = filing("NVDA", 4, "10-Q", "2026-11-18T18:57:00Z")
        ready_parent, ready = filing("NVDA", 3, "10-Q", "2026-11-18T18:54:00Z")
        expired_figure_parent, expired_figure = filing("AAPL", 2, "8-K", "2026-11-18T18:58:00Z")
        figure_parent, figure = filing("AAPL", 1, "8-K", "2026-11-18T18:56:00Z")
        stale["status"] = "ready"
        expiry = _stamp(self.clock + timedelta(minutes=10))
        with PilotStore(self.research) as store:
            expired_version = draft_fixture(event="expired-watched", filing_event=expired_parent.filing_id, expiry=self.now())
            durable_version = draft_fixture(event="retained-watched", filing_event=ready_parent.filing_id, expiry=expiry)
            for version in (expired_version, durable_version):
                store.save_version(version, storage_basis=BASIS)
            for i in range(4):
                store.save_version(draft_fixture(event=f"unwatched-{i}"), storage_basis=BASIS)
        state = watch._load()
        state["items"] = [*notices, stale, expired, ready, expired_figure, figure]
        watch._save(state)

        def retain(parent, expires_at):
            selection = ExhibitSelection("release.htm", 2)
            source = IndexedDocument(parent, selection, parent.document_url(selection.filename), parent.index_url,
                                     "a" * 64, self.now(), 5000)
            headline = EarningsHeadline(source, self.now(), "b" * 64, "Revenue", "Three Months Ended",
                                       ReportedQuarterRevenue(date(2026, 9, 26), Decimal("120")),
                                       ReportedQuarterRevenue(date(2025, 9, 27), Decimal("100")),
                                       1_000_000, None, "In millions")
            watch.retain_earnings(headline, expires_at=expires_at)

        retain(expired_figure_parent, self.now())
        retain(figure_parent, expiry)
        with patch.object(self.jobs, "research_for_filing", wraps=self.jobs.research_for_filing) as lookup:
            status, payload, _ = request(service, "/owner/v1/filing-watch")
            self.assertEqual(status, 200)
            self.assertLessEqual(lookup.call_count, VISIBLE_ITEMS)
        ids = [row["event_id"] for row in payload["items"]]
        self.assertEqual(ids, [row["event_id"] for row in reversed(notices)][:VISIBLE_ITEMS - 2]
                         + [figure_parent.filing_id, ready_parent.filing_id])
        self.assertNotIn(stale_parent.filing_id, ids)
        self.assertEqual(payload["items"][-1]["version_id"], durable_version.id)
        self.assertEqual(payload["items"][-1]["status"], "ready")
        self.assertEqual(payload["items"][-2]["reported_revenue"]["current"]["amount_millions"], "120")

        self.clock += timedelta(minutes=10)
        status, payload, _ = request(service, "/owner/v1/filing-watch")
        self.assertEqual(status, 200)
        self.assertEqual([row["event_id"] for row in payload["items"]],
                         [row["event_id"] for row in reversed(notices)][:VISIBLE_ITEMS])
        self.assertFalse(any(row["version_id"] or "reported_revenue" in row for row in payload["items"]))
        self.assertEqual(self.sec.calls, [])
        self.generation.submit.assert_not_called()

    def test_new_monthly_report_is_verified_without_a_job_and_survives_restart(self):
        tsm = COMPANY_BY_SYMBOL["TSM"]["cik"]
        filing = FilingIdentity(tsm, filing_id(tsm, 8).split(":")[-1], "6-K", "tsm-revenue20261118.htm", "2026-11-18T20:05:00Z")
        html = (_report().replace("February", "October").replace("Feb.", "Oct.")
                .replace("2028", "2026").replace("2027", "2025"))
        documents = Mock()
        documents._acquire.side_effect = [DocumentError("authored transient transport"), (_response(html, filing), "2026-11-18T21:00:00Z")]
        policy = watched("TSM", form="6-K")
        private_source = replace(policy.template.source_permissions, excerpt_display=False, derivative_display=False)
        policy = replace(policy, template=replace(policy.template, source_permissions=private_source))

        def watch():
            return OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                    source_basis=BASIS, policies=(policy,), now=self.now, monthly_documents=documents,
                                    budget_snapshot=lambda: {"remaining_usd": self.balance})

        def poll(minutes, rows):
            self.clock += timedelta(minutes=minutes)
            self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(
                symbol, rows if symbol == "TSM" else [], retrieved=self.now()) for symbol in MONITORED_SYMBOLS}
            watch().tick(self.service)

        poll(0, [])
        row = (8, filing.form, filing.published_at, filing.primary_filename)
        poll(30, [row])
        failed = watch().snapshot(self.service)
        self.assertEqual(failed["items"][0]["status"], "filing_available")
        self.assertNotIn("tsm_monthly_revenue", failed)
        self.assertFalse(self.generation.submit.called)
        poll(30, [row])
        self.service.filing_watch = watch()
        status, payload, _ = request(self.service, "/owner/v1/filing-watch")
        self.assertEqual(status, 200)
        comparison = payload["tsm_monthly_revenue"]
        self.assertEqual(comparison["event_id"], filing.filing_id)
        self.assertEqual(comparison["source_url"], filing.document_url(filing.primary_filename))
        self.assertEqual(comparison["reported_monthly_revenue"], payload["items"][0]["reported_monthly_revenue"])
        self.assertEqual(comparison["reported_monthly_revenue"]["current"], {"period_end": "2026-10-31", "amount_thousands": "20123456"})
        self.assertEqual(payload["tsm_monthly_revenue_history"], [comparison])
        poll(30, [row])
        self.assertEqual(documents._acquire.call_count, 2)
        self.assertFalse(self.generation.submit.called)

    def test_monthly_archive_caps_replaces_and_preserves_the_feed(self):
        cik = COMPANY_BY_SYMBOL["TSM"]["cik"]
        watch = OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                 source_basis=BASIS, policies=(watched("TSM", form="6-K"),), now=self.now,
                                 budget_snapshot=lambda: {"remaining_usd": Decimal(0)})
        reports = []
        for offset in range(13):
            year, month = divmod(2025 * 12 + 9 + offset, 12)
            next_year, next_month = divmod(year * 12 + month + 1, 12)
            next_start = date(next_year, next_month + 1, 1)
            month_end = next_start - timedelta(days=1)
            published = next_start.replace(day=10)
            source = FilingIdentity(cik, f"{cik}-{published.year % 100:02d}-{offset+100:06d}", "6-K",
                                    f"tsm-revenue{published:%Y%m%d}.htm", published.isoformat())
            reports.append(TSMMonthlyRevenue(source, self.now(), "a" * 64,
                                            ReportedMonthRevenue(month_end, Decimal(offset+10)),
                                            ReportedMonthRevenue(month_end.replace(year=month_end.year-1), Decimal(offset+9))))
        state = watch._load()
        watch.retain_tsm_monthly_history(state, [*reversed(reports), reports[-1]])
        watch._save(state)
        result = watch.snapshot(self.service)
        self.assertEqual([item["event_id"] for item in result["tsm_monthly_revenue_history"]],
                         [report.source.filing_id for report in reversed(reports[1:])])
        self.assertEqual(result["items"], [])
        self.assertNotIn("tsm_monthly_revenue", result)
        self.generation.submit.assert_not_called()

    def test_existing_older_monthly_report_does_not_become_a_new_update(self):
        tsm = COMPANY_BY_SYMBOL["TSM"]["cik"]
        filing = FilingIdentity(tsm, filing_id(tsm, 8).split(":")[-1], "6-K", "tsm-revenue20261110.htm", "2026-11-10T12:00:00Z")
        html = (_report().replace("February", "October").replace("Feb.", "Oct.")
                .replace("2028", "2026").replace("2027", "2025"))
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(
            symbol, [(8, filing.form, filing.published_at, filing.primary_filename)] if symbol == "TSM" else [],
            retrieved=self.now()) for symbol in MONITORED_SYMBOLS}
        documents = Mock()
        documents._acquire.return_value = (_response(html, filing), self.now())
        watch = OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                 source_basis=BASIS, policies=(watched("TSM", form="6-K"),), now=self.now,
                                 monthly_documents=documents, budget_snapshot=lambda: {"remaining_usd": Decimal(0)})
        watch.tick(self.service)
        response = watch.snapshot(self.service)
        self.assertEqual(response["items"], [])
        self.assertEqual(response["tsm_monthly_revenue"]["event_id"], filing.filing_id)
        self.assertEqual(response["budget_status"], "exhausted")
        self.assertFalse(self.generation.submit.called)

    def test_sec_items_label_official_notices_and_route_only_supported_earnings(self):
        watch = OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec,
                                 source_basis=BASIS, policies=(watched("NVDA", form="8-K"),), now=self.now,
                                 budget_snapshot=lambda: {"remaining_usd": self.balance})
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, [], retrieved=self.now())
                              for symbol in MONITORED_SYMBOLS}
        watch.tick(self.service)
        self.clock += timedelta(minutes=30)
        rows = [(2, "8-K", "2026-11-18T20:10:00Z", "results.htm"),
                (3, "8-K", "2026-11-18T20:11:00Z", "officer.htm"),
                (4, "8-K", "2026-11-18T20:12:00Z", "unclassified.htm"),
                (5, "8-K", "2026-11-18T20:13:00Z", "agreement.htm")]
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, rows if symbol == "NVDA" else [], retrieved=self.now())
                              for symbol in MONITORED_SYMBOLS}
        self.sec.snapshots[NVDA].payload["filings"]["recent"]["items"] = ["2.02,9.01", "5.02,9.01", "not item codes", "1.01,9.01"]
        watch.tick(self.service)
        items = {item["event_id"]: item for item in watch.snapshot(self.service)["items"]}
        self.assertEqual([call.kwargs["filing_id"] for call in self.generation.submit.call_args_list],
                         [filing_id(NVDA, 2), filing_id(NVDA, 4)])
        self.assertEqual(list(items), [filing_id(NVDA, index) for index in (5, 4, 3, 2)])
        self.assertEqual(items[filing_id(NVDA, 2)]["notice_kind"], "earnings_release")
        self.assertEqual(items[filing_id(NVDA, 2)]["status"], "queued")
        self.assertEqual(items[filing_id(NVDA, 3)]["notice_kind"], "director_or_officer_notice")
        self.assertEqual(items[filing_id(NVDA, 3)]["status"], "filing_available")
        self.assertNotIn("notice_kind", items[filing_id(NVDA, 4)])
        self.assertEqual(items[filing_id(NVDA, 4)]["status"], "queued")
        self.assertEqual(items[filing_id(NVDA, 5)]["notice_kind"], "material_agreement")
        self.assertEqual(items[filing_id(NVDA, 5)]["status"], "filing_available")
        self.assertTrue(items[filing_id(NVDA, 5)]["source_url"].endswith("/agreement.htm"))

    def test_periodic_and_earnings_get_available_slots_before_unclassified_current_report(self):
        periodic = watched("NVDA")
        earnings, = watched("NVDA", form="8-K").rules
        policy = replace(periodic, rules=(*periodic.rules, replace(earnings, rule_id="authored-earnings")))
        poll = self.watch(policy=policy)
        self.sec.snapshots = {COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(symbol, [], retrieved=self.now())
                              for symbol in MONITORED_SYMBOLS}
        poll.tick(self.service)
        # Simulate two free job slots without preferring this new poll over
        # requests that were already accepted by the durable worker.
        incumbents = [self.submit(request_id=str(uuid4()), symbol="NVDA", filing_id=filing_id(NVDA, number), previous_version_id=None)
                      for number in range(100, 100 + MAX_QUEUED - 2)]
        self.clock += timedelta(minutes=30)
        rows = [(2, "8-K", "2026-11-18T20:08:00Z", "earnings.htm"),
                (3, "10-Q", "2026-11-18T20:06:00Z", "quarter.htm"),
                (4, "8-K", "2026-11-18T20:10:00Z", "unclassified.htm"),
                (5, "8-K", "2026-11-18T20:12:00Z", "officer.htm")]
        self.sec.snapshots[NVDA] = fixture("NVDA", rows, retrieved=self.now())
        self.sec.snapshots[NVDA].payload["filings"]["recent"]["items"] = ["2.02", "", "", "5.02"]
        poll.tick(self.service)
        self.assertEqual([call.kwargs["filing_id"] for call in self.generation.submit.call_args_list],
                         [filing_id(NVDA, number) for number in (2, 3, 4)])
        state = {item["event_id"]: item["status"] for item in poll._load()["items"]}
        self.assertEqual([state[filing_id(NVDA, number)] for number in (2, 3, 4, 5)],
                         ["admitted", "admitted", "pending", "filing_available"])
        self.assertEqual(self.jobs.research_for_filing(filing_id(NVDA, 4)), ())

        first = self.jobs.claim()
        self.assertEqual(first.job_id, incumbents[0].job_id)
        self.jobs.finish(first.job_id, state="blocked", error_code="needs_source_selection")
        self.watch(policy=policy).tick(self.service)
        self.watch(policy=policy).tick(self.service)
        for number in (2, 3, 4):
            self.assertEqual(len(self.jobs.research_for_filing(filing_id(NVDA, number))), 1)
        self.assertEqual(self.generation.submit.call_count, 4)
        shown = poll.snapshot(self.service)["items"]
        self.assertEqual([item["event_id"] for item in shown], [filing_id(NVDA, number) for number in (5, 4, 2, 3)])
        self.assertEqual([item["published_at"] for item in shown], [row[2] for row in sorted(rows, key=lambda row: row[2], reverse=True)])
        self.assertEqual((shown[0]["notice_kind"], shown[0]["status"]), ("director_or_officer_notice", "filing_available"))
        self.assertTrue(shown[0]["source_url"].endswith("/officer.htm"))

    def test_exact_earnings_receipt_survives_restart_and_respects_source_expiry(self):
        published = "2026-11-18T19:00:00Z"
        filing = FilingIdentity(AAPL, filing_id(AAPL, 8).split(":")[-1], "8-K", "cover.htm", published)
        self.sec.snapshots = {
            COMPANY_BY_SYMBOL[symbol]["cik"]: fixture(
                symbol, [(8, "8-K", published, "cover.htm")] if symbol == "AAPL" else [], retrieved=self.now())
            for symbol in MONITORED_SYMBOLS
        }
        def watch():
            return OwnerFilingWatch(path=self.path, research_db=self.research, sec_client=self.sec, source_basis=BASIS,
                                    policies=(watched("AAPL", form="8-K"),), now=self.now,
                                    budget_snapshot=lambda: {"remaining_usd": self.balance})

        watch().tick(self.service)
        before = watch().snapshot(self.service)["items"][0]
        self.assertNotIn("reported_revenue", before)
        self.assertFalse(self.generation.submit.called)

        def headline(parent):
            selection = ExhibitSelection("release.htm", 2)
            source = IndexedDocument(parent, selection, parent.document_url(selection.filename), parent.index_url,
                                     "a" * 64, self.now(), 5000)
            return EarningsHeadline(source, self.now(), "b" * 64, "Revenue", "Three Months Ended",
                                    ReportedQuarterRevenue(date(2026, 9, 26), Decimal("120")),
                                    ReportedQuarterRevenue(date(2025, 9, 27), Decimal("100")),
                                    1_000_000, None, "In millions")

        wrong = FilingIdentity(AAPL, filing.accession, "8-K", "another.htm", published)
        expires = _stamp(self.clock + timedelta(minutes=5))
        watch().retain_earnings(headline(wrong), expires_at=expires)
        self.assertNotIn("reported_revenue", watch().snapshot(self.service)["items"][0])
        watch().retain_earnings(headline(filing), expires_at=expires)
        self.service.filing_watch = watch()
        status, payload, _ = request(self.service, "/owner/v1/filing-watch")
        self.assertEqual(status, 200)
        item = payload["items"][0]
        self.assertNotIn("earnings", item)
        self.assertEqual(item["source_url"], before["source_url"])
        self.assertEqual(item["reported_revenue"], {
            "schema_version": "sec-earnings-revenue-v1", "exhibit_url": filing.document_url("release.htm"),
            "source_sha256": "b" * 64, "retrieved_at": self.now(), "currency": None,
            "current": {"period_end": "2026-09-26", "amount_millions": "120"},
            "prior": {"period_end": "2025-09-27", "amount_millions": "100"},
        })
        self.assertNotIn("reported_eps", item)  # Pre-EPS receipts still serve revenue.
        eps = ReportedDilutedEPS(ReportedQuarterEPS(date(2026, 9, 26), Decimal("2.10")),
                                 ReportedQuarterEPS(date(2025, 9, 27), Decimal("1.85")), None)
        with_eps = replace(headline(filing), diluted_eps=eps)
        watch().retain_earnings(with_eps, expires_at=expires)
        expected = {"schema_version": "sec-earnings-diluted-eps-v1", "exhibit_url": filing.document_url("release.htm"),
                    "source_sha256": "b" * 64, "retrieved_at": self.now(), "currency": None,
                    "unit_label": "reported dollars per diluted share",
                    "current": {"period_end": "2026-09-26", "amount_per_share": "2.10"},
                    "prior": {"period_end": "2025-09-27", "amount_per_share": "1.85"}}
        new_item = watch().snapshot(self.service)["items"][0]
        self.assertEqual(new_item["reported_eps"], expected)
        self.assertEqual({k: v for k, v in new_item.items() if k != "reported_eps"}, item)
        original = watch()._load()
        for bad in ({"exhibit_url": filing.document_url("unrelated.htm")}, {"retrieved_at": "wrong"},
                    {"currency": "USD"}, {"source_sha256": "c" * 64}, {"unit_label": "millions"},
                    {"current": {"period_end": "2026-09-26", "amount_per_share": "2100000"}},
                    {"prior": {"period_end": "2024-09-27", "amount_per_share": "1.85"}}):
            state = watch()._load()
            state["items"][0]["earnings"]["eps"] = expected | bad
            watch()._save(state)
            self.assertEqual(watch().snapshot(self.service)["items"][0], item)
        watch()._save(original)
        old_filing = FilingIdentity(AAPL, filing_id(AAPL, 7).split(":")[-1], "8-K", "cover.htm", published)
        watch().retain_earnings(replace(headline(old_filing), diluted_eps=eps), expires_at=expires)
        self.assertEqual(watch()._load(), original)
        self.clock += timedelta(minutes=5)
        self.assertEqual(self.service.filing_watch.snapshot(self.service)["items"][0], before)
        self.assertFalse(self.generation.submit.called)

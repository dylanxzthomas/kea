"""Private report route with authored metadata and exact bound SEC response fixtures."""
import unittest
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from backend.documents import AUTOMATIC_STREAM_BUDGET_SECONDS, DocumentClient
from backend.owner_api import OwnerResearchService
from backend.owner_quarter_report import RECEIPT_NAME, OwnerQuarterReport, QuarterReportUnavailable
from backend.research_api import CACHE_TTL_SECONDS, ResearchError, SECClient, SubmissionsSnapshot
from backend.tsm_quarter import TSMQuarterError
from tests.test_owner_api import request
from tests.test_tsm_quarter import FILENAME, FILING, INDEX_AT, REPORT_AT, index_response, report_response, table


TARGET = "/owner/v1/quarter-report?symbol=TSM"
CONTACT = "Offline quarter fixture fixture@unit.invalid"
CIK = "0001046179"
PRIMARY = "tsm-fsx20271112x6k.htm"
PARENT = replace(FILING, primary_filename=PRIMARY)


def snapshot(*rows, acquisition="network", cik=CIK):
    recent = {field: [row[index] for row in rows] for index, field in enumerate((
        "accessionNumber", "form", "filingDate", "primaryDocument", "acceptanceDateTime",
    ))}
    return SubmissionsSnapshot({"cik": cik, "filings": {"recent": recent}}, INDEX_AT, acquisition)


REPORT_ROW = (PARENT.accession, "6-K", "2027-11-12", PRIMARY, PARENT.published_at)
OLDER = ("0001046179-27-777777", "6-K", "2027-08-12", "tsm-fsx20270812x6k.htm", "2027-08-12T11:00:00Z")
OTHER = ("0001046179-27-888888", "6-K", "2027-11-12", "ordinary-notice.htm", "2027-11-12T12:00:00Z")


class OwnerQuarterReportTests(unittest.TestCase):
    def setUp(self):
        self.time = 20.0
        self.metadata = SECClient(CONTACT, monotonic=lambda: self.time)
        self.metadata.submissions_snapshot = Mock(return_value=snapshot(OLDER, OTHER, REPORT_ROW))
        self.document_fetch = Mock(side_effect=[index_response(filing=PARENT), report_response()])
        self.documents = DocumentClient(CONTACT, throttle=self.metadata.throttle, fetcher=self.document_fetch,
                                        now=Mock(side_effect=[INDEX_AT, REPORT_AT]))
        self.quarters = OwnerQuarterReport(self.metadata, self.documents)
        self.repository = Mock()
        self.service = OwnerResearchService(self.repository, owner_inspection=True, quarter_report=self.quarters)

    def test_normal_entry_point_uses_strict_projection_and_keeps_retrieval_clock(self):
        status, payload, _ = request(self.service, TARGET)
        self.assertEqual(status, 200)
        self.assertEqual(payload, {
            "schema_version": "tsm-quarter-report-v1", "symbol": "TSM", "cik": CIK, "status": "available",
            "report": {
                "accession": PARENT.accession, "filing_url": PARENT.index_url,
                "exhibit_url": PARENT.document_url(FILENAME), "filed_at": "2027-11-12",
                "retrieved_at": REPORT_AT, "currency": "TWD", "accounting_basis": "Taiwan-endorsed IAS 34",
                "current": {"period_start": "2027-07-01", "period_end": "2027-09-30", "value": "1398000"},
                "prior": {"period_start": "2026-07-01", "period_end": "2026-09-30", "value": "1077000"},
            },
        })
        self.assertEqual([call.args[0].full_url for call in self.document_fetch.call_args_list],
                         [PARENT.index_url, PARENT.document_url(FILENAME)])
        self.assertEqual(self.metadata.submissions_snapshot.call_args.kwargs, {"deadline": 26.0})
        self.assertEqual(self.repository.mock_calls, [])
        payload["report"]["currency"] = "malformed"
        self.time += CACHE_TTL_SECONDS - 1
        cached = self.quarters.report()
        self.assertEqual((cached["report"]["currency"], cached["report"]["retrieved_at"]), ("TWD", REPORT_AT))
        self.metadata.submissions_snapshot.assert_called_once()
        self.time += 1
        self.metadata.submissions_snapshot.return_value = snapshot(OTHER)
        self.assertEqual(self.quarters.report()["status"], "unavailable")
        self.assertEqual(self.metadata.submissions_snapshot.call_count, 2)
        self.assertEqual(self.document_fetch.call_count, 2)

    def test_official_no_candidate_is_explicitly_unavailable(self):
        non_interim_form = REPORT_ROW[:1] + ("8-K",) + REPORT_ROW[2:]
        self.metadata.submissions_snapshot.return_value = snapshot(OTHER, non_interim_form)
        status, payload, _ = request(self.service, TARGET)
        self.assertEqual((status, payload), (200, {
            "schema_version": "tsm-quarter-report-v1", "symbol": "TSM", "cik": CIK,
            "status": "unavailable", "report": None,
        }))
        self.document_fetch.assert_not_called()

    def test_no_other_filing_attempt_follows_an_unverified_latest_report(self):
        with patch("backend.owner_quarter_report.acquire_tsm_quarter",
                   side_effect=TSMQuarterError("private diagnostic sentinel")) as acquire:
            status, payload, _ = request(self.service, TARGET)
            self.assertEqual((status, payload), (503, {"error": "The SEC quarter report is temporarily unavailable."}))
            acquire.assert_called_once_with(PARENT, document_client=self.documents)
        self.assertIsNone(self.quarters._cache)
        self.assertEqual(request(self.service, TARGET)[0], 200)

    def test_mismatched_duplicate_or_unproved_metadata_never_acquires_archive(self):
        tied = ("0001046179-27-222222",) + REPORT_ROW[1:]
        wrong_filename_date = REPORT_ROW[:3] + ("tsm-fsx20271111x6k.htm",) + REPORT_ROW[4:]
        cases = (
            snapshot(REPORT_ROW, acquisition="unknown"),
            snapshot(REPORT_ROW, cik="0001045810"),
            snapshot(REPORT_ROW, REPORT_ROW),
            snapshot(REPORT_ROW, tied),
            snapshot(OLDER, wrong_filename_date),
        )
        for source in cases:
            self.metadata.submissions_snapshot.return_value = source
            self.assertEqual(request(self.service, TARGET)[0], 503)
        self.document_fetch.assert_not_called()

    def test_busy_and_disabled_are_different_from_missing_data(self):
        with self.quarters._lock:
            status, _, head = request(self.service, TARGET)
        self.assertEqual(status, 503)
        self.assertIn(b"Retry-After: 1", head)
        self.metadata.submissions_snapshot.assert_not_called()
        disabled = OwnerResearchService(self.repository, owner_inspection=True)
        self.assertEqual(request(disabled, TARGET)[0], 503)

    def test_auth_and_closed_symbol_query_before_sec_or_store_access(self):
        self.assertEqual(request(self.service, TARGET, headers=[])[0], 401)
        for query in ("", "?symbol=AAPL", "?symbol=tsm", "?symbol=TSM&symbol=TSM", "?symbol=TSM&filing=1"):
            with self.subTest(query=query):
                self.assertEqual(request(self.service, "/owner/v1/quarter-report" + query)[0], 400)
        self.assertEqual(request(self.service, TARGET, method="POST")[0], 405)
        self.metadata.submissions_snapshot.assert_not_called()
        self.document_fetch.assert_not_called()
        self.assertEqual(self.repository.mock_calls, [])


class OwnerQuarterReceiptTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.directory = Path(scratch.name).resolve()
        self.clock = 20.0
        self.now = "2027-11-13T00:00:00Z"
        self.sec = SECClient(CONTACT, monotonic=lambda: self.clock)
        self.sec.submissions_snapshot = Mock(return_value=snapshot(OLDER, REPORT_ROW))
        self.foreground_fetch = Mock(side_effect=ResearchError())
        self.foreground = DocumentClient(CONTACT, throttle=self.sec.throttle, fetcher=self.foreground_fetch)
        self.background_fetch = Mock(side_effect=[index_response(filing=PARENT), report_response()])
        self.background = DocumentClient(CONTACT, throttle=self.sec.throttle, fetcher=self.background_fetch,
                                         now=Mock(side_effect=[INDEX_AT, REPORT_AT]),
                                         stream_budget_seconds=AUTOMATIC_STREAM_BUDGET_SECONDS)

    def owner(self):
        return OwnerQuarterReport(self.sec, self.foreground, receipt_dir=self.directory, now=lambda: self.now)

    @property
    def path(self):
        return self.directory / RECEIPT_NAME

    def test_prewarm_persists_original_dates_and_avoids_refetching_the_same_report(self):
        owner = self.owner()
        seeded = owner.prewarm(document_client=self.background)
        self.sec.submissions_snapshot.assert_called_once()
        self.assertEqual(self.sec.submissions_snapshot.call_args.kwargs, {"deadline": 32.0})
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o400)
        self.assertEqual(seeded["report"]["retrieved_at"], REPORT_AT)
        self.assertEqual(seeded["report"]["filed_at"], "2027-11-12")
        self.assertEqual(owner.prewarm(document_client=self.background), seeded)
        self.assertEqual(self.background_fetch.call_count, 2)

        self.sec.submissions_snapshot.side_effect = ResearchError()
        self.clock += CACHE_TTL_SECONDS
        cold = self.owner()
        service = OwnerResearchService(Mock(), owner_inspection=True, quarter_report=cold)
        self.assertEqual(request(service, TARGET)[:2], (200, seeded))
        self.clock += CACHE_TTL_SECONDS
        with cold._lock:  # A background transfer must not block request readers.
            self.assertEqual(cold.report(), seeded)
        self.foreground_fetch.assert_not_called()
        self.assertEqual(self.sec.submissions_snapshot.call_count, 2)
        with self.assertRaises(QuarterReportUnavailable):
            cold.prewarm(document_client=self.background)
        self.assertEqual(cold.report(), seeded)

    def test_invalid_receipt_cannot_be_used_during_source_failure(self):
        self.owner().prewarm(document_client=self.background)
        original = self.path.read_bytes()
        self.sec.submissions_snapshot.side_effect = ResearchError()
        for data, mode in ((original.replace(b"1398000", b"1398001"), 0o400), (original, 0o444)):
            self.path.chmod(0o600)
            self.path.write_bytes(data)
            self.path.chmod(mode)
            cold = self.owner()
            self.assertIsNone(cold._retained())
            service = OwnerResearchService(Mock(), owner_inspection=True, quarter_report=cold)
            self.assertEqual(request(service, TARGET)[0], 503)
        self.path.chmod(0o400)
        self.now = INDEX_AT
        self.assertIsNone(self.owner()._retained())

    def test_unverified_background_filing_cannot_replace_the_retained_report(self):
        owner = self.owner()
        seeded = owner.prewarm(document_client=self.background)
        before = self.path.read_bytes()

        revision = ("0001046179-27-222222", "6-K", "2027-11-13", "tsm-fsx20271113x6k.htm", "2027-11-13T11:07:00Z")
        self.sec.submissions_snapshot.return_value = replace(snapshot(revision), retrieved_at="2027-11-13T14:30:00Z")
        self.background_fetch.side_effect = ResearchError()
        with self.assertRaises(QuarterReportUnavailable):
            owner.prewarm(document_client=self.background)
        self.assertEqual(owner.report(), seeded)
        self.assertEqual(self.path.read_bytes(), before)
        self.foreground_fetch.assert_not_called()

    def test_newer_verified_filing_replaces_the_previous_report(self):
        owner = self.owner()
        first = owner.prewarm(document_client=self.background)
        latest = replace(PARENT, accession="0001046179-27-222222", primary_filename="tsm-fsx20271113x6k.htm",
                         published_at="2027-11-13T11:07:00Z")
        indexed_at, report_at = "2027-11-13T14:30:00Z", "2027-11-13T14:30:01Z"
        row = (latest.accession, latest.form, "2027-11-13", latest.primary_filename, latest.published_at)
        self.sec.submissions_snapshot.return_value = replace(snapshot(REPORT_ROW, row), retrieved_at=indexed_at)
        self.now = "2027-11-14T00:00:00Z"
        self.background.now = Mock(side_effect=[indexed_at, report_at])
        self.background_fetch.side_effect = [
            index_response(filing=latest, filed="2027-11-13", accepted="2027-11-13 06:07:00"),
            report_response(statement=table().replace("$1,398", "$1,410"), url=latest.document_url(FILENAME)),
        ]

        updated = owner.prewarm(document_client=self.background)
        self.assertEqual(updated["report"]["accession"], latest.accession)
        self.assertEqual(updated["report"]["current"]["value"], "1410000")
        self.assertEqual(updated["report"]["retrieved_at"], report_at)
        self.assertNotEqual(updated, first)
        self.assertEqual(self.owner().report(), updated)
        self.foreground_fetch.assert_not_called()

    def test_prewarm_requires_the_existing_shared_throttle(self):
        other = DocumentClient(CONTACT, throttle=Mock(), fetcher=Mock())
        with self.assertRaises(QuarterReportUnavailable):
            self.owner().prewarm(document_client=other)
        self.sec.submissions_snapshot.assert_not_called()

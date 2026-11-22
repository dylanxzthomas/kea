"""Private report route with authored metadata and exact bound SEC response fixtures."""
import unittest
from dataclasses import replace
from unittest.mock import Mock, patch

from backend.documents import DocumentClient
from backend.owner_api import OwnerResearchService
from backend.owner_quarter_report import OwnerQuarterReport
from backend.research_api import CACHE_TTL_SECONDS, SECClient, SubmissionsSnapshot
from backend.tsm_quarter import TSMQuarterError
from tests.test_owner_api import request
from tests.test_tsm_quarter import FILENAME, FILING, INDEX_AT, REPORT_AT, index_response, report_response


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

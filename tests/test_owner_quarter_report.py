"""Private report route with authored fixtures and retained official SEC replays."""
import json
import os
import re
import unittest
from dataclasses import replace
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from backend.documents import AUTOMATIC_STREAM_BUDGET_SECONDS, DocumentClient, FetchResponse
from backend.owner_api import OwnerResearchService
from backend.owner_quarter_report import HISTORY_RECEIPT_NAME, RECEIPT_NAME, OwnerQuarterReport, QuarterReportUnavailable, _encode, _retain
from backend.research_api import CACHE_TTL_SECONDS, ResearchError, SECClient, SubmissionsSnapshot
from backend.source_documents import FilingIdentity
from backend.tsm_quarter import TSMQuarterError, extract_tsm_quarter
from tests.test_owner_api import request
from tests.test_tsm_quarter import FILENAME, FILING, INDEX_AT, REPORT_AT, index_response, report_response, statement_with_eps, table


TARGET = "/owner/v1/quarter-report?symbol=TSM"
CONTACT = "Offline quarter fixture fixture@unit.invalid"
CIK = "0001046179"
PRIMARY = "tsm-fsx20271112x6k.htm"
PARENT = replace(FILING, primary_filename=PRIMARY)
_PUBLIC_HISTORY_CAPTURES = os.environ.get("KEA_TSM_QUARTER_HISTORY_CAPTURE_DIR")
_PUBLIC_LATEST_CAPTURE = os.environ.get("KEA_TSM_QUARTER_LATEST_CAPTURE_DIR")


def snapshot(*rows, acquisition="network", cik=CIK):
    recent = {field: [row[index] for row in rows] for index, field in enumerate((
        "accessionNumber", "form", "filingDate", "primaryDocument", "acceptanceDateTime",
    ))}
    return SubmissionsSnapshot({"cik": cik, "filings": {"recent": recent}}, INDEX_AT, acquisition)


REPORT_ROW = (PARENT.accession, "6-K", "2027-11-12", PRIMARY, PARENT.published_at)
OLDER = ("0001046179-27-777777", "6-K", "2027-08-12", "tsm-fsx20270812x6k.htm", "2027-08-12T11:00:00Z")
OTHER = ("0001046179-27-888888", "6-K", "2027-11-12", "ordinary-notice.htm", "2027-11-12T12:00:00Z")
Q1 = ("0001046179-27-111111", "6-K", "2027-05-14", "tsm-fsx20270514x6k.htm", "2027-05-14T11:00:00Z")
ANNUAL = ("0001046179-27-444444", "6-K", "2027-02-12", "tsm-fsx20270212x6k.htm", "2027-02-12T11:00:00Z")
OLDER_Q3 = ("0001046179-26-555555", "6-K", "2026-11-13", "tsm-fsx20261113x6k.htm", "2026-11-13T11:00:00Z")


def history_snapshot(*candidates):
    result = snapshot(*(row for row, _ in candidates))
    result.payload["filings"]["recent"]["reportDate"] = [end for _, end in candidates]
    return result


def responses(row, end, month, aggregate, *, years=(2027, 2026)):
    accession, form, filed, primary, accepted = row
    filing = FilingIdentity(CIK, accession, form, primary, accepted)
    replacements = dict(zip(("2027", "2026"), map(str, years)))
    statement = re.sub(r"202[67]", lambda match: replacements[match[0]], table(month=month, aggregate=aggregate))
    local_hour = "06" if filed[5:7] == "11" else "07"
    return [index_response(filing=filing, period=end, filed=filed, accepted=filed + f" {local_hour}:00:00"),
            report_response(statement=statement, url=filing.document_url(FILENAME))]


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

    def test_same_source_can_enrich_legacy_revenue_without_rewriting_it(self):
        body = report_response(statement=statement_with_eps(), url=PARENT.document_url(FILENAME))
        parsed = extract_tsm_quarter(PARENT, index=index_response(filing=PARENT), index_retrieved_at=INDEX_AT,
                                     report=body, report_retrieved_at=REPORT_AT)
        self.assertIsNotNone(parsed.diluted_eps)
        old = _encode(replace(parsed, diluted_eps=None))
        with TemporaryDirectory() as scratch:
            directory = Path(scratch).resolve()
            legacy = directory / "tsm-quarter-report-v1.receipt"
            legacy.write_bytes(old)
            legacy.chmod(0o400)
            unmatched = _retain(directory, replace(parsed, report_sha256="a" * 64), now=REPORT_AT)
            self.assertNotIn("diluted_eps", unmatched.record["report"])
            repeated_at = "2027-11-12T14:30:03Z"
            receipt = _retain(directory, replace(parsed, retrieved_at=repeated_at), now=repeated_at)
            self.assertEqual(receipt.record["report"]["diluted_eps"], {
                "current": "20.12", "prior": "10.50", "unit": "TWD per diluted ordinary share",
                "source_sha256": sha256(body.body).hexdigest(),
            })
            self.assertEqual((legacy.read_bytes(), receipt.record["report"]["retrieved_at"]), (old, REPORT_AT))
            self.assertEqual((directory / RECEIPT_NAME).read_bytes(), receipt.data)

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
        self.sec.throttle = Mock()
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
        retained = cold.retained_reports()
        self.assertEqual(len(retained), 1)
        self.assertEqual(retained[0]["filing_url"], seeded["report"]["filing_url"])
        self.assertRegex(retained[0]["source_sha256"], r"^[0-9a-f]{64}$")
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
        with self.assertRaises(QuarterReportUnavailable):
            self.owner().prewarm_history(document_client=other)
        self.sec.submissions_snapshot.assert_not_called()

    def _prepare_history(self, documents, *candidates):
        self.background_fetch.reset_mock()
        self.background_fetch.side_effect = documents
        self.background.now = Mock(side_effect=[INDEX_AT, REPORT_AT] * len(documents))
        self.sec.submissions_snapshot.return_value = history_snapshot((REPORT_ROW, "2027-09-30"), *candidates)

    def test_prewarm_history_beyond_feed_limit_preserves_exact_reports_across_restart(self):
        owner = self.owner()
        latest = owner.prewarm(document_client=self.background)["report"]
        distant = [(replace_accession, "2027-11-12") for replace_accession in (
            (f"0001046179-27-{number:06d}", *OTHER[1:]) for number in range(1, 161)
        )]
        self._prepare_history(responses(OLDER, "2027-06-30", "June 30", "Six")
                              + responses(Q1, "2027-03-31", "March 31", None), *distant,
                              (OLDER, "2027-06-30"), (Q1, "2027-03-31"), (ANNUAL, "2026-12-31"))
        result = owner.prewarm_history(document_client=self.background)
        self.assertEqual(result["report"], latest)
        history = result["quarter_history"]
        self.assertEqual([report["accession"] for report in history], [OLDER[0], Q1[0]])
        self.assertEqual([report["current"]["period_end"] for report in history], ["2027-06-30", "2027-03-31"])
        self.assertEqual([report["prior"]["period_end"] for report in history], ["2026-06-30", "2026-03-31"])
        self.assertEqual([report["retrieved_at"] for report in history], [REPORT_AT, REPORT_AT])
        self.assertTrue(all(set(report) == set(latest) for report in history))
        self.assertEqual((self.directory / HISTORY_RECEIPT_NAME).stat().st_mode & 0o777, 0o400)
        self.assertEqual(self.background_fetch.call_count, 4)
        self.assertEqual(owner.prewarm_history(document_client=self.background), result)
        self.assertEqual(self.background_fetch.call_count, 4)
        self.sec.submissions_snapshot.reset_mock(side_effect=True)
        self.sec.submissions_snapshot.side_effect = ResearchError()
        restarted = self.owner()
        with restarted._lock:
            service = OwnerResearchService(Mock(), owner_inspection=True, quarter_report=restarted)
            self.assertEqual(request(service, TARGET)[:2], (200, result))
        self.sec.submissions_snapshot.assert_not_called()
        self.foreground_fetch.assert_not_called()

        path = self.directory / HISTORY_RECEIPT_NAME
        receipts = json.loads(path.read_text())
        receipts[0] = receipts[0].replace("1398000", "1398001")
        path.chmod(0o600)
        path.write_text(json.dumps(receipts))
        path.chmod(0o400)
        damaged = self.owner().report()
        self.assertEqual(damaged["report"], latest)
        self.assertEqual(damaged["quarter_history"], history[1:])

    def test_failed_history_acquisition_keeps_other_receipts_and_budget(self):
        owner = self.owner()
        latest = owner.prewarm(document_client=self.background)["report"]
        ambiguous = ("0001046179-27-222222", *OLDER[1:])
        self._prepare_history([ResearchError()] + responses(OLDER_Q3, "2026-09-30", "September 30", "Nine", years=(2026, 2025)),
                              (OLDER, "2027-06-30"), (ambiguous, "2027-06-30"), (Q1, "2027-03-31"),
                              (ANNUAL, "2026-12-31"), (OLDER_Q3, "2026-09-30"),
                              (("0001046179-26-666666", *OLDER_Q3[1:]), "2026-06-30"))
        result = owner.prewarm_history(document_client=self.background)
        self.assertEqual(result["report"], latest)
        self.assertEqual([report["accession"] for report in result["quarter_history"]], [OLDER_Q3[0]])
        self.assertEqual(self.background_fetch.call_count, 3)
        self.sec.submissions_snapshot.side_effect = ResearchError()
        self.assertEqual(owner.prewarm_history(document_client=self.background), result)
        self.assertEqual(self.background_fetch.call_count, 3)

    def test_rotation_keeps_previously_latest_quarter_with_original_clocks(self):
        owner = self.owner()
        latest = owner.prewarm(document_client=self.background)["report"]
        self._prepare_history(responses(OLDER, "2027-06-30", "June 30", "Six"), (OLDER, "2027-06-30"))
        history = owner.prewarm_history(document_client=self.background)["quarter_history"]
        new = ("0001046179-28-225555", "6-K", "2028-05-12", "tsm-fsx20280512x6k.htm", "2028-05-12T11:00:00Z")
        acquisition = "2028-05-12T14:00:00Z"
        self.now = "2028-05-13T00:00:00Z"
        self.sec.submissions_snapshot.return_value = replace(snapshot(new), retrieved_at=acquisition)
        self.background.now = Mock(side_effect=[acquisition, acquisition])
        march = responses(new, "2028-03-31", "March 31", None, years=(2028, 2027))
        self.background_fetch.side_effect = march
        updated = owner.prewarm(document_client=self.background)
        self.assertEqual(updated["report"]["accession"], new[0])
        self.assertEqual(updated["quarter_history"], [latest, *history])
        self.assertEqual(self.owner().report(), updated)

    @unittest.skipUnless(_PUBLIC_HISTORY_CAPTURES and _PUBLIC_LATEST_CAPTURE, "Supply retained public quarter index and exhibit captures.")
    def test_replays_exact_public_history_with_full_metadata_window(self):
        directory = Path(_PUBLIC_HISTORY_CAPTURES)
        latest_directory = Path(_PUBLIC_LATEST_CAPTURE)
        expected = {
            "0001046179-26-000801": ("2026-09-30", "1494243284000", "2025-09-30", "989918318000"),
            "0001046179-26-000541": ("2026-06-30", "1270380250000", "2025-06-30", "933791869000"),
            "0001046179-26-000278": ("2026-03-31", "1134103440000", "2025-03-31", "839253664000"),
        }
        owner = self.owner()
        source = json.loads((latest_directory / "0001046179.json").read_text())
        self.sec.submissions_snapshot.return_value = SubmissionsSnapshot(source["payload"], source["retrieved_at"], "cached_snapshot")
        self.assertGreater(len(source["payload"]["filings"]["recent"]["reportDate"]), 250)
        documents = {}
        captures = {}
        for folder in (latest_directory, directory):
            for accession, metadata in json.loads((folder / "capture.json").read_text()).items():
                filing = FilingIdentity(**metadata["filing"])
                self.assertEqual(filing.accession, accession)
                captures[accession] = metadata
                for role, suffix in (("index", "index"), ("exhibit", "body")):
                    receipt = metadata[role]
                    body = (folder / f"{accession}.{suffix}").read_bytes()
                    self.assertEqual(sha256(body).hexdigest(), receipt["sha256"])
                    documents[receipt["url"]] = (FetchResponse(200, body, receipt["url"], receipt["content_type"]), receipt["timestamp"])
        self.assertEqual(set(captures), set(expected))
        self.background._acquire = Mock(side_effect=lambda url, **kwargs: documents[url])
        self.now = "2026-11-22T21:00:00Z"
        latest = owner.prewarm(document_client=self.background)["report"]
        result = owner.prewarm_history(document_client=self.background)
        self.assertEqual(result["report"], latest)
        self.assertEqual(self.background._acquire.call_count, 6)
        reports = [result["report"], *result["quarter_history"]]
        self.assertEqual([item["accession"] for item in reports], list(expected))
        for item in reports:
            accession = item["accession"]
            self.assertEqual((item["current"]["period_end"], item["current"]["value"],
                              item["prior"]["period_end"], item["prior"]["value"]), expected[accession])
            self.assertEqual(item["retrieved_at"], captures[accession]["exhibit"]["timestamp"])
            self.assertEqual(item["exhibit_url"], captures[accession]["exhibit"]["url"])
        self.sec.submissions_snapshot.reset_mock()
        self.assertEqual(self.owner().report(), result)
        self.sec.submissions_snapshot.assert_not_called()
        self.foreground_fetch.assert_not_called()

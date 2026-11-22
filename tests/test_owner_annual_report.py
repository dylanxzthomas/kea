"""Offline immutable receipt and authenticated owner route tests."""
from contextlib import redirect_stdout
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from backend.documents import DocumentClient
from backend.owner_annual_report import (
    RECEIPT_NAME, AnnualReportError, OwnerAnnualReport, _json, _publish, main, prepare_annual_report,
)
from backend.owner_api import OwnerResearchService
from backend.research_api import SECClient
from tests.test_ant_prospectus import FILING_ID, REPORT_AT, SOURCE_URL, metadata, report
from tests.test_owner_api import request


TARGET = "/owner/v1/annual-report?symbol=ANT"
NOW = "2026-11-22T00:00:00Z"
CONTACT = "Offline owner annual fixture fixture@unit.invalid"


class OwnerAnnualReportTests(unittest.TestCase):
    def setUp(self):
        isolated = tempfile.TemporaryDirectory()
        self.addCleanup(isolated.cleanup)
        self.directory = Path(isolated.name).resolve(strict=True)
        self.path = self.directory / RECEIPT_NAME
        self.repository = Mock()
        self.reader = OwnerAnnualReport(self.directory, now=lambda: NOW)
        self.service = OwnerResearchService(self.repository, owner_inspection=True, annual_report=self.reader)
        self.sec = SECClient(CONTACT)
        self.sec.submissions_snapshot = Mock(return_value=metadata())
        self.fetch = Mock(return_value=report())
        self.documents = DocumentClient(CONTACT, throttle=self.sec.throttle, fetcher=self.fetch, now=lambda: REPORT_AT)

    def prepare(self):
        with patch("backend.owner_annual_report.utc_now", return_value=NOW):
            prepare_annual_report(self.directory, filing_id=FILING_ID, sec_client=self.sec, document_client=self.documents)
        return self.path.read_bytes()

    def replace_fixture(self, data):
        # Deliberately corrupt only the test-owned exact receipt.
        self.path.unlink()
        with self.path.open("xb") as output:
            output.write(data)
        self.path.chmod(0o400)

    def test_preparation_and_owner_wire_preserve_exact_public_source(self):
        raw = self.prepare()
        receipt = json.loads(raw)
        self.assertEqual(receipt["sha256"], sha256(_json(receipt["receipt"])).hexdigest())
        self.assertEqual(len(receipt["receipt"]["raw_sha256"]), 64)
        self.assertEqual(receipt["receipt"]["filing_id"], FILING_ID)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o400)
        self.assertEqual(list(self.directory.iterdir()), [self.path])
        status, body, _ = request(self.service, TARGET)
        self.assertEqual(status, 200)
        self.assertEqual(body, {
            "schema_version": "ant-prospectus-annual-v1", "symbol": "ANT", "cik": "0002130357", "status": "available",
            "report": {"accession": FILING_ID.rsplit(":", 1)[-1], "original_url": SOURCE_URL, "filed_at": "2026-11-19",
                       "retrieved_at": REPORT_AT, "currency": "USD", "accounting_basis": "US GAAP",
                       "current": {"period_start": "2025-01-01", "period_end": "2025-12-31", "value": "400000000"},
                       "prior": {"period_start": "2024-01-01", "period_end": "2024-12-31", "value": "250000000"}},
        })
        self.assertEqual(request(self.service, TARGET)[1], body)
        self.fetch.assert_called_once()
        self.sec.submissions_snapshot.assert_called_once()
        self.assertEqual(self.path.read_bytes(), raw)
        self.assertEqual(self.repository.mock_calls, [])

    def test_first_publication_wins_and_blocks_any_second_body_fetch(self):
        data = self.prepare()
        with self.assertRaises(AnnualReportError):
            self.prepare()
        with self.assertRaises(AnnualReportError):
            _publish(self.directory, data, now=NOW)
        self.fetch.assert_called_once()
        self.sec.submissions_snapshot.assert_called_once()
        self.assertEqual(self.path.read_bytes(), data)

    def test_installation_revalidates_verified_exact_bytes_without_sec(self):
        data = self.prepare()
        with (
            tempfile.TemporaryDirectory() as directory,
            patch("backend.owner_annual_report.utc_now", return_value=NOW),
            patch("backend.owner_annual_report.OwnerAnnualReport.report", wraps=self.reader.report),
        ):
            target = Path(directory).resolve()
            output = io.StringIO()
            with redirect_stdout(output):
                self.assertEqual(main(["--directory", str(target), "--install-from", str(self.directory)]), 0)
            self.assertEqual((target / RECEIPT_NAME).read_bytes(), data)
            self.assertEqual(OwnerAnnualReport(target, now=lambda: NOW).report(), self.reader.report())
        self.fetch.assert_called_once()
        self.sec.submissions_snapshot.assert_called_once()

    def test_missing_receipt_and_invalid_request_cannot_trigger_io(self):
        with patch.object(self.reader, "report", wraps=self.reader.report) as read:
            self.assertEqual(request(self.service, TARGET, headers=[])[0], 401)
            for query in ("", "?symbol=TSM", "?symbol=ant", "?symbol=ANT&symbol=ANT", "?symbol=ANT&filing=unknown"):
                self.assertEqual(request(self.service, "/owner/v1/annual-report" + query)[0], 400)
            self.assertEqual(request(self.service, TARGET, method="POST")[0], 405)
            read.assert_not_called()
        self.assertEqual(request(self.service, TARGET)[:2], (200, {
            "schema_version": "ant-prospectus-annual-v1", "symbol": "ANT", "cik": "0002130357",
            "status": "unavailable", "report": None,
        }))
        self.fetch.assert_not_called()
        self.sec.submissions_snapshot.assert_not_called()

    def test_corrupt_receipt_identity_shape_and_hash_fail_closed(self):
        data = self.prepare()
        self.replace_fixture(data.replace(b"400000000", b"500000000"))
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.replace_fixture(data.replace(b'{"receipt":', b'{"receipt":null,"receipt":', 1))
        self.assertEqual(request(self.service, TARGET)[0], 503)
        for key, value in (
            ("current", {"period_start": "2025-01-01", "period_end": "2025-09-30", "value": "111000000"}),
            ("prior", {"period_start": "2024-01-01", "period_end": "2024-12-31", "value": "3.14"}),
            ("retrieved_at", "2028-11-22T00:00:00Z"),
            ("original_url", SOURCE_URL.replace("/2130357/", "/1045810/")),
            ("original_url", SOURCE_URL + "?credential=unknown"),
            ("filed_at", "20251119"),
            ("accession", "0002130357-26-000111"),
            ("unrequested_prose", "must be rejected before display"),
        ):
            edited = json.loads(data)
            edited["receipt"]["report"][key] = value
            edited["sha256"] = sha256(_json(edited["receipt"])).hexdigest()
            self.replace_fixture(_json(edited))
            with self.subTest(key=key):
                status, content, _ = request(self.service, TARGET)
                self.assertEqual((status, content), (503, {"error": "The SEC annual prospectus report could not be verified."}))

    def test_private_permissions_links_fifo_and_size_are_checked_before_read(self):
        self.prepare()
        self.directory.chmod(0o755)
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.directory.chmod(0o700)
        self.path.chmod(0o644)
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.path.chmod(0o400)
        alias = self.directory / "alias"
        os.link(self.path, alias)
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.path.unlink()
        self.path.symlink_to(alias)
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.path.unlink()
        os.mkfifo(self.path, 0o400)
        self.assertEqual(request(self.service, TARGET)[0], 503)
        self.replace_fixture(b"x" * 4097)
        self.assertEqual(request(self.service, TARGET)[0], 503)

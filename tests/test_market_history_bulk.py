"""Test authored SEC ZIP range receipts without contacting the public endpoint."""

from contextlib import closing
from io import BytesIO
import json
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

from backend.market_history import MarketHistory, SEC_FACTS_BULK
from backend.market_history_bulk import SECArchiveUnavailable, SECCompanyFactsArchive, index_selected_archive
from backend.research_api import SECClient


NOW = "2026-11-23T20:00:00Z"
CIK = "0000320193"
OTHER = "0001045810"
ABSENT = "0001321655"


def bundle():
    output = BytesIO()
    with ZipFile(output, "w") as archive:
        for member, issuer in ((CIK, CIK), (OTHER, CIK)):
            body = {"cik": int(issuer), "facts": {"us-gaap": {"RevenueFromContractWithCustomerExcludingAssessedTax": {
                "units": {"USD": [{"start": "2025-01-01", "end": "2025-12-31", "filed": "2026-02-21",
                                   "form": "10-K", "accn": issuer + "-26-000001", "val": 1234}]}}}}}
            archive.writestr(f"CIK{member}.json", json.dumps(body), compress_type=ZIP_DEFLATED)
        archive.writestr("padding-not-an-issuer.bin", b"Z" * 90_000, compress_type=ZIP_STORED)
    return output.getvalue()


class FakeResponse(BytesIO):
    def __init__(self, raw, headers, *, status=206):
        super().__init__(raw)
        self.status = status
        self.headers = headers

    def geturl(self):
        return SEC_FACTS_BULK


class BulkRangeTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.history = MarketHistory(Path(temporary.name) / "test.sqlite3")
        self.sec = SECClient("Authored Test contact@invalid.invalid", monotonic=lambda: 10)
        self.sec.throttle = Mock()
        self.sec._read_before_deadline = self.read
        self.transport = Mock()
        self.transport.open.side_effect = self.respond
        self.raw = bundle()
        self.tag = '"example-version"'
        self.reads = []
        self.replace_version = False
        self.response_status = 206

    @staticmethod
    def read(response, url, deadline, *, maximum_bytes):
        return response.read(maximum_bytes + 1)

    def respond(self, document, timeout):
        self.assertEqual(document.full_url, SEC_FACTS_BULK)
        bounds = document.headers["Range"].removeprefix("bytes=")
        if bounds.startswith("-"):
            first, last, tag = len(self.raw) - int(bounds[1:]), len(self.raw) - 1, self.tag
        else:
            self.assertEqual(document.headers["If-match"], self.tag)
            first, last = (int(value) for value in bounds.split("-"))
            tag = '"changed"' if self.replace_version else self.tag
        self.reads.append((first, last))
        return FakeResponse(self.raw[first:last + 1], {"Content-Range": f"bytes {first}-{last}/{len(self.raw)}", "ETag": tag},
                            status=self.response_status)

    def source(self, **options):
        return SECCompanyFactsArchive(self.sec, now=lambda: NOW, opener=self.transport, **options)

    def test_imports_one_verified_issuer_without_copying_the_archive(self):
        remote = self.source()
        result = index_selected_archive(self.history, remote, [CIK, OTHER, ABSENT], now=lambda: NOW)
        self.assertEqual((result["indexed"], result["invalid"], result["missing"]), ([CIK], [OTHER], [ABSENT]))
        self.assertLess(result["transferred_bytes"], len(self.raw))
        self.assertEqual(remote.archive_etag, self.tag)
        self.assertEqual(self.history.coverage()[0][:2], (CIK, 1))
        with closing(sqlite3.connect(self.history.database)) as database:
            receipt = database.execute("SELECT archive_etag,archive_bytes,cik,snapshot_sha256 FROM sec_partial_bulk_fact_receipt").fetchone()
        self.assertEqual(receipt, (self.tag, len(self.raw), CIK, self.history.latest_snapshot(CIK, NOW)[0]["raw_sha256"]))
        before = len(self.reads)
        second = index_selected_archive(self.history, self.source(), [CIK], now=lambda: NOW)
        self.assertEqual(second["already_indexed"], [CIK])
        self.assertEqual(len(self.reads) - before, 1)

    def test_changed_archive_and_oversized_reads_are_refused(self):
        self.replace_version = True
        with self.assertRaisesRegex(SECArchiveUnavailable, "changed during"):
            index_selected_archive(self.history, self.source(), [CIK], now=lambda: NOW)
        self.replace_version = False
        with self.assertRaisesRegex(SECArchiveUnavailable, "download limit"):
            index_selected_archive(self.history, self.source(maximum_bytes=65_557), [CIK], now=lambda: NOW)
        self.response_status = 200
        with self.assertRaisesRegex(SECArchiveUnavailable, "versioned partial"):
            self.source()

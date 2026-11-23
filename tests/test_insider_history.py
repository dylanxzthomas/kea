import csv
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile

from backend.insider_history import INSIDER_ROUTE, InsiderHistory
from backend.owner_api import OwnerResearchService
from backend.owner_listings import LISTINGS_SOURCE, OwnerSECListings
from backend.research_api import SECClient
from tests.test_owner_api import request
from tests.test_owner_listings import CATALOG, CIK


ACCESSION = "0001823952-26-000022"
AMENDMENT = "0001823952-26-000023"
OTHER = "0001823952-26-000024"
NOW = "2026-11-23T12:00:00Z"
QUARTER = "2026q3"
SOURCE = "https://www.sec.gov/files/datastandardsinnovation/data/insider-transactions-data-sets/2026q3_form345.zip"
LISTING = {"symbol": "PLTR", "cik": CIK, "exchange": "Nasdaq", "name": "Palantir Technologies Inc."}


def write_bundle(path, *, complete=True, row_count=2):
    def table(bundle, name, rows):
        output = io.StringIO()
        writer = csv.DictWriter(output, fieldnames=list(rows[0]), delimiter="\t", lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
        bundle.writestr(name + ".tsv", output.getvalue())

    first = {"ACCESSION_NUMBER": ACCESSION, "FILING_DATE": "17-SEP-2026", "DATE_OF_ORIG_SUB": "",
             "DOCUMENT_TYPE": "4", "ISSUERCIK": CIK, "NOT_SUBJECT_SEC16": "0", "AFF10B5ONE": "1"}
    amendment = {**first, "ACCESSION_NUMBER": AMENDMENT, "FILING_DATE": "18-SEP-2026", "DOCUMENT_TYPE": "4/A",
                 "DATE_OF_ORIG_SUB": "17-SEP-2026"}
    stranger = {**first, "ACCESSION_NUMBER": OTHER, "ISSUERCIK": "0000003333"}
    owner = {"ACCESSION_NUMBER": ACCESSION, "RPTOWNERCIK": "1823952", "RPTOWNERNAME": "Authored Director",
             "RPTOWNER_TITLE": "Chief Executive", "RPTOWNER_RELATIONSHIP": "Director,Officer",
             "RPTOWNER_STREET1": "Private field excluded from output"}
    trade = {"ACCESSION_NUMBER": ACCESSION, "NONDERIV_TRANS_SK": "1", "TRANS_FORM_TYPE": "4",
             "SECURITY_TITLE": "Class A common stock", "TRANS_DATE": "16-SEP-2026", "TRANS_CODE": "S",
             "EQUITY_SWAP_INVOLVED": "false", "TRANS_SHARES": "1000.125", "TRANS_PRICEPERSHARE": "45.625",
             "TRANS_ACQUIRED_DISP_CD": "D", "SHRS_OWND_FOLWNG_TRANS": "99999", "DIRECT_INDIRECT_OWNERSHIP": "I",
             "TRANS_PRICEPERSHARE_FN": "F2"}
    with ZipFile(path, "w") as bundle:
        table(bundle, "SUBMISSION", [first, amendment, stranger])
        table(bundle, "REPORTINGOWNER", [owner, {**owner, "RPTOWNERCIK": "99", "RPTOWNERNAME": "Joint Reporter"},
                                        {**owner, "ACCESSION_NUMBER": AMENDMENT}, {**owner, "ACCESSION_NUMBER": OTHER}])
        if complete:
            rows = [{**trade, "NONDERIV_TRANS_SK": str(index + 1)} for index in range(row_count - 1)]
            table(bundle, "NONDERIV_TRANS", rows + [
                {**trade, "ACCESSION_NUMBER": AMENDMENT, "TRANS_CODE": "P", "TRANS_ACQUIRED_DISP_CD": "A", "TRANS_PRICEPERSHARE": ""},
                {**trade, "ACCESSION_NUMBER": OTHER},
                {**trade, "NONDERIV_TRANS_SK": "999", "TRANS_CODE": "F"},
                {**trade, "NONDERIV_TRANS_SK": "998", "TRANS_CODE": "P"},
                {**trade, "NONDERIV_TRANS_SK": "997", "EQUITY_SWAP_INVOLVED": "1"},
                {**trade, "NONDERIV_TRANS_SK": "996", "TRANS_DATE": "19-SEP-2026"},
            ])


class InsiderHistoryTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name)
        self.archive = self.folder / "source.zip"
        self.database = InsiderHistory(self.folder / "insider-history.sqlite3")
        clock = patch("backend.insider_history.utc_now", return_value=NOW)
        clock.start()
        self.addCleanup(clock.stop)

    def ingest(self, *, retrieved_at="2026-11-23T11:00:00Z", source=SOURCE):
        return self.database.ingest(self.archive, quarter=QUARTER, source=source, retrieved_at=retrieved_at)

    def test_archive_filters_codes_and_preserves_filing_and_joint_ownership(self):
        self.assertEqual(self.database.read(LISTING)["status"], "unavailable")
        write_bundle(self.archive)
        self.assertTrue(self.ingest())
        self.assertFalse(self.ingest(retrieved_at=NOW))
        receipt = self.database.read(LISTING)
        self.assertEqual(receipt["status"], "available")
        self.assertEqual(receipt["archives"][0]["source_url"], SOURCE)
        self.assertEqual(len(receipt["archives"][0]["sha256"]), 64)
        buy, sale = receipt["transactions"]
        self.assertEqual((buy["code"], buy["price_per_share"], buy["filing"]["form"], buy["filing"]["original_filing_date"]),
                         ("P", None, "4/A", "2026-09-17"))
        self.assertEqual((sale["code"], sale["shares"], sale["price_per_share"], sale["ownership"], sale["has_footnotes"]),
                         ("S", "1000.125", "45.625", "I", True))
        self.assertEqual(sale["shares_after"], "99999")
        self.assertEqual(len(sale["reporting_owners"]), 2)
        self.assertEqual(sale["reporting_owners"][0]["roles"], ["Director", "Officer"])
        self.assertTrue(sale["filing"]["scheduled_plan"])
        self.assertTrue(sale["filing"]["source_url"].endswith(f"/1321655/000182395226000022/{ACCESSION}-index.htm"))
        self.assertNotIn("Private field", json.dumps(receipt))
        self.assertEqual(self.database.read({**LISTING, "cik": "0000004444"})["transactions"], [])

    def test_malformed_replacement_keeps_previously_verified_rows(self):
        write_bundle(self.archive, row_count=50)
        self.assertTrue(self.ingest())
        before = self.database.read(LISTING)
        self.assertTrue(before["has_more"])
        self.assertEqual(len(before["transactions"]), 40)
        write_bundle(self.archive, complete=False)
        with self.assertRaisesRegex(ValueError, "NONDERIV_TRANS"):
            self.ingest(retrieved_at=NOW)
        self.assertEqual(self.database.read(LISTING), before)
        with self.assertRaises(ValueError):
            self.ingest(source=SOURCE.replace("sec.gov", "sec.gov.example"))
        with self.assertRaises(ValueError):
            self.ingest(retrieved_at="2026-09-26T14:00:00Z")

    def test_owner_route_checks_exact_listing_before_reading_quarterly_archive(self):
        write_bundle(self.archive)
        self.ingest()
        def fetch(url, **kwargs):
            self.assertEqual(url, LISTINGS_SOURCE)
            return json.dumps(CATALOG).encode()

        sec = SECClient("Authored Fixture contact@invalid.invalid", cache_dir=self.folder, fetcher=fetch)
        owner = OwnerResearchService(Mock(), owner_inspection=True, listings=OwnerSECListings(sec, now=lambda: NOW))
        route = INSIDER_ROUTE + f"?symbol=PLTR&cik={CIK}&exchange=Nasdaq"
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        self.assertEqual(request(owner, route.replace("Nasdaq", "NYSE"))[0], 404)
        self.assertEqual(request(owner, route + "&issuer=elsewhere")[0], 400)
        status, receipt, headers = request(owner, route)
        self.assertEqual(status, 200)
        self.assertEqual(receipt, self.database.read(LISTING))
        self.assertIn(b"Cache-Control: no-store", headers)

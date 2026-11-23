import csv
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile

from backend.insider_history import INSIDER_ROUTE, InsiderHistory
from backend.owner_api import OwnerResearchService
from backend.owner_insider_recent import read_ownership_xml, refresh_recent_insider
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
RECENT = "0001823952-26-000033"
ANOTHER = "0001823952-26-000034"
XML = b"""<?xml version="1.0" encoding="UTF-8"?>
<ownershipDocument>
  <documentType>4</documentType><issuer><issuerCik>1321655</issuerCik></issuer>
  <reportingOwner><reportingOwnerId><rptOwnerCik>1823952</rptOwnerCik><rptOwnerName>Authored Reporter</rptOwnerName></reportingOwnerId>
    <reportingOwnerRelationship><isDirector>1</isDirector><isOfficer>false</isOfficer></reportingOwnerRelationship>
    <reportingOwnerAddress><rptOwnerStreet1>Excluded address</rptOwnerStreet1></reportingOwnerAddress></reportingOwner>
  <aff10b5One>true</aff10b5One>
  <nonDerivativeTable><nonDerivativeTransaction>
    <securityTitle><value>Common shares</value></securityTitle><transactionDate><value>2026-11-17</value></transactionDate>
    <transactionCoding><transactionCode>S</transactionCode><equitySwapInvolved>0</equitySwapInvolved></transactionCoding>
    <transactionAmounts><transactionShares><value>50</value></transactionShares>
      <transactionPricePerShare><value>145.162</value><footnoteId id="F1"/></transactionPricePerShare>
      <transactionAcquiredDisposedCode><value>D</value></transactionAcquiredDisposedCode>
    </transactionAmounts><ownershipNature><directOrIndirectOwnership><value>D</value></directOrIndirectOwnership></ownershipNature>
  </nonDerivativeTransaction></nonDerivativeTable>
  <footnotes><footnote id="F1">Authored qualifying text.</footnote></footnotes>
</ownershipDocument>"""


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

    def test_original_xml_checks_issuer_transaction_code_and_parser_boundary(self):
        arguments = {"cik": CIK, "form": "4", "accession": RECENT, "filed_at": "2026-11-19"}
        result, = read_ownership_xml(XML, **arguments)
        self.assertEqual((result["code"], result["shares"], result["price_per_share"], result["ownership"]), ("S", "50", "145.162", "D"))
        self.assertTrue(result["has_footnotes"])
        self.assertTrue(result["filing"]["scheduled_plan"])
        self.assertEqual(result["reporting_owners"], [{"name": "Authored Reporter", "roles": ["Director"], "title": None}])
        self.assertNotIn("Excluded address", json.dumps(result))
        for invalid in (XML.replace(b"1321655", b"1321656"), XML.replace(b"<documentType>4<", b"<documentType>5<"),
                        b'<!DOCTYPE ownershipDocument [<!ENTITY example "unsupported">]>' + XML):
            with self.assertRaises(ValueError):
                read_ownership_xml(invalid, **arguments)
        for ignored in (XML.replace(b"<transactionCode>S<", b"<transactionCode>F<"),
                        XML.replace(b"<equitySwapInvolved>0<", b"<equitySwapInvolved>1<"),
                        XML.replace(b"<transactionAcquiredDisposedCode><value>D<", b"<transactionAcquiredDisposedCode><value>A<")):
            self.assertEqual(read_ownership_xml(ignored, **arguments), [])

    def test_recent_sources_fill_gap_without_erasing_quarterly_history(self):
        write_bundle(self.archive)
        self.ingest()
        sec = Mock()
        sec.user_agent = "Authored Fixture contact@invalid.invalid"
        sec.monotonic.return_value = 0
        source_fields = {"form": ["4", "4", "4"], "accessionNumber": [ANOTHER, RECENT, ACCESSION],
                         "filingDate": ["2026-11-20", "2026-11-19", "2026-09-17"],
                         "primaryDocument": ["xslF345X06/another.xml", "ownership.xml", "prior-quarter.xml"]}
        sec.submissions_snapshot.return_value = SimpleNamespace(retrieved_at=NOW, payload={
            "cik": CIK, "tickers": ["PLTR"], "filings": {"recent": source_fields}})
        sec.fetcher.return_value = XML
        first = refresh_recent_insider(self.database, sec, LISTING, now=lambda: NOW, limit=1)
        self.assertEqual((first["examined_filings"], first["recent_filings"], first["accepted_trades"]), (1, 2, 1))
        self.assertTrue(sec.fetcher.call_args.args[0].endswith("/another.xml"))
        self.assertTrue(self.database.read(LISTING)["recent_check"]["has_unread_reports"])
        second = refresh_recent_insider(self.database, sec, LISTING, now=lambda: NOW, limit=1)
        self.assertEqual((second["examined_filings"], second["accepted_this_pass"]), (2, 1))
        self.assertEqual(sec.fetcher.call_count, 2)
        merged = self.database.read(LISTING)
        self.assertFalse(merged["recent_check"]["has_unread_reports"])
        self.assertEqual(merged["recent_check"]["since"], "2026-10-01")
        self.assertEqual([row["filing"]["accession"] for row in merged["transactions"]], [ANOTHER, RECENT, AMENDMENT, ACCESSION])
        self.assertTrue(merged["transactions"][1]["document"]["source_url"].endswith("/ownership.xml"))
        self.assertEqual(len(merged["transactions"][1]["document"]["sha256"]), 64)
        self.assertNotIn("document", merged["transactions"][-1])

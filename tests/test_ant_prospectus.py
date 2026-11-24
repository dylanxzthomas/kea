"""Offline annual prospectus extraction with authored metadata and amounts."""
from dataclasses import replace
from datetime import date
from decimal import Decimal, localcontext
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock
import unittest

from backend.ant_prospectus import ANTProspectusError, acquire_ant_annual_revenue, extract_ant_annual_revenue, extract_ant_quarterly_financials
from backend.documents import DocumentClient, FetchResponse, MAX_DOCUMENT_BYTES
from backend.owner_annual_report import AnnualReportError, OwnerAnnualReport, retain_quarterly_prospectus
from backend.research_api import SubmissionsSnapshot


CIK = "0002130357"
ACCESSION = "0002130357-26-999999"
FILING_ID = f"sec:{CIK}:{ACCESSION}"
FILED = "2026-11-19"
PUBLISHED = "2026-11-19T12:00:00Z"
METADATA_AT = "2026-11-19T12:01:00Z"
REPORT_AT = "2026-11-19T12:02:00Z"
FILENAME = "authored-prospectus.htm"
SOURCE_URL = f"https://www.sec.gov/Archives/edgar/data/{int(CIK)}/{ACCESSION.replace('-', '')}/{FILENAME}"
AUDITOR = "<p>Report of Independent Registered Public Accounting Firm</p>"
AUDIT_CURRENT = (AUDITOR + "<p>Opinion on the Financial Statements</p><p>We have audited the consolidated statement "
                 "of operations of Anthropic, PBC as of December 31, 2025 for the year then ended. In our opinion, "
                 "these statements present fairly in conformity with U.S. generally accepted accounting principles.</p>"
                 "<p>Basis for Opinion</p>")
AUDIT_PRIOR = (AUDITOR + "<p>Opinion on the Financial Statements</p><p>We have audited the consolidated statements "
               "of operations of Anthropic, PBC for each of the years ended December 31, 2024 and 2023. In our "
               "opinion, these statements present fairly in conformity with accounting principles generally accepted "
               "in the United States of America.</p><p>Basis for Opinion</p>")
HEADER = ("<p>Anthropic, PBC</p><p>Consolidated Statements of Operations</p>"
          "<p>(In millions, except share amounts which are in thousands, and per share data)</p>")
CURRENCY = "<p>We report our results of operations and revenue in U.S. dollars.</p>"
COVER = "<p>Filed Pursuant to Rule 424(b)(4)</p>"
ROW = "<tr><td>Revenue</td><td>$21</td><td></td><td>$250</td><td></td><td>$400</td><td></td><td>$700</td><td></td><td>$800</td></tr>"
TABLE = ("<table><tr><td></td><td colspan='5'>Year Ended December 31,</td><td></td>"
         "<td colspan='3'>Nine Months Ended September 30,</td></tr>"
         "<tr><td></td><td>2023</td><td></td><td>2024</td><td></td><td>2025</td><td></td><td>2025</td><td></td><td>2026</td></tr>"
         "<tr><td colspan='7'></td><td colspan='3'>(unaudited)</td></tr>" + ROW + "</table>")


def metadata(*, cik=CIK, form="424B4", acquisition="network", duplicates=False, filed_at=FILED):
    recent = {
        "accessionNumber": [ACCESSION], "form": [form], "filingDate": [filed_at],
        "primaryDocument": [FILENAME], "acceptanceDateTime": [PUBLISHED],
    }
    if duplicates:
        recent = {key: value * 2 for key, value in recent.items()}
    return SubmissionsSnapshot({"cik": cik, "filings": {"recent": recent}}, METADATA_AT, acquisition)


def report(*, header=HEADER, table=TABLE, audit=AUDIT_CURRENT + AUDIT_PRIOR,
           currency=CURRENCY, cover=COVER):
    body = ("<html><body>" + cover + currency + audit + header + table + "</body></html>").encode()
    return FetchResponse(200, body, SOURCE_URL)


def extract(snapshot=None, response=None, *, filing_id=FILING_ID, retrieved_at=REPORT_AT):
    return extract_ant_annual_revenue(
        snapshot or metadata(), filing_id=filing_id, response=response or report(), retrieved_at=retrieved_at,
    )


def quarter_report():
    dates = ["March 31,2025", "June 30,2025", "September 30,2025", "December 31,2025",
             "March 31,2026", "June 30,2026", "September 30,2026"]

    def cells(name, values):
        return f"<tr><td>{name}</td><td>" + "</td><td></td><td>".join(map(str, values)) + "</td></tr>"

    revenue = list(range(100, 451, 50))[:7]
    costs = [value - 20 if index == 5 else value + 20 for index, value in enumerate(revenue)]
    rows = [cells("(in millions)", dates), cells("Revenue", [f"${value}" for value in revenue]),
            cells("Compute and infrastructure", [60] * 7), cells("Total operating expenses", costs),
            cells("Operating income (loss)", ["(20)"] * 5 + ["20", "(20)"]),
            cells("Change in fair value of convertible notes, derivative liabilities, and SAFEs", ["(60)"] * 7),
            cells("Total other income (expense), net", ["(55)"] * 7), cells("Provision for income taxes", ["—"] * 7),
            cells("Net loss", ["$(75)"] * 5 + ["$(35)", "$(75)"])]
    table = "<table><tr><td></td><td colspan='13'>Three Months Ended</td></tr>" + "".join(rows) + "</table>"
    text = ("<p>The following table sets forth our unaudited quarterly consolidated statements of operations data for each "
            "of the quarterly periods indicated.</p><p>Quarterly Consolidated Statements of Operations</p>")
    return report(header=text, table=table, audit="")


class ANTQuarterlyTests(unittest.TestCase):
    def test_actual_period_geometry_and_separate_signed_statement_lines(self):
        source = quarter_report()
        result = extract_ant_quarterly_financials(metadata(), filing_id=FILING_ID, response=source, retrieved_at=REPORT_AT)
        self.assertEqual((result["audit_status"], result["source_sha256"]), ("unaudited", sha256(source.body).hexdigest()))
        self.assertEqual(len(result["quarterly"]), 7)
        self.assertEqual(result["quarterly"][5]["operating_income"], "20000000")
        latest = result["quarterly"][-1]
        self.assertEqual((latest["period_start"], latest["period_end"], latest["revenue"], latest["net_income"]),
                         ("2026-07-01", "2026-09-30", "400000000", "-75000000"))

    def test_unaudited_scope_alignment_and_arithmetic_are_required(self):
        source = quarter_report()
        for before, after in ((b"unaudited quarterly", b"audited quarterly"), (b"Three Months Ended", b"Nine Months Ended"),
                              (b"September 30,2026", b"September 30,2027"), (b"$400", b"$401"),
                              (b"$(75)", b"$(74)"), (b"(in millions)", b"(in billions)")):
            with self.subTest(change=before), self.assertRaises(ANTProspectusError):
                extract_ant_quarterly_financials(metadata(), filing_id=FILING_ID,
                    response=replace(source, body=source.body.replace(before, after, 1)), retrieved_at=REPORT_AT)

    def test_reads_once_preserves_annual_and_reports_missing_quarterly(self):
        with TemporaryDirectory() as private:
            directory = Path(private).resolve()
            reader = OwnerAnnualReport(directory, now=lambda: REPORT_AT)
            self.assertEqual(reader.quarterly_prospectus()["status"], "unavailable")
            def retain():
                return retain_quarterly_prospectus(directory, snapshot=metadata(), filing_id=FILING_ID,
                                                   response=quarter_report(), retrieved_at=REPORT_AT, now=lambda: REPORT_AT)
            first = retain()
            self.assertEqual(reader.quarterly_prospectus()["report"], first)
            self.assertEqual(reader.report()["status"], "unavailable")
            with self.assertRaises(AnnualReportError):
                retain()


class ANTProspectusTests(unittest.TestCase):
    def test_exact_audited_annual_cells_and_source_metadata(self):
        response = report()
        result = extract(response=response)
        self.assertEqual((result.filing.filing_id, result.filing.form, result.source_url), (FILING_ID, "424B4", SOURCE_URL))
        self.assertEqual((result.filing.published_at, result.filed_at, result.retrieved_at),
                         (PUBLISHED, date(2026, 11, 19), REPORT_AT))
        self.assertEqual(result.raw_sha256, sha256(response.body).hexdigest())
        self.assertEqual((result.currency, result.accounting_basis, result.scope), ("USD", "US GAAP", "consolidated"))
        self.assertEqual((result.current.period_start, result.current.period_end), (date(2025, 1, 1), date(2025, 12, 31)))
        self.assertEqual((result.prior.period_start, result.prior.period_end), (date(2024, 1, 1), date(2024, 12, 31)))
        self.assertEqual((result.current.reported_millions, result.prior.reported_millions), (Decimal(400), Decimal(250)))
        with localcontext() as context:
            context.prec = 4
            self.assertEqual((result.current.value_usd, result.prior.value_usd), (Decimal(400_000_000), Decimal(250_000_000)))
        self.assertEqual(result.percent_change, Decimal(60))
        self.assertNotIn("expenses", repr(result))

    def test_missing_or_ambiguous_financial_context_fails_closed(self):
        responses = (
            report(currency=""),
            report(currency=CURRENCY.replace("U.S. dollars", "euros")),
            report(audit=AUDIT_CURRENT),
            report(audit=AUDIT_PRIOR),
            report(audit=AUDIT_CURRENT + AUDIT_PRIOR * 2),
            report(audit=(AUDIT_CURRENT + AUDIT_PRIOR).replace("Anthropic, PBC", "Another company")),
            report(audit=(AUDIT_CURRENT + AUDIT_PRIOR).replace("for the year then ended", "for the quarter")),
            report(audit=(AUDIT_CURRENT + AUDIT_PRIOR).replace("accounting principles generally accepted in the United States of America", "alternate accounting basis")),
            report(audit=(AUDIT_CURRENT + AUDIT_PRIOR).replace(AUDITOR, "")),
            report(header=HEADER.replace("In millions", "In thousands")),
            report(header=HEADER.replace("Consolidated", "Separate")),
            report(cover="<p>Subject to Completion</p>" + COVER),
            report(cover=COVER.replace("424(b)(4)", "424(b)(3)")),
        )
        for index, candidate in enumerate(responses):
            with self.subTest(index=index), self.assertRaises(ANTProspectusError):
                extract(response=candidate)

    def test_annual_and_interim_same_year_labels_cannot_mix(self):
        cases = (
            TABLE.replace("colspan='5'", "colspan='4'", 1).replace("colspan='3'", "colspan='4'", 1),
            TABLE.replace("<td>2024</td>", "<td>2025</td>", 1),
            TABLE.replace("<td colspan='7'></td>", "<td colspan='5'></td>").replace("colspan='3'>(unaudited)", "colspan='5'>(unaudited)"),
            TABLE.replace("<td>$400</td>", "<td></td>"),
            TABLE.replace("<td>$400</td>", "<td>$400.00</td>"),
            TABLE.replace("<td>$250</td>", "<td>$0</td>"),
            TABLE.replace("<td>$250</td>", "<td hidden>$250</td>"),
            TABLE.replace("<td>$250</td>", "<td rowspan='2'>$250</td>"),
            TABLE.replace("<td>$250</td>", "<td>$250"),
            TABLE.replace(ROW, ROW + ROW),
            TABLE + HEADER + TABLE,
        )
        for index, candidate in enumerate(cases):
            with self.subTest(index=index), self.assertRaises(ANTProspectusError):
                extract(response=report(table=candidate))

    def test_wrong_metadata_never_acquires_any_body(self):
        transport = Mock(side_effect=AssertionError("No body may be fetched"))
        client = DocumentClient("Offline prospectus fixture fixture@unit.invalid", throttle=Mock(), fetcher=transport)
        for candidate in (metadata(cik="0001045810"), metadata(form="S-1"), metadata(duplicates=True),
                          metadata(acquisition="unknown"), metadata(filed_at="2025-12-31"),
                          metadata(filed_at="2027-01-01")):
            with self.assertRaises(ANTProspectusError):
                acquire_ant_annual_revenue(candidate, filing_id=FILING_ID, document_client=client)
        with self.assertRaises(ANTProspectusError):
            acquire_ant_annual_revenue(metadata(), filing_id="sec:0002130357:0002130357-26-888888", document_client=client)
        transport.assert_not_called()

    def test_response_must_bind_exact_primary_uri_and_original_clocks(self):
        for candidate in (
            replace(report(), final_url=SOURCE_URL + "?session=unknown"),
            replace(report(), final_url=SOURCE_URL.replace(FILENAME, "other.htm")),
            replace(report(), content_type="text/plain"),
            replace(report(), content_encoding="gzip"),
            replace(report(), status=503),
            replace(report(), body=b"x" * (MAX_DOCUMENT_BYTES + 1)),
        ):
            with self.assertRaises(ANTProspectusError):
                extract(response=candidate)
        with self.assertRaises(ANTProspectusError):
            extract(retrieved_at=PUBLISHED)

    def test_live_entry_point_fetches_the_exact_primary_once_without_a_second_lookup(self):
        fetch = Mock(return_value=report())
        client = DocumentClient("Offline prospectus fixture fixture@unit.invalid", throttle=Mock(), fetcher=fetch,
                                now=Mock(return_value=REPORT_AT))
        result = acquire_ant_annual_revenue(metadata(acquisition="cached_snapshot"), filing_id=FILING_ID, document_client=client)
        self.assertEqual(result, extract())
        fetch.assert_called_once()
        self.assertEqual(fetch.call_args.args[0].full_url, SOURCE_URL)
        self.assertEqual(fetch.call_args.kwargs["max_bytes"], MAX_DOCUMENT_BYTES)

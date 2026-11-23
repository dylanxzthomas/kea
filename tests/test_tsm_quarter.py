"""Offline filed-quarter geometry and trust-boundary regressions."""
from dataclasses import replace
from datetime import date
from decimal import Decimal, localcontext
from hashlib import sha256
import unittest
from unittest.mock import Mock

from backend.documents import DocumentClient, FetchResponse, MAX_DOCUMENT_BYTES
from backend.source_documents import FilingIdentity, MAX_INDEX_BYTES
from backend.tsm_quarter import TSMQuarterError, acquire_tsm_quarter, extract_tsm_quarter
from tests.test_earnings_headline import _row


FILING = FilingIdentity("0001046179", "0001046179-27-999999", "6-K", "authored-cover.htm", "2027-11-12T11:05:00Z")
FILENAME = "authored-interim-statement.htm"
REPORT_URL = FILING.document_url(FILENAME)
INDEX_AT = "2027-11-12T14:30:00Z"
REPORT_AT = "2027-11-12T14:30:01Z"
FILED = "2027-11-12"
ACCEPTED = "2027-11-12 06:05:00"
PERIOD = "2027-09-30"
LABEL = "NET REVENUE (Notes 1, 2 and 3)"
HEADER = """
<p>Taiwan Semiconductor Manufacturing Company Limited and Subsidiaries</p>
<p>Consolidated Statements of Comprehensive Income</p>
<p>(In Thousands of New Taiwan Dollars, Except Earnings Per Share)</p>
"""
BASIS = """
<p>The report follows International Accounting Standard 34 “Interim Financial Reporting”
endorsed and issued into effect by the Financial Supervisory Commission of the Republic of China.</p>
<p>Statement of Compliance</p><p>The statements were prepared under IAS 34, Interim Financial Reporting,
endorsed and issued into effect by the FSC.</p>
"""


def index_response(*, filing=FILING, period=PERIOD, filed=FILED, accepted=ACCEPTED, duplicate=False):
    def row(seq, title, kind):
        return (f'<tr><td>{seq}</td><td>Authored document</td><td>'
                f'<a href="{filing.archive_path}{title}">{title}</a></td><td>{kind}</td><td>16000</td></tr>')

    body = (f'<html><p>SEC Accession No. {filing.accession}</p><p>CIK: {filing.cik}</p>'
            f'<p>Filing Date {filed}</p><p>Accepted {accepted}</p><p>Period of Report {period}</p>'
            '<table summary="Document Format Files">'
            '<tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>'
            + row(1, filing.primary_filename, filing.form) + row(2, FILENAME, "EX-99.1")
            + (row(3, "ambiguous-secondary.htm", "EX-99.1") if duplicate else "") + "</table></html>")
    return FetchResponse(200, body.encode(), filing.index_url)


def table(*, month="September 30", aggregate="Nine", label=LABEL):
    # Realistic gaps and merged group/year headers, using fictional amounts.
    periods = ["Three"] + ([aggregate] if aggregate else [])
    period_cells = "<td></td><td></td>" + "<td></td>".join(
        f'<td colspan="7">For the {group} Months Ended {month}</td>' for group in periods
    )
    years = "<td></td><td></td>" + "<td></td>".join(
        f'<td colspan="3">{year}</td>' for year in ("2027", "2026") * len(periods)
    )
    columns = "<td></td><td></td>" + "<td></td>".join(
        "<td>Amount</td><td></td><td>%</td>" for _ in range(2 * len(periods))
    )
    figures = (["1,398", "1,077"] + (["8,770", "5,449"] if aggregate else []))
    row = f"<td>{label}</td><td></td>" + "<td></td>".join(f"<td>${value}</td><td></td><td>100</td>" for value in figures)
    return "<table>" + "".join(f"<tr>{cells}</tr>" for cells in (period_cells, years, columns, row)) + "</table>"


def report_response(*, header=HEADER, statement=None, basis=BASIS, url=REPORT_URL):
    html = "<html>" + header + (table() if statement is None else statement) + basis + "</html>"
    return FetchResponse(200, html.encode(), url)


def statement_with_eps(*, note_prior="10.50"):
    printed = ("$20.12", "$10.50", "$60.00", "$30.00")

    def numbers(label, columns, amounts, width):
        return _row((0, 1, label), *((i, i + 1, value) for i, value in zip(columns, amounts)), width=width)

    statement = table()
    continuation = (statement.rsplit("<tr>", 1)[0]
                    + _row((0, 1, "Earnings per share (NT$, Note 25)"), width=17)
                    + numbers("Basic earnings per share", (2, 6, 10, 14), printed, 17)
                    + numbers("Diluted earnings per share", (2, 6, 10, 14), printed, 17) + "</table>")
    note = ("<p>25. EARNINGS PER SHARE</p><table>"
            + _row((2, 5, "Three Months Ended September 30"), (6, 9, "Nine Months Ended September 30"), width=9)
            + _row((2, 3, "2027"), (4, 5, "2026"), (6, 7, "2027"), (8, 9, "2026"), width=9)
            + numbers("Basic EPS", (2, 4, 6, 8), printed, 9)
            + numbers("Diluted EPS", (2, 4, 6, 8), ("$20.12", "$" + note_prior, "$60.00", "$30.00"), 9)
            + "</table>")
    return statement + HEADER + continuation + note


def extract(*, filing=FILING, index=None, report=None, report_at=REPORT_AT):
    return extract_tsm_quarter(
        filing, index=index or index_response(), index_retrieved_at=INDEX_AT,
        report=report or report_response(), report_retrieved_at=report_at,
    )


class TSMQuarterTests(unittest.TestCase):
    def test_eps_uses_the_standalone_columns_in_the_statement_and_note(self):
        result = extract(report=report_response(statement=statement_with_eps()))
        self.assertEqual(result.diluted_eps, (Decimal("20.12"), Decimal("10.50")))
        for statement in (statement_with_eps(note_prior="11.00"),
                          statement_with_eps().replace("Diluted earnings per share", "US dollars per ADR"),
                          statement_with_eps().replace(">Nine Months Ended September 30", ">Six Months Ended September 30", 1)):
            with self.subTest(statement=statement[-520:]):
                changed = extract(report=report_response(statement=statement))
                self.assertIsNone(changed.diluted_eps)
                self.assertEqual(changed.current, result.current)

    def test_exact_quarter_and_comparison_columns_preserve_source_receipts(self):
        report = report_response()
        result = extract(report=report)
        self.assertEqual(result.source.filing, FILING)
        self.assertEqual(result.source.source_url, REPORT_URL)
        self.assertEqual(result.report_sha256, sha256(report.body).hexdigest())
        self.assertEqual(result.filed_at, date(2027, 11, 12))
        self.assertEqual(result.retrieved_at, REPORT_AT)
        self.assertEqual((result.unit, result.accounting_basis, result.scope), ("TWD", "Taiwan-endorsed IAS 34", "consolidated"))
        self.assertEqual((result.current.period_start, result.current.period_end), (date(2027, 7, 1), date(2027, 9, 30)))
        self.assertEqual((result.prior.period_start, result.prior.period_end), (date(2026, 7, 1), date(2026, 9, 30)))
        self.assertEqual((result.current.reported_thousands, result.prior.reported_thousands), (Decimal(1398), Decimal(1077)))
        with localcontext() as context:
            context.prec = 4
            self.assertEqual((result.current.value_twd, result.prior.value_twd), (Decimal(1398000), Decimal(1077000)))
        self.assertEqual(result.percent_change.quantize(Decimal("0.001")), Decimal("29.805"))

    def test_same_layout_supports_different_interim_quarters_and_date_precision(self):
        filing = replace(FILING, published_at=FILED)
        for period, header, aggregate, start in (
            ("2027-03-31", "March 31", None, date(2027, 1, 1)),
            ("2027-06-30", "June 30", "Six", date(2027, 4, 1)),
        ):
            with self.subTest(period=period):
                value = extract(filing=filing, index=index_response(period=period),
                                report=report_response(statement=table(month=header, aggregate=aggregate)))
                self.assertEqual(value.current.period_start, start)
                self.assertEqual(value.current.period_end, date.fromisoformat(period))
        march = table(month="March 31", aggregate=None).replace("For the Three", "Three")
        self.assertEqual(extract(index=index_response(period="2027-03-31"), report=report_response(statement=march))
                         .current.period_end, date(2027, 3, 31))

    def test_stops_on_period_columns_currency_scope_or_basis_mismatch(self):
        reports = (
            report_response(header=HEADER.replace("Thousands", "Millions")),
            report_response(header=HEADER.replace("New Taiwan Dollars", "US Dollars")),
            report_response(header=HEADER.replace("Consolidated", "Unconsolidated")),
            report_response(header=HEADER.replace("Taiwan Semiconductor", "Another Semiconductor")),
            report_response(basis=BASIS.replace("Republic of China", "United States")),
            report_response(basis=BASIS.replace("IAS 34", "IAS 39")),
            report_response(basis=""),
            report_response(statement=table(month="June 30")),
            report_response(statement=table().replace("For the Three", "Three")),
            report_response(statement=table(aggregate="Six")),
            report_response(statement=table().replace("2026", "2027")),
            report_response(statement=table().replace("<td>Amount</td>", "<td>%</td>", 1)),
            report_response(statement=table().replace("<td>100</td>", "<td>99</td>", 1)),
        )
        for number, report in enumerate(reports):
            with self.subTest(report=number), self.assertRaises(TSMQuarterError):
                extract(report=report)

    def test_conflicting_rows_malformed_geometry_and_hidden_cells_fail_closed(self):
        original = table()
        body = original[:original.rfind("<tr>")]
        revenue_row = original[original.rfind("<tr>"):original.rfind("</table>")]
        for statement in (
            body + revenue_row * 2 + "</table>",
            original.replace('colspan="7"', 'colspan="6"', 1),
            original.replace('colspan="7"', 'colspan="7" colspan="7"', 1),
            original.replace("<td>Amount", '<td hidden>Amount', 1),
            original.replace("<td>Amount", '<td rowspan="2">Amount', 1),
            original.replace("<td>Amount</td>", "<td>Amount", 1),
        ):
            with self.subTest(case=statement[:60]), self.assertRaises(TSMQuarterError):
                extract(report=report_response(statement=statement))
        duplicate = report_response(statement=original + HEADER + original)
        with self.assertRaises(TSMQuarterError):
            extract(report=duplicate)

    def test_wrong_issuer_form_clock_report_or_period_rejected(self):
        for changes in (
            {"filing": replace(FILING, cik="0001045810")},
            {"filing": replace(FILING, form="8-K")},
            {"filing": replace(FILING, accession="0001046179-27-099999")},
            {"filing": replace(FILING, published_at="2027-11-12T11:06:00Z")},
            {"filing": replace(FILING, published_at="2027-11-11")},
            {"index": index_response(period="2027-12-31")},
            {"index": index_response(period="2027-09-25")},
            {"index": index_response(duplicate=True)},
            {"report": report_response(url=FILING.document_url(FILING.primary_filename))},
            {"report": report_response(url=REPORT_URL + "?param=unknown")},
            {"report_at": "2027-11-12T14:29:00Z"},
        ):
            with self.subTest(field=next(iter(changes))), self.assertRaises(TSMQuarterError):
                extract(**changes)

    def test_bad_transport_and_oversize_refused(self):
        for changes in (
            {"index": replace(index_response(), body=b"x" * (MAX_INDEX_BYTES + 1))},
            {"report": replace(report_response(), body=b"x" * (MAX_DOCUMENT_BYTES + 1))},
            {"report": replace(report_response(), content_encoding="gzip")},
            {"report": replace(report_response(), content_type="text/plain")},
            {"report": replace(report_response(), status=503)},
        ):
            with self.assertRaises(TSMQuarterError):
                extract(**changes)

    def test_acquire_gets_only_exact_index_and_bound_exhibit(self):
        fetch = Mock(side_effect=[index_response(), report_response()])
        client = DocumentClient("Offline quarterly fixture fixture@unit.invalid", fetcher=fetch,
                                throttle=Mock(), now=Mock(side_effect=[INDEX_AT, REPORT_AT]))
        self.assertEqual(acquire_tsm_quarter(FILING, document_client=client), extract())
        self.assertEqual([call.args[0].full_url for call in fetch.call_args_list], [FILING.index_url, REPORT_URL])
        self.assertEqual([call.kwargs["max_bytes"] for call in fetch.call_args_list], [MAX_INDEX_BYTES, MAX_DOCUMENT_BYTES])
        fetch.reset_mock(side_effect=True)
        fetch.return_value = index_response(duplicate=True)
        client.now = Mock(return_value=INDEX_AT)
        with self.assertRaises(TSMQuarterError):
            acquire_tsm_quarter(FILING, document_client=client)
        fetch.assert_called_once()

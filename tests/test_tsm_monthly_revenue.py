from dataclasses import replace
from datetime import date
from decimal import Decimal
from hashlib import sha256
import json
import os
from pathlib import Path
import unittest

from backend.documents import FetchResponse
from backend.source_documents import FilingIdentity
from backend.tsm_monthly_revenue import extract_tsm_monthly_revenue


_FILING = FilingIdentity("0001046179", "0001046179-28-999999", "6-K", "tsm-revenue20280310.htm", "2028-03-10T11:01:33Z")
_RETRIEVED = "2028-03-10T12:00:00Z"
_CAPTURES = os.environ.get("KEA_TSM_MONTHLY_PUBLIC_CAPTURE_DIR")


def _response(content, filing=_FILING):
    body = (f"<DOCUMENT>\n<TYPE>6-K\n<SEQUENCE>1\n<FILENAME>{filing.primary_filename}\n<DESCRIPTION>6-K\n<TEXT>\n"
            f"<html><body>{content}</body></html>\n</TEXT>\n</DOCUMENT>\n").encode()
    return FetchResponse(200, body, filing.document_url(filing.primary_filename))


def _row(*cells, spans=(3, 3, 2, 1, 2, 1)):
    return "<tr>" + "".join(f'<td colspan="{span}">{value}</td>' for span, value in zip(spans, cells)) + "</tr>"


def _report():
    return (
        "<h2>TSMC February 2028 Revenue Report</h2>"
        "<div>Taiwan Semiconductor Manufacturing Company Limited</div>"
        "<p>This is to report the changes or status of 1) revenue, 2) funds lent to other parties, "
        "3) endorsements and guarantees, and 4) financial derivative transactions for February 2028 (“Current Month”).</p>"
        "<p>Note: “Outstanding” herein means the outstanding balance at the end of Current Month.</p>"
        "<p>1. Revenue (in NT$ thousands)</p><table>"
        + _row("Period", "Items", "2028", "2027", spans=(3, 3, 3, 3))
        + _row("Feb.", "Net Revenue", "20,123,456", "", "19,123,456", "")
        + _row("Jan.~Feb.", "Net Revenue", "39,000,000", "", "38,000,000", "")
        + "</table>"
    )


class TSMMonthlyRevenueTests(unittest.TestCase):
    def test_exact_comparison_uses_each_calendar_years_month_end(self):
        response = _response(_report())
        report = extract_tsm_monthly_revenue(_FILING, response, retrieved_at=_RETRIEVED)
        self.assertIsNotNone(report)
        self.assertEqual(report.source, _FILING)
        self.assertEqual(report.source_url, response.final_url)
        self.assertEqual(report.raw_sha256, sha256(response.body).hexdigest())
        self.assertEqual(report.retrieved_at, _RETRIEVED)
        self.assertEqual((report.currency, report.scale, report.unit_label), ("TWD", 1000, "NT$ thousands"))
        self.assertEqual((report.current.period_end, report.current.amount), (date(2028, 2, 29), Decimal(20123456)))
        self.assertEqual((report.prior.period_end, report.prior.amount), (date(2027, 2, 28), Decimal(19123456)))

    def test_response_and_exact_primary_form_identity_are_required(self):
        response = _response(_report())
        for filing in (
            replace(_FILING, cik="0001045810"), replace(_FILING, form="6-K/A"),
            replace(_FILING, published_at="2028-03-11"), replace(_FILING, primary_filename="foreign-report.htm"),
        ):
            with self.subTest(filing=filing):
                self.assertIsNone(extract_tsm_monthly_revenue(filing, _response(_report(), filing), retrieved_at=_RETRIEVED))
        for bad_response in (
            replace(response, final_url=_FILING.index_url), replace(response, status=302),
            replace(response, content_type="text/plain"), replace(response, content_encoding="gzip"),
            replace(response, body=response.body.replace(b"<SEQUENCE>1", b"<SEQUENCE>2")),
            replace(response, body=response.body.replace(b"<FILENAME>tsm-revenue20280310.htm", b"<FILENAME>other.htm")),
            replace(response, body=response.body.replace(b"<TYPE>6-K", b"<TYPE>EX-99.1")),
            replace(response, body=response.body * 2),
        ):
            with self.subTest(response=bad_response.body[:50]):
                self.assertIsNone(extract_tsm_monthly_revenue(_FILING, bad_response, retrieved_at=_RETRIEVED))
        self.assertIsNone(extract_tsm_monthly_revenue(_FILING, response, retrieved_at="2028-03-10T10:00:00Z"))

    def test_missing_contradictory_or_rounded_table_is_unavailable(self):
        content = _report()
        self.assertIsNotNone(extract_tsm_monthly_revenue(_FILING, _response(content), retrieved_at=_RETRIEVED))
        for variant in (
            content.replace("NT$ thousands", "NT$ million"),
            content.replace("TSMC February", "TSMC January"),
            content.replace("transactions for February", "transactions for January"),
            content.replace("Taiwan Semiconductor Manufacturing Company Limited", "A different issuer"),
            content.replace(">2027</td>", ">2026</td>"),
            content.replace(">Feb.</td>", ">Jan.~Feb.</td>"),
            content.replace(">20,123,456", ">20,123.456"),
            content.replace('colspan="2">20,123,456', 'colspan="3">20,123,456'),
            content.replace('colspan="2">20,123,456', 'colspan="2" style="display:none">20,123,456'),
            content.replace(">39,000,000", ">19,999,999"),
            content.replace("</table>", _row("Feb.", "Net Revenue", "18,000,000", "", "19,123,456", "") + "</table>"),
            content + content[content.index("<p>1. Revenue"):],
        ):
            with self.subTest(variant=variant):
                self.assertIsNone(extract_tsm_monthly_revenue(_FILING, _response(variant), retrieved_at=_RETRIEVED))

    def test_january_has_no_distinct_cumulative_row_and_february_requires_one(self):
        recent_filing = replace(_FILING, primary_filename="tsm-revenue20280210.htm", published_at="2028-02-10T11:00:00Z")
        cumulative = _row("Jan.~Feb.", "Net Revenue", "39,000,000", "", "38,000,000", "")
        missing = _report().replace(cumulative, "")
        self.assertIsNone(extract_tsm_monthly_revenue(_FILING, _response(missing), retrieved_at=_RETRIEVED))
        january = missing.replace("Feb.", "Jan.").replace("February", "January")
        candidate = extract_tsm_monthly_revenue(recent_filing, _response(january, recent_filing), retrieved_at="2028-02-10T12:00:00Z")
        self.assertEqual((candidate.current.period_end, candidate.prior.period_end), (date(2028, 1, 31), date(2027, 1, 31)))

    @unittest.skipUnless(_CAPTURES, "Supply the retained public TSMC SEC filings to replay real reports.")
    def test_retained_public_sec_primary_reports(self):
        expected = {
            "0001046179-26-000005": ("2025-12-31", 335003568, "2024-12-31", 278163107),
            "0001046179-26-000015": ("2026-01-31", 401255128, "2025-01-31", 293288038),
            "0001046179-26-000031": ("2026-02-28", 317656613, "2025-02-28", 260008796),
            "0001046179-26-000471": ("2026-07-31", 467580548, "2025-07-31", 323165707),
            "0001046179-26-000658": ("2026-08-31", 514805337, "2025-08-31", 335771691),
            "0001046179-26-000680": ("2026-09-30", 511857399, "2025-09-30", 330980920),
            "0001046179-26-000796": ("2026-10-31", 586890319, "2025-10-31", 367473051),
        }
        directory = Path(_CAPTURES)
        captures = json.loads((directory / "capture.json").read_text())
        control = "0001046179-26-000017"
        self.assertEqual(set(captures), {*expected, control})
        for accession, metadata in captures.items():
            with self.subTest(accession=accession):
                filing = FilingIdentity(**metadata["filing"])
                body = (directory / (accession + ".body")).read_bytes()
                primary = metadata["primary"]
                self.assertEqual(sha256(body).hexdigest(), primary["sha256"])
                result = extract_tsm_monthly_revenue(filing, FetchResponse(200, body, primary["url"], primary["content_type"]),
                                                     retrieved_at=primary["timestamp"])
                if accession == control:
                    self.assertIsNone(result)
                    continue
                self.assertIsNotNone(result)
                self.assertEqual(result.source, filing)
                self.assertEqual(result.source_url, primary["url"])
                self.assertEqual(result.retrieved_at, primary["timestamp"])
                self.assertEqual(result.raw_sha256, primary["sha256"])
                self.assertEqual((result.current.period_end.isoformat(), result.current.amount,
                                  result.prior.period_end.isoformat(), result.prior.amount), expected[accession])


if __name__ == "__main__":
    unittest.main()

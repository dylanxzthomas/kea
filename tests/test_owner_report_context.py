"""Verify that short management context stays attached to one real-form filing identity."""

from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from backend.documents import FetchResponse
from backend.owner_report_context import ListedReportContext, management_passages
from tests.test_owner_listings import CIK, FILING_ID, NOW


FILING = {"form":"10-K", "accession":FILING_ID, "filed_at":"2026-02-01",
          "document_url":"https://www.sec.gov/Archives/edgar/data/1321655/000132165526000001/pltr.htm"}
OPEN = {"10-K": "Item 7. Management's Discussion and Analysis of Financial Condition and Results of Operations",
        "10-Q": "Item 2. Management’s Discussion and Analysis of Financial Condition and Results of Operations"}
CLOSE = {"10-K": "Item 8. Financial Statements", "10-Q": "Item 3. Quantitative and Qualitative Disclosures"}


def report_lines(form, *notes):
    filler = "The remainder of the authored filing contains context, statement tables, disclosures and document headings."
    return [OPEN[form], CLOSE[form], "Contents", "Original filing", OPEN[form], *notes, *(filler for _ in range(36)), CLOSE[form]]


class ManagementPassageTests(unittest.TestCase):
    def test_adjacent_reason_binds_same_paragraph_quarter_and_same_metric(self):
        revenue = ("Subscription revenues were $2.5 billion for the three months ended October 31, compared to $2.2 billion. "
                   "The increase in subscription revenues was attributable to renewals from customers in existing markets.")
        operating = ("GAAP operating income was $329 million for the three months ended October 31, compared to $259 million. "
                     "The increase is primarily due to revenue growth and lower expenses across the company.")
        misleading = (
            "Total revenues were $7.9 billion for the nine months ended October 31. "
            "The increase in subscription revenues was attributable to a different group of customers.",
            "Non-GAAP operating income was $850 million for the three months ended October 31. "
            "The increase is primarily due to factors across the full business.",
            "Total revenues were $2.7 billion for the three months ended October 31.",
            "The increase in revenue was due to acquisitions across many regions during the period.",
            "Total revenues were $2.7 billion for the three months ended October 31. "
            "The increase in operating income was due to costs across many regions during the period.",
            "Total revenues were $2.7 billion for the three months ended October 31. "
            "The increase in commission expense was due to a larger sales team in every region.",
        )
        lines = report_lines("10-Q", *misleading, revenue, operating)
        result = management_passages("\n".join(lines), "10-Q")
        self.assertEqual([entry["topic"] for entry in result], ["revenue", "operating_income"])
        self.assertIn("customers in existing markets", result[0]["text"])
        self.assertIn("revenue growth and lower expenses", result[1]["text"])

    def test_exact_reason_is_from_body_not_the_contents_or_forecast(self):
        accepted = "Revenue increased during the third quarter due to higher paid subscriptions and renewal rates."
        lines = report_lines("10-Q", "Revenue could increase next year due to faster subscription growth and market demand.",
                             "Revenue increased in the nine months ended September 30 due to higher ancillary sales.",
                             "Cost of revenues increased during the third quarter due to higher packaging and supplier costs.", accepted)
        self.assertEqual(management_passages("\n".join(lines), "10-Q"), [
            {"topic":"revenue", "text":accepted, "truncated":False, "leading_omitted":False},
        ])
        self.assertEqual(management_passages("\n".join(lines), "8-K"), [])

    def test_long_reason_retains_real_driver_instead_of_an_incomplete_prefix(self):
        long = ("Income from operations for the current quarter was higher by a total of one billion dollars, "
                "an increase of thirty percent compared to the prior year quarter for this company, "
                "driven by demand for enterprise subscriptions and professional support services.")
        lines = report_lines("10-Q", long, "Revenue increased because sales of support services improved across multiple regions.")
        results = management_passages("\n".join(lines), "10-Q")
        self.assertEqual(len(results), 1)
        row = results[0]
        self.assertEqual(row["topic"], "operating_income")
        self.assertTrue(row["leading_omitted"] and row["text"] in long)
        self.assertLessEqual(len(row["text"].split()), 25)

    def test_exact_source_receipt_with_mismatch_rejected_and_clock_preserved(self):
        with TemporaryDirectory() as temp:
            store = ListedReportContext(Path(temp))
            documents = Mock()
            formatted = report_lines("10-K", "Total revenue increased in the fiscal year due to demand for annual subscriptions and hosting.")
            raw = ('<html><body><p>' + '</p><p>'.join(formatted) + '</p></body></html>').encode()
            documents._acquire.return_value = (FetchResponse(200, raw, FILING["document_url"].replace("pltr.htm", "other.htm")), NOW)
            with self.assertRaises(ValueError):
                store.acquire(CIK, FILING, documents)
            self.assertIsNone(store.read(CIK, FILING, now=NOW))
            documents._acquire.return_value = (FetchResponse(200, raw, FILING["document_url"]), NOW)
            retained = store.acquire(CIK, FILING, documents)
            self.assertEqual(retained["source_sha256"], sha256(raw).hexdigest())
            self.assertEqual(retained, store.read(CIK, FILING, now=NOW))
            self.assertIsNone(store.read(CIK, {**FILING, "filed_at":"2026-02-03"}, now=NOW))
            self.assertIsNone(store.read(CIK, FILING, now="2026-11-22T12:00:00Z"))

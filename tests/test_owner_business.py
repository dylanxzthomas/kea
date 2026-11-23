"""Authored annual reports and source identity checks. No source requests."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import Mock

from backend.documents import FetchResponse
from backend.owner_business import ListedBusinessSources, business_passages


CIK = "0001321655"
ACCESSION = "0001321655-26-000001"
URL = "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000001/annual.htm"
FILED = "2026-02-12"
STAMP = "2026-11-24T00:00:00Z"
REPORT = {"form": "10-K", "filed_at": FILED, "accession": ACCESSION, "document_url": URL}
OPENING = "We design interoperable transit software for rail and port teams in international shipping markets."
REVENUE = "We generate revenue from multi-year subscriptions and deployment assistance for users of our platform."
DETAIL = "Customers bring separate routes, schedules, queues, audit records, and workflows into the same application. " * 12
SECTIONS = ["Item 1. Business", "5", "Item 1A. Risk Factors", "9", "Part I", "ITEM 1. BUSINESS", "Overview",
            OPENING, REVENUE, DETAIL, "ITEM 1A. RISK FACTORS", "This should never become a business description."]


class OwnerBusinessTests(TestCase):
    def test_find_actual_item_1_and_keep_original_short_passages(self):
        result = business_passages("\n".join(SECTIONS), "10-K")
        self.assertEqual(result, {"business": {"text": OPENING, "truncated": False}, "revenue": {"text": REVENUE, "truncated": False}})
        long = OPENING + " " + DETAIL
        modified = [long if item == OPENING else item for item in SECTIONS]
        result = business_passages("\n".join(modified), "10-K")["business"]
        self.assertTrue(result["truncated"] and long.startswith(result["text"]))
        self.assertEqual(len(result["text"].split()), 25)
        self.assertEqual(business_passages("\n".join(SECTIONS[:5]), "10-K"), {})
        self.assertEqual(business_passages("\n".join(SECTIONS), "8-K"), {})

    def test_legal_aliases_and_a_preceding_sentence_do_not_crowd_out_the_business(self):
        description = "develops rail routing software and sells support to independent logistics providers worldwide."
        renamed = [f'Fixture Company, Inc. ("Fixture" or the "Company") {description}' if row == OPENING else
                   f"We operate as one segment. {REVENUE}" if row == REVENUE else row for row in SECTIONS]
        result = business_passages("\n".join(renamed), "10-K")
        self.assertEqual(result["business"]["text"], description)
        self.assertEqual(result["revenue"]["text"], REVENUE)

    def test_retained_passages_stay_bound_to_the_exact_original_report(self):
        with TemporaryDirectory() as directory:
            store = ListedBusinessSources(Path(directory))
            html = ("<html><body>" + "".join(f"<p>{line}</p>" for line in SECTIONS) + "</body></html>").encode()
            documents = Mock()
            documents._acquire.return_value = (FetchResponse(200, html, URL), STAMP)
            result = store.acquire(CIK, REPORT, documents)
            self.assertEqual(store.read(CIK, REPORT, now=STAMP), result)
            self.assertEqual(result["passages"]["business"]["text"], OPENING)
            self.assertIsNone(store.read(CIK, REPORT, now="2026-11-23T00:00:00Z"))
            self.assertIsNone(store.read("0000019617", REPORT, now=STAMP))
            self.assertIsNone(store.read(CIK, {**REPORT, "filed_at": "2026-02-19"}, now=STAMP))
            documents._acquire.assert_called_once_with(URL, published_at=FILED)

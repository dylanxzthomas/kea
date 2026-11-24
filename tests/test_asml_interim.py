from dataclasses import replace
from datetime import date
import unittest

from backend.asml_interim import read_asml_statement
from backend.documents import FetchResponse
from backend.source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, parse_exhibit_selection


NOW = "2026-11-24T16:00:00Z"
FILING = FilingIdentity("0000937966", "0001628280-26-065813", "6-K", "form6-kquarterlyfilings.htm", "2026-10-14")
SELECTED = ExhibitSelection("financial_statementsxusx.htm", 4, "EX-99.3")
ENDS = {
    (2025, 2): (date(2025, 6, 29), "0001628280-25-034992", "2025-07-16"),
    (2025, 3): (date(2025, 9, 28), "0001628280-25-045043", "2025-10-15"),
    (2026, 2): (date(2026, 6, 28), "0001628280-26-048235", "2026-07-15"),
    (2026, 3): (date(2026, 9, 27), FILING.accession, FILING.published_at),
}


def statement():
    # Author controlled column fixture. The live export independently replays the four SEC originals.
    text = (
        "Three months ended Nine months ended Sep 28, Sep 27, Sep 28, Sep 27, "
        "(Unaudited, €, in millions, except per share data) 2025 2026 2025 2026 "
        "Net system sales 5,553.8 8,373.2 16,890.3 21,217.3 "
        "Net service and field option sales 1,962.2 3,288.8 6,058.9 8,538.1 "
        "Total net sales 7,516.0 11,662.0 22,949.2 29,755.4 "
        "Total cost of sales (3,635.7) (4,962.2) (10,759.7) (13,375.1) "
        "Gross profit 3,880.3 6,699.8 12,189.5 16,380.3 "
        "Research and development costs (1,108.7) (1,174.4) (3,436.5) (3,635.9) "
        "Selling, general and administrative costs (303.2) (352.6) (882.5) (957.6) "
        "Income from operations 2,468.4 5,172.8 7,870.5 11,786.8 "
        "Income after income taxes 2,045.6 4,825.7 6,569.1 10,354.3 "
        "Profit related to equity method investments 78.9 134.7 200.7 280.4 "
        "Net income 2,124.5 4,960.4 6,769.8 10,634.7 "
        "Diluted net income per ordinary share 5.48 12.93 17.38 27.64 "
        "Diluted 387.6 383.5 389.5 384.7 Summary US GAAP Consolidated Statements of Operations"
    )
    body = (f"<DOCUMENT>\n<TYPE>EX-99.3\n<SEQUENCE>4\n<FILENAME>{SELECTED.filename}\n<DESCRIPTION>EX-99.3\n<TEXT>\n"
            f"<html><body><p>{text}</p><p>Prepared in conformity with accounting principles generally accepted in the United States of America."
            "</p></body></html>\n</TEXT>\n</DOCUMENT>\n").encode()
    url = FILING.document_url(SELECTED.filename)
    bound = IndexedDocument(FILING, SELECTED, url, FILING.index_url, "a" * 64, NOW, len(body) - 116)
    return bound, FetchResponse(200, body, url, "text/html; charset=utf-8")


class ASMLInterimTests(unittest.TestCase):
    def test_small_fiscal_date_shift_preserves_exact_standalone_quarters(self):
        bound, document = statement()
        statement_result = read_asml_statement(FILING, bound, document, retrieved_at=NOW, ends=ENDS)
        result = statement_result.quarterly_metrics
        self.assertEqual([r["value"] for r in result["revenue"]], ["7516000000.0", "11662000000.0"])
        self.assertEqual([r["value"] for r in result["diluted_eps"]], ["5.48", "12.93"])
        self.assertEqual([r["period_start"] for r in result["revenue"]], ["2025-06-30", "2026-06-29"])
        self.assertEqual([r["period_end"] for r in result["revenue"]], ["2025-09-28", "2026-09-27"])
        self.assertEqual({r["filing_url"] for r in result["revenue"]}, {bound.source_url})
        self.assertEqual(statement_result.quarterly_mix["periods"][0]["components"],
                         {"system_sales": "8373200000", "service_and_upgrades": "3288800000"})
        self.assertIsNone(statement_result.annual_mix)

    def test_rejects_changed_exhibit_dates_units_and_reconciliation(self):
        bound, document = statement()
        for old, new in ((b"<SEQUENCE>4", b"<SEQUENCE>3"), (b"Sep 27,", b"Sep 28,"), (b"Nine months", b"Six months"),
                         (b"per share data", b"per dollar data"), (b"11,662.0", b"11,664.0"), (b"12.93", b"12.90")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                read_asml_statement(FILING, bound, replace(document, body=document.body.replace(old, new, 1)),
                                    retrieved_at=NOW, ends=ENDS)
        with self.assertRaises(ValueError):
            read_asml_statement(FILING, bound, document, retrieved_at=NOW, ends={(2026, 3): ENDS[(2026, 3)]})

    def test_internal_statement_selection_keeps_source_planner_restricted(self):
        bound, _ = statement()
        with self.assertRaises(ValueError):
            parse_exhibit_selection({"filename": SELECTED.filename, "sequence": 4, "document_type": "EX-99.3"})
        with self.assertRaises(ValueError):
            replace(bound, filing=replace(FILING, cik="0001639920"))

from dataclasses import replace
from html import escape
import unittest

from backend.documents import FetchResponse
from backend.source_documents import FilingIdentity
from backend.spotify_interim import read_spotify_interim, read_spotify_segment_mix, spotify_interim_metrics


NOW = "2026-11-24T16:00:00Z"
FILING = FilingIdentity("0001639920", "0001628280-26-066889", "6-K", "spot-20260930x6xk.htm", "2026-10-22")


def captured(filing=FILING):
    rows = ["Interim condensed consolidated statement of operations", "(Unaudited)",
            "(in € millions, except share and per share data)",
            "Three months ended September 30, Nine months ended September 30,", "Note 2026 2025 2026 2025",
            "Revenue 20 4,969 4,272 14,279 12,655", "Cost of revenue 3,330 2,921 9,549 8,658",
            "Gross profit 1,639 1,351 4,730 3,997", "Research and development 417 309 1,151 1,103",
            "Sales and marketing 406 349 1,138 1,027", "General and administrative 144 111 399 370",
            "967 769 2,688 2,500", "Operating income 672 582 2,042 1,497", "Finance income 4 62 262 396 422",
            "Finance costs 4 (29) (17) (76) (716)", "Finance income/(costs) - net 33 245 320 (294)",
            "Income before tax 705 827 2,362 1,203", "Income tax expense/(benefit) 5 187 (72) 578 165",
            "Net income attributable to owners of the parent 518 899 1,784 1,038",
            "Earnings per share attributable to owners of the parent", "Basic 6 2.52 4.36 8.67 5.06",
            "Diluted 6 2.48 3.28 8.54 4.93", "Weighted-average ordinary shares outstanding",
            "The statements of Spotify Technology S.A. are in accordance with IAS 34 Interim Financial Reporting and presented in millions of Euros."]
    html = "<html><body>" + "".join(f"<p>{escape(row)}</p>" for row in rows) + "</body></html>"
    envelope = (f"<DOCUMENT>\n<TYPE>6-K\n<SEQUENCE>1\n<FILENAME>{filing.primary_filename}\n<DESCRIPTION>6-K\n<TEXT>\n"
                f"{html}\n</TEXT>\n</DOCUMENT>\n")
    return FetchResponse(200, envelope.encode(), filing.document_url(filing.primary_filename))


class SpotifyInterimTests(unittest.TestCase):
    def test_segments_use_same_filing_and_restated_prior_year(self):
        original = captured()
        rows = (
            "Key financial performance measures of the segments including revenue, cost of revenue, and gross profit, are as follows:",
            "Three months ended September 30, Nine months ended September 30,", "2026 2025 2026 2025", "(in € millions)",
            "Premium", "Revenue 4,487 3,835 12,966 11,371", "Cost of revenue 2,938 2,561 8,461 7,584",
            "Gross profit 1,549 1,274 4,505 3,787",
            "Ad-Supported", "Revenue 482 437 1,313 1,284", "Cost of revenue 392 360 1,088 1,074", "Gross profit 90 77 225 210",
            "Consolidated", "Revenue 4,969 4,272 14,279 12,655", "Cost of revenue 3,330 2,921 9,549 8,658",
            "Gross profit 1,639 1,351 4,730 3,997", "Prior period amounts have been reclassified to conform to current period presentation.",
        )
        segment_html = "".join(f"<p>{escape(row)}</p>" for row in rows).encode()
        receipt = replace(original, body=original.body.replace(b"</body>", segment_html + b"</body>"))
        report = read_spotify_segment_mix(FILING, receipt, retrieved_at=NOW)
        self.assertEqual(report["periods"][0]["components"], {"premium": "4487000000", "ad_supported": "482000000"})
        self.assertEqual(report["periods"][1]["components"], {"premium": "3835000000", "ad_supported": "437000000"})
        for before, after in ((b"reclassified", b"unchanged"), (b"4,487", b"4,488"), (b"12,966", b"12,967")):
            with self.subTest(before=before), self.assertRaises(ValueError):
                read_spotify_segment_mix(FILING, replace(receipt, body=receipt.body.replace(before, after, 1)), retrieved_at=NOW)

    def test_uses_two_quarters_and_the_original_euro_statement(self):
        original = captured()
        metrics = spotify_interim_metrics([(FILING, original, NOW)])
        values = {metric["id"]: metric for metric in metrics}
        revenue = values["revenue"]
        self.assertEqual((revenue["unit"], revenue["accounting_basis"]), ("EUR", "IFRS"))
        self.assertEqual([point["value"] for point in revenue["points"]], ["4969000000", "4272000000"])
        self.assertEqual([point["period_start"] for point in revenue["points"]], ["2026-07-01", "2025-07-01"])
        self.assertEqual([point["value"] for point in values["diluted_eps"]["points"]], ["2.48", "3.28"])
        self.assertEqual({point["filing_url"] for point in revenue["points"]}, {original.final_url})
        self.assertTrue(all(point["source_retrieved_at"] == NOW and len(point["source_sha256"]) == 64 for point in revenue["points"]))

    def test_rejects_changed_basis_table_boundaries_scale_and_totals(self):
        original = captured()
        for old, new in ((b"IAS 34", b"IAS 99"), (b"of Euros", b"of Dollars"), (b"2026 2025 2026 2025", b"2025 2026 2026 2025"),
                         (b"Three months ended", b"Six months ended"), (b"4,969", b"4,968"), (b"14,279", b"14,278"),
                         (b"1,497", b"1,498"), (b"(72)", b"72"), (b"Diluted 6", b"Basic 6"), (b"<SEQUENCE>1", b"<SEQUENCE>2")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                read_spotify_interim(FILING, replace(original, body=original.body.replace(old, new, 1)), retrieved_at=NOW)
        with self.assertRaises(ValueError):
            read_spotify_interim(replace(FILING, cik="0000002488"), original, retrieved_at=NOW)
        with self.assertRaises(ValueError):
            read_spotify_interim(FILING, original, retrieved_at="2026-10-21T16:00:00Z")

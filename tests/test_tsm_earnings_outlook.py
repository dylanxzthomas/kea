from dataclasses import replace
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from backend.documents import FetchResponse
from backend.financial_history import FinancialHistoryUnavailable, OwnerFinancialHistory, _projection
from backend.tsm_earnings_outlook import TSM_EARNINGS_RELEASES, extract_tsm_earnings


SLOT = "tsm-earnings-2026-q3"
NOW = "2026-11-23T20:00:00Z"
RELEASE = TSM_EARNINGS_RELEASES[SLOT]


def authored_exhibit():
    header = f"<DOCUMENT>\n<TYPE>EX-99.1\n<SEQUENCE>2\n<FILENAME>{RELEASE.selection.filename}\n<DESCRIPTION>EX-99.1\n<TEXT>\n"
    text = """
    <p>TSMC (NYSE: TSM) announced earnings for the third quarter ended September 30, 2026.</p>
    <p>Figures are prepared under TIFRS on a consolidated basis.</p>
    <p>In US dollars, third quarter revenue was $15.28 billion.</p>
    <p>Gross margin for the quarter was 62.8%, operating margin was 48.2%, with more results below.</p>
    <p>In its current outlook, management expects the overall performance for fourth quarter 2026 to be as follows:</p>
    <p>Revenue is expected to be between US$16.3 billion and US$17.2 billion;</p>
    <p>Based on the exchange rate assumption of 1 US dollar to 30 NT dollars,</p>
    <p>Gross profit margin is expected to be between 61% and 64%;</p>
    <p>Operating profit margin is expected to be between 46.5% and 49%.</p>
    """
    return FetchResponse(200, (header + "<html><body>" + text + "</body></html>\n</TEXT>\n</DOCUMENT>\n").encode(),
                         RELEASE.source_url)


class TSMEarningsOutlookTests(unittest.TestCase):
    def test_actual_and_forward_values_keep_their_period_and_denominations(self):
        doc = authored_exhibit()
        result = extract_tsm_earnings(SLOT, doc, retrieved_at=NOW)
        self.assertEqual((result["currency"], result["accounting_basis"], result["period_end"]),
                         ("USD", "TIFRS", "2026-09-30"))
        self.assertEqual((result["revenue_billions"], result["gross_margin_percent"], result["operating_margin_percent"]),
                         ("15.28", "62.8", "48.2"))
        self.assertEqual(result["outlook"], {"fiscal_year": 2026, "fiscal_quarter": 4, "revenue_low_billions": "16.3",
                         "revenue_high_billions": "17.2", "gross_margin_low": "61", "gross_margin_high": "64",
                         "operating_margin_low": "46.5", "operating_margin_high": "49", "twd_per_usd": "30"})
        self.assertEqual(result["source_sha256"], sha256(doc.body).hexdigest())

    def test_fourth_quarter_outlook_crosses_into_the_next_year(self):
        slot = "tsm-earnings-2025-q4"
        release = TSM_EARNINGS_RELEASES[slot]
        body = (authored_exhibit().body
                .replace(RELEASE.selection.filename.encode(), release.selection.filename.encode())
                .replace(b"third quarter ended September 30, 2026", b"fourth quarter ended December 31, 2025")
                .replace(b"third quarter revenue", b"fourth quarter revenue")
                .replace(b"fourth quarter 2026 to be", b"first quarter 2026 to be"))
        response = FetchResponse(200, body, release.source_url)
        result = extract_tsm_earnings(slot, response, retrieved_at=NOW)
        self.assertEqual((result["fiscal_year"], result["fiscal_quarter"]), (2025, 4))
        self.assertEqual((result["outlook"]["fiscal_year"], result["outlook"]["fiscal_quarter"]), (2026, 1))
        with self.assertRaises(ValueError):
            extract_tsm_earnings(slot, replace(response, body=body.replace(b"first quarter 2026", b"first quarter 2025")),
                                 retrieved_at=NOW)

    def test_different_exhibit_period_currency_and_invalid_ranges_are_rejected(self):
        doc = authored_exhibit()
        for old, new in (
                (b"<SEQUENCE>2", b"<SEQUENCE>3"), (b"fourth quarter 2026", b"third quarter 2026"),
                (b"for the third quarter ended", b"for the second quarter ended"),
                (b"between US$16.3", b"between NT$16.3"), (b"between US$16.3", b"between US$19.3"),
                (b"46.5% and 49%", b"46.5% and 109%"), (b"TIFRS", b"US GAAP"),
                (b"</body>", b"<p>In US dollars, third quarter revenue was $10 billion.</p></body>")):
            with self.subTest(new=new), self.assertRaises(ValueError):
                extract_tsm_earnings(SLOT, replace(doc, body=doc.body.replace(old, new)), retrieved_at=NOW)
        with self.assertRaises(ValueError):
            extract_tsm_earnings(SLOT, replace(doc, final_url=doc.final_url + "?version=2"), retrieved_at=NOW)
        with self.assertRaises(ValueError):
            extract_tsm_earnings(SLOT, doc, retrieved_at="2026-09-30T00:00:00Z")

    def test_receipt_is_isolated_to_tsm_and_uses_its_original_hash(self):
        doc = authored_exhibit()
        with TemporaryDirectory() as directory:
            kwargs = dict(receipt_dir=Path(directory).resolve(), now=lambda: NOW)
            service = OwnerFinancialHistory(None, **kwargs)
            with self.assertRaises(FinancialHistoryUnavailable):
                service.import_tsm_earnings_release(SLOT, doc.body, source_url=doc.final_url,
                                                    retrieved_at=NOW, raw_sha256="0" * 64)
            report = service.import_tsm_earnings_release(SLOT, doc.body, source_url=doc.final_url,
                                                        retrieved_at=NOW, raw_sha256=sha256(doc.body).hexdigest())
            cold = OwnerFinancialHistory(None, **kwargs)
            # A retained exhibit is independently useful alongside an ordinary Company Facts response.
            self.assertEqual(cold._present("TSM", _projection("0001046179", None, None))["tsm_earnings_releases"], [report])
            self.assertNotIn("tsm_earnings_releases", cold._present("NVDA", _projection("0001045810", None, None)))

    def test_background_refresh_retries_only_missing_releases(self):
        doc = authored_exhibit()
        older_slots = ["tsm-earnings-2026-q2", "tsm-earnings-2026-q1", "tsm-earnings-2025-q4"]
        throttle = object()
        attempts = []

        def fetch(slot, documents):
            attempts.append(slot)
            if slot == SLOT:
                return doc, NOW
            raise ValueError("This earlier exhibit couldn't be read.")

        with TemporaryDirectory() as directory:
            service = OwnerFinancialHistory(SimpleNamespace(throttle=throttle), receipt_dir=Path(directory).resolve(), now=lambda: NOW)
            configured = SimpleNamespace(throttle=throttle)
            with patch("backend.financial_history.acquire_tsm_earnings", side_effect=fetch):
                service.prewarm_tsm_earnings(SimpleNamespace(throttle=object()))
                service.prewarm_tsm_earnings(configured)
                service.prewarm_tsm_earnings(configured)
            self.assertEqual(attempts, [SLOT, *older_slots, *older_slots])

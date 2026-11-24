from types import SimpleNamespace
from unittest import TestCase, mock

from backend.export_corporate_transactions import BUYER, TARGET, _agreement_ratio, _terms, export, export_insmed


TERMS = (
    "Transaction Details An all-stock transaction valued at an enterprise value of approximately $43.9 billion, "
    "based on CrowdStrike’s closing share price as of November 20, 2026. "
    "Each outstanding share of Zscaler common stock will be exchanged for 1.135 shares of CrowdStrike common stock, "
    "representing an implied value of approximately $260.41 per Zscaler share, based on CrowdStrike’s closing share price "
    "as of November 20, 2026. It is expected to close in the second half of CrowdStrike’s fiscal year 2028, "
    "subject to approval by Zscaler shareholders, receipt of required regulatory approvals, "
    "and satisfaction of other customary closing conditions. CrowdStrike Reports Fiscal Third Quarter"
)


class CorporateTransactionTests(TestCase):
    def test_exact_terms_with_wrapping(self):
        self.assertEqual(_terms(TERMS.replace("close in the", "close\n in the")), ("43.9", "1.135", "260.41"))
        ratio = _agreement_ratio("right to receive 1.135 fully paid and non-assessable shares of Class A common stock of Parent")
        self.assertEqual(ratio, "1.135")

    def test_ambiguous_or_missing_terms_are_rejected(self):
        for edited in (TERMS.replace("November 20", "November 19"), TERMS.replace("$43.9", "$0"),
                       TERMS.replace("regulatory approvals", "industry feedback"), TERMS + " " + TERMS):
            with self.subTest(edited=edited):
                with self.assertRaises(ValueError):
                    _terms(edited)

    @mock.patch("backend.export_corporate_transactions._read_original")
    def test_pair_needs_two_corroborating_originals(self, read):
        transport = SimpleNamespace()
        read.side_effect = [(('43.9', '1.135', '260.41'), {"symbol": "CRWD"}),
                            (('43.9', '1.135', '260.41'), {"symbol": "ZS"})]
        result = export(transport)
        self.assertEqual(result["buyer_shares_per_target_share"], "1.135")
        self.assertEqual(read.call_args_list, [mock.call(transport, BUYER), mock.call(transport, TARGET)])
        read.side_effect = [(('43.9', '1.135', '260.41'), {"symbol": "CRWD"}),
                            (('43.9', '1.153', '260.41'), {"symbol": "ZS"})]
        with self.assertRaises(ValueError):
            export(transport)

    @mock.patch("backend.export_corporate_transactions._read_original")
    def test_cash_offer_corroborates_amount_and_preserves_target_premium(self, read):
        from decimal import Decimal

        cash_equity = (Decimal("41.0"), Decimal("175"))
        read.side_effect = [((*cash_equity, None), {"symbol": "SNY"}),
                            ((*cash_equity, Decimal("46")), {"symbol": "INSM"})]
        result = export_insmed(SimpleNamespace())
        self.assertEqual(result["cash_per_target_share_usd"], "175")
        self.assertEqual(result["reported_target_premium_percent"], "46")
        self.assertNotIn("buyer_shares_per_target_share", result)
        read.side_effect = [((*cash_equity, None), {"symbol": "SNY"}),
                            ((Decimal("41"), Decimal("174"), Decimal("46")), {"symbol": "INSM"})]
        with self.assertRaises(ValueError):
            export_insmed(SimpleNamespace())

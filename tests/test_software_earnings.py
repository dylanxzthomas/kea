from datetime import date
from decimal import Decimal
from unittest import TestCase

from backend.earnings_headline import _AUTODESK, _WORKDAY, _software_headline


WORKDAY = """Workday, Inc.
Condensed Consolidated Statements of Operations
(in millions, except number of shares which are reflected in thousands and per share data)
(unaudited)
Three Months Ended October 31,\tNine Months Ended October 31,
2026\t2025\t2026\t2025
Revenues:
Subscription services\t$\t2,000\t$\t1,500\t$\t5,500\t$\t4,400
Professional services\t100\t100\t400\t300
Total revenues\t2,100\t1,600\t5,900\t4,700
Net income\t$\t225\t$\t200\t$\t700\t$\t650
Net income per share, diluted\t$\t1.00\t$\t0.80\t$\t3.11\t$\t2.60
Weighted-average shares used to compute net income per share, diluted\t225,000\t250,000\t225,000\t250,000
Workday, Inc.
Non-GAAP reconciliation
Net income per share, diluted\t$\t2.30\t$\t1.80\t$\t6.31\t$\t4.90"""

AUTODESK = """Autodesk, Inc.
Condensed Consolidated Statements of Operations
(In millions, except per share data)
Three Months Ended January 31,\tFiscal Year Ended January 31,
2026\t2025\t2026\t2025
(Unaudited)
Net revenue:
Subscription\t$\t1,700\t$\t1,400\t$\t6,500\t$\t5,300
Maintenance\t10\t20\t50\t60
Total subscription and maintenance revenue\t1,710\t1,420\t6,550\t5,360
Other\t90\t80\t350\t340
Total net revenue\t1,800\t1,500\t6,900\t5,700
Net income\t$\t300\t$\t220\t$\t800\t$\t660
Diluted net income per share\t$\t1.50\t$\t1.10\t$\t4.00\t$\t3.30
Weighted average shares used in computing diluted net income per share\t200\t200\t200\t200
Autodesk, Inc."""


class SoftwareEarningsTests(TestCase):
    def test_workday_reads_only_standalone_quarters_and_retains_reported_units(self):
        _, current, prior, currency, eps = _software_headline(WORKDAY, _WORKDAY)
        self.assertEqual((current.period_end, current.amount, prior.period_end, prior.amount),
                         (date(2026, 10, 31), Decimal(2100), date(2025, 10, 31), Decimal(1600)))
        self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("1.00"), Decimal("0.80")))
        self.assertIsNone(currency)

    def test_autodesk_q4_uses_all_reported_revenue_components(self):
        _, current, prior, _, eps = _software_headline(AUTODESK, _AUTODESK)
        self.assertEqual((current.period_end, current.amount, prior.amount), (date(2026, 1, 31), Decimal(1800), Decimal(1500)))
        self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("1.50"), Decimal("1.10")))

    def test_ambiguous_period_or_inconsistent_total_is_withheld(self):
        for source in (WORKDAY.replace("Three Months Ended", "Nine Months Ended", 1),
                       WORKDAY.replace("2,100", "5,900", 1),
                       WORKDAY + "\n" + WORKDAY):
            with self.assertRaises(ValueError):
                _software_headline(source, _WORKDAY)

    def test_unreconciled_diluted_eps_preserves_verified_revenue(self):
        result = _software_headline(WORKDAY.replace("1.00", "2.30", 1), _WORKDAY)
        self.assertEqual(result[1].amount, Decimal(2100))
        self.assertIsNone(result[-1])

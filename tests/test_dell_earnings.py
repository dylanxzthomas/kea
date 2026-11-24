from datetime import date
from decimal import Decimal
from unittest import TestCase

from backend.earnings_headline import _dell_headline


INCOME_STATEMENT = "\n".join((
    "DELL TECHNOLOGIES INC.",
    "Condensed Consolidated Statements of Income and Related Financial Highlights",
    "(in millions, except per share amounts and percentages; unaudited)",
    "Three Months Ended\tSix Months Ended",
    "July 31, 2026\tAugust 1, 2025\tChange\tJuly 31, 2026\tAugust 1, 2025\tChange",
    "Net revenue:",
    "Products\t$\t41,112\t$\t23,935\t72%\t$\t79,217\t$\t41,534\t91%",
    "Services\t5,859\t5,841\t—%\t11,596\t11,620\t—%",
    "Total net revenue\t46,971\t29,776\t58%\t90,813\t53,154\t71%",
    "Cost of net revenue:",
    "Total cost of revenue\t37,141\t24,329\t53%\t73,201\t42,770\t71%",
    "Gross margin\t9,830\t5,447\t80%\t17,612\t10,384\t70%",
    "Operating expenses:",
    "Net income\t$\t4,133\t$\t1,164\t255%\t$\t7,571\t$\t2,129\t256%",
    "Earnings per share:",
    "Diluted\t$\t6.34\t$\t1.70\t273%\t$\t11.58\t$\t3.07\t277%",
    "Weighted average shares:",
    "Diluted\t652\t686\t(5)%\t654\t694\t(6)%",
    "Percentage of Total Net Revenue:",
))


class DellEarningsTests(TestCase):
    def test_quarter_figures_are_not_the_six_month_totals(self):
        label, current, previous, currency, eps = _dell_headline(INCOME_STATEMENT)
        self.assertEqual((label, currency), ("Three Months Ended", "USD"))
        self.assertEqual((current.period_end, current.amount), (date(2026, 7, 31), Decimal(46_971)))
        self.assertEqual((previous.period_end, previous.amount), (date(2025, 8, 1), Decimal(29_776)))
        self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("6.34"), Decimal("1.70")))

    def test_incomplete_or_wrong_report_is_rejected(self):
        for edit in (INCOME_STATEMENT.replace("Three Months Ended", "Six Months Ended", 1),
                     INCOME_STATEMENT.replace("46,971", "90,813", 1),
                     INCOME_STATEMENT.replace("Change", "Total", 1),
                     INCOME_STATEMENT.replace("37,141", "38,141", 1),
                     INCOME_STATEMENT + "\n" + INCOME_STATEMENT):
            with self.subTest(edit=edit):
                with self.assertRaises(ValueError):
                    _dell_headline(edit)

    def test_different_eps_basis_cannot_replace_gaap(self):
        result = _dell_headline(INCOME_STATEMENT.replace("6.34", "7.04", 1))
        self.assertEqual(result[1].amount, Decimal(46_971))
        self.assertIsNone(result[-1])

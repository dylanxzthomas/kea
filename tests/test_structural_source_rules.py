"""Authored source-layout rules only; no actual issuer bodies or receipts."""
from dataclasses import replace
import unittest

from backend.source_planner import PassageRule, SelectionRule, plan_passages
from tests.test_curated_results_rule import TABLE, authored_rule, authored_snapshot


def structural_rule():
    return SelectionRule('authored-results-layout-v1', 'index_bound_ex99_1', ('8-K',), (
        replace(authored_rule().passages[0], period_literals=('Three Months Ended', 'Nine Months Ended')),
        PassageRule('current_context', 'Outlook', 'Highlights', ('outlook for the', 'fiscal'),
                    ('billion',), ('Revenue is expected', 'GAAP and non-GAAP gross margins')),
    ))


FUTURE_OUTLOOK = ('Outlook\nAuthored Company outlook for the first quarter of fiscal 2042.\n'
                  'Revenue is expected to be 0.4 billion, plus or minus 6%.\n'
                  'GAAP and non-GAAP gross margins are expected to differ during an invented transition.\n'
                  'The outlook excludes a hypothetical new territory. No additional week is assumed.\n')
FUTURE_TABLE = TABLE.replace('2040\t\t2039\t\t2040\t\t2039', '2041\t\t2040\t\t2041\t\t2040')
FUTURE_TEXT = FUTURE_OUTLOOK + 'Highlights\nUnselected notes.\n' + FUTURE_TABLE + 'CONDENSED CONSOLIDATED BALANCE SHEETS\n'


def statement_rule(*, allow_footer=False):
    return SelectionRule('authored-full-statement-v1', 'index_bound_ex99_1', ('8-K',), (
        PassageRule('current', 'Statements of Operations', 'Statements of Comprehensive Loss',
                    ('Year Ended December 31,', 'Nine Months Ended\nSeptember 30,'),
                    ('In millions, except per share data',),
                    ('(unaudited)', 'Revenue', 'Operating loss', 'Net loss'),
                    forbidden_literals=() if allow_footer else ('Table of Contents', 'TABLE OF CONTENTS')),
    ))


STATEMENT = ('Statements of Operations\nIn millions, except per share data\n'
             'Year Ended December 31,\nNine Months Ended\nSeptember 30,\n'
             '2040 2041 2042 2041 2042\n(unaudited)\nRevenue 12 24 48 18 36\n'
             'Operating loss (9) (8) (7) (6) (5)\nFair value loss (1) (2) (3) (4) (5)\n'
             'Net loss (10) (10) (10) (10) (10)\nInvented company only, not investment data.\n'
             'F-88\nTable of Contents\nAuthored Company\n')
STATEMENT_END = 'Statements of Comprehensive Loss\n'


class StructuralSourceRuleTests(unittest.TestCase):
    def test_structural_rule_retains_changed_periods_and_all_new_outlook_qualifiers(self):
        result = plan_passages(authored_snapshot(FUTURE_TEXT), structural_rule())
        self.assertEqual(result.status, 'ready', result.reason)
        self.assertEqual([p.text for p in result.passages], [FUTURE_TABLE, FUTURE_OUTLOOK])
        self.assertEqual(plan_passages(authored_snapshot(FUTURE_TEXT), authored_rule()).reason_code, 'missing_context')
        self.assertEqual(structural_rule().passages[1].unit_literals, ('billion',))

    def test_structural_markers_do_not_validate_year_rows_or_external_qualifiers(self):
        # This explicitly records the weaker rule's limit, not typed metric eligibility.
        text = FUTURE_TEXT.replace('2041\t\t2040\t\t2041\t\t2040\n', '')
        text += 'A qualifier outside the selected Outlook is not included.\n'
        result = plan_passages(authored_snapshot(text), structural_rule())
        self.assertEqual(result.status, 'ready')
        self.assertNotIn('A qualifier outside', result.passages[1].text)
        self.assertTrue(any('do not verify column alignment' in line for line in result.limitations))

    def test_structural_rule_still_refuses_missing_positive_marker_and_duplicate_sections(self):
        missing = FUTURE_TEXT.replace('GAAP and non-GAAP gross margins', 'A different disclosure')
        self.assertEqual(plan_passages(authored_snapshot(missing), structural_rule()).reason_code, 'missing_context')
        self.assertEqual(plan_passages(authored_snapshot(FUTURE_TEXT * 2), structural_rule()).reason_code, 'ambiguous_anchor')

    def test_explicit_footer_exception_keeps_whole_statement_bytes_and_skips_short_index_entry(self):
        text = 'Statements of Operations\n' + STATEMENT_END + STATEMENT + STATEMENT_END
        self.assertEqual(plan_passages(authored_snapshot(text), statement_rule()).reason_code, 'forbidden_context')
        result = plan_passages(authored_snapshot(text), statement_rule(allow_footer=True))
        self.assertEqual(result.status, 'ready', result.reason)
        self.assertEqual(result.passages[0].text.encode(), STATEMENT.encode())
        self.assertIn('Table of Contents', result.passages[0].text)

    def test_footer_exception_keeps_heading_ambiguity_and_positive_witness_guards(self):
        rule = statement_rule(allow_footer=True)
        for text in (STATEMENT.replace('Net loss', 'Missing row') + STATEMENT_END,
                     'Inline ' + STATEMENT + STATEMENT_END):
            self.assertNotEqual(plan_passages(authored_snapshot(text), rule).status, 'ready')
        self.assertEqual(plan_passages(authored_snapshot((STATEMENT + STATEMENT_END) * 2), rule).reason_code, 'ambiguous_anchor')

    def test_footer_exception_is_rule_local_and_does_not_disable_outlook_exclusion(self):
        text = FUTURE_TEXT.replace('Highlights\n', 'Table of Contents\nHighlights\n')
        self.assertEqual(plan_passages(authored_snapshot(text), structural_rule()).reason_code, 'forbidden_context')

    def test_selected_operating_section_retains_full_rows_and_excludes_net_income(self):
        start, end = 'Operating Statement', 'NON-OPERATING INCOME AND EXPENSES'
        body = (start + '\nIn thousands of authored currency\nQuarter ended September 30\n'
                'Nine months ended September 30\n2042 2041 2042 2041\nAmount % Amount % Amount % Amount %\n'
                'Revenue 100 100 80 100 280 100 220 100\nCost 40 40 35 44 120 43 100 45\n'
                'Gross profit 60 60 45 56 160 57 120 55\nOperating expenses 20 20 18 23 60 21 50 23\n'
                'Other operating income 1 1 0 0 2 1 0 0\nOperating income 41 41 27 34 102 36 70 32\n')
        passage = PassageRule('current', start, end,
                              ('Quarter ended September 30', 'Nine months ended September 30'),
                              ('In thousands of authored currency',), ('Revenue', 'Cost', 'Gross profit', 'Operating income'))
        rule = SelectionRule('authored-operating-subsection-v1', 'index_bound_ex99_1', ('8-K',), (passage,))
        result = plan_passages(authored_snapshot(body + end + '\nNon-operating items\nNet income 32 20 82 52\n'), rule)
        self.assertEqual(result.status, 'ready', result.reason)
        self.assertEqual(result.passages[0].text, body)
        self.assertNotIn('Net income', result.passages[0].text)


if __name__ == '__main__':
    unittest.main()

"""Authored quarterly-release shape regression, not NVIDIA/TSM/Anthropic data.

Only generic headings/units and invented2040/2041 context/figures. No actual SEC
body, real index receipt, model, network, rights grant or provider is involved.
"""
from dataclasses import replace
from hashlib import sha256
import json
from pathlib import Path
import unittest

from backend.source_documents import FilingIdentity, ExhibitSelection, IndexedDocument, SourceDocumentError
from backend.source_planner import NormalizedSourceSnapshot, PassageRule, SelectionRule, SourcePlanningError, plan_passages, PARSER_VERSION

RULE_PATH = Path(__file__).parent / 'fixtures/source_planner/authored_quarterly_results_rule.json'


def authored_rule():
    raw = json.loads(RULE_PATH.read_text())
    passages = []
    for item in raw['passages']:
        item = dict(item)
        for name in ('period_literals', 'unit_literals', 'required_literals'):
            item[name] = tuple(item[name])
        passages.append(PassageRule(**item))
    return SelectionRule(raw['rule_id'], raw['document_scope'], tuple(raw['forms']), tuple(passages))


TABLE = ('CONDENSED CONSOLIDATED STATEMENTS OF INCOME\n'
         '(In millions, except per share data)\n(Unaudited)\n'
         'Three Months Ended\t\tNine Months Ended\n'
         'October 28,\t\tOctober 29,\t\tOctober 28,\t\tOctober 29,\n'
         '2040\t\t2039\t\t2040\t\t2039\n'
         'Revenue\t$\t180\t\t$\t120\t\t$\t450\t\t$\t300\n'
         'Operating income\t60\t\t40\t\t150\t\t100\n'
         'Other income\t2\t\t1\t\t6\t\t3\n'
         'Net income\t52\t\t33\t\t132\t\t84\n'
         'Authored Company only; these are invented figures for an offline test.\n')
OUTLOOK = ('Outlook\n'
           'Authored Company outlook for the fourth quarter of fiscal 2041, which includes an additional week:\n'
           'Revenue may be $0.3 billion, plus or minus 4%. The company is not assuming any compute revenue from the authored region.\n'
           'For the full year fiscal 2041, the authored tax rate may be 15%, excluding any discrete items and material changes to Authored Company\'s tax environment.\n')
TEXT = ('🧾 Authored fixture only. A non-heading Outlook reference must not select a passage.\n'
        + OUTLOOK + 'Highlights\nAuthored unselected highlights.\n'
        + TABLE + 'CONDENSED CONSOLIDATED BALANCE SHEETS\nAuthored unselected balance sheet.\n')


def authored_snapshot(text=TEXT, form='8-K'):
    filing = FilingIdentity('0000000001', '0000000002-40-999991', form, 'authored-cover.htm', '2040-11-18T12:00:00Z')
    selection = ExhibitSelection('authored-release.htm', 2)
    indexed = IndexedDocument(filing, selection, filing.document_url(selection.filename), filing.index_url,
                              'c'*64, '2040-11-18T13:00:00Z', 1234)
    return NormalizedSourceSnapshot(filing, indexed.source_url, '2040-11-18T14:00:00Z', 'a'*64,
                                    sha256(text.encode()).hexdigest(), PARSER_VERSION, text, indexed)


class CuratedResultsRuleTests(unittest.TestCase):
    def test_complete_table_and_outlook_ready_with_true_offsets_and_no_concatenation(self):
        snapshot = authored_snapshot(); result = plan_passages(snapshot, authored_rule())
        self.assertEqual(result.status, 'ready', result.reason)
        current, context = result.passages
        self.assertEqual(current.text, TABLE)
        self.assertEqual(context.text, OUTLOOK)
        self.assertLess(context.start_character, current.start_character)  # role order is not source order
        self.assertLessEqual(sum(len(p.text) for p in result.passages), 6000)
        for passage in result.passages:
            self.assertLessEqual(len(passage.text), 2000)
            self.assertEqual(passage.text, snapshot.text[passage.start_character:passage.end_character])
            for witness in passage.witnesses:
                self.assertEqual(snapshot.text[witness.start_character:witness.end_character], witness.literal)
        self.assertNotIn('financial_context', result.__dict__)
        self.assertTrue(any('No normalized facts' in line for line in result.limitations))

    def test_ordered_period_rows_are_required_not_just_any_pair_of_years(self):
        for old, new in [('2040\t\t2039\t\t2040\t\t2039', '2039\t\t2040\t\t2039\t\t2040'),
                         ('October 28,\t\tOctober 29,\t\tOctober 28,\t\tOctober 29,', 'October 29,\t\tOctober 28,\t\tOctober 29,\t\tOctober 28,'),
                         ('Three Months Ended\t\tNine Months Ended', 'Nine Months Ended\t\tThree Months Ended')]:
            result = plan_passages(authored_snapshot(TEXT.replace(old, new)), authored_rule())
            self.assertEqual(result.reason_code, 'missing_context'); self.assertEqual(result.passages, ())

    def test_every_caveat_is_inside_whole_outlook_or_whole_plan_refuses(self):
        for literal in authored_rule().passages[1].required_literals:
            text = TEXT.replace(literal, 'Removed authored qualifier') + '\n' + literal + '\n'
            result = plan_passages(authored_snapshot(text), authored_rule())
            self.assertEqual(result.reason_code, 'missing_context'); self.assertEqual(result.passages, ())
        for literal in ('(Unaudited)', '(In millions, except per share data)'):
            result = plan_passages(authored_snapshot(TEXT.replace(literal, 'Removed marker')), authored_rule())
            self.assertEqual(result.reason_code, 'missing_context'); self.assertEqual(result.passages, ())

    def test_no_first_or_last_selection_when_two_complete_releases_qualify(self):
        result = plan_passages(authored_snapshot(TEXT + '\n' + TEXT), authored_rule())
        self.assertEqual(result.reason_code, 'ambiguous_anchor'); self.assertEqual(result.passages, ())

    def test_small_continuation_cannot_replace_oversized_complete_statement(self):
        end = 'CONDENSED CONSOLIDATED BALANCE SHEETS\n'
        start = 'CONDENSED CONSOLIDATED STATEMENTS OF INCOME\n'
        continuation = start + '(In millions, except per share data)\n(Unaudited)\n' + '\n'.join(authored_rule().passages[0].period_literals) + '\nNet income attributable to authored holders\n' + 'Authored continuation only. '*8 + '\n'
        oversized = TABLE + 'Authored complete table data. '*100 + '\n' + continuation + end
        text = OUTLOOK + 'Highlights\n' + oversized
        result = plan_passages(authored_snapshot(text), authored_rule())
        self.assertNotEqual(result.status, 'ready'); self.assertEqual(result.passages, ())

    def test_pagination_marker_is_conservatively_refused_not_silently_stripped(self):
        text = TEXT.replace(TABLE, TABLE + 'Table of Contents\n')
        result = plan_passages(authored_snapshot(text), authored_rule())
        self.assertEqual(result.reason_code, 'forbidden_context'); self.assertEqual(result.passages, ())

    def test_scope_and_index_parent_guards_remain_unchanged(self):
        result = plan_passages(authored_snapshot(form='6-K'), authored_rule())
        self.assertEqual(result.reason_code, 'unsupported_scope'); self.assertEqual(result.passages, ())
        with self.assertRaises(SourcePlanningError): replace(authored_rule(), forms=('424B4',))
        with self.assertRaises(SourceDocumentError): authored_snapshot(form='424B4')
        source = authored_snapshot()
        primary = replace(source, source_url=source.filing.document_url(source.filing.primary_filename), indexed_document=None)
        self.assertEqual(plan_passages(primary, authored_rule()).reason_code, 'unsupported_scope')
        with self.assertRaises(SourcePlanningError): replace(source, source_url=source.filing.document_url('unbound.htm'))
        with self.assertRaises(SourcePlanningError): replace(source, retrieved_at='2040-11-18T12:30:00Z')


if __name__ == '__main__': unittest.main()

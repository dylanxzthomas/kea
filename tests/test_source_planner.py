"""Pure source-only planner fixtures; no actual issuer/source/model coverage."""
from dataclasses import FrozenInstanceError, replace
from hashlib import sha256
import json
import subprocess
import sys
import unittest

from backend import source_planner as planner
from backend.source_documents import FilingIdentity, ExhibitSelection, IndexedDocument


FILING=FilingIdentity('0000000001','0000000002-26-999991','10-Q','authored.htm','2026-11-19T12:00:00Z')
START='CONSOLIDATED INCOME STATEMENTS'
END='NEXT SECTION'
PERIOD='Three months ended September 30, 2026'
UNIT='USD millions'
CONTENT='Revenue'
BODY=f'{PERIOD}\n{UNIT}\nRevenue 120\nOperating income 40\n'+'Authored body only. '*15+'\n'
TEXT=START+'\n'+BODY+END+'\n'


def snapshot(text=TEXT,**changes):
    values=dict(filing=FILING,source_url=FILING.document_url(FILING.primary_filename),retrieved_at='2026-11-20T00:00:00Z',
                raw_sha256='a'*64,normalized_sha256=sha256(text.encode()).hexdigest(),parser_version=planner.PARSER_VERSION,text=text)
    values.update(changes)
    return planner.NormalizedSourceSnapshot(**values)


def passage(**changes):
    values=dict(role='current',start_heading=START,end_heading=END,period_literals=(PERIOD,),unit_literals=(UNIT,),required_literals=(CONTENT,))
    values.update(changes)
    return planner.PassageRule(**values)


def rule(*passages,**changes):
    values=dict(rule_id='authored-income-v1',document_scope='primary',forms=('10-Q','10-K'),passages=passages or (passage(),))
    values.update(changes)
    return planner.SelectionRule(**values)


class PureSourcePlannerTests(unittest.TestCase):
    def test_exact_complete_window_witnesses_hashes_and_frozen_receipts(self):
        source=snapshot();result=planner.plan_passages(source,rule())
        self.assertEqual(result.status,'ready');self.assertIsNone(result.reason)
        self.assertEqual(len(result.passages),1)
        chosen=result.passages[0]
        self.assertEqual(chosen.text,source.text[chosen.start_character:chosen.end_character])
        self.assertEqual(chosen.start_character,0);self.assertEqual(chosen.end_character,TEXT.index(END))
        self.assertEqual(chosen.window.maximum_characters,len(chosen.text))
        self.assertEqual(result.source.raw_sha256,source.raw_sha256)
        self.assertEqual(result.source.normalized_sha256,source.normalized_sha256)
        self.assertEqual(result.source.normalized_characters,len(source.text))
        self.assertEqual([w.kind for w in chosen.witnesses],['period','unit','content'])
        for witness in chosen.witnesses:
            self.assertEqual(source.text[witness.start_character:witness.end_character],witness.literal)
            self.assertTrue(chosen.start_character<=witness.start_character<witness.end_character<=chosen.end_character)
        with self.assertRaises(FrozenInstanceError):chosen.start_character=12
        with self.assertRaises(FrozenInstanceError):result.source.retrieved_at='different'
        self.assertFalse(hasattr(result,'financial_context'));self.assertFalse(hasattr(result,'model_use'))
        self.assertTrue(any('No normalized facts' in note for note in result.limitations))

    def test_unicode_offsets_and_late_heading_preserve_every_original_codepoint(self):
        prefix='🧾 e\u0301 汉字\n'+'unselected authored context\n'*500
        source=snapshot(prefix+TEXT)
        result=planner.plan_passages(source,rule())
        self.assertEqual(result.status,'ready')
        self.assertEqual(result.passages[0].start_character,len(prefix))
        self.assertEqual(result.passages[0].text,TEXT[:TEXT.index(END)])
        self.assertEqual(source.text,prefix+TEXT)

    def test_toc_entry_never_absorbs_later_real_section_to_collect_witnesses(self):
        toc=START+'\nPage 12\n'+END+'\n'
        source=snapshot(toc+'\n'+TEXT)
        result=planner.plan_passages(source,rule())
        self.assertEqual(result.status,'ready',result.reason)
        self.assertEqual(result.passages[0].start_character,len(toc+'\n'))
        self.assertNotIn('Page 12',result.passages[0].text)

    def test_two_qualifying_sections_are_ambiguous_not_first_last_or_longest(self):
        result=planner.plan_passages(snapshot(TEXT+'\n'+TEXT),rule())
        self.assertEqual(result.status,'needs_source_selection')
        self.assertEqual(result.reason_code,'ambiguous_anchor')
        self.assertEqual(result.passages,());self.assertIsNone(result.selection_id)

    def test_more_than_five_start_or_end_matches_blocks_without_guessing(self):
        for text in (TEXT*6, (END+'\n')*6+TEXT):
            result=planner.plan_passages(snapshot(text),rule())
            self.assertEqual(result.reason_code,'too_many_anchor_matches');self.assertEqual(result.passages,())

    def test_known_closing_headings_accept_both_layouts_without_skipping_boundaries(self):
        other = 'YEAR END PER SHARE DATA'
        alternate = rule(passage(end_heading=(END, other)))
        for ending in (END, other):
            text = TEXT.replace(END, ending)
            result = planner.plan_passages(snapshot(text), alternate)
            self.assertEqual(result.status, 'ready')
            self.assertEqual(result.passages[0].text, text[:text.index(ending)])
        with_both = TEXT + other + '\n'
        selected = planner.plan_passages(snapshot(with_both), alternate)
        self.assertEqual(selected.passages[0].end_character, with_both.index(END))
        too_many = (END + '\n') * 3 + (other + '\n') * 3 + TEXT
        self.assertEqual(planner.plan_passages(snapshot(too_many), alternate).reason_code, 'too_many_anchor_matches')
        for endings in ((END, END), (START, other), (), [END, other]):
            with self.assertRaises(planner.SourcePlanningError):
                passage(end_heading=endings)

    def test_no_match_or_case_or_unicode_normalization_never_falls_back_to_prefix(self):
        for chosen in (passage(start_heading='Absent literal heading'),passage(start_heading=START.lower())):
            result=planner.plan_passages(snapshot(),rule(chosen))
            self.assertEqual(result.reason_code,'missing_anchor');self.assertEqual(result.passages,())
        source=snapshot(TEXT.replace(START,'Café INCOME'))
        result=planner.plan_passages(source,rule(passage(start_heading='Cafe\u0301 INCOME')))
        self.assertEqual(result.reason_code,'missing_anchor')

    def test_period_unit_content_witnesses_must_be_inside_complete_selected_passage(self):
        for missing in (PERIOD,UNIT,CONTENT):
            text=TEXT.replace(missing,'Absent marker')+'\n'+missing+'\n'
            result=planner.plan_passages(snapshot(text),rule())
            self.assertEqual(result.reason_code,'missing_context');self.assertEqual(result.passages,())

    def test_explicit_toc_exclusion_and_line_heading_boundaries(self):
        forbidden=TEXT.replace(BODY,'TABLE OF CONTENTS\n'+BODY)
        self.assertEqual(planner.plan_passages(snapshot(forbidden),rule()).reason_code,'forbidden_context')
        for text in ('not a line heading '+TEXT,TEXT.replace(START,START+' dot leaders .... 12'),TEXT.replace(END,'not a line '+END)):
            self.assertEqual(planner.plan_passages(snapshot(text),rule()).reason_code,'invalid_range')

    def test_complete_window_bounds_do_not_truncate_qualifiers_or_take_short_prefix(self):
        for text in (START+'\n'+PERIOD+' '+UNIT+' Revenue\n'+END+'\n',START+'\n'+BODY+'x'*2000+'\n'+END+'\n'):
            result=planner.plan_passages(snapshot(text),rule())
            self.assertEqual(result.reason_code,'invalid_range');self.assertEqual(result.passages,())

    def test_three_roles_six_thousand_exact_cap_and_source_order_unchanged(self):
        blocks=[];passages=[]
        for index,role in enumerate(('current','current_context','supporting_context')):
            start,end=f'START {index}',f'END {index}'
            prefix=start+'\n'+PERIOD+'\n'+UNIT+'\nRevenue\n'
            body=prefix+'x'*(1999-len(prefix))+'\n'
            self.assertEqual(len(body),2000)
            blocks.append(body+end+'\n')
            passages.append(passage(role=role,start_heading=start,end_heading=end))
        source=snapshot(''.join(blocks));result=planner.plan_passages(source,rule(*passages))
        self.assertEqual(result.status,'ready',result.reason)
        self.assertEqual(sum(len(p.text) for p in result.passages),6000)
        self.assertEqual(tuple(p.role for p in result.passages),('current','current_context','supporting_context'))
        self.assertEqual(len({result.source.raw_sha256,result.source.normalized_sha256}),2)
        for p in result.passages:self.assertEqual(source.text[p.start_character:p.end_character],p.text)

    def test_overlapping_roles_fail_whole_plan_but_adjacent_sections_are_allowed(self):
        result=planner.plan_passages(snapshot(),rule(passage(),passage(role='current_context')))
        self.assertEqual(result.reason_code,'overlapping_ranges');self.assertEqual(result.passages,())
        first=TEXT[:TEXT.index(END)]
        source=snapshot(first+END+'\n'+BODY+'LAST SECTION\n')
        result=planner.plan_passages(source,rule(passage(),passage(role='current_context',start_heading=END,end_heading='LAST SECTION')))
        self.assertEqual(result.status,'ready',result.reason)
        self.assertEqual(result.passages[0].end_character,result.passages[1].start_character)

    def test_later_role_failure_returns_no_partial_primary(self):
        result=planner.plan_passages(snapshot(),rule(passage(),passage(role='current_context',start_heading='Missing context')))
        self.assertEqual(result.reason_code,'missing_anchor');self.assertEqual(result.passages,())

    def test_snapshot_identity_changes_but_retrieval_clock_does_not_change_selection_id(self):
        first=planner.plan_passages(snapshot(),rule())
        later=planner.plan_passages(snapshot(retrieved_at='2026-11-20T01:00:00Z'),rule())
        self.assertEqual(first.selection_id,later.selection_id)
        self.assertNotEqual(first.source.retrieved_at,later.source.retrieved_at)
        changed=planner.plan_passages(snapshot(raw_sha256='b'*64),rule())
        self.assertNotEqual(first.selection_id,changed.selection_id)
        changed=planner.plan_passages(snapshot(TEXT.replace('120','121')),rule())
        self.assertNotEqual(first.selection_id,changed.selection_id)
        changed=planner.plan_passages(snapshot(),rule(rule_id='different-explicit-revision'))
        self.assertNotEqual(first.selection_id,changed.selection_id)

    def test_eight_k_requires_exact_index_bound_ex991_no_arbitrary_exhibit_url(self):
        filing=replace(FILING,form='8-K')
        selected=ExhibitSelection('authored-results.htm',2)
        bound=IndexedDocument(filing,selected,filing.document_url(selected.filename),filing.index_url,'c'*64,'2026-11-19T13:00:00Z',1234)
        primary=snapshot(filing=filing)
        exhibit=snapshot(filing=filing,source_url=bound.source_url,indexed_document=bound)
        selected_rule=rule(document_scope='index_bound_ex99_1',forms=('8-K',))
        self.assertEqual(planner.plan_passages(primary,selected_rule).reason_code,'unsupported_scope')
        self.assertEqual(planner.plan_passages(exhibit,rule()).reason_code,'unsupported_scope')
        result=planner.plan_passages(exhibit,selected_rule)
        self.assertEqual(result.status,'ready')
        self.assertEqual(result.source.indexed_document,bound)
        later=replace(bound,index_retrieved_at='2026-11-19T14:00:00Z')
        later_result=planner.plan_passages(snapshot(filing=filing,source_url=bound.source_url,indexed_document=later),selected_rule)
        self.assertEqual(result.selection_id,later_result.selection_id)
        self.assertNotEqual(result.source.indexed_document.index_retrieved_at,later_result.source.indexed_document.index_retrieved_at)
        for changes in ({'source_url':FILING.document_url('other.htm')},{'retrieved_at':'2026-11-19T12:00:00Z'}):
            with self.assertRaises(planner.SourcePlanningError):snapshot(**(dict(filing=filing,source_url=bound.source_url,indexed_document=bound)|changes))

    def test_untrusted_or_malformed_snapshot_receipts_rejected_before_selection(self):
        for changes in ({'normalized_sha256':'b'*64},{'raw_sha256':'bad'},{'parser_version':'other-parser'},
                        {'retrieved_at':'2026-11-18T00:00:00Z'},{'retrieved_at':'not-a-time'},
                        {'source_url':'https://arbitrary.invalid/source.htm'},{'filing':None},{'text':'\ud800'}):
            with self.subTest(changes=list(changes)),self.assertRaises((planner.SourcePlanningError,UnicodeError)):snapshot(**changes)
        with self.assertRaises(planner.SourcePlanningError):snapshot('x'*(planner.MAX_NORMALIZED_CHARACTERS+1))
        with self.assertRaises(planner.SourcePlanningError):replace(snapshot(),text='\ud800')

    def test_closed_bounded_server_rules_cannot_enable_other_forms_or_widen_windows(self):
        for changes in ({'minimum_characters':True},{'maximum_characters':2001},{'minimum_characters':199},
                        {'period_literals':()},{'unit_literals':()},{'required_literals':[]},{'start_heading':'x'},
                        {'start_heading':END},{'period_literals':(['bad'],)},{'forbidden_literals':('x'*201,)}):
            with self.subTest(changes=changes),self.assertRaises(planner.SourcePlanningError):passage(**changes)
        for factory in (lambda:rule(forms=('6-K',)),lambda:rule(document_scope='arbitrary_url'),
                        lambda:rule(passage(role='supporting_context')),lambda:rule(passage(),passage()),
                        lambda:rule(*(passage(role='current') for _ in range(4)))):
            with self.assertRaises(planner.SourcePlanningError):factory()

    def test_module_and_pure_plan_have_no_environment_client_file_or_provider_capability(self):
        script="""import os
class NoEnvironment:
 def get(self,*a,**k): raise AssertionError('environment access')
 def __getitem__(self,key): raise AssertionError('environment access')
os.environ=NoEnvironment()
from backend.source_planner import *
assert 'DocumentClient' not in globals()
assert 'OpenAIResearchProvider' not in globals()
print('pure import: no environment or client construction')
"""
        result=subprocess.run([sys.executable,'-c',script],capture_output=True,text=True,timeout=10)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn('pure import',result.stdout)


if __name__=='__main__':unittest.main()

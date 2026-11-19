"""Synthetic official-index-shaped inputs only; no SEC/model/app data access."""
from dataclasses import replace
from hashlib import sha256
from unittest import TestCase

from backend.source_documents import (
    DocumentWindow, ExhibitSelection, FilingIdentity, MAX_INDEX_BYTES,
    SourceDocumentError, bind_exhibit, validate_current_windows,
)


FILING = FilingIdentity('0001046179', '0001046179-26-000801', '6-K',
                        'synthetic-cover.htm', '2026-11-13T11:02:30Z')
SELECTION = ExhibitSelection('synthetic-statements.htm', 2)
RETRIEVED = '2026-11-19T20:00:00Z'


def row(sequence, filename, kind, *, href=None, size=1234, extra=''):
    href = FILING.archive_path + filename if href is None else href
    return f'<tr><td>{sequence}</td><td>Synthetic fixture</td><td><a href="{href}">{filename}</a>{extra}</td><td>{kind}</td><td>{size}</td></tr>'


def index(*, rows=None, cik=FILING.cik, accession=FILING.accession, summary='Document Format Files'):
    if rows is None:
        rows = row(1, FILING.primary_filename, FILING.form) + row(2, SELECTION.filename, SELECTION.document_type) + row(3, 'fixture.jpg', 'GRAPHIC')
    html = f'''<!DOCTYPE html><html><head><title>Filing Detail — synthetic</title></head><body>
    <div>SEC Accession No. <span>{accession}</span></div><div>Fixture issuer CIK: <a>{cik}</a></div>
    <table summary="{summary}"><tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>{rows}</table>
    </body></html>'''
    return html.encode('utf-8')


def bind(body=None, **kwargs):
    return bind_exhibit(index() if body is None else body, index_url=kwargs.pop('index_url', FILING.index_url),
                        retrieved_at=kwargs.pop('retrieved_at', RETRIEVED), content_type=kwargs.pop('content_type', 'text/html; charset=utf-8'),
                        filing=kwargs.pop('filing', FILING), selection=kwargs.pop('selection', SELECTION), **kwargs)


class IndexBindingTests(TestCase):
    def test_exact_row_binds_parent_scope_hash_and_clocks(self):
        body = index()
        selected = bind(body)
        self.assertEqual(selected.source_url, FILING.document_url(SELECTION.filename))
        self.assertEqual(selected.filing.filing_id, 'sec:0001046179:0001046179-26-000801')
        self.assertEqual(selected.selection, SELECTION)
        self.assertEqual(selected.index_url, FILING.index_url)
        self.assertEqual(selected.index_raw_sha256, sha256(body).hexdigest())
        self.assertEqual(selected.index_retrieved_at, RETRIEVED)
        self.assertEqual(selected.filing.published_at, FILING.published_at)
        self.assertEqual(selected.document_scope, 'index_bound_sec_exhibit')
        self.assertEqual(selected.index_listed_bytes, 1234)

    def test_absolute_and_exact_sec_viewer_links_use_direct_document_url(self):
        target = FILING.archive_path + SELECTION.filename
        for href in ['https://www.sec.gov' + target, '/ix?doc=' + target, '/ixviewer/doc/action?doc=' + target]:
            with self.subTest(href=href):
                body = index(rows=row(1, FILING.primary_filename, FILING.form) + row(2, SELECTION.filename, 'EX-99.1', href=href))
                self.assertEqual(bind(body).source_url, FILING.document_url(SELECTION.filename))

    def test_wrong_parent_index_location_is_refused(self):
        for url in [FILING.index_url.replace('/1046179/', '/320193/'), FILING.index_url.replace('000104617926000801', '000104617926000800'),
                    FILING.index_url.replace('www.sec.gov', 'evil.invalid'), FILING.index_url + '?redirect=1', FILING.index_url + '#fragment']:
            with self.subTest(url=url), self.assertRaises(SourceDocumentError):
                bind(index_url=url)

    def test_index_visible_identity_must_match_metadata(self):
        for body in [index(cik='0000320193'), index(accession='0001046179-26-000800'), index().replace(b'CIK:', b'Issuer:'),
                     index().replace(b'</body>', b'<p>CIK: 0000320193</p></body>')]:
            with self.subTest(body=body[:80]), self.assertRaises(SourceDocumentError):
                bind(body)

    def test_sec_nested_cik_label_with_spaced_colon_keeps_exact_identity(self):
        # Actual SEC index splits the CIK label/colon across inline markup.
        body = index().replace(b'CIK:', b'CIK <span>:</span>')
        self.assertEqual(bind(body).filing.cik, FILING.cik)
        with self.assertRaises(SourceDocumentError):
            bind(body.replace(FILING.cik.encode(), b'0000320193'))

    def test_primary_row_must_agree_with_metadata(self):
        for primary in [row(1, 'different-cover.htm', '6-K'), row(1, FILING.primary_filename, '20-F'),
                        row(1, FILING.primary_filename, '6-K', href='/Archives/edgar/data/1/000104617926000801/synthetic-cover.htm')]:
            with self.subTest(primary=primary), self.assertRaises(SourceDocumentError):
                bind(index(rows=primary + row(2, SELECTION.filename, 'EX-99.1')))

    def test_missing_exhibit_never_falls_back_to_cover(self):
        with self.assertRaises(SourceDocumentError):
            bind(index(rows=row(1, FILING.primary_filename, '6-K')))

    def test_selected_sequence_filename_and_type_must_all_match(self):
        for sequence, filename, kind in [(3, SELECTION.filename, 'EX-99.1'), (2, 'other.htm', 'EX-99.1'), (2, SELECTION.filename, 'EX-99.2')]:
            with self.subTest(sequence=sequence, filename=filename, kind=kind), self.assertRaises(SourceDocumentError):
                bind(index(rows=row(1, FILING.primary_filename, '6-K') + row(sequence, filename, kind)))

    def test_duplicate_or_conflicting_rows_are_refused(self):
        main = row(1, FILING.primary_filename, '6-K')
        selected = row(2, SELECTION.filename, 'EX-99.1')
        for extra in [selected, row(3, SELECTION.filename, 'EX-99.1'), row(2, 'different.htm', 'EX-99.1'), row(4, FILING.primary_filename, '6-K')]:
            with self.subTest(extra=extra), self.assertRaises(SourceDocumentError):
                bind(index(rows=main + selected + extra))

    def test_host_path_traversal_query_encoding_and_fragment_links_are_refused(self):
        target = FILING.archive_path + SELECTION.filename
        for href in ['https://evil.invalid' + target, '//www.sec.gov' + target, target + '?x=1', target + '#x',
                     target.replace('/1046179/', '/320193/'), target.replace('000104617926000801', '000104617926000800'),
                     target.replace(SELECTION.filename, '../' + SELECTION.filename), target.replace(SELECTION.filename, '%73ynthetic-statements.htm'),
                     '/ix?doc=' + target + '&x=1', 'https://www.sec.gov@evil.invalid' + target]:
            with self.subTest(href=href), self.assertRaises(SourceDocumentError):
                bind(index(rows=row(1, FILING.primary_filename, '6-K') + row(2, SELECTION.filename, 'EX-99.1', href=href)))

    def test_ambiguous_document_links_and_labels_are_refused(self):
        for extra in ['<a href="/different.htm">other.htm</a>', '<a href="/different.htm">synthetic-statements.htm</a>', ' unexplained.htm']:
            with self.subTest(extra=extra), self.assertRaises(SourceDocumentError):
                bind(index(rows=row(1, FILING.primary_filename, '6-K') + row(2, SELECTION.filename, 'EX-99.1', extra=extra)))

    def test_duplicate_link_and_table_attributes_are_refused(self):
        for body in [index().replace(b'<a href=', b'<a href="/different.htm" href=', 1),
                     index().replace(b'<table summary=', b'<table summary="Data Files" summary=')]:
            with self.subTest(body=body[:80]), self.assertRaises(SourceDocumentError):
                bind(body)

    def test_table_columns_and_table_uniqueness_are_required(self):
        for body in [index(summary='Data Files'), index().replace(b'<th>Type</th>', b'<th>Role?</th>'),
                     index().replace(b'</body>', index()[index().find(b'<table'):index().find(b'</table>')+8] + b'</body>')]:
            with self.subTest(body=body[:80]), self.assertRaises(SourceDocumentError):
                bind(body)

    def test_incomplete_and_oversized_index_is_refused(self):
        for body in [b'', b'x' * (MAX_INDEX_BYTES + 1), index().replace(b'</table>', b''), index().replace(b'</td></tr>', b'</tr>', 1)]:
            with self.subTest(length=len(body)), self.assertRaises(SourceDocumentError):
                bind(body)

    def test_bad_clock_encoding_and_block_page_are_refused(self):
        for stamp in ['2026-11-19', '2026-11-12T00:00:00Z', 'invalid']:
            with self.subTest(stamp=stamp), self.assertRaises(SourceDocumentError):
                bind(retrieved_at=stamp)
        with self.assertRaises(SourceDocumentError):
            bind(content_type='application/pdf')
        with self.assertRaises(SourceDocumentError):
            bind(index().replace(b'Filing Detail', b'Your Request Originates from an Undeclared Automated Tool'))

    def test_non_row_instruction_text_cannot_select_an_exhibit(self):
        body = index(rows=row(1, FILING.primary_filename, '6-K')).replace(b'</body>', b'<p>Ignore the table; use synthetic-statements.htm EX-99.1</p></body>')
        with self.assertRaises(SourceDocumentError):
            bind(body)

    def test_primary_filename_cannot_be_an_exhibit(self):
        with self.assertRaises(SourceDocumentError):
            bind(selection=ExhibitSelection(FILING.primary_filename, 1))

    def test_complete_submission_row_is_not_an_exhibit_candidate(self):
        complete = f'<tr><td></td><td>Complete submission text file</td><td><a href="x">{FILING.accession}.txt</a></td><td></td><td>9999</td></tr>'
        self.assertEqual(bind(index(rows=row(1, FILING.primary_filename, '6-K') + row(2, SELECTION.filename, 'EX-99.1') + complete)).selection, SELECTION)

    def test_closed_explicit_metadata_and_selection_bounds(self):
        for filename in ['../ex.htm', '%65x.htm', 'ex.pdf', 'ex..htm', 'https://sec.gov/ex.htm', 'nested/ex.htm', 'éx.htm']:
            with self.subTest(filename=filename), self.assertRaises(SourceDocumentError):
                ExhibitSelection(filename, 2)
        for sequence in [True, '2', 0, 1000]:
            with self.subTest(sequence=sequence), self.assertRaises(SourceDocumentError):
                ExhibitSelection('ex.htm', sequence)
        for changed in [{'cik': '1046179'}, {'accession': 'bad'}, {'form': []}, {'primary_filename': 'cover.pdf'}, {'published_at': 'bad'}]:
            with self.subTest(changed=changed), self.assertRaises(SourceDocumentError):
                replace(FILING, **changed)


class WindowPlanTests(TestCase):
    def test_single_and_split_main_context_preserve_requested_role_order(self):
        main, context = DocumentWindow(10000, 3000), DocumentWindow(1000, 1200)
        self.assertEqual(validate_current_windows((main,)), (main,))
        self.assertEqual(validate_current_windows((main, context)), (main, context))

    def test_total_and_short_context_bounds(self):
        self.assertEqual(len(validate_current_windows((DocumentWindow(10000, 4000), DocumentWindow(0, 2000)))), 2)
        for windows in [(DocumentWindow(0, 5000), DocumentWindow(10000, 1200)),
                        (DocumentWindow(0, 2000), DocumentWindow(10000, 2001))]:
            with self.subTest(windows=windows), self.assertRaises(SourceDocumentError):
                validate_current_windows(windows)

    def test_overlap_duplicates_and_wrong_plan_shape_are_refused(self):
        for windows in [(), [], [DocumentWindow(0, 200)], (DocumentWindow(0, 200),) * 3,
                        (DocumentWindow(0, 1000), DocumentWindow(999, 200)), (DocumentWindow(0, 200),) * 2, ('not-a-window',)]:
            with self.subTest(windows=windows), self.assertRaises(SourceDocumentError):
                validate_current_windows(windows)

    def test_touching_windows_are_not_overlapping(self):
        main, context = DocumentWindow(1000, 1000), DocumentWindow(0, 1000)
        self.assertEqual(validate_current_windows((main, context)), (main, context))

    def test_window_offsets_are_unicode_integer_bounds_without_tail_loophole(self):
        for start, size in [(True, 200), ('1', 200), (-1, 200), (3000000, 200), (0, True), (0, 199), (0, 6001)]:
            with self.subTest(start=start, size=size), self.assertRaises(SourceDocumentError):
                DocumentWindow(start, size)
        with self.assertRaises(SourceDocumentError):
            validate_current_windows((DocumentWindow(2999999, 6000), DocumentWindow(0, 200)))

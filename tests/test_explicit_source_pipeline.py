"""Integrated new source paths; only synthetic transports/providers/temp stores."""
from copy import deepcopy
from dataclasses import replace
from hashlib import sha256
import io
import json
import unittest
from unittest.mock import Mock, patch

from backend import documents as d, generate_research as g, source_preview as p
from backend.evidence_adapter import VerifiedSourceMetadata, adapt_document
from backend.research import SourcePermissions
from backend.source_documents import DocumentWindow, ExhibitSelection, FilingIdentity, SourceDocumentError, acquire_current
from tests import test_generate_research as gt, test_financial_context as ft

BASIS = 'These fictional statements use U.S. GAAP.'
MAIN = gt.QUOTE + ' ' + gt.BASELINE_QUOTE + ' ' + 'm' * 250
CONTEXT_START = len(MAIN) + 1
RAW = ('<p>' + MAIN + '</p><p>' + BASIS + ' ' + 'c' * 250 + '</p>').encode()
SELECT = ExhibitSelection('synthetic-exhibit.htm', 2)
PARENT = FilingIdentity('0001045810', '0001045810-26-999991', '10-Q', 'synthetic-quarter.htm', '2026-11-17T18:00:00Z')
RIGHTS = SourcePermissions('Synthetic no-use test basis', False, False, False)


def index():
    rows = ''.join(f'<tr><td>{seq}</td><td>Fixture</td><td><a href="{PARENT.archive_path}{filename}">{filename}</a></td><td>{kind}</td><td>1234</td></tr>'
                   for seq, filename, kind in [(1, PARENT.primary_filename, PARENT.form), (2, SELECT.filename, SELECT.document_type)])
    return (f'<html><body>SEC Accession No. {PARENT.accession} CIK: {PARENT.cik}<table summary="Document Format Files">'
            '<tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>' + rows + '</table></body></html>').encode()


class ExplicitPipelineTests(unittest.TestCase):
    def setUp(self):
        self.fixture = gt.GenerationTests()
        self.fixture.setUp()
        self.calls, self.clock = [], Mock(return_value='2026-11-18T19:00:00Z')
        self.index_body = index()
        def transport(req, **bounds):
            self.calls.append((req.full_url, bounds))
            return d.FetchResponse(200, self.index_body if req.full_url.endswith('-index.htm') else RAW, req.full_url)
        self.client = d.DocumentClient('Offline synthetic source fixture@unit.invalid', fetcher=transport,
                                       throttle=Mock(), now=self.clock)
        self.context = DocumentWindow(CONTEXT_START, 200)
        self.config = replace(self.fixture.config, maximum_excerpt_characters=200, current_context=self.context)

    def tearDown(self):
        self.fixture.tearDown()

    def preview(self, selection=None):
        config = p.PreviewConfig('NVDA', gt.FILING, 'Synthetic inspection only', maximum_characters=200,
                                 context_characters=0, source_document=selection, current_context=self.context)
        return p.preview(config, metadata_service=self.fixture.metadata, document_client=self.client)

    def test_one_body_fetch_one_normalization_one_clock_two_exact_versions(self):
        with patch.object(d, '_normalize_snapshot', wraps=d._normalize_snapshot) as normalizer:
            result = self.preview()
        self.assertEqual(len(self.calls), 1)
        self.clock.assert_called_once()
        normalizer.assert_called_once()
        a, b = result['windows']
        self.assertEqual([a['role'], b['role']], ['current', 'current_context'])
        self.assertEqual(a['chosen']['text'], MAIN[:200])
        self.assertEqual(b['chosen']['text'], (BASIS + ' ' + 'c' * 250)[:200])
        for key in ['raw_sha256', 'normalized_sha256', 'retrieved_at', 'published_at', 'normalized_characters']:
            self.assertEqual(a['source'][key], b['source'][key])
        self.assertNotEqual(a['source_version'], b['source_version'])
        self.assertEqual(sum(len(w['chosen']['text']) for w in result['windows']), 400)
        self.assertFalse(any(result['permissions'].values()))

    def test_index_then_selected_exhibit_not_cover_and_truthful_scope(self):
        result = self.preview(SELECT)
        self.assertEqual([x[0] for x in self.calls], [PARENT.index_url, PARENT.document_url(SELECT.filename)])
        self.assertEqual(self.calls[0][1]['max_bytes'], 512_000)
        self.assertEqual(self.calls[1][1]['max_bytes'], 16_000_000)
        for window in result['windows']:
            self.assertEqual(window['index_binding']['index_raw_sha256'], sha256(self.index_body).hexdigest())
            self.assertEqual(window['index_binding']['document_scope'], 'index_bound_sec_exhibit')
            self.assertFalse(any(s.startswith('Only this primary document') or s.startswith('Primary filing excerpt only') for s in window['limitations']))

    def test_changed_index_receipt_changes_version_without_body_change(self):
        first = self.preview(SELECT)
        self.index_body = self.index_body.replace(b'Fixture', b'Changed fixture')
        second = self.preview(SELECT)
        self.assertEqual(first['windows'][0]['source']['raw_sha256'], second['windows'][0]['source']['raw_sha256'])
        self.assertNotEqual(first['windows'][0]['source_version'], second['windows'][0]['source_version'])

    def test_missing_exhibit_has_no_body_fetch_or_model_call(self):
        self.index_body = self.index_body.replace(b'EX-99.1', b'EX-99.2')
        result = self.fixture.generate(config=replace(self.config, source_document=SELECT), document_client=self.client)
        self.assertEqual(result.state, 'failed')
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.fixture.provider.calls, 0)
        self.assertEqual(self.fixture.budget.snapshot()['committed_usd'], 0)

    def test_bad_plan_refused_before_transport(self):
        with self.assertRaises(SourceDocumentError):
            self.client.fetch_windows(PARENT.document_url(SELECT.filename), published_at=PARENT.published_at,
                                      windows=(DocumentWindow(0, 5000), DocumentWindow(10000, 1200)))
        self.assertEqual(self.calls, [])

    def test_absent_context_fails_whole_selection_without_fallback(self):
        result = self.fixture.generate(config=replace(self.config, current_context=DocumentWindow(9999, 200)), document_client=self.client)
        self.assertEqual(result.state, 'failed')
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.fixture.provider.calls, 0)
        self.assertEqual(self.fixture.budget.snapshot()['committed_usd'], 0)

    def test_blank_context_fails_whole_selection(self):
        blank = d.DocumentClient('Offline synthetic fixture@unit.invalid', throttle=Mock(), now=self.clock,
            fetcher=lambda req, **_: d.FetchResponse(200, ('<p>' + MAIN + '</p><table><tr>' + '<td></td>' * 300 + '</tr></table>').encode(), req.full_url))
        with self.assertRaises(d.DocumentError):
            blank.fetch_windows(PARENT.document_url(SELECT.filename), published_at=PARENT.published_at,
                                 windows=(DocumentWindow(0, 200), self.context))

    def test_unicode_codepoint_offsets_and_reverse_spatial_order(self):
        prefix = 'é東京e\u0301 ' + 'a' * 250
        suffix = 'Later fictional statement ' + 'b' * 250
        normalized = prefix + '\n' + suffix
        client = d.DocumentClient('Offline synthetic fixture@unit.invalid', throttle=Mock(), now=self.clock,
            fetcher=lambda req, **_: d.FetchResponse(200, ('<p>' + prefix + '</p><p>' + suffix + '</p>').encode(), req.full_url))
        main, context = client.fetch_windows(PARENT.document_url(SELECT.filename), published_at=PARENT.published_at,
                                              windows=(DocumentWindow(len(prefix) + 1, 200), DocumentWindow(0, 200)))
        self.assertEqual(main.text, suffix[:200])
        self.assertEqual(context.text, normalized[:200])
        self.assertEqual(len(context.text), 200)

    def test_mismatched_injected_window_snapshot_is_rejected(self):
        actual = self.client.fetch_windows(gt.brief()['filing_url'], published_at=PARENT.published_at,
                                          windows=(DocumentWindow(0, 200), self.context))
        for changed in [replace(actual[1], retrieved_at='2026-11-18T19:00:01Z'), replace(actual[1], source_url=actual[1].source_url + '?x'),
                        replace(actual[1], raw_sha256='0' * 64)]:
            with self.subTest(changed=changed.retrieved_at):
                fake = Mock()
                fake.fetch_windows.return_value = (actual[0], changed)
                result = self.fixture.generate(config=self.config, document_client=fake)
                self.assertEqual(result.state, 'failed')
                self.assertEqual(self.fixture.provider.calls, 0)

    def test_context_and_baseline_combination_is_explicitly_refused(self):
        with self.assertRaises(g.GenerationError):
            replace(self.config, baseline_source=g.BaselineSource(gt.BASELINE_FILING))

    def test_closed_additive_config_shapes(self):
        value = gt.config_value() | {'maximum_excerpt_characters': 200,
            'source_document': {'filename': SELECT.filename, 'sequence': 2, 'document_type': 'EX-99.1'},
            'current_context': {'start_character': CONTEXT_START, 'maximum_excerpt_characters': 200}}
        self.assertEqual(g.parse_config(value).source_document, SELECT)
        for field, bad in [('source_document', None), ('source_document', {'filename': SELECT.filename}),
                           ('current_context', None), ('current_context', {'start_character': True, 'maximum_excerpt_characters': 200}),
                           ('current_context', {'start_character': CONTEXT_START, 'maximum_excerpt_characters': 200, 'url': 'x'})]:
            with self.subTest(field=field, bad=bad), self.assertRaises(ValueError):
                g.parse_config(value | {field: bad})

    def test_two_passage_generation_is_one_unpublished_fixture_call(self):
        result = self.fixture.generate(config=replace(self.config, source_document=SELECT), document_client=self.client)
        self.assertEqual(result.state, 'review_required')
        self.assertEqual(self.fixture.provider.calls, 1)
        packet = self.fixture.store.get_version(result.version_id).packet
        self.assertEqual(len(packet.evidence), 2)
        self.assertEqual(packet.evidence[0].url, packet.evidence[1].url)
        self.assertTrue(any('not independent corroboration' in s for s in packet.unknowns))
        self.assertIsNone(self.fixture.store.get_published(result.version_id, at=gt.NOW))

    def test_whole_packet_input_limit_still_prevents_fixture_call(self):
        config = replace(self.config, execution=replace(self.config.execution, maximum_input_characters=1000))
        result = self.fixture.generate(config=config, document_client=self.client)
        self.assertEqual(result.state, 'blocked')
        self.assertEqual(self.fixture.provider.calls, 0)
        self.assertEqual(self.fixture.budget.snapshot()['committed_usd'], 0)

    def test_basis_context_can_support_figures_but_not_replace_value_witness(self):
        value = ft.value()
        for fact in value['facts']:
            fact['citations'].append({'source_role': 'current_context', 'quote': BASIS})
        financial = ft.f.parse_financial_context(value, company_id=PARENT.cik)
        result = self.fixture.generate(config=replace(self.config, financial_context=financial), document_client=self.client)
        self.assertEqual(result.state, 'review_required')
        self.assertEqual(self.fixture.provider.packet.calculations[0].result, 20)
        invalid = deepcopy(value)
        for fact in invalid['facts']:
            fact['citations'] = [{'source_role': 'current_context', 'quote': BASIS}]
        with self.assertRaises(ValueError):
            ft.f.bind_financial_context(ft.f.parse_financial_context(invalid, company_id=PARENT.cik), company_id=PARENT.cik,
                                       evidence_by_role={'current_context': ft.source(text=BASIS)})
        invalid = deepcopy(value)
        for fact in invalid['facts']:
            fact['citations'] = [{'source_role': 'current', 'quote': 'No value here.'},
                                 {'source_role': 'current_context', 'quote': 'Fictional 10 and 12.'}]
        context_source = replace(ft.source(text='Fictional 10 and 12.'), id='context', source_version='context-v1')
        with self.assertRaises(ValueError):
            ft.f.bind_financial_context(ft.f.parse_financial_context(invalid, company_id=PARENT.cik), company_id=PARENT.cik,
                                       evidence_by_role={'current': ft.source(text='No value here.'), 'current_context': context_source})

    def test_context_role_without_selected_window_is_refused_in_config(self):
        value = ft.value()
        value['facts'][0]['citations'].append({'source_role': 'current_context', 'quote': BASIS})
        context = ft.f.parse_financial_context(value, company_id=PARENT.cik)
        with self.assertRaises(g.GenerationError):
            replace(self.fixture.config, financial_context=context)

    def test_new_preview_cli_dry_run_never_reads_environment_or_constructs_clients(self):
        class NoEnvironment:
            def get(self, *_):
                raise AssertionError('environment read')
        args = ['--symbol', 'NVDA', '--filing-id', gt.FILING, '--source-basis', 'Synthetic only',
                '--maximum-characters', '200', '--context-characters', '0', '--current-context',
                json.dumps({'start_character': CONTEXT_START, 'maximum_excerpt_characters': 200})]
        with patch.object(p, 'SECClient', side_effect=AssertionError('client construction')):
            self.assertEqual(p.main(args, out=io.StringIO(), err=io.StringIO(), environment=NoEnvironment()), 0)

    def test_new_generation_cli_dry_run_does_not_read_env_or_create_cost_db(self):
        class NoEnvironment:
            def get(self, *_):
                raise AssertionError('environment read')
        value = gt.config_value() | {'maximum_excerpt_characters': 200,
            'source_document': {'filename': SELECT.filename, 'sequence': 2, 'document_type': 'EX-99.1'},
            'current_context': {'start_character': CONTEXT_START, 'maximum_excerpt_characters': 200}}
        config_file = self.fixture.directory / 'explicit-config.json'
        config_file.write_text(json.dumps(value))
        cost_file = self.fixture.directory / 'never-created-cost.sqlite'
        args = ['--config', str(config_file), '--research-db', str(self.fixture.research_db), '--cost-db', str(cost_file)]
        with patch.object(g, 'DocumentClient', side_effect=AssertionError('client construction')):
            self.assertEqual(g.main(args, out=io.StringIO(), err=io.StringIO(), environment=NoEnvironment()), 0)
        self.assertFalse(cost_file.exists())

    def test_legacy_fingerprint_matches_prechange_2102a7a_golden(self):
        # Golden was independently evaluated using the actual 2102a7a extractor
        # and evidence adapter; legacy selected text/receipts matched asdict too.
        item = gt.brief()
        document = d.extract_document(('<p>' + gt.QUOTE + '</p>').encode(), source_url=item['filing_url'],
                                     published_at=item['published_at'], retrieved_at='2026-11-18T19:00:00Z', max_characters=6000)
        metadata = VerifiedSourceMetadata(gt.FILING, item['title'], 'NVDA', item['filing_url'], item['published_at'], False)
        adapted = adapt_document(document, metadata=metadata, permissions=RIGHTS)
        self.assertEqual(adapted.evidence.id, 'evidence:f1b7cfcfdf092ed45b5a4348f0f23b87299f11f9b5f653d5a28fcb97cd05f7da')

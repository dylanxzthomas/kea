"""One bounded source acquisition for a pure passage plan and captured replay.

Only explicit server metadata/configuration is accepted. No metadata requests,
provider, key lookup, storage, review, publication or HTTP body endpoint exists.

Design: docs/design/data-sources.md
"""
from contextlib import contextmanager
from dataclasses import replace
from hashlib import sha256
import json
import re
import threading

from . import documents as documents
from .earnings_headline import extract_earnings_headline
from .generate_research import GenerationConfig
from .owner_generation import PreparedResearchPlan
from .research_api import COMPANY_BY_SYMBOL
from .source_documents import (FilingIdentity, ExhibitSelection, IndexedDocument,
                               MAX_INDEX_BYTES, _IndexParser, bind_exhibit)
from .source_planner import NormalizedSourceSnapshot, SelectionRule, plan_passages


class PlannedAcquisitionError(ValueError):
    """The descriptor, rule, selection or captured replay did not meet its exact binding."""


_MESSAGES = {
    'unsupported_scope': 'This exact filing form/document is not supported by the configured source-only rule.',
    'needs_exhibit_selection': 'The acquired index does not identify one supported EX-99.1 HTML document; no primary cover was substituted.',
}


def _descriptor(value, symbol, filing_id):
    """Validate a verified SEC metadata descriptor for `filing_id` and return `(canonical_json, copy, form)`.

    The descriptor must be under 64 KB, point into the filing's own EDGAR folder and
    carry exactly one SEC submissions form-field source.
    """
    if not isinstance(symbol, str) or symbol not in COMPANY_BY_SYMBOL:
        raise PlannedAcquisitionError('A supported server-selected company is required.')
    cik = COMPANY_BY_SYMBOL[symbol]['cik']
    if not isinstance(filing_id, str) or not re.fullmatch(r'sec:' + cik + r':[0-9]{10}-[0-9]{2}-[0-9]{6}', filing_id, re.ASCII):
        raise PlannedAcquisitionError('An exact canonical filing for this company is required.')
    if (type(value) is not dict or value.get('symbol') != symbol or value.get('id') != filing_id
            or value.get('is_demo') is not False or value.get('kind') != 'filing' or value.get('coverage') != 'metadata_only'):
        raise PlannedAcquisitionError('Only the exact verified SEC metadata descriptor can select a source.')
    try:
        encoded = json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True, separators=(',', ':'))
        if len(encoded.encode('utf-8')) > 65_536:
            raise ValueError()
        copied = json.loads(encoded)
        url = documents.validate_filing_url(copied.get('filing_url'))
        accession = filing_id.split(':')[-1]
        prefix = f'https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace("-", "")}/'
        if not url.startswith(prefix):
            raise ValueError()
        sources = copied.get('sources')
        if not isinstance(sources, list):
            raise ValueError()
        forms = [source.get('excerpt') for source in sources if type(source) is dict
                 and source.get('title') == 'SEC submissions: form field'
                 and source.get('url') == f'https://data.sec.gov/submissions/CIK{cik}.json'
                 and source.get('published_at') == copied.get('published_at')]
        if len(forms) != 1 or not isinstance(forms[0], str):
            raise ValueError()
    except (ValueError, TypeError, RecursionError, UnicodeError, documents.DocumentError):
        raise PlannedAcquisitionError('The filing descriptor URL, form or metadata binding is invalid.') from None
    return encoded, copied, forms[0]


def _unique_exhibit(response):
    """Identify a candidate only; bind_exhibit still validates the whole index."""
    parser = _IndexParser()
    try:
        html = documents._decode_html(response.body, response.content_type)
        parser.feed(html); parser.close()
        visible = ' '.join(' '.join(parser.visible).split())
        documents._reject_block_page(html, visible)
        if (parser.document_tables != 1 or parser.document_table_depth is not None
                or parser.row is not None or parser.cell is not None
                or not parser.rows or tuple(cell.text for cell in parser.rows[0]) != ('Seq', 'Description', 'Document', 'Type', 'Size')):
            raise ValueError()
        rows = [row for row in parser.rows[1:] if len(row) == 5 and row[3].text == 'EX-99.1']
        if len(rows) != 1:
            return None
        row = rows[0]
        links = [(href, label) for href, label in row[2].links if label]
        if len(links) != 1 or not re.fullmatch(r'[1-9][0-9]{0,2}', row[0].text, re.ASCII):
            raise ValueError()
        return ExhibitSelection(links[0][1], int(row[0].text))
    except (ValueError, AssertionError, RecursionError):
        raise PlannedAcquisitionError('The acquired SEC index does not safely identify a supported exhibit.') from None


class _CapturedTransport:
    """In-memory store of the exact responses acquired once, replayed only on the creating thread."""

    def __init__(self):
        self.owner = threading.get_ident()
        self.closed = False
        self.records = {}
        self.last_url = None

    def guard(self):
        if self.closed or threading.get_ident() != self.owner:
            raise PlannedAcquisitionError('This source snapshot is closed or belongs to another worker.')

    def add(self, url, response, retrieved_at, maximum_bytes):
        self.guard()
        if url in self.records:
            raise PlannedAcquisitionError('An acquired source identity cannot be replaced.')
        self.records[url] = (response, retrieved_at, maximum_bytes)

    def fetch(self, request, *, timeout, max_bytes):
        """Return the captured response for an identical bodiless GET with the original byte cap, else raise."""
        self.guard()
        record = self.records.get(request.full_url)
        if (record is None or request.get_method() != 'GET' or request.data is not None
                or type(timeout) not in (int, float) or not 0 < timeout <= documents.SOCKET_TIMEOUT_SECONDS
                or type(max_bytes) is not int or max_bytes != record[2]):
            raise PlannedAcquisitionError('Captured replay permits only its original exact bounded source requests.')
        self.last_url = request.full_url
        return record[0]

    def clock(self):
        self.guard()
        if self.last_url not in self.records:
            raise PlannedAcquisitionError('A captured source request must precede its original clock receipt.')
        return self.records[self.last_url][1]

    def wait(self):
        # No network is possible here. Real acquisitions use the original
        # client's actual shared throttle; replay consumes no upstream slot.
        self.guard()

    def close(self):
        # Cleanup must release byte references even if a caller unwinds in an
        # unexpected context. All reads still require the original worker.
        self.records.clear()
        self.last_url = None
        self.closed = True


class _CapturedDocumentClient(documents.DocumentClient):
    """Narrow captured access, then run the unchanged original validators."""
    def __init__(self, configured, captured, descriptor, selection):
        super().__init__(configured.user_agent, throttle=captured, fetcher=captured.fetch,
                         now=captured.clock, monotonic=configured.monotonic)
        self._captured, self._descriptor, self._selection = captured, descriptor, selection
        self._windows = tuple(passage.window for passage in selection.passages)
        self._url = selection.source.source_url
        self._published = selection.source.filing.published_at
        self._sealed = True

    def __setattr__(self, name, value):
        if getattr(self, '_sealed', False):
            raise PlannedAcquisitionError('Captured source/client bindings are immutable for this worker context.')
        object.__setattr__(self, name, value)

    def __delattr__(self, name):
        if getattr(self, '_sealed', False):
            raise PlannedAcquisitionError('Captured source/client bindings are immutable for this worker context.')
        object.__delattr__(self, name)

    def fetch_brief(self, brief, *, start_character=0, max_characters=documents.MAX_EXCERPT_CHARACTERS):
        self._captured.guard()
        try:
            identity = json.dumps(brief, ensure_ascii=False, allow_nan=False, sort_keys=True, separators=(',', ':'))
        except (ValueError, TypeError, RecursionError):
            raise PlannedAcquisitionError('Captured metadata was altered before generation.') from None
        if identity != self._descriptor:
            raise PlannedAcquisitionError('Captured metadata was altered before generation.')
        return super().fetch_brief(brief, start_character=start_character, max_characters=max_characters)

    def fetch(self, filing_url, *, published_at, start_character=0, max_characters=documents.MAX_EXCERPT_CHARACTERS):
        self._captured.guard()
        if (len(self._windows) != 1 or self._selection.source.indexed_document is not None
                or filing_url != self._url or published_at != self._published
                or (start_character, max_characters) != (self._windows[0].start_character, self._windows[0].maximum_characters)):
            raise PlannedAcquisitionError('Captured replay permits only the complete prepared primary selection.')
        return super().fetch(filing_url, published_at=published_at, start_character=start_character, max_characters=max_characters)

    def fetch_windows(self, filing_url, *, published_at, windows):
        self._captured.guard()
        if filing_url != self._url or published_at != self._published or windows != self._windows:
            raise PlannedAcquisitionError('Captured replay permits only its complete original ordered passage set.')
        return super().fetch_windows(filing_url, published_at=published_at, windows=windows)

    def fetch_index(self, filing, selection):
        self._captured.guard()
        indexed = self._selection.source.indexed_document
        if indexed is None or filing != indexed.filing or selection != indexed.selection:
            raise PlannedAcquisitionError('Captured replay permits only the actually acquired parent/exhibit binding.')
        return super().fetch_index(filing, selection)


class _CapturedMetadata:
    """Metadata service stand-in that only returns the original descriptor for its one company."""

    def __init__(self, captured, descriptor, symbol):
        self.captured, self.descriptor, self.symbol = captured, descriptor, symbol

    def feed(self, symbols, mode):
        self.captured.guard()
        if symbols != [self.symbol] or mode != 'live':
            raise PlannedAcquisitionError('Captured metadata is bound to one exact company and filing.')
        return {'mode': 'live', 'items': [json.loads(self.descriptor)],
                'warnings': ['Reused the original verified metadata descriptor; no additional upstream metadata check occurred.']}


class PlannedSourceAcquisition:
    """Worker-local context, not serializable HTTP data or a persistent cache."""
    def __init__(self, captured, *, descriptor, symbol, filing_id, source_basis, selection=None, reason_code=None):
        self._captured = captured
        self._descriptor = descriptor
        self._symbol, self._filing_id = symbol, filing_id
        self._source_basis = source_basis
        self.selection, self.reason_code = selection, reason_code
        self._metadata = _CapturedMetadata(captured, descriptor, symbol)
        self._documents = None

    @property
    def status(self):
        return 'ready' if self.selection is not None and self.selection.status == 'ready' else 'needs_source_selection'

    @property
    def reason(self):
        if self.selection is not None:
            return self.selection.reason
        return _MESSAGES.get(self.reason_code)

    @property
    def closed(self):
        return self._captured.closed

    @property
    def metadata_service(self):
        self._captured.guard()
        if self.status != 'ready':
            raise PlannedAcquisitionError('An incomplete selection cannot become a generation dependency.')
        return self._metadata

    @property
    def document_client(self):
        self._captured.guard()
        if self.status != 'ready' or self._documents is None:
            raise PlannedAcquisitionError('An incomplete selection cannot replay a filing body.')
        return self._documents

    def earnings_headline(self):
        """Extract the earnings headline from a captured 8-K exhibit, or None if absent or the hash differs."""
        self._captured.guard()
        if self.selection is None:
            return None
        source = self.selection.source
        if source.indexed_document is None or source.filing.form != '8-K':
            return None
        response, retrieved, _ = self._captured.records[source.source_url]
        report = extract_earnings_headline(source.indexed_document, response, retrieved_at=retrieved)
        if report is not None and report.raw_sha256 == source.raw_sha256:
            return report
        return None

    def prepared_plan(self, server_config):
        """Bind a ready selection's passage windows (up to three) into the server generation config.

        Raises PlannedAcquisitionError unless the selection is ready and the config is for
        the same company and filing with no financial context or baseline source.
        """
        self._captured.guard()
        if (self.status != 'ready' or not isinstance(server_config, GenerationConfig)
                or server_config.company_symbol != self._symbol or server_config.filing_id != self._filing_id):
            raise PlannedAcquisitionError('A ready selection and exact server-owned generation template are required.')
        if server_config.financial_context is not None or server_config.baseline_source is not None:
            raise PlannedAcquisitionError('Automatic passage selection cannot discard or carry forward normalized facts or a baseline filing.')
        indexed = self.selection.source.indexed_document
        selected = None if indexed is None else indexed.selection
        if server_config.source_document is not None and server_config.source_document != selected:
            raise PlannedAcquisitionError('The server exhibit selection conflicts with the actually acquired index binding.')
        windows = tuple(passage.window for passage in self.selection.passages)
        config = replace(server_config, start_character=windows[0].start_character,
                         maximum_excerpt_characters=windows[0].maximum_characters,
                         current_context=windows[1] if len(windows) > 1 else None,
                         supporting_context=windows[2] if len(windows) > 2 else None,
                         source_document=selected)
        return PreparedResearchPlan(self.selection.selection_id, config, self.selection.source.raw_sha256,
                                    self.selection.source.normalized_sha256)


@contextmanager
def acquire_planned_source(descriptor, *, symbol, filing_id, rule, document_client, source_basis, exhibit_selection=None):
    """Acquire once on explicit entry, then replay only captured canonical bytes.

    Existing DocumentClient validators run unchanged during acquisition AND
    replay. Planning normalizes once; a later generate may normalize the same
    captured bytes again, with no extra network request or invented clock.
    """
    if (not isinstance(rule, SelectionRule) or not isinstance(document_client, documents.DocumentClient)
            or not isinstance(source_basis, str) or not source_basis.strip() or len(source_basis) > 500):
        raise PlannedAcquisitionError('An explicit server rule, bounded source-use basis and configured document client are required.')
    try:
        source_basis.encode('utf-8', errors='strict')
    except UnicodeError:
        raise PlannedAcquisitionError('The explicit source-use basis is not valid Unicode.') from None
    encoded, brief, form = _descriptor(descriptor, symbol, filing_id)
    if exhibit_selection is not None and not isinstance(exhibit_selection, ExhibitSelection):
        raise PlannedAcquisitionError('An explicit typed exhibit selection is required.')
    captured = _CapturedTransport()
    result = PlannedSourceAcquisition(captured, descriptor=encoded, symbol=symbol, filing_id=filing_id, source_basis=source_basis)
    try:
        if form not in {'10-Q', '10-K', '424B4', '8-K', '6-K'} or form not in rule.forms:
            result.reason_code = 'unsupported_scope'
            yield result
            return
        needs_index = form in {'8-K', '6-K'}
        if (needs_index != (rule.document_scope == 'index_bound_ex99_1')
                or (not needs_index and exhibit_selection is not None)
                or (form == '6-K' and exhibit_selection is not None)):
            result.reason_code = 'unsupported_scope'
            yield result
            return
        filing = FilingIdentity(COMPANY_BY_SYMBOL[symbol]['cik'], filing_id.split(':')[-1], form,
                                brief['filing_url'].rsplit('/', 1)[1], brief['published_at'])
        indexed, source_url = None, brief['filing_url']
        if needs_index:
            response, retrieved = document_client._acquire(filing.index_url, published_at=filing.published_at, max_bytes=MAX_INDEX_BYTES)
            selected = exhibit_selection if exhibit_selection is not None else _unique_exhibit(response)
            if selected is None:
                result.reason_code = 'needs_exhibit_selection'
                yield result
                return
            indexed = bind_exhibit(response.body, index_url=filing.index_url, retrieved_at=retrieved,
                                   content_type=response.content_type, filing=filing, selection=selected)
            captured.add(filing.index_url, response, retrieved, MAX_INDEX_BYTES)
            source_url = indexed.source_url
        response, retrieved = document_client._acquire(source_url, published_at=filing.published_at)
        text, raw_hash = documents._normalize_snapshot(response.body, response.content_type)
        snapshot = NormalizedSourceSnapshot(filing, source_url, retrieved, raw_hash, sha256(text.encode('utf-8')).hexdigest(),
                                            documents.PARSER_VERSION, text, indexed)
        selection = plan_passages(snapshot, rule)
        captured.add(source_url, response, retrieved, documents.MAX_DOCUMENT_BYTES)
        result.selection, result.reason_code = selection, selection.reason_code
        if selection.status == 'ready':
            result._documents = _CapturedDocumentClient(document_client, captured, encoded, selection)
        # Keep only the bounded captured byte responses and selected windows;
        # the complete normalized body is not retained as a public result field.
        del snapshot, text
        yield result
    finally:
        captured.close()

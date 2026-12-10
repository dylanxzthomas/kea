"""Pure, explicit SEC-index exhibit binding and bounded current-window plans.

No transport, model, permissions, evidence adaptation or generation integration.
Caller supplies official index bytes and independently verified parent metadata.
These checks bind identities/roles to that snapshot; they do not authenticate SEC.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from hashlib import sha256
from html.parser import HTMLParser
import re

from .research_api import valid_filing_date, valid_iso_timestamp


MAX_INDEX_BYTES = 512_000
MAX_INDEX_ROWS = 256
MAX_CURRENT_TEXT = 6_000
MAX_CONTEXT_TEXT = 2_000


class SourceDocumentError(ValueError):
    """A filing identity, exhibit selection, window or SEC index failed validation."""


def _filename(value, *, html_only=False):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,199}", value, re.ASCII) or ".." in value:
        raise SourceDocumentError("A literal bounded SEC document filename is required.")
    if html_only and not value.lower().endswith((".htm", ".html")):
        raise SourceDocumentError("Only explicitly selected HTML documents are supported.")
    return value


def _stamp(value, *, allow_date=False):
    if not (valid_iso_timestamp(value) or (allow_date and valid_filing_date(value))):
        raise SourceDocumentError("A valid original publication or retrieval clock is required.")
    stamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return stamp.replace(tzinfo=timezone.utc) if stamp.tzinfo is None else stamp.astimezone(timezone.utc)


@dataclass(frozen=True)
class FilingIdentity:
    """Validated parent SEC filing: 10-digit CIK, accession, supported form, primary HTML filename and publish time.

    Derives the filing id (`sec:<cik>:<accession>`), EDGAR archive path and index URL.
    """

    cik: str
    accession: str
    form: str
    primary_filename: str
    published_at: str

    def __post_init__(self):
        if not isinstance(self.cik, str) or not re.fullmatch(r"[0-9]{10}", self.cik, re.ASCII) or int(self.cik) == 0:
            raise SourceDocumentError("A nonzero ten-digit issuer CIK is required.")
        if not isinstance(self.accession, str) or not re.fullmatch(r"[0-9]{10}-[0-9]{2}-[0-9]{6}", self.accession, re.ASCII):
            raise SourceDocumentError("An exact parent accession is required.")
        if not isinstance(self.form, str) or self.form not in {"6-K", "6-K/A", "20-F", "20-F/A", "8-K", "8-K/A", "10-K", "10-K/A", "10-Q", "10-Q/A", "424B4"}:
            raise SourceDocumentError("The parent filing form is unsupported by this binder.")
        _filename(self.primary_filename, html_only=True)
        _stamp(self.published_at, allow_date=True)

    @property
    def filing_id(self):
        return f"sec:{self.cik}:{self.accession}"

    @property
    def archive_path(self):
        return f"/Archives/edgar/data/{int(self.cik)}/{self.accession.replace('-', '')}/"

    @property
    def index_url(self):
        return f"https://www.sec.gov{self.archive_path}{self.accession}-index.htm"

    def document_url(self, filename):
        return "https://www.sec.gov" + self.archive_path + _filename(filename)


@dataclass(frozen=True)
class ExhibitSelection:
    """An explicitly chosen HTML exhibit by filename and index sequence (1-999), EX-99.1 or EX-99.3."""

    filename: str
    sequence: int
    document_type: str = "EX-99.1"

    def __post_init__(self):
        _filename(self.filename, html_only=True)
        if type(self.sequence) is not int or not 1 <= self.sequence <= 999:
            raise SourceDocumentError("An explicit positive SEC document sequence is required.")
        if self.document_type not in {"EX-99.1", "EX-99.3"}:
            raise SourceDocumentError("The selected HTML exhibit type is unsupported.")


@dataclass(frozen=True)
class IndexedDocument:
    """An exhibit bound to its parent filing through a hashed SEC index snapshot.

    EX-99.3 is accepted only for ASML's quarterly 6-K statement exhibit; 424B4 filings
    cannot be exhibit parents.
    """

    filing: FilingIdentity
    selection: ExhibitSelection
    source_url: str
    index_url: str
    index_raw_sha256: str
    index_retrieved_at: str
    index_listed_bytes: int
    document_scope: str = "index_bound_sec_exhibit"

    def __post_init__(self):
        if not isinstance(self.filing, FilingIdentity) or not isinstance(self.selection, ExhibitSelection):
            raise SourceDocumentError("Typed parent and selection are required.")
        if self.filing.form == "424B4":
            raise SourceDocumentError("A 424B4 prospectus is supported only as its primary document, not an exhibit parent.")
        if self.selection.document_type == "EX-99.3" and (
            self.filing.cik != "0000937966" or self.filing.form != "6-K"
            or self.filing.primary_filename != "form6-kquarterlyfilings.htm"
            or self.selection.sequence != 4
            or self.selection.filename not in {"financialstatementsusgaa.htm", "financial_statementsxusx.htm"}
        ):
            raise SourceDocumentError("The statement exhibit must be bound to ASML's original quarterly Form 6-K.")
        if self.source_url != self.filing.document_url(self.selection.filename) or self.index_url != self.filing.index_url:
            raise SourceDocumentError("Index descriptor URLs conflict with parent identity.")
        if not isinstance(self.index_raw_sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", self.index_raw_sha256):
            raise SourceDocumentError("The index needs an acquired-byte hash receipt.")
        if _stamp(self.index_retrieved_at) < _stamp(self.filing.published_at, allow_date=True):
            raise SourceDocumentError("The index clock precedes publication.")
        if type(self.index_listed_bytes) is not int or self.index_listed_bytes <= 0 or self.document_scope != "index_bound_sec_exhibit":
            raise SourceDocumentError("The index descriptor scope or size is invalid.")


@dataclass(frozen=True)
class DocumentWindow:
    """A normalized-text character range: a start offset and a 200-6000 character length."""

    start_character: int
    maximum_characters: int

    def __post_init__(self):
        # Local import avoids a module import cycle if documents later consumes
        # this pure plan validator. It reads no environment or source data.
        from .documents import MAX_NORMALIZED_CHARACTERS
        if type(self.start_character) is not int or not 0 <= self.start_character < MAX_NORMALIZED_CHARACTERS:
            raise SourceDocumentError("A bounded normalized-code-point start is required.")
        if type(self.maximum_characters) is not int or not 200 <= self.maximum_characters <= MAX_CURRENT_TEXT:
            raise SourceDocumentError("A window must request 200 through 6000 characters.")


def validate_current_windows(windows: tuple[DocumentWindow, ...]) -> tuple[DocumentWindow, ...]:
    """One main and up to two short contexts; preserve role/request order."""
    if type(windows) is not tuple or not 1 <= len(windows) <= 3 or any(not isinstance(w, DocumentWindow) for w in windows):
        raise SourceDocumentError("Use one main window and at most two context windows.")
    if sum(w.maximum_characters for w in windows) > MAX_CURRENT_TEXT:
        raise SourceDocumentError("Combined requested current text exceeds 6000 characters.")
    if any(context.maximum_characters > MAX_CONTEXT_TEXT for context in windows[1:]):
        raise SourceDocumentError("An optional context window exceeds 2000 characters.")
    for index, left in enumerate(windows):
        for right in windows[index+1:]:
            if max(left.start_character, right.start_character) < min(left.start_character + left.maximum_characters,
                                                                    right.start_character + right.maximum_characters):
                raise SourceDocumentError("Current and context windows must not overlap.")
    return windows


def parse_exhibit_selection(value):
    """Parse a `source_document` request object; only EX-99.1 is accepted here."""
    if not isinstance(value, dict) or set(value) != {"filename", "sequence", "document_type"}:
        raise SourceDocumentError("source_document requires exactly filename, sequence and document_type.")
    if value["document_type"] != "EX-99.1":
        raise SourceDocumentError("Only explicitly selected EX-99.1 HTML is supported for source planning.")
    return ExhibitSelection(**value)


def parse_context_window(value):
    """Parse a `current_context` request object into a window of at most 2000 characters."""
    if not isinstance(value, dict) or set(value) != {"start_character", "maximum_excerpt_characters"}:
        raise SourceDocumentError("current_context requires exactly start_character and maximum_excerpt_characters.")
    window = DocumentWindow(value["start_character"], value["maximum_excerpt_characters"])
    if window.maximum_characters > MAX_CONTEXT_TEXT:
        raise SourceDocumentError("The context passage exceeds 2000 characters.")
    return window


_WINDOW_RECEIPT = re.compile(
    r"Selected normalized (?:primary-document|document) character range \[([0-9]{1,7}),([0-9]{1,7})\) "
    r"of ([0-9]{1,7}) characters \(zero-based Unicode code points\); text outside this range was not included\. "
    r"Full normalized-text SHA-256 \(UTF-8\): ([0-9a-f]{64})\. Full acquired-byte SHA-256: ([0-9a-f]{64})\.", re.ASCII)


def window_receipt(document):
    """Read the selected-range receipt from an extracted document's limitations.

    Returns start/end/total characters and the normalized and raw SHA-256 hashes;
    raises SourceDocumentError unless exactly one receipt line is present.
    """
    matches = [m for line in document.limitations if (m := _WINDOW_RECEIPT.fullmatch(line))]
    if len(matches) != 1:
        raise SourceDocumentError("A unique supported selected-window receipt is required.")
    m = matches[0]
    return {"start_character": int(m[1]), "end_character": int(m[2]), "normalized_characters": int(m[3]),
            "normalized_sha256": m[4], "raw_sha256": m[5]}


@dataclass(frozen=True)
class AcquiredPassage:
    """One acquired passage (`current`, `current_context` or `supporting_context`) and its adapted evidence."""

    role: str
    document: object
    adapted: object
    index_binding: IndexedDocument | None


def acquire_current(brief, *, filing_id, company_symbol, start_character, maximum_characters,
                    source_document, current_context, document_client, permissions, supporting_context=None):
    """Explicit path only: optional index, then one acquired/normalized document."""
    from .documents import ExtractedDocument, PARSER_VERSION, validate_filing_url
    from .evidence_adapter import VerifiedSourceMetadata, adapt_document
    from .research_api import COMPANY_BY_SYMBOL
    cik = COMPANY_BY_SYMBOL[company_symbol]["cik"]
    if brief.get("symbol") != company_symbol or brief.get("is_demo") is not False or brief.get("kind") != "filing" or brief.get("coverage") != "metadata_only":
        raise SourceDocumentError("The parent must be verified current filing metadata for the selected company.")
    if not re.fullmatch(r"sec:" + cik + r":[0-9]{10}-[0-9]{2}-[0-9]{6}", filing_id, re.ASCII):
        raise SourceDocumentError("The selected filing must match the curated issuer.")
    if supporting_context is not None and current_context is None:
        raise SourceDocumentError("supporting_context requires an explicit current_context.")
    windows = validate_current_windows((DocumentWindow(start_character, maximum_characters),)
                                      + ((current_context,) if current_context is not None else ())
                                      + ((supporting_context,) if supporting_context is not None else ()))
    primary_url = validate_filing_url(brief["filing_url"])
    accession = filing_id.split(":")[-1]
    prefix = f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}/"
    if not primary_url.startswith(prefix) or brief.get("id") != filing_id or brief.get("published_at") is None:
        raise SourceDocumentError("The parent descriptor archive or identity conflicts with the selected filing.")
    indexed = None
    url = primary_url
    if source_document is not None:
        if not isinstance(source_document, ExhibitSelection):
            raise SourceDocumentError("An explicit typed exhibit selection is required.")
        forms = [s.get("excerpt") for s in brief.get("sources", []) if isinstance(s, dict)
                 and s.get("title") == "SEC submissions: form field" and s.get("url") == f"https://data.sec.gov/submissions/CIK{cik}.json"
                 and s.get("published_at") == brief["published_at"]]
        if len(forms) != 1:
            raise SourceDocumentError("The exact verified metadata form is absent or ambiguous.")
        filing = FilingIdentity(cik, accession, forms[0], primary_url.rsplit("/", 1)[1], brief["published_at"])
        indexed = document_client.fetch_index(filing, source_document)
        if not isinstance(indexed, IndexedDocument) or indexed.filing != filing or indexed.selection != source_document:
            raise SourceDocumentError("The index client returned conflicting document identity.")
        url = indexed.source_url
    documents = document_client.fetch_windows(url, published_at=brief["published_at"], windows=windows)
    if type(documents) is not tuple or len(documents) != len(windows):
        raise SourceDocumentError("Every explicit passage must be acquired; no partial fallback.")
    result, common = [], None
    for role, window, document in zip(("current", "current_context", "supporting_context"), windows, documents):
        if not isinstance(document, ExtractedDocument) or document.parser_version != PARSER_VERSION:
            raise SourceDocumentError("A supported extracted document is required.")
        if indexed is not None and _stamp(document.retrieved_at) < _stamp(indexed.index_retrieved_at):
            raise SourceDocumentError("Document retrieval cannot precede its selected index snapshot.")
        receipt = window_receipt(document)
        start, end, total = (receipt[k] for k in ("start_character", "end_character", "normalized_characters"))
        if (document.source_url != url or document.published_at != brief["published_at"] or not document.text.strip()
                or start != window.start_character or not 0 <= start < end <= total <= 3_000_000
                or end != min(start + window.maximum_characters, total) or len(document.text) != end - start
                or document.raw_sha256 != receipt["raw_sha256"] or document.truncated != (start > 0 or end < total)):
            raise SourceDocumentError("The extracted passage conflicts with its explicit range or parent.")
        snapshot = (url, document.published_at, document.retrieved_at, document.raw_sha256,
                    receipt["normalized_sha256"], total, document.parser_version)
        if common is not None and snapshot != common:
            raise SourceDocumentError("Current/context passages must share one acquired document snapshot.")
        common = snapshot
        metadata = VerifiedSourceMetadata(filing_id, brief["title"], company_symbol, url, brief["published_at"], False)
        adapted = adapt_document(document, metadata=metadata, permissions=permissions, indexed_document=indexed, window_role=role)
        result.append(AcquiredPassage(role, document, adapted, indexed))
    return tuple(result)


@dataclass(frozen=True)
class _Cell:
    text: str
    links: tuple[tuple[str, str], ...]


class _IndexParser(HTMLParser):
    """Only the unique SEC Document Format Files table; bounded structure."""
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.depth = 0
        self.drop_depth = None
        self.document_table_depth = None
        self.document_tables = 0
        self.rows = []
        self.row = None
        self.cell = None
        self.cell_links = []
        self.link = None
        self.link_text = []
        self.visible = []

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        if any(sum(key == critical for key, _ in attrs) > 1 for critical in ("href", "summary")):
            raise SourceDocumentError("Duplicate SEC index link or table attributes are ambiguous.")
        attrs = dict(attrs)
        void = tag in {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
        if not void:
            self.depth += 1
        if self.depth > 256:
            raise SourceDocumentError("The SEC index nesting exceeds its bound.")
        if self.drop_depth is not None:
            return
        if tag in {"script", "style", "head", "template", "noscript"}:
            self.drop_depth = self.depth
            return
        if tag == "table":
            if self.document_table_depth is not None:
                raise SourceDocumentError("Nested SEC document tables are ambiguous.")
            if " ".join(attrs.get("summary", "").lower().split()) == "document format files":
                self.document_tables += 1
                self.document_table_depth = self.depth
        if self.document_table_depth is None:
            return
        if tag == "tr":
            if self.row is not None:
                raise SourceDocumentError("Nested SEC index rows are ambiguous.")
            self.row = []
        elif tag in {"td", "th"}:
            if self.row is None or self.cell is not None:
                raise SourceDocumentError("The SEC index has malformed cells.")
            self.cell, self.cell_links = [], []
        elif tag == "a" and self.cell is not None:
            if self.link is not None or "href" not in attrs:
                raise SourceDocumentError("The SEC index has ambiguous document links.")
            self.link, self.link_text = attrs["href"], []

    def handle_endtag(self, tag):
        tag = tag.lower()
        if self.drop_depth is not None:
            if self.depth == self.drop_depth:
                self.drop_depth = None
        elif self.document_table_depth is not None:
            if tag == "a" and self.link is not None:
                self.cell_links.append((self.link, " ".join(" ".join(self.link_text).split())))
                self.link, self.link_text = None, []
            elif tag in {"td", "th"} and self.cell is not None:
                if self.link is not None:
                    raise SourceDocumentError("The SEC index has an unclosed document link.")
                self.row.append(_Cell(" ".join(" ".join(self.cell).split()), tuple(self.cell_links)))
                self.cell = None
            elif tag == "tr" and self.row is not None:
                if self.cell is not None or len(self.rows) >= MAX_INDEX_ROWS + 1:
                    raise SourceDocumentError("The SEC index rows are malformed or oversized.")
                self.rows.append(tuple(self.row))
                self.row = None
            elif tag == "table" and self.depth == self.document_table_depth:
                if self.row is not None:
                    raise SourceDocumentError("The SEC document table is incomplete.")
                self.document_table_depth = None
        if tag not in {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}:
            self.depth -= 1
            if self.depth < 0:
                raise SourceDocumentError("The SEC index markup is unbalanced.")

    def handle_data(self, data):
        if self.drop_depth is None:
            self.visible.append(data)
            if self.cell is not None:
                self.cell.append(data)
            if self.link is not None:
                self.link_text.append(data)


def _bound_link(href, *, filing, filename):
    direct = filing.archive_path + filename
    # Precisely recognized SEC viewer prefixes only; never a generic URL decode.
    if href not in {direct, "https://www.sec.gov" + direct, "/ix?doc=" + direct, "/ixviewer/doc/action?doc=" + direct}:
        raise SourceDocumentError("The selected SEC index link conflicts with its issuer, accession or filename.")


def bind_exhibit(index_body: bytes, *, index_url: str, retrieved_at: str, content_type: str,
                 filing: FilingIdentity, selection: ExhibitSelection) -> IndexedDocument:
    """Bind supplied index bytes to an explicit supported exhibit in the same filing."""
    from .documents import _decode_html, _reject_block_page, DocumentError
    if not isinstance(filing, FilingIdentity) or not isinstance(selection, ExhibitSelection):
        raise SourceDocumentError("Verified parent metadata and an explicit exhibit selection are required.")
    if filing.form == "424B4":
        raise SourceDocumentError("A 424B4 prospectus is supported only as its primary document, not an exhibit parent.")
    if index_url != filing.index_url or not isinstance(index_body, bytes) or not 0 < len(index_body) <= MAX_INDEX_BYTES:
        raise SourceDocumentError("The canonical SEC index or its bounded body is invalid.")
    if _stamp(retrieved_at) < _stamp(filing.published_at, allow_date=True):
        raise SourceDocumentError("Index retrieval cannot precede filing publication.")
    if not isinstance(content_type, str):
        raise SourceDocumentError("The SEC index content type is invalid.")
    parser = _IndexParser()
    try:
        html = _decode_html(index_body, content_type)
        parser.feed(html)
        parser.close()
        visible = " ".join(" ".join(parser.visible).split())
        _reject_block_page(html, visible)
    except (DocumentError, ValueError, AssertionError, RecursionError):
        raise SourceDocumentError("The SEC index could not be parsed safely.") from None
    if parser.document_tables != 1 or parser.document_table_depth is not None or parser.row is not None or parser.cell is not None:
        raise SourceDocumentError("The SEC index has no unique complete document table.")
    accessions = re.findall(r"SEC Accession No\.\s*([0-9]{10}-[0-9]{2}-[0-9]{6})(?![0-9])", visible)
    ciks = re.findall(r"\bCIK\s*:\s*([0-9]{1,10})(?![0-9])", visible)
    if accessions != [filing.accession] or not ciks or {int(cik) for cik in ciks} != {int(filing.cik)}:
        raise SourceDocumentError("The SEC index's accession or filer CIK conflicts with selected metadata.")
    if not parser.rows or tuple(c.text for c in parser.rows[0]) != ("Seq", "Description", "Document", "Type", "Size"):
        raise SourceDocumentError("The SEC index document columns are unsupported.")
    rows, seen = [], set()
    for cells in parser.rows[1:]:
        if len(cells) != 5:
            raise SourceDocumentError("The SEC index document row has missing or extra fields.")
        sequence, description, document, kind, size = cells
        if not sequence.text:
            if description.text == "Complete submission text file" and document.text == filing.accession + ".txt" and not kind.text:
                continue
            raise SourceDocumentError("The SEC index has an unidentified document row.")
        if not re.fullmatch(r"[1-9][0-9]{0,2}", sequence.text, re.ASCII) or int(sequence.text) in seen:
            raise SourceDocumentError("The SEC index document sequences are absent or duplicated.")
        seen.add(int(sequence.text))
        # Document filename comes from exactly one nonempty linked label. Ignore
        # no-text icon links; an additional text link is ambiguous and refused.
        links = [(href, text) for href, text in document.links if text]
        if len(links) != 1:
            raise SourceDocumentError("The SEC index document link is absent or ambiguous.")
        href, filename = links[0]
        _filename(filename)
        if document.text not in {filename, filename + " iXBRL"}:
            raise SourceDocumentError("The SEC index document label is ambiguous.")
        if not re.fullmatch(r"[0-9]{1,12}", size.text, re.ASCII) or int(size.text) <= 0 or not kind.text:
            raise SourceDocumentError("The SEC index document type or size is invalid.")
        rows.append((int(sequence.text), filename, kind.text, int(size.text), href))
    primary = [row for row in rows if row[1] == filing.primary_filename or row[2] == filing.form]
    if len(primary) != 1 or primary[0][1:3] != (filing.primary_filename, filing.form):
        raise SourceDocumentError("The SEC index primary document conflicts with selected metadata.")
    _bound_link(primary[0][4], filing=filing, filename=filing.primary_filename)
    matches = [row for row in rows if row[0] == selection.sequence or row[1] == selection.filename]
    if len(matches) != 1 or matches[0][:3] != (selection.sequence, selection.filename, selection.document_type):
        raise SourceDocumentError("The exact exhibit is absent, duplicated or has a conflicting role; no primary cover substituted.")
    selected = matches[0]
    if selected[1] == filing.primary_filename:
        raise SourceDocumentError("A primary cover cannot serve as the selected exhibit.")
    _bound_link(selected[4], filing=filing, filename=selection.filename)
    return IndexedDocument(filing, selection, filing.document_url(selection.filename), index_url,
                           sha256(index_body).hexdigest(), retrieved_at, selected[3])

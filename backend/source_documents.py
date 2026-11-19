"""Pure, explicit SEC-index exhibit binding and bounded current-window plans.

No transport, model, permissions, evidence adaptation or generation integration.
Caller supplies official index bytes and independently verified parent metadata.
These checks bind identities/roles to that snapshot; they do not authenticate SEC.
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
    pass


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
        if not isinstance(self.form, str) or self.form not in {"6-K", "6-K/A", "20-F", "20-F/A", "8-K", "8-K/A", "10-K", "10-K/A", "10-Q", "10-Q/A"}:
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
    filename: str
    sequence: int
    document_type: str = "EX-99.1"

    def __post_init__(self):
        _filename(self.filename, html_only=True)
        if type(self.sequence) is not int or not 1 <= self.sequence <= 999:
            raise SourceDocumentError("An explicit positive SEC document sequence is required.")
        if self.document_type != "EX-99.1":
            raise SourceDocumentError("Only explicitly selected EX-99.1 HTML is supported.")


@dataclass(frozen=True)
class IndexedDocument:
    filing: FilingIdentity
    selection: ExhibitSelection
    source_url: str
    index_url: str
    index_raw_sha256: str
    index_retrieved_at: str
    index_listed_bytes: int
    document_scope: str = "index_bound_sec_exhibit"


@dataclass(frozen=True)
class DocumentWindow:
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
    """One main and at most one short context; preserve role/request order."""
    if type(windows) is not tuple or not 1 <= len(windows) <= 2 or any(not isinstance(w, DocumentWindow) for w in windows):
        raise SourceDocumentError("Use one main window and at most one context window.")
    if sum(w.maximum_characters for w in windows) > MAX_CURRENT_TEXT:
        raise SourceDocumentError("Combined requested current text exceeds 6000 characters.")
    if len(windows) == 2:
        main, context = windows
        if context.maximum_characters > MAX_CONTEXT_TEXT:
            raise SourceDocumentError("The optional context window exceeds 2000 characters.")
        if max(main.start_character, context.start_character) < min(main.start_character + main.maximum_characters,
                                                                  context.start_character + context.maximum_characters):
            raise SourceDocumentError("Current and context windows must not overlap.")
    return windows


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
    """Bind supplied index bytes to an explicit same-filing EX-99.1 selection."""
    from .documents import _decode_html, _reject_block_page, DocumentError
    if not isinstance(filing, FilingIdentity) or not isinstance(selection, ExhibitSelection):
        raise SourceDocumentError("Verified parent metadata and an explicit exhibit selection are required.")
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
    ciks = re.findall(r"\bCIK:\s*([0-9]{1,10})(?![0-9])", visible)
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

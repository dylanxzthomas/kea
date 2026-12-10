"""Bounded primary-filing HTML acquisition and text extraction; no AI or endpoints.

Importing this module performs no I/O. Content is always an excerpt of a single
primary document, even when it fits the text limit; exhibits are never inferred.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

from dataclasses import dataclass
import errno
from hashlib import sha256
from html import unescape
from html.parser import HTMLParser
import re
import time
from typing import Callable, Mapping, Protocol
from urllib import error, request

from .research_api import (
    NoRedirect, RequestThrottle, ResearchError, _remaining, utc_now,
    valid_filing_date, valid_iso_timestamp, validate_user_agent,
)


MAX_DOCUMENT_BYTES = 16_000_000
MAX_NORMALIZED_CHARACTERS = 3_000_000
MAX_EXCERPT_CHARACTERS = 12_000
SOCKET_TIMEOUT_SECONDS = 5.0
STREAM_BUDGET_SECONDS = 30.0
AUTOMATIC_STREAM_BUDGET_SECONDS = 75.0
READ_CHUNK_BYTES = 16_384
MAX_HTML_DEPTH = 256
PARSER_VERSION = "sec-visible-html/1.0.0"
_DEFAULT_THROTTLE = RequestThrottle()
_TRANSIENT_HTTP = frozenset({408, 429, 500, 502, 503, 504})
_TRANSIENT_ERRNO = frozenset({errno.ETIMEDOUT, errno.ECONNRESET, errno.ECONNABORTED, errno.EPIPE})
_ARCHIVE_URL = re.compile(
    r"https://www\.sec\.gov/Archives/edgar/data/"
    r"[1-9][0-9]{0,9}/[0-9]{18}/[A-Za-z0-9][A-Za-z0-9_.-]{0,199}",
    flags=re.ASCII,
)
_EXTRACTION_LIMITATIONS = (
    "Only this primary document was acquired; linked exhibits, attachments and other filings were not fetched.",
    "An 8-K primary document may be a cover page; this does not establish access to an earnings release or transcript.",
    "Visibility uses HTML attributes and selected inline styles, not a browser or external CSS.",
    "Text and table whitespace is normalized; this is not byte-exact HTML or a complete filing audit.",
)


class DocumentError(ResearchError):
    """Safe source-acquisition/extraction failure; never a replacement document."""


class TransientSECDocumentError(DocumentError):
    """A temporary failure while downloading a literal direct SEC document."""

    def __init__(self, message, *, source_url):
        super().__init__(message)
        self.source_url = source_url


def _transport_error(reason, source_url):
    transient = isinstance(reason, TimeoutError) or (isinstance(reason, OSError) and reason.errno in _TRANSIENT_ERRNO)
    message = "SEC document acquisition failed or timed out; no document substituted."
    return TransientSECDocumentError(message, source_url=source_url) if transient else DocumentError(message)


@dataclass(frozen=True)
class ExtractedDocument:
    """Visible text excerpt from one SEC primary document, with provenance.

    `raw_sha256` hashes the original bytes; `truncated` says the excerpt stopped
    before the end of the document.
    """
    source_url: str
    published_at: str
    retrieved_at: str
    raw_sha256: str
    text: str
    parser_version: str
    truncated: bool
    coverage: str = "source_excerpt"
    limitations: tuple[str, ...] = _EXTRACTION_LIMITATIONS


@dataclass(frozen=True)
class FetchResponse:
    """Transport result; injected transports must also honor passed bounds."""
    status: int
    body: bytes
    final_url: str
    content_type: str = "text/html"
    content_encoding: str = "identity"


class Throttle(Protocol):
    """Protocol for the shared SEC request throttle (see research_api.RequestThrottle)."""
    def wait(self, *, deadline=None, monotonic=None) -> None: ...


def validate_filing_url(url: str) -> str:
    """Accept a literal SEC archive URL, never normalize an untrusted URL."""
    if not isinstance(url, str) or not _ARCHIVE_URL.fullmatch(url):
        raise DocumentError("Only a direct HTTPS SEC archive primary-document URL is supported.")
    # Refuse ambiguous dot-like names even though slash traversal cannot match.
    if ".." in url.rsplit("/", 1)[1]:
        raise DocumentError("The SEC document filename is not supported.")
    return url


def _validate_dates(published_at: str, retrieved_at: str) -> None:
    if not (valid_filing_date(published_at) or valid_iso_timestamp(published_at)):
        raise DocumentError("A valid source publication date or timestamp is required.")
    if not valid_iso_timestamp(retrieved_at):
        raise DocumentError("A timezone-aware original retrieval timestamp is required.")


_VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
_DROP = {"head", "script", "style", "template", "noscript", "ix:hidden"}
_BLOCK = {
    "address", "article", "aside", "blockquote", "caption", "dd", "div", "dl", "dt",
    "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4",
    "h5", "h6", "header", "hr", "li", "main", "nav", "ol", "p", "pre", "section",
    "table", "tbody", "tfoot", "thead", "tr", "ul",
}
_HIDDEN_STYLE = re.compile(
    r"(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*(?:hidden|collapse)|"
    r"content-visibility\s*:\s*hidden)\s*(?:!\s*important\s*)?(?:;|$)", re.I,
)


class _VisibleTextParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack: list[tuple[str, bool]] = []
        self.parts: list[str] = []

    @property
    def hidden(self) -> bool:
        return bool(self.stack and self.stack[-1][1])

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        own_hidden = (
            tag in _DROP or "hidden" in attributes
            or (attributes.get("aria-hidden") or "").strip().lower() == "true"
            or bool(_HIDDEN_STYLE.search(attributes.get("style") or ""))
        )
        hidden = self.hidden or own_hidden
        if not hidden:
            if tag in _BLOCK or tag == "br":
                self.parts.append("\n")
            elif tag in {"td", "th"}:
                self.parts.append("\t")
        if tag not in _VOID:
            if len(self.stack) >= MAX_HTML_DEPTH:
                raise DocumentError("The filing HTML exceeds the supported nesting limit.")
            self.stack.append((tag, hidden))

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        self.handle_starttag(tag, attrs)
        # A slash does not make an HTML script/style element void. Prefer
        # suppressing malformed content to exposing script text as evidence.
        if tag not in _VOID and tag not in {"script", "style", "template", "noscript"}:
            self.handle_endtag(tag)

    def handle_endtag(self, tag: str) -> None:
        # Conservatively unwind a matching ancestor on malformed markup. An
        # unmatched close tag never clears a hidden ancestor.
        match = next((i for i in range(len(self.stack) - 1, -1, -1) if self.stack[i][0] == tag), None)
        if match is None:
            return
        was_hidden = self.hidden
        del self.stack[match:]
        if not was_hidden and tag in _BLOCK:
            self.parts.append("\n")

    def handle_data(self, data: str) -> None:
        if not self.hidden:
            # Source indentation/newlines are not row boundaries. Only markup
            # separators add LF/TAB, so pretty-printed tables remain coherent.
            self.parts.append(re.sub(r"\s+", " ", data))

    def visible_text(self) -> str:
        # Preserve rows/paragraphs as LF and cell boundaries as TAB. Collapse
        # other whitespace without changing Unicode normalization/composition.
        raw = "".join(self.parts).replace("\r\n", "\n").replace("\r", "\n")
        raw = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", "", raw)
        lines = []
        for line in raw.split("\n"):
            line = re.sub(r"[^\S\n\t]+", " ", line).strip(" ")
            # Each cell starts with TAB. Remove exactly the first marker,
            # retaining genuinely empty first/last cells and internal columns.
            if line.startswith("\t"):
                line = line[1:]
            lines.append("\t".join(cell.strip(" ") for cell in line.split("\t")))
        return "\n".join(line for line in lines if line)


def _decode_html(body: bytes, content_type: str) -> str:
    media_type = content_type.split(";", 1)[0].strip().lower()
    if media_type not in {"text/html", "application/xhtml+xml"}:
        raise DocumentError("The SEC response is not supported HTML content.")
    charset_match = re.search(r"charset\s*=\s*[\"']?([A-Za-z0-9._-]+)", content_type, re.I)
    if charset_match is None:
        # HTML charset declarations are ASCII-compatible; inspect only the head
        # prefix. No full-body lossy decode is used to guess an encoding.
        head = body[:4096].decode("ascii", errors="ignore")
        charset_match = re.search(r"<meta\b[^>]*charset\s*=\s*[\"']?([A-Za-z0-9._-]+)", head, re.I)
    encoding = charset_match.group(1).lower() if charset_match else "utf-8-sig"
    supported = {"utf-8", "utf8", "utf-8-sig", "windows-1252", "cp1252", "iso-8859-1", "latin1", "us-ascii", "ascii"}
    if encoding not in supported:
        raise DocumentError("The SEC HTML character encoding is not supported.")
    try:
        return body.decode(encoding, errors="strict").removeprefix("\ufeff")
    except UnicodeDecodeError:
        raise DocumentError("The SEC HTML could not be decoded without altering its text.") from None


def _reject_block_page(html: str, visible: str) -> None:
    title_match = re.search(r"<title\b[^>]*>(.*?)</title\s*>", html[:20_000], re.I | re.S)
    title = unescape(re.sub(r"<[^>]*>", " ", title_match.group(1))).lower() if title_match else ""
    prefix = " ".join(visible[:4096].lower().split())
    sec_markers = (
        "your request originates from an undeclared automated tool",
        "request rate threshold exceeded",
        "please declare your traffic by updating your user agent",
    )
    if any(marker in title or marker in prefix for marker in sec_markers) or (
        "access denied" in title or (len(visible) < 2000 and prefix.startswith("access denied"))
    ):
        raise DocumentError("SEC returned an access or rate-limit page instead of a filing.")


def extract_document(
    body: bytes, *, source_url: str, published_at: str, retrieved_at: str,
    content_type: str = "text/html", max_characters: int = MAX_EXCERPT_CHARACTERS,
    start_character: int = 0,
) -> ExtractedDocument:
    """Select a zero-based code-point window after bounded HTML normalization."""
    validate_filing_url(source_url)
    _validate_dates(published_at, retrieved_at)
    _validate_selection(start_character, max_characters)
    text, raw_digest = _normalize_snapshot(body, content_type)
    return _select_snapshot(text, raw_digest, source_url=source_url, published_at=published_at,
                            retrieved_at=retrieved_at, start_character=start_character, max_characters=max_characters)


def _normalize_snapshot(body, content_type):
    """One bounded decode/visibility pass; no selection or network side effects."""
    if not isinstance(body, bytes) or not body or len(body) > MAX_DOCUMENT_BYTES:
        raise DocumentError("The SEC document is empty, invalid or exceeds the 16 MB limit.")
    if not isinstance(content_type, str):
        raise DocumentError("The SEC response content type is missing or invalid.")
    html = _decode_html(body, content_type)
    parser = _VisibleTextParser()
    try:
        parser.feed(html)
        parser.close()
    except DocumentError:
        raise
    except (ValueError, AssertionError, RecursionError):
        raise DocumentError("The SEC filing HTML could not be parsed safely.") from None
    text = parser.visible_text()
    if len(text) > MAX_NORMALIZED_CHARACTERS:
        raise DocumentError("The SEC document exceeds the 3,000,000 normalized-character limit.")
    _reject_block_page(html, text)
    if not text:
        raise DocumentError("The SEC document contains no supported visible text.")
    return text, sha256(body).hexdigest()


def _select_snapshot(text, raw_digest, *, source_url, published_at, retrieved_at, start_character, max_characters, generic=False):
    if start_character >= len(text):
        raise DocumentError("The requested excerpt starts outside the normalized primary document.")
    end_character = min(start_character + max_characters, len(text))
    selected = text[start_character:end_character]
    if not selected.strip():
        raise DocumentError("The requested excerpt contains no non-whitespace visible text.")
    label = "document" if generic else "primary-document"
    selection = (
        f"Selected normalized {label} character range [{start_character},{end_character}) "
        f"of {len(text)} characters (zero-based Unicode code points); text outside this range was not included. "
        f"Full normalized-text SHA-256 (UTF-8): {sha256(text.encode('utf-8')).hexdigest()}. "
        f"Full acquired-byte SHA-256: {raw_digest}."
    )
    limitations = (("Only this selected SEC HTML document was acquired; linked documents were not fetched.",
                    "A selected primary filing may be a cover page; document role and exhibit access require separate index binding.",
                    *_EXTRACTION_LIMITATIONS[2:]) if generic else _EXTRACTION_LIMITATIONS)
    return ExtractedDocument(
        source_url=source_url, published_at=published_at, retrieved_at=retrieved_at,
        raw_sha256=raw_digest, text=selected,
        parser_version=PARSER_VERSION, truncated=start_character > 0 or end_character < len(text),
        limitations=(*limitations, selection),
    )


def _validate_selection(start_character: int, max_characters: int) -> None:
    if type(start_character) is not int or not 0 <= start_character < MAX_NORMALIZED_CHARACTERS:
        raise DocumentError("The excerpt start must be an integer from 0 to 2,999,999 characters.")
    if type(max_characters) is not int or not 1 <= max_characters <= MAX_EXCERPT_CHARACTERS:
        raise DocumentError("The requested excerpt limit must be between 1 and 12,000 characters.")


class DocumentClient:
    """One primary document per call; shared throttling can be injected.

    The optional fetcher receives (Request, timeout=..., max_bytes=...) and must
    return FetchResponse. It is intended for controlled transports/offline tests,
    not arbitrary URL access. All returned fields are checked again here.
    A caller can choose a shorter budget for indexes or a longer one for background generation.
    The same socket, content, URL and byte limits still apply.
    """
    def __init__(
        self, user_agent: str = "", *, throttle: Throttle | None = None,
        fetcher: Callable[..., FetchResponse] | None = None,
        now: Callable[[], str] = utc_now, monotonic: Callable[[], float] = time.monotonic,
        stream_budget_seconds: float = STREAM_BUDGET_SECONDS,
    ):
        if (type(stream_budget_seconds) not in (int, float)
                or not SOCKET_TIMEOUT_SECONDS <= stream_budget_seconds <= AUTOMATIC_STREAM_BUDGET_SECONDS):
            raise DocumentError("A bounded SEC document streaming time budget is required.")
        self.user_agent = user_agent
        self.throttle = throttle if throttle is not None else _DEFAULT_THROTTLE
        self.fetcher = fetcher if fetcher is not None else self._network_fetch
        self.now = now
        self.monotonic = monotonic
        self.stream_budget_seconds = float(stream_budget_seconds)

    def fetch_brief(self, brief: Mapping[str, object], *, start_character: int = 0,
                    max_characters: int = MAX_EXCERPT_CHARACTERS) -> ExtractedDocument:
        """Caller verifies company/metadata identity before handing off a brief."""
        if not isinstance(brief, Mapping) or brief.get("is_demo") is not False:
            raise DocumentError("Only verified non-demo filing metadata can request a document.")
        return self.fetch(brief.get("filing_url"), published_at=brief.get("published_at"),
                          start_character=start_character, max_characters=max_characters)

    def fetch(self, filing_url: str, *, published_at: str, start_character: int = 0,
              max_characters: int = MAX_EXCERPT_CHARACTERS) -> ExtractedDocument:
        """Fetch one SEC archive document and return a bounded visible-text excerpt.

        `start_character` and `max_characters` select the window of normalized text.
        """
        url = validate_filing_url(filing_url)
        _validate_selection(start_character, max_characters)
        response, retrieved_at = self._acquire(url, published_at=published_at)
        return extract_document(response.body, source_url=url, published_at=published_at,
                                retrieved_at=retrieved_at, content_type=response.content_type,
                                start_character=start_character, max_characters=max_characters)

    def fetch_windows(self, filing_url: str, *, published_at: str, windows):
        """Fetch a document once and return one excerpt per validated character window."""
        from .source_documents import validate_current_windows
        windows = validate_current_windows(windows)
        url = validate_filing_url(filing_url)
        response, retrieved_at = self._acquire(url, published_at=published_at)
        _validate_dates(published_at, retrieved_at)
        text, raw_digest = _normalize_snapshot(response.body, response.content_type)
        return tuple(_select_snapshot(text, raw_digest, source_url=url, published_at=published_at,
                                      retrieved_at=retrieved_at, start_character=w.start_character,
                                      max_characters=w.maximum_characters, generic=True) for w in windows)

    def discover(self, filing_url: str, *, published_at: str, query: str,
                 maximum_matches: int = 5, snippet_characters: int = 1200):
        """Acquire/normalize once; return only bounded literal-match snippets.

        The operator discovery wrapper binds the canonical URL to exact company
        and filing metadata. Existing fetch/window APIs and limits are unchanged.
        """
        from .source_passages import DiscoveredDocument, locate_passages, validate_discovery
        validate_discovery(query, maximum_matches, snippet_characters)
        url = validate_filing_url(filing_url)
        response, retrieved_at = self._acquire(url, published_at=published_at)
        _validate_dates(published_at, retrieved_at)
        text, raw_digest = _normalize_snapshot(response.body, response.content_type)
        matches, has_more = locate_passages(text, query, maximum_matches=maximum_matches,
                                           snippet_characters=snippet_characters)
        return DiscoveredDocument(url, published_at, retrieved_at, raw_digest,
                                  sha256(text.encode("utf-8")).hexdigest(), len(text),
                                  PARSER_VERSION, query, matches, has_more)

    def fetch_index(self, filing, selection):
        """Fetch a filing's index page and bind the selected exhibit to its parent filing identity."""
        from .source_documents import FilingIdentity, ExhibitSelection, MAX_INDEX_BYTES, bind_exhibit
        if not isinstance(filing, FilingIdentity) or not isinstance(selection, ExhibitSelection):
            raise DocumentError("Explicit parent identity and exhibit selection are required.")
        response, retrieved_at = self._acquire(filing.index_url, published_at=filing.published_at, max_bytes=MAX_INDEX_BYTES)
        return bind_exhibit(response.body, index_url=filing.index_url, retrieved_at=retrieved_at,
                            content_type=response.content_type, filing=filing, selection=selection)

    def _acquire(self, url, *, published_at, max_bytes=MAX_DOCUMENT_BYTES, deadline=None):
        validate_filing_url(url)
        if not (valid_filing_date(published_at) or valid_iso_timestamp(published_at)):
            raise DocumentError("A valid source publication date or timestamp is required.")
        # Use only an explicitly supplied operator identity, never a guessed
        # identity or environment/credential discovery on import.
        if not isinstance(self.user_agent, str):
            raise DocumentError("An explicit SEC operator identity is required.")
        try:
            user_agent = validate_user_agent(self.user_agent)
        except ResearchError as exc:
            raise DocumentError(str(exc)) from None
        req = request.Request(url, headers={
            "User-Agent": user_agent, "Accept": "text/html, application/xhtml+xml",
            "Accept-Encoding": "identity",
        })
        if deadline is None:
            self.throttle.wait()
        else:
            self.throttle.wait(deadline=deadline, monotonic=self.monotonic)
        started = self.monotonic()
        try:
            timeout = SOCKET_TIMEOUT_SECONDS if deadline is None else min(SOCKET_TIMEOUT_SECONDS, _remaining(deadline, self.monotonic))
            bounds = {"deadline": deadline} if deadline is not None and self.fetcher == self._network_fetch else {}
            response = self.fetcher(req, timeout=timeout, max_bytes=max_bytes, **bounds)
        except DocumentError:
            raise
        except error.HTTPError as exc:
            exc.close()
            message = f"SEC document access failed (HTTP {exc.code}); no document substituted."
            if exc.geturl() == url and type(exc.code) is int and exc.code in _TRANSIENT_HTTP:
                raise TransientSECDocumentError(message, source_url=url) from None
            raise DocumentError(message) from None
        except error.URLError as exc:
            raise _transport_error(exc.reason, url) from None
        except OSError as exc:
            raise _transport_error(exc, url) from None
        if (not isinstance(response, FetchResponse) or type(response.status) is not int
                or type(response.body) is not bytes or not isinstance(response.content_type, str)):
            raise DocumentError("The document transport returned an invalid response.")
        if response.final_url != url:
            raise DocumentError("A redirected SEC document response was refused.")
        if not isinstance(response.content_encoding, str) or response.content_encoding.lower().strip() not in {"", "identity"}:
            raise DocumentError("Compressed SEC document responses are not supported.")
        if response.status != 200:
            message = f"SEC document access failed (HTTP {response.status}); no document substituted."
            if response.status in _TRANSIENT_HTTP:
                raise TransientSECDocumentError(message, source_url=url)
            raise DocumentError(message)
        if not response.body or len(response.body) > max_bytes:
            raise DocumentError("The SEC document is empty or exceeds its byte limit.")
        if self.monotonic() - started > self.stream_budget_seconds or (deadline is not None and self.monotonic() >= deadline):
            raise TransientSECDocumentError("SEC document acquisition exceeded the streaming time budget.", source_url=url)
        retrieved_at = self.now()
        return response, retrieved_at

    def _network_fetch(self, req: request.Request, *, timeout: float, max_bytes: int, deadline=None) -> FetchResponse:
        started = self.monotonic()
        # NoRedirect disables following all 30x destinations, including other
        # sec.gov hosts. geturl is checked as an additional postcondition.
        with request.build_opener(NoRedirect()).open(req, timeout=timeout) as response:
            if response.geturl() != req.full_url:
                raise DocumentError("A redirected SEC document response was refused.")
            if response.status != 200:
                return FetchResponse(status=response.status, body=b"", final_url=response.geturl())
            length = response.headers.get("Content-Length")
            if length is not None:
                try:
                    if int(length) < 0 or int(length) > max_bytes:
                        raise DocumentError("The SEC document exceeds the supported byte limit.")
                except ValueError:
                    raise DocumentError("The SEC response has an invalid content length.") from None
            encoding = response.headers.get("Content-Encoding", "identity")
            if encoding.lower().strip() not in {"", "identity"}:
                raise DocumentError("Compressed SEC document responses are not supported.")
            parts: list[bytes] = []
            size = 0
            # HTTPResponse.read1 does at most one underlying buffer read, so
            # the elapsed budget is checked between bounded socket reads.
            read_chunk = getattr(response, "read1", response.read)
            set_timeout = None
            if deadline is not None:
                try:
                    set_timeout = response.fp.raw._sock.settimeout
                except AttributeError:
                    raise DocumentError("The SEC document transport cannot enforce its read deadline.") from None
            while True:
                if self.monotonic() - started > self.stream_budget_seconds:
                    raise TransientSECDocumentError("SEC document acquisition exceeded the streaming time budget.", source_url=req.full_url)
                if set_timeout is not None:
                    set_timeout(min(timeout, _remaining(deadline, self.monotonic)))
                chunk = read_chunk(min(READ_CHUNK_BYTES, max_bytes + 1 - size))
                if not chunk:
                    break
                size += len(chunk)
                if size > max_bytes:
                    raise DocumentError("The SEC document exceeds the supported byte limit.")
                parts.append(chunk)
            return FetchResponse(
                status=response.status, body=b"".join(parts), final_url=response.geturl(),
                content_type=response.headers.get("Content-Type", ""), content_encoding=encoding,
            )

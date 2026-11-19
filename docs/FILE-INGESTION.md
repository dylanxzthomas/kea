# Primary SEC filing HTML ingestion

Implemented in `backend/documents.py`. This is a standalone acquisition/parser module, not an HTTP endpoint, synthesis engine or completed company-research workflow. It does not import the old analyst, call a model, fetch on import, discover credentials, read environment variables automatically or write a cache.

## Interface

```python
import os
from backend.documents import DocumentClient
from backend.research_api import SECClient

# The operator supplies this named configuration with their own real contact.
operator_identity = os.environ["SEC_USER_AGENT"]
metadata_client = SECClient(user_agent=operator_identity)
document_client = DocumentClient(
    user_agent=operator_identity,
    throttle=metadata_client.throttle,
)

# verified_brief comes from validated, non-demo company/filing metadata.
document = document_client.fetch_brief(verified_brief, start_character=0, max_characters=12000)
# Or supply an already-verified publication time and literal archive URL:
# document = document_client.fetch(filing_url, published_at=published_at)
```

The example is an integration sketch; no live acquisition was run for this implementation. `fetch_brief` requires `is_demo is False`, `filing_url` and `published_at`. It validates the URL and publication timestamp again. The caller remains responsible for company, accession and publication-date identity; accepting a dictionary is not proof that its facts are true.

For offline extraction, `extract_document(body: bytes, source_url=..., published_at=..., retrieved_at=...)` returns the same record without transport. Optional `start_character=0` and `max_characters=12000` select a bounded window after full bounded normalization. The size cannot exceed 12,000. `DocumentClient.fetch` and `fetch_brief` accept the same keyword arguments and validate their types/bounds before throttling or transport.

`DocumentError` extends the existing `ResearchError`. Failures do not fabricate a document or substitute demo text. The injectable transport returns `FetchResponse(status, body, final_url, content_type, content_encoding)` and receives the explicit request, timeout and byte budget. An injected transport must itself honor those budgets; the client rechecks status, URL, elapsed time, body size, encoding and content type before accepting its result.

## Returned provenance

| Field | Meaning |
|---|---|
| `source_url` | Exact accepted HTTPS archive URL; no canonicalization, redirect destination or inferred exhibit URL. |
| `published_at` | Supplied verified publication date/timestamp, preserved as given. It is not replaced with retrieval time. |
| `retrieved_at` | Original acquisition-completion timestamp supplied by the clock; offline extraction preserves its explicit timestamp. Reopening a record must not overwrite it. |
| `raw_sha256` | SHA-256 of all accepted response-body bytes before decoding, whitespace normalization or excerpt truncation. It does not hash only the displayed text. |
| `text` | The selected normalized visible-text excerpt, limited to at most 12,000 Unicode code points; offsets count code points rather than bytes or grapheme clusters. |
| `parser_version` | `sec-visible-html/1.0.0`; retain it when storing extracted records. A parser update can change the extraction without the raw source changing. |
| `truncated` | True when any normalized text is omitted before or after the selected window. False does not mean all filing context was acquired. |
| `coverage` | Always `source_excerpt`, never full-document audit or completed research. |
| `limitations` | Primary-document, missing-exhibit, visibility and normalization limitations, plus the exact zero-based half-open selected range `[start,end)`, full normalized length, full normalized-text UTF-8 SHA-256 and full acquired-byte SHA-256 (also retained in `raw_sha256`). The existing evidence adapter hashes these limitations into the immutable source version. |

`dataclasses.asdict(document)` can serialize the record without changing the v1 reader API. This change does not modify that API or add generation endpoints.

## URL and acquisition boundaries

The allowlist accepts only the literal form:

```text
https://www.sec.gov/Archives/edgar/data/<positive 1–10 digit CIK>/<18 digit accession>/<safe filename>
```

The filename is 1–200 ASCII letters/digits/underscore/hyphen/period, starts with a letter or digit, and cannot contain repeated periods. No URL stripping or normalization is performed. Alternate hosts, uppercase host spellings, user-info, explicit ports, query strings, fragments, extra paths, backslashes, percent escapes, whitespace, control characters and non-HTTPS schemes are rejected. Some legitimate but unsupported filenames/URLs may therefore need an explicitly reviewed adapter change; this module does not broaden access silently.

- Explicit `SEC_USER_AGENT` value is validated with the existing helper; no invented contact is supplied. Test fixture identities are never sent externally.
- All redirects are disabled, including redirects to another SEC URL. The final URL must equal the requested URL.
- Non-200 status, transport failure, 403/429, common SEC bot-block/rate-limit pages, empty/hidden-only content and unsupported encodings produce explicit errors. HTTP 200 alone is not proof of a filing.
- Only `text/html` and `application/xhtml+xml` are accepted. PDF, plain text, JSON and missing content type fail. Compressed responses are refused; requests ask for identity encoding.
- Maximum accepted primary HTML body is **16,000,000 bytes**, independently of the unchanged **3,000,000 normalized Unicode-character** cap. Markup-heavy filings may have large raw HTML but much less visible text; normalized text over its cap fails explicitly before any excerpt is returned. The metadata API response limit remains 3,000,000 bytes. Announced oversized/invalid Content-Length is rejected before reading; actual bytes are counted while streaming, including one extra byte to detect an oversized body.
- Socket timeout is **5 seconds**, with a **10-second elapsed streaming budget** checked between bounded reads and after acquisition. Reads are at most 16,384 bytes. This is not a process-enforced wall-clock deadline: a current socket read can run until its timeout, and OS DNS resolution is not independently canceled. The throttle wait is outside the acquisition budget. Production request deadlines and shared infrastructure limits remain an integration responsibility.
- A default process-local throttle admits at most one document request start per second. Pass the existing metadata client's throttle to coordinate both paths; separate processes need an external shared limiter.
- No retries, linked-page acquisition, exhibit discovery, index crawling or automatic follow-up fetches occur. No source or parsed-content cache is written by this module.

## Text extraction and known limitations

The standard-library `HTMLParser` removes comments and suppresses `head`, `script`, `style`, `template`, `noscript` and `ix:hidden` subtrees. It suppresses inherited HTML `hidden`, `aria-hidden=true`, and recognized inline `display:none`, `visibility:hidden/collapse` and `content-visibility:hidden` declarations, including case/spacing and `!important` variants covered by tests. `aria-hidden` is an accessibility signal, so this conservative rule may also omit visually displayed decorative material.

This is not a rendering engine. External stylesheets, class-based rules, CSS cascade/layout, generated content, images/OCR, JavaScript, viewport clipping and every possible inline CSS expression are not modeled. A source's hidden/public distinction must not be inferred solely from the parser. Unclosed hidden markup stays suppressed; malformed markup is conservatively unwound when a matching ancestor closes. Excessive HTML nesting is rejected at 256 open non-void elements. These behaviors can omit content; they do not establish browser-equivalent DOM recovery.

HTML entities are decoded. UTF-8 is the default, with an optional UTF-8 BOM removed. An explicit supported header or early meta charset can select Windows-1252, Latin-1 or ASCII. Decode errors and unsupported encodings fail rather than inserting replacement characters. Unicode normalization/composition is not changed.

Whitespace inside text nodes is collapsed to spaces, including source indentation and nonbreaking spaces. Markup block/paragraph/row boundaries and `<br>` become LF; table cells become TAB-separated values. Blank lines are omitted and cell-edge spaces trimmed; empty edge/interior table cells are retained in the tested simple-row cases. Text formatting, `pre` indentation, complete nested-table geometry, rowspan/colspan and column-to-period meaning are not reconstructed. Do not treat the resulting tabular text as validated financial metric identities.

The excerpt is an explicitly selected bounded window of normalized text, not an automatically discovered earnings section. Zero offset preserves the prior prefix behavior. `start_character` must be a strict integer (not a boolean, float, string or null) from 0 through 2,999,999, then must fall inside the actual normalized text. The selected end is `min(start + max_characters, actual_length)`; a short tail is not padded. Empty or whitespace-only selections fail without prefix fallback. This is a structural check, not proof of financial usefulness; a window may start/end mid-word or mid-table. The parser still processes only the accepted body, capped at 16,000,000 bytes, and rejects normalized text over 3,000,000 Unicode code points before selecting an excerpt. Raw bytes, normalized-text capacity and model/excerpt windows are separate limits; it does not retain an unbounded corpus. Selection offsets still stop at 2,999,999, and the 12,000-character extraction ceiling and 6,000-character operator generation windows are unchanged. Model input remains 12,000 characters by default, with a separately explicit configured maximum of 16,000 that cannot widen these source windows or bypass cost/budget checks.

The full raw-byte hash and unchanged normalization parser version identify acquisition provenance. The selection receipt also hashes the complete normalized text, and preserves the exact selected code-point range/length in limitations. Even identical words at different offsets get different evidence source versions. Existing stored records are not rewritten; newly extracted zero-offset records include the additional selection receipt and therefore can have a new source version. An exact quote from normalized text is not byte-exact HTML. A prefix or manually selected later window may still contain a cover page, table of contents or other limited context. A primary 8-K can refer to an earnings exhibit without containing it. This module never invents the exhibit, earnings numbers, transcript, comparison baseline or interpretation.

## Permitted-source basis and review boundary

This adapter follows the project's existing SEC-source policy: acquire a validated original primary filing through the documented public EDGAR access route, identify the operator, limit traffic and preserve provenance. The project's primary access references are:

- https://www.sec.gov/search-filings/edgar-application-programming-interfaces
- https://www.sec.gov/about/developer-resources
- https://www.sec.gov/os/accessing-edgar-data

These references and the existing source policy are an implementation basis, not a new live access/rights audit. Public availability does not automatically authorize redistribution of every embedded third-party item. Retention, downstream excerpts, display rights and any additional source/provider require the integration owner's source-policy review. This module does not fetch Seeking Alpha, earnings-transcript vendors, issuer IR websites or prediction-market data.

## Validation

Run from the repository root:

```sh
python3 -m unittest discover -s tests -p 'test_documents.py' -v
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

On November 18, 2026, **21 new document tests and all 39 backend tests passed**. Tests cover URL traversal/host spoofing/bad schemes, provenance and raw hashes, original timestamps, Unicode/entities/legacy decoding, malformed markup, hidden subtrees, pretty-printed tables and empty columns, limits/truncation, bot blocks, byte/status/redirect/encoding failures, stream deadlines and missing-exhibit honesty. HTTP behavior is tested through injected transports and patched openers only. No actual SEC, model or other provider request was made; live availability, real-document extraction quality, production concurrency and a complete research-generation workflow remain unverified.

## Source-only preview boundary

The [source-preview CLI](SOURCE-PREVIEW.md) now provides explicit bounded selection inspection. Default dry-run validates the plan without environment/network/storage access. Separate `--fetch` resolves the exact supported filing and acquires one bounded primary source, returning chosen text and surrounding context with exact ranges/hashes. It reads only the named SEC operator configuration, uses the inherited bounded metadata cache, and makes no model call or primary-text persistence. There is no local-file mode, automatic section discovery, search index, dashboard or approval token. The receipt describes the surrounding window separately from the chosen selection; later generation must match actual hashes/parser/range, not merely the offset. No live selection was fetched or reviewed during implementation.

An operator must inspect the selected text and surrounding context before generation/review. If source generation acquires the document again, verify the final saved evidence hash/range against the inspected snapshot; a matching offset alone does not establish matching content or adequate scope. This selection feature does not solve the broader primary-document-only coverage limitation.

# Explicit SEC exhibit and same-snapshot context selection

Proposal for integration review, November 19, 2026, from `2102a7a`. This lane initially owns only new `backend/source_documents.py`, its synthetic offline tests and this proposal. Root owns generation, financial-context/evidence adaptation and preview integration. The other source lane owns the raw-byte constant; this lane will not change it or any other source/network/model bound.

## Operator shape, additive and closed

Existing top-level `filing_id`, `start_character` and `maximum_excerpt_characters` retain their meaning. Omitting both new fields uses the current primary-document/single-window path without fetching an index or changing existing evidence versions.

```json
{
  "source_document": {
    "filename": "a2026q3consolidatedreport-.htm",
    "sequence": 2,
    "document_type": "EX-99.1"
  },
  "current_context": {
    "start_character": 1200,
    "maximum_excerpt_characters": 1200
  }
}
```

This is a shape example, not an execution configuration. `source_document` selects an explicit index-listed **EX-99.1 HTML exhibit** of the same selected filing. No URL or alternate accession is accepted. Initially no arbitrary exhibit types, PDF, graphics, discovery guesses or fallback to a cover. `current_context` is optional with either the selected primary document or selected exhibit; it adds exactly one short passage from that same acquired HTML. `null`, unknown fields, strings/bools in integer fields and duplicate/overlapping requested windows fail.

The main window remains 200–6000 characters. Context is 200–2000 characters; the configured requested sum is at most **6000**, including any shortened document tails (no exploiting short actual tails to accept oversized plans). Both starts retain existing normalized-code-point bounds. A missing/outside/blank passage fails the whole selection before model/budget operations; no trimming, padding or prefix substitution. Main/context roles are `current` and `current_context`, independent of numeric offset order.

**Conservative generator rule for root approval:** when `current_context` is used, total requested generation text, including any existing optional baseline passage, must be at most 6000. Current-only split windows have that same bound. Legacy configurations with no `current_context` retain their existing baseline behavior and whole serialized input cap. If this compatibility rule is undesirable, the initial split-current path can explicitly refuse combination with `baseline_source`; it must not silently relax the bound or ignore a source. The new pure module implements the same-document two-window bound only; root owns this cross-config rule.

## Index binding: one canonical manifest, one exact selection

The parent identity comes from the existing selected metadata, not user URL input: CIK, accession, form, primary filename and original publication/acceptance time. Derive the sole index URL as `https://www.sec.gov/Archives/edgar/data/{integerCIK}/{accessionWithoutHyphens}/{hyphenatedAccession}-index.htm`.

Proposed pure seam in `source_documents.py`:

```python
FilingIdentity(cik, accession, form, primary_filename, published_at)
ExhibitSelection(filename, sequence, document_type="EX-99.1")
bind_exhibit(index_body, *, index_url, retrieved_at, content_type,
             filing: FilingIdentity, selection: ExhibitSelection) -> IndexedDocument
```

`bind_exhibit` parses only the index's Document Format Files table, verifies parent accession and filer CIK, and requires a unique primary row agreeing with metadata plus a unique selected sequence/filename/type row. Selected links must resolve to the literal same SEC issuer/accession archive and exact filename; encoded traversal, query/fragment, foreign host, alternate accession, duplicate rows/links, missing role and unsupported type fail. Direct SEC paths and the precisely recognized SEC inline-viewer wrapper may identify a manifest row; the acquired document URL is always the direct canonical archive URL. The wrapper itself is never fetched.

`IndexedDocument` retains parent identity, selected filename/sequence/type, canonical document URL, canonical index URL, full acquired index-byte SHA-256 and original index retrieval time. Hashes bind what was acquired; they are not issuer truth/authenticity certification. The eventual acquired document raw hash is separate. No parser claim that the index has supplied a document-body hash.

Initial prototype accepts injected bounded official-index-shaped bytes and performs **no I/O**. A later root-approved transport wrapper must fetch the derived index once using the existing configured SEC identity, no redirects, existing timeout/throttle and a small bounded index body; it then calls the same pure binder. No arbitrary pasted URL fetch is introduced. The exact transport seam/limit needs root approval rather than reusing a full-body document cap casually for an index.

The pure prototype currently refuses index bodies above **512,000 bytes**, more than **256 document rows**, or HTML nesting above the existing 256-depth ceiling. These are new index-specific defensive bounds for review, not increases to any existing acquisition/normalization/model bound. It reuses the existing HTML decoder and block-page check. Transport integration remains unimplemented.

## One acquired body, independent window receipts

Proposed additive `documents.py` API, **not edited until approved**:

```python
DocumentWindow(start_character: int, maximum_characters: int)
DocumentClient.fetch_windows(filing_url, *, published_at,
                             windows: tuple[DocumentWindow, ...])
    -> tuple[ExtractedDocument, ...]
```

One or two windows only, requested sum ≤6000, second window ≤2000. Validate the complete plan before a network request. Acquire once through the existing body transport, normalize once through the existing visibility/encoding/block-page/nesting/normalized-length checks, assign one original retrieval clock, then slice both ranges. Both results retain the same URL, publication/retrieval clocks, raw/normalized full hashes, parser and full normalized length. Each carries its own exact zero-based half-open range receipt and truncation status; return requested role order. No two independent acquisitions hidden behind one call, full-body text in a packet, fetch loop, or duplicate passage concatenation.

Refactor existing `fetch`/`extract_document` through a private shared acquired/normalized snapshot if needed, preserving legacy return shape, wording, limits and behavior exactly. Do not implement two-window selection by calling `fetch` twice. Do not send a bounding span over a large gap just to reach both passages. Evidence adaptation needs a separate truthful exhibit scope rather than a primary-only limitation copied onto the exhibit.

## Root-owned integration contract

- `source_document` requires index binding before fetching the selected exhibit. Its selected role/index hash and document hash participate in the immutable evidence fingerprint; canonical event/filing ID remains the parent filing. Do not reuse one evidence ID/version for different ranges or roles.
- The main passage is existing `current`; optional context maps to **`current_context`** in `FinancialContext` role citations. The context cannot substitute for an absent value quotation. Every quote must occur in its explicitly acquired role; absent role/quote fails. Existing `baseline` remains an earlier-filing role, never an alias for same-filing accounting context.
- Packet unknowns must state that current/context are two selected passages from **one filing/document snapshot**, not independent corroboration, and preserve per-window role/range/hash and the exhibit/index relationship. All existing permissions, expiration, storage, input cap, budget, one-call and review/publication gates remain unchanged.
- Source-only preview should reuse the same binding/acquire-once/window path, return both roles with separate receipts, and remain dry-run by default. No approved use/display/model rights follow from successful acquisition. Existing one-window output/configuration remains unchanged when the optional fields are omitted.

## Focused acceptance

Synthetic offline tests will cover unique same-index binding; mismatched CIK/accession/primary/type/sequence/filename; duplicate/ambiguous rows/links; hostile or wrapped links; missing selected exhibit without cover fallback; immutable index hash/time; strict one/two-window plans, overlapping/blank/outside selections and combined bounds. Approved `DocumentClient` tests must prove one HTTP fetch and normalization, shared full hashes/clocks and distinct exact receipts, Unicode offsets, no request for an invalid plan and unchanged legacy behavior. Root-owned integration tests must reject missing `current_context` quotes, preserve source identity/permissions, fit the unchanged model-input/budget contract and make zero paid calls on source or validation failures.

Actual TSM/AAPL receipts motivate the interface but do not replace these tests: TSM's statement is EX-99.1; its ROC/IAS34 context is separated from its income table. AAPL's accounting opinion is separated from its annual table. No source packet is approved or published by this proposal.

## Prototype result, before shared-file approval

Implemented only `backend/source_documents.py` and `tests/test_source_documents.py`: pure identity/index/role binding and one/two-window plan validation. **23 new tests plus 27 existing document tests pass (50 total)** via `python3 -m unittest tests.test_source_documents tests.test_documents -v`; `git diff --check` passes. Inputs are explicitly synthetic official-index-shaped bytes; no live index parse or acquisition is claimed. No environment/credential lookup, network/model call, generated evidence/packet, source receipt rewrite or production behavior change occurred. `documents.py`, its byte constant, preview, evidence adapter, financial context, generator and App remain untouched. Single-acquisition normalization/window slicing, immutable per-window evidence versions and end-to-end preview/generator behavior remain pending root interface approval and implementation.

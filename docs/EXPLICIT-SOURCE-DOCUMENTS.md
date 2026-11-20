# Explicit SEC exhibit and same-document context

The operator can now select an exact index-listed EX-99.1 HTML exhibit and/or short same-document context passages. An optional third `supporting_context` preserves existing accounting quotations while adding analysis context. Existing configurations that omit the new fields retain their original primary-document path and immutable evidence identities. Reader API v1, App, permissions, model payload schema, cost accounting and publication gates are unchanged.

## Closed optional configuration

Add optional closed selections to `operator-generation-v1`; `supporting_context` requires `current_context`:

```json
{
  "maximum_excerpt_characters": 3000,
  "start_character": 10300,
  "source_document": {
    "filename": "COPY_EXACT_VERIFIED_INDEX_FILENAME.htm",
    "sequence": 2,
    "document_type": "EX-99.1"
  },
  "current_context": {
    "start_character": 1200,
    "maximum_excerpt_characters": 1200
  },
  "supporting_context": {
    "start_character": 5000,
    "maximum_excerpt_characters": 800
  }
}
```

This is an explicit shape example, not permission or a verified filing selection. `source_document` accepts precisely filename, positive sequence and literal `EX-99.1`, with an HTML filename; no pasted URL, PDF, alternate accession or exhibit guess is supported. Root separately approved the curated foreign-issuer registry and 16 MB raw bound; this feature does not alter those limits.

`current_context` is optional for either a primary document or selected exhibit. Main requests remain 200–6000 characters; each context request is 200–2000. Optional `supporting_context` requires an explicit `current_context`; no role gaps are inferred. **All requested windows must be pairwise disjoint and their sum must be ≤6000.** Roles preserve request order, even when accounting context precedes the financial table in the document. Starts are normalized Unicode code-point offsets under the unchanged 3,000,000-character bound. Actual tails may be shorter; outside or blank selections fail completely rather than falling back. Larger requested plans do not become valid because a tail might be short.

**Either context role plus `baseline_source` is refused.** Existing baseline configurations without context retain their original behavior. An exhibit alone may be combined with the existing earlier-filing baseline; ordinary exact identity/date/input checks still apply. No passage or limitation is silently dropped to fit the unchanged complete model-input cap.

## Binding and acquisition

The index URL is derived from exact selected SEC metadata, never user URL input. Acquisition binds the manifest's visible accession/CIK, unique primary document agreeing with metadata, and exact exhibit sequence/filename/type. Direct links and precisely recognized same-archive SEC viewer wrappers resolve only to the direct canonical document URL. Missing/duplicate/conflicting rows, hostile paths/hosts/encoding/query/fragment, absent role and redirects fail with no cover substitution. The index has its own 512,000-byte/256-row structural bound, original retrieval clock and acquired-byte hash; it does not provide a document-body hash.

Then the selected HTML body is acquired **once**, normalized **once**, and sliced into one, two or three separate selected-window results. All passages share the same original body retrieval clock, publication time, URL, complete raw/normalized hashes, parser and full normalized length. Each has its own exact range receipt, evidence ID/version and role. No bounding-span fetch across a gap, concatenated synthetic quotation, second hidden document acquisition, fetch loop or full-document model input is used.

Exhibit evidence fingerprints bind the selected role/index receipt as well as the acquired document. Retained limitations identify the parent filing, EX-99.1 role/sequence, canonical index URL/hash/clock and partial scope. Primary-only limitations are not copied as an assertion that the exhibit is a primary cover. Current/context/supporting unknowns explicitly identify passages of **one filing/document snapshot**, not independent corroboration or an earlier baseline. On only the new three-window path, identical shared restriction text is losslessly grouped once with every applicable role label, in deterministic first-source order. Every distinct range/raw/normalized receipt and each evidence ID remains separately labeled. This keeps the unchanged packet bounds of 20 unknowns / 500 characters each without omitting provenance. Old one/two-window unknown sequences, evidence IDs, packet and indexed-data projections remain byte-equivalent for identical inputs. Larger complete packets still block at the unchanged input limit; nothing is truncated to fit.

## Source-only preview and dry-run

`supporting_context` is a generation field and Python acquisition-helper option; no new source-preview CLI flag is added. The existing preview remains one/two-window compatible. The ordinary source-preview command remains a no-environment/no-network dry-run. Optional selections use closed JSON arguments and require `--context-characters 0`; the legacy automatic surrounding preview is deliberately not combined with split passages.

```sh
python3 -m backend.source_preview \
  --symbol TSM --filing-id 'EXACT_VERIFIED_CANONICAL_ID' \
  --source-basis 'YOUR_REVIEWED_INTERNAL_SOURCE_INSPECTION_BASIS' \
  --start-character 10300 --maximum-characters 3000 --context-characters 0 \
  --source-document '{"filename":"EXACT_INDEX_FILENAME.htm","sequence":2,"document_type":"EX-99.1"}' \
  --current-context '{"start_character":1200,"maximum_excerpt_characters":1200}'
```

Only explicitly adding `--fetch` reads the named SEC contact and acquires source data. New explicit selections return operator-only `source-preview-windows-v1` with role-separated text/receipts/index binding and all model/excerpt/derivative permissions false. Legacy selection omitting both fields retains `source-preview-v1`. No preview creates a research version or permission grant. A later generation acquires a new snapshot: compare full hashes, ranges, clock/role and index binding before separate substantive review.

Generation config loading/dry-run accepts the additive fields without environment/network/model operations. Executing retains the existing explicit permission/provider/budget/store gates and one-call allowance. `financial_context` can add a `current_context` quotation to carry accounting basis beside a figure's `current` quotation. Every quotation must occur in that role's acquired window, and the numeric value must still have an exact main/current or baseline quote witness: accounting context cannot replace the financial value source. `supporting_context` is additional cited analysis evidence; it is not a new financial normalization source_role or a substitute numeric witness. Existing facts citing `current_context` still require their entire exact quotation in that acquired window. Raw markup or an operator note cannot replace that citation. Generic IFRS shape support does not erase a Taiwan endorsement qualification; period/unit/accounting meaning still needs review.

## Checks and limits

Synthetic integration tests exercise one acquisition/normalization/clock, shared hashes/distinct versions, Unicode/reverse-position windows, strict plans, missing/blank/conflicting sources, changed index fingerprints, historical identity golden, role/value binding, dry-run isolation, original input/budget gates and unpublished fixture-only provider output. No paid provider is used. Source success is not a finding-quality check, an audit of issuer truth, source display permission, approval or publication.

Run `python3 -m unittest discover -s tests -q` and `python3 scripts/check_contracts.py`. Actual source proof is recorded separately from offline tests; the [proposal](EXPLICIT-SOURCE-DOCUMENTS-PROPOSAL.md) records the original design and pre-integration prototype, not current implementation status.

# Bounded recent-filing selection for research operators

`backend/source_selection.py` adds a model-free metadata list and an exact operator resolver over **one known issuer's current recent-submissions JSON**. It removes the latest-three public-feed bottleneck for explicitly chosen primary-document inspection and generation. The public reader API shape and feed limit are unchanged. The [source universe](SOURCE-UNIVERSE.md) documents the explicit accepted forms and share-class aliases; operator selection preserves its requested symbol. This is not a historical filing archive, automatic baseline finder or financial-data service.

## List metadata before selecting a passage

Validate a plan without reading the environment, creating a client or writing anything:

```sh
python3 -m backend.source_selection \
  --symbol NVDA \
  --source-basis 'YOUR_REVIEWED_BASIS_FOR_THIS_LOCAL_METADATA_INSPECTION' \
  --maximum-items 50
```

After configuring the named `SEC_USER_AGENT` with a real descriptive operator identity/contact, add **`--fetch`** to acquire recent metadata. Only that flag reads the one named environment value. It does not read a model key, credential files or paid-provider configuration. The source basis is a bounded operator assertion, not a grant of storage, model, display or redistribution rights; neither basis nor identity is echoed.

Output is JSON with `schema: recent-filing-list-v1`, `status: metadata_only`, selected symbol, original retrieval timestamp, warnings and up to the selected number of filing IDs/titles/forms/publication timestamps/original primary-document URLs. No primary-document text, source-preview receipt, financial figures, model response or review receipt is produced. List items follow SEC's received row order; the command does not prove that rows are chronologically ordered or comprehensive. Acceptance timestamps and filing-date fallbacks preserve the existing normalizer's behavior.

The default list limit is 50; explicit integers 1–100 are supported. The resolver validates aligned required arrays and any acceptance-time array, with a hard ceiling of 5,000 recent rows. It skips malformed supported rows with a warning, excludes unsupported forms and collapses duplicate IDs in the list with disclosure. If another valid unique supported filing exists beyond the chosen list size, a truncation warning appears. A valid empty list is distinct from source/configuration failure.

SECClient's existing 3 MB response bound, configured identity, no-redirect transport, timeouts/throttle and five-minute metadata cache remain in force. Explicit `--fetch` can read/write this existing metadata cache. No older `filings.files` archive is opened; no pasted URL or arbitrary issuer is accepted. No primary document or research text is persisted by the listing command. Terminal capture/redirection is a separate operator copy.

## Exact IDs for source preview and generation

Copy an exact canonical ID from the metadata list into the existing source-preview plan:

```sh
python3 -m backend.source_preview \
  --symbol NVDA \
  --filing-id 'COPY_EXACT_CANONICAL_ID_FROM_METADATA' \
  --source-basis 'YOUR_REVIEWED_BASIS_FOR_LOCAL_SOURCE_INSPECTION' \
  --start-character 12000 \
  --maximum-characters 2000
```

This remains dry-run unless `--fetch` is added. Its CLI now resolves that exact ID across the bounded recent snapshot, including rows beyond the public latest-three feed. The subsequent primary-document fetch, text bounds, surrounding context, hash receipts and no-model behavior are unchanged. An unavailable older ID produces failure; the tool does not choose another filing or search archives.

The generation CLI uses the same exact resolver for its top-level current `filing_id` and optional `baseline_source.filing_id`; see [TWO-SOURCE-GENERATION.md](TWO-SOURCE-GENERATION.md). It resolves both from **one metadata snapshot** before either primary document is fetched. Exact IDs must each occur once in the entire bounded recent array. A duplicate, absent ID, unsupported requested form or malformed requested row fails instead of yielding a partial packet. A duplicate remains a failure even when the second matching row has a different/unsupported form. Both IDs are constrained to the configured curated issuer. Source adapter checks still bind each acquired archive URL, company, accession and publication time separately.

Earlier publication is only document ordering. The operator still must inspect actual fiscal periods, metric definitions, units, accounting bases, scope and restatements before treating an earlier excerpt as comparable financial evidence. Two disclosures from one originating event are not independent corroboration. No current or past revenue, margins, estimates or calculations are inferred from filing dates.

## Programmatic seam and verification

`select_recent(symbol, payload, retrieved_at, *, filing_ids=(), maximum_items=50)` is pure and performs no I/O. Empty tuple means a bounded metadata list; a tuple of 1–2 exact same-company IDs means all-or-failure resolution. Requested order is preserved. Invalid array shapes, retrieval timestamps or selection bounds raise `SelectionError`; a malformed requested row is refused rather than silently dropped.

`RecentFilingService(sec_client, filing_ids).feed([symbol], "live")` supplies the existing injected metadata shape for operator-only `preview` and `generate`. It accepts exactly one supported company and nonempty exact IDs. The generation/preview core functions still consume the metadata service explicitly injected by their programmatic callers; changing the CLI composition does not silently grant broader discovery to a caller's custom narrow service. No new public endpoint or autonomous discovery worker exists.

Offline tests cover a prior filing outside the reader's unchanged three results, exact order and clocks, one metadata snapshot, absent/duplicate/malformed requests, row/list limits, metadata-only output, dry-run with hostile environment/client doubles, explicit SEC-only environment lookup, safe failure, source-only preview and two-source generation saved as unpublished `review_required` with one paid-call allowance. All documents/providers in these checks are labeled fixtures. No live SEC/model request or source-rights/financial-quality review occurred. This worker's named SEC/model environment settings were absent on November 19, 2026.

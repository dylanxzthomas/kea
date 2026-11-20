# Single-acquire source planning and captured generation replay

November20,2026. New isolated adapter module/tests only; no existing DocumentClient, core generator, API, native, provider or budget edits. Branch starts at Root8cd3828 plus the pure planner dependency (3755c74, same content as4429f35). No actual source, metadata, provider, credentials, operator cache or app-container access occurred in this lane.

## Worker-only interface

```python
with acquire_planned_source(
    verified_descriptor,
    symbol=server_symbol,
    filing_id=exact_server_filing_id,
    rule=curated_server_rule,
    document_client=configured_original_document_client,
    source_basis=explicit_source_only_inspection_basis,
    # Optional existing typed selection; absent8-K selection requires one unique EX-99.1.
    exhibit_selection=None,
) as acquired:
    if acquired.status != 'ready':
        # Static reason; no selected passages, generation dependency or model call.
        return acquired.reason_code
    plan = acquired.prepared_plan(explicit_server_generation_template)
    # Existing worker-owned provider/canonical ledger/research store are unchanged.
    deps = GenerationDependencies(acquired.metadata_service,
        acquired.document_client, provider, canonical_budget, research_store)
```

This acquires only on entering the explicit context. Metadata is a supplied exact server-controlled SEC-adapter descriptor, not a client URL/body. Validate/obtain it through the existing PreparedMetadataService12-second aggregate path BEFORE entry; this adapter makes no metadata request and cannot claim a fresh metadata clock. It preserves the original descriptor/publication/retrieval fields during replay.

The context yields a worker-local non-serializable object with status, optional SelectionOutcome, static reason, prepared_plan, metadata_service and document_client. Full normalized text/raw bytes are NOT HTTP/result fields. Root must not expose this object as a response or persist its private raw state. Only already-selected windows and receipt metadata survive in SelectionOutcome.

## Acquisitions and identity

For10-Q/10-K primary, the exact canonical issuer/accession/primary filename is checked before one real body acquisition. For8-K, acquire the canonical same-filing index once. Without an explicit selection, the existing bounded index parser must identify exactly one EX-99.1 HTML candidate; then existing bind_exhibit validates the COMPLETE index, issuer/accession, primary document, every row, sequence, type, filename, link and size. Only that index-bound body is acquired once. Multiple/no candidates remain needs_exhibit_selection; the cover is never substituted. A caller-provided exact typed selection can use the existing binder among several documents, without relaxing its duplicate/identity guards.

All real requests use the original configured DocumentClient and shared actual throttle. Existing raw16,000,000-byte, index MAX_INDEX_BYTES, normalized3,000,000-code-point, socket5s, streaming30s, depth256, encoding/status/redirect/URL guards remain active. Acquisition and publication/index/body clock checks retain their original receipts. Filing-agent accession prefixes are not required to equal issuer CIKs.

Normalize once for the pure planner. Its incomplete/ambiguous/unsupported result cannot expose a replay dependency or a partial selected primary. Unsupported forms (including foreign/amended forms in this initial prototype) perform no body request. No actual issuer rules/coverage or inferred financial facts are shipped.

## Captured replay

The original immutable FetchResponse body/index and exact retrieval clocks are retained privately only for this context. A small DocumentClient subclass narrows access to the exact original descriptor/publication/source URL, complete ordered planned windows and acquired parent/exhibit. It then calls original fetch/fetch_brief/fetch_windows/fetch_index validators unchanged. Its in-memory fetcher accepts only captured canonical GET URLs and the original socket/byte bounds. It cannot fall back to network. Client bindings are sealed against replacing fetcher, clock or throttle.

Generation can therefore validate and extract the same captured bytes without a second body/index network request. It does a SECOND bounded CPU normalization over the captured body; this is intentional original-validator reuse, not a claim of one normalization across both planning and generation. Three-window generation still performs one normalization for all three windows during that second pass. Index validation may likewise reparse its same bounded captured bytes.

Only the entering worker thread may read/replay/prepare. Wrong-thread and after-close access refuse. Context exit, including exceptions, clears raw response references; retained replay/client/metadata references become unusable. No persistent body cache, worker queue or global snapshot registry was added.

## Prepared plan boundary

prepared_plan accepts only an exact same-company/filing server GenerationConfig. It rejects financial_context/baseline_source instead of silently discarding operator-normalized facts or pretending a comparison. It rejects a conflicting exhibit selection. It derives only exact passage windows and an actually acquired exhibit selection/hash pair; the original server source permissions, model/rates, storage basis, execution bounds, reasoning effort, authorized budget period/cap and callID stay unchanged. Source-only inspection basis does not create model/publication/display rights.

There is no automatic provider invocation or new route. Root must curate actual source rules, inspect source quality and explicitly integrate this dependency context into a claimed single worker. All question/research execution must still share the SAME canonical authorized ledger and existing cost/call/publication controls. Ready means structurally selected source passages, not independently verified investment research or financial-column semantics.

## Verification

14 new adapter cases use authored HTML/index/metadata, a controlled fake provider and temporary actual SQLite stores. The complete adapter -> PreparedResearchPlan -> OwnerGenerationService -> existing core -> canonical ledger -> save -> SQLite reopen -> private owner projection succeeded. Public display flags remainedFalse, statuses remained unpublished/not_verified, actual fixture usage settled, and no publication appeared.

Coverage includes one real body transport versus captured replay; three windows/all receipts; one index+one body with distinct original clocks; no normalization or extra network multiplication; ambiguous EX-99.1 versus explicit exact selection; invalid index issuer/link; altered descriptor/windows/URL/publication/partial-context refusal; normalized facts/baseline/config conflicts; immutable captured body/client; wrong-thread/after-close use; consumer exception cleanup; unsupported/no-match output; and unchanged raw/norm/depth/stream/status/encoding/redirect limits.

Focused adapter/planner/generation:53 checks passed in0.515s. Full offline suite:632 passed in7.583s with ResourceWarnings-as-errors. Reader v1:7 fixtures passed. compileall and git diff --check passed. No real SEC/model/authenticated-HTTP or iPhone quality result is claimed.

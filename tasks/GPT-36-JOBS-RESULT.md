# Durable private assistant jobs and prepared research

November 20, 2026. Offline implementation; no real source/provider calls, credentials, operator files or actual research databases accessed. Integration owner owns HTTP, shared worker, source plans and all spending authorization.

## Generic store

`JobStore(path, now=utc_now)` opens/closes a connection for every operation. New and validated existing job files become mode0600; unrelated databases are refused without changing their permissions. The operator must provide a private parent directory. Schema is separate from both research and the canonical cost ledger.

- `submit(*,request_id,kind,symbol,version_id,payload,fingerprint) -> JobRecord`
- `get(job_id) -> JobRecord | None`
- `get_request(request_id) -> JobRecord | None`
- `claim(job_id=None) -> JobRecord | None`
- `finish(job_id,*,state,result=None,error_code=None) -> JobRecord`
- `find(kind,symbol_or_None,fingerprint,*,states=None,exclude_job_id=None) -> JobRecord | None`
- `recover_interrupted() -> int`

`JobRecord.receipt()` is the exact assistant-job-v1 envelope. Private payload/fingerprint are not returned. Success requires the kind's result schema marker; the question/research projectors retain responsibility for their complete nested contracts. Errors are registered static messages. Exact repeated requests return the same job; conflicting UUID reuse refuses. Different UUIDs always retain their own receipts, even when work is reused. The generation service checks original client body before consulting the current plan registry: a lost-response replay retains its original receipt even after the server changes/removes a prepared plan. It never promotes a formerly blocked request into new work. Concurrent admission conflict is rechecked against that same immutable client body. Transactions enforce at most one running job, eight queued, and 2,000 total rows without evicting old work. Terminal outcomes are immutable except exact idempotent repetition.

Call recovery **once at process startup**, before workers. It marks running jobs failed/interrupted without retry/refund and leaves queued work resumable. Constructors never recover a live worker. The integration owner supplies a process-lifetime exclusive worker lock; a second server must not call recovery over another live worker.

## Prepared research runtime

`PreparedResearchPlan(plan_id,config,raw_sha256,normalized_sha256)` is a frozen server-owned selection. Initial support is one exact current filing with one to three existing same-snapshot passages; explicit baseline filings are refused by this narrow service. Existing generator, indexed citations, numeric facts, source/output/model bounds and public publication checks remain unchanged.

```python
service = OwnerGenerationService(
    jobs,
    plans=(prepared_plan,),
    dependencies=open_runtime,  # contextmanager, called only by worker
    cost_db_path=canonical_authorized_cost_db,
)
job = service.submit(request_id=request_id, symbol=symbol,
    filing_id=exact_filing_id, previous_version_id=previous_version_id)
# Root's shared worker, under its process-lifetime exclusive ownership:
claimed = jobs.claim()
if claimed is not None and claimed.kind == 'research':
    service.execute(claimed)
```

`PreparedMetadataService(sec_client, symbol=plan.config.company_symbol, filing_id=plan.config.filing_id)` performs no I/O until its feed is called. Use this adapter, not legacy RecentFilingService: it passes one shared absolute12-second deadline through SEC cache/throttle/socket/read acquisition, reuses strict issuer/array/publication validation, resolves only the exact ID and checks time again after parsing. Original cache retrieval clocks are retained.

`open_runtime(plan)` yields `GenerationDependencies(metadata_service,document_client,provider,budget,store)`. Construct/open SQLite connections in this worker context. For example, yield `GenerationDependencies(PreparedMetadataService(sec, symbol=plan.config.company_symbol, filing_id=plan.config.filing_id), DocumentClient(contact, throttle=sec.throttle), provider, budget, research_store)`; all values are explicitly Root configured. Metadata is bounded12seconds; document and provider retain their existing per-operation bounds. This adapter does not claim a single wall-clock deadline across the entire multi-stage job. The runtime verifies an actual `PilotBudgetLedger` uses the configured canonical file and exactly the plan's period/cap, with cap <=$20; all research and question workers must use that SAME ledger. This is a ceiling, not new spending authorization. Root alone prepares any authorized current period, model/rates and permission/storage bases. Do not copy/reset ledgers or use a different period to escape existing commitments.

The generation callID is stable `assistant-research:` plus the full prepared work fingerprint. The fingerprint includes source hashes, plan revision, complete execution/permission/financial configuration, authorized period, policy and instructions; it excludes the obsolete operator callID. Both original raw and normalized hashes must match acquired receipts before model reservation. All original selected windows, facts, calculations, unknowns and display flags are retained. An unknown filing is blocked/needs_source_selection without opening dependencies. Changed content blocks/source_changed before a provider call. No client can supply source windows, financial figures, rates, keys or grants.

A successful identical plan is reused without source/model reacquisition. A new UUID receives its own receipt and a recomputed delta to its selected previous version. A previous failed/interrupted attempt is not retry permission. The canonical ledger independently refuses duplicate paid callIDs. No source text or fake review/publication receipt is introduced by the job wrapper.

Research success has exactly `{schema_version,version_id,event_id,previous_version_id,change_kind,source_checked_at}`. Root's unchanged owner endpoint supplies actual readable text. Full private owner projection is checked before success, including expiry and unpublished/not_verified status. Metadata-only provenance deltas are initial_research, new_filing, changed_source_snapshot, same_source_new_draft or unchanged. Full raw/normalized receipt hashes are compared, because evidence IDs and packet fingerprints also change with retrieval clocks. Same-event previous records without snapshot receipts block before spending. Reuse retains the original source retrieval clock rather than inventing a fresh contact.

## Boundaries

No general financial-table extraction or unattended selection of an unseen filing exists. Operators must prepare a useful exact hash-bound selection; a prefix is not substituted. The shared worker dispatches research and question jobs, never both concurrently. Existing generation may account for a provider response but fail before saving it. Restart recovery preserves the failed/unknown state; it does not recover output lost before persistence. A saved version can exist if a process dies between research-store commit and job completion, but no automatic second inference is permitted. Job polling/result access must still recheck current source eligibility at Root's HTTP boundary.

## Verification

- Generic:14 checks including concurrent duplicate submission/claim, per-operation instances, explicit recovery, closed receipts/private payload, file permissions, immutable terminal states, queue/history/JSON/clock bounds and issuer-alias filtered lookup.
- Prepared generation:22 checks including actual authored acquisition -> core -> durable cost accounting -> save -> SQLite reopen -> private owner projection; known-result reuse; queued duplicates; no-spend unknown/mismatched snapshot; wrong-company/missing prior versions; retained provider-failure hold; recovery; canonical-ledger refusal/exhaustion; unchanged-byte/new-clock versus changed-byte deltas; exact GOOG/GOOGL receipt identities; three-window one-body acquisition and unchanged false display flags; server-plan-change request replay and a three-case deadline-bound metadata adapter/cache roundtrip.
- Full offline suite:544 tests passed in6.574s with ResourceWarnings treated as errors.
- Focused jobs/generation/existing deadline suite:44 checks passed in0.607s with ResourceWarnings-as-errors.
- Reader v1:7 fixtures passed; compileall and `git diff --check` clean.

These are offline composition and integrity checks, not live model quality, source-rights certification, iPhone testing or deployment.

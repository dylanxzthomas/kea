# Curated automatic source-to-private-brief coordinator

November20,2026. New owner_auto_generation.py and offline tests only. Branch begins at Root2b30021 plus9137c25 (same adapter content asf15a6ee). Existing owner API, assistant API/runtime, generator, jobs, source clients, native and publication modules were not changed. No actual metadata/source/provider call, credential/operator cache or app-container access occurred. Only Root's two explicitly permitted public-source JSON snapshots were read for the independent pure-planner replay below.

## Interface and runtime handoff

```python
policy = AutoIssuerPolicy(template_id, explicit_generation_template, (curated_rule,))
# Root already owns/configures known exact prepared plans and one canonical ledger.
known = OwnerGenerationService(jobs, plans=known_plans,
    dependencies=known_runtime_factory, cost_db_path=canonical_cost_db)

@contextmanager
def auto_runtime(config):
    # Open resources ONLY, in the existing claimed worker thread. No source or
    # provider call inside factory construction/entry.
    # Both services use the SAME canonical cost file/period/cap.
    with PilotStore(research_db) as store, PilotBudgetLedger(
        canonical_cost_db, period_start=config.period_start,
        period_end=config.period_end, cap_usd=config.cap_usd) as budget:
        sec = explicitly_configured_sec_client
        doc = DocumentClient(explicit_contact, throttle=sec.throttle)
        yield GenerationDependencies(
            PreparedMetadataService(sec, symbol=config.company_symbol,
                filing_id=config.filing_id),
            doc, explicitly_configured_provider, budget, store)

service = OwnerAutoGenerationService(jobs, known=known, policies=(policy,),
    dependencies=auto_runtime)
# Existing PrivateAssistantService dispatches service.submit(...) / execute(claimed).
```

No worker is started by this module. Root's existing process-lifetime worker lock, queued claim, restart recovery and optional service-level admission period remain authoritative. Root owns the optional runtime configuration integration, keys, actual model/rates, source grants, supported issuer rules and every paid call.

AutoIssuerPolicy is frozen. Registry limit16, at most3 noncompeting form rules per issuer, total authorized cap <=$20, per-attempt ceiling <=$0.20. Templates must have no normalized financial context, baseline, selected exhibit, old context windows or nonzero source offset. This prevents silently discarding/carrying operator facts. Rule selection derives windows and an actually acquired exhibit, with no inferred financial figures. All original server model/rates, storage/permission flags, execution bounds and period/cap survive preparation.

## Admission and execution

- An existing exact prepared plan delegates unchanged to OwnerGenerationService. Unconfigured issuers keep its needs_source_selection behavior. Only explicitly configured issuer policies allow unknown exact filing IDs to queue.
- The original lowercase UUID/body remains idempotent across policy changes. Different bodies conflict. Queued jobs cannot silently execute replacement rules. Parent payload/fingerprint is never rewritten with discovered source hashes.
- Admission fingerprint binds issuer CIK, exact client filing and complete server template/rules, core/instruction and planning/auto policy versions. It excludes unknown source content and previous-version identity. Aliases share issuer work, while receipt symbols/request IDs remain exactly submitted.
- Before ANY acquisition, verify actual canonical PilotBudgetLedger file, exact period/cap, both worker/ledger active clocks, remaining allowance, model-use grant, provider model/reasoning/non-demo identity and same shared SEC throttle. The exact previous version must be same issuer, private/unpublished and currently source-eligible; same-event deltas require source hash receipts.
- Resolve the exact filing only through PreparedMetadataService's12-second aggregate SEC path; choose its exact supported form rule. An absent filing, unsupported form, invalid/ambiguous layout or missing witness returns blocked/needs_source_selection without a model call. No arbitrary URL/client selection is accepted.
- The single-acquire adapter captures one primary body (or one exact8-K index plus one exhibit body), prepares frozen passages, and replays the same bytes through existing generator validation. No second body/index network fetch occurs. No prefix/sample fallback or normalized finance figures appear.
- Recheck active period/remaining/model grant/current previous eligibility before EVERY actual index/body acquisition, as well as after source acquisition before returning reused text or reserving inference. A narrow DocumentClient delegate performs these boundary checks then invokes the original configured client unchanged. Metadata can consume12seconds and an index30seconds: their completion is not permission to start a later body request after the period/previous-source access expires. Existing snapshot/transport bounds remain unchanged; this is not a new total wall-clock deadline over already-started work.

## Return, reuse and failure accounting

After actual source acquisition, look through bounded existing successful job history for the same admission policy and exact full raw/normalized source hash pair. Read-only internal iteration is capped by the existing2,000-row store. This handles A -> B -> A correctly: the third explicit request can reuse the older A version rather than provoke a duplicate paid call. Earlier stored results/version/event/policy/source identities are revalidated; corrupted history blocks instead of authorizing fresh inference.

Reuse preserves the entire original version/source/provenance clocks. Its six-field result source_checked_at becomes the actual newly acquired body's receipt clock, because that acquisition really occurred; it is never replaced by an invented current time. Same version is unchanged. Existing private projection/delta logic supplies initial_research/new_filing/changed_source_snapshot/same_source_new_draft as applicable; these are provenance differences, not a proved company/thesis change.

Changed source bytes after a prior success may authorize one new explicitly requested draft. The actual paid callID is stable `assistant-research:` plus the full captured PreparedResearchPlan fingerprint, binding content/selection/current policy; it is not the admission fingerprint or user UUID. Existing provider preflight, bounds, canonical ledger reservation/settlement/unknown holds and unreviewed persistence run unchanged. There is no prompt retry, alternate provider, new price, approval or publication shortcut.

ANY earlier failed job with the same admission fingerprint blocks another attempt before opening dependencies or acquiring sources, even if a caller changes source content or UUID. Restart-interrupted jobs therefore cannot be retried through the auto path. This deliberately conservative policy includes source failures; only a separately explicit changed server policy is new work. Blocked no-spend selection/eligibility cases do not permanently poison later valid selections. No refund or budget reset exists here.

## Verification

19 new auto tests passed (0.325s after the acquisition-boundary follow-up); coordinator/planner/acquisition/generation focused combination passed69 before the final corrupt-history and acquisition-boundary regressions. Full final offline suite652 passed in8.636s with ResourceWarnings-as-errors. Reader v1:7 fixtures passed. compileall and git diff --check passed.

Authored tests cover durable no-I/O admission; single-acquire core -> real temporary ledger/store -> reopened private projection with false display flags/no financial figures; UUID replay/queued duplicates; actual recheck with unchanged old version clocks; changed bytes and A/B/A reuse; new-filing delta; GOOG/GOOGL issuer reuse with exact wire identity; prepared-plan priority; unconfigured issuers; exhausted/inactive/alternate ledger; wrong/missing/expired previous evidence; legacy metadata/unshared throttle/test-provider rejection; missing/unsupported/ambiguous sources; retained provider-failure holds/new-UUID/hash bypass refusal; interrupted restart; policy replacement; period/grant crossing; template/registry caps; corrupt saved-result refusal; and newly proved metadata-to-body/index-to-exhibit period/previous-expiry boundaries. No source/provider or actual account operation was made.

Independent replay of ONLY the two Root-authorized local public-source snapshots recomputed complete normalized hashes and passed Root's exact curated markers: GOOG ready1,172characters at[12211,13383); AAPL ready1,264characters at[149920,151184). No source text was copied into tests/commits. This is structural rule compatibility, NOT column/metric/currency certification or live model-quality evidence.

## Remaining integration/quality limits

There is no universal issuer/layout coverage, default auto enablement or normalized financial hero. Root must review/curate actual rules and run permitted live end-to-end QA. Source-only structural success cannot prove a useful investment interpretation; a single income table may still need management context. The adapter's documented second bounded CPU normalization remains; source bodies are not persisted or exposed over HTTP. Provider timeouts retain unknown cost and may finish remotely late; no physical cancellation promise is introduced. Significant auto/planning algorithm changes require an explicit policy-version change so old success reuse does not hide a changed selection policy.

## Post-commit boundary correction

Read-only self-review after the initial coordinator commit found a concrete no-money boundary gap: if metadata consumed the remainder of the authorization period, the code still started one body request and only then blocked inference. The authored regression failed with exactly that one unexpected request. The follow-up delegates each real `_acquire` through current eligibility/budget checks: period expiry during metadata now starts no body; previous source access expiry during metadata starts no body; and period expiry during8-K index acquisition does not start its exhibit body. Known-template delegation remains unchanged. No model had run in the reproduced gap and no source/provider call was made outside fixtures.

# Bounded research pipeline

Implemented in `backend/research.py`, tested by `tests/test_research.py`. This is a provider-neutral core, not a running model integration or an approved research corpus. It has no network calls, environment/secret reads, mutable public model router, database dependency or API changes. Existing v1 reader behavior is unchanged.

## Public seam

1. Construct immutable `SourceEvidence` records from acquired permitted original material. Required fields are `id`, `source_version`, `url`, `title`, `excerpt`, `published_at`, `retrieved_at`, `permissions`; `acquisition` defaults to `source_excerpt`, `is_demo` to false. `SourcePermissions` contains `basis`, separate `model_use`, `excerpt_display`, `derivative_display` booleans, and optional `expires_at`. All permission flags default to false. The core validates shape/times but **does not establish the source's identity or legal permissions**; acquisition/adapters must establish those separately.
2. Build `ResearchPacket(company_id, event_id, evidence, facts=(), calculations=(), unknowns=(), scope='event_brief', is_demo=False)`. Collections must be tuples. Integration should use the curated ten-digit CIK as `company_id`; generic core fixtures use a clearly fictional entity. Every normalized fact must match that entity. `packet.fingerprint` hashes the canonical packet, including source versions, permissions and original clocks. `packet.model_payload()` places fixed instructions separately from `untrusted_source_data`.
3. Call `run_research(packet, provider=..., limits=..., budget=..., call_id=...)`. There is no default provider or budget. Missing configuration is `blocked`, not generated research. The return is frozen `PipelineResult(state, reasons, version, reservation_id)`; states are `blocked`, `failed`, `rejected`, `review_required`. Only the last contains an accepted, still unpublished `ResearchVersion`.
4. Obtain a separate substantive `ReviewReceipt`; call `publish_research(version, review, published_at=...)`. It returns a frozen `PublishedResearch`. This function does not authenticate an operator: the calling service must authenticate/authorize the reviewer and prevent arbitrary public clients from submitting self-approval receipts. It never creates an approval automatically.

`ResearchVersion` contains `id`, full immutable `packet`, `draft`, `provenance`, `is_demo`, and `state='review_required'`. Its ID hashes packet fingerprint, validated draft and the complete generation provenance. `version.to_dict()` serializes immutable nested objects with Decimal values as strings. Separate attempts can have different provenance/version IDs; shared-job deduplication belongs to the service/ledger. No mutable provider output object is retained.

`GenerationProvenance` records provider/model/test identity, packet hash, policy version, start/completion times, token usage, measured cost and canonical original draft JSON. Review checks bind to the exact version and source packet. A corrected source or amendment changes the packet fingerprint; an old receipt cannot approve it. Publication also revalidates the original draft, version hash, demo marker, permission expiry and chronological review/publication times.

## Provider and budget contracts

### Private model use and downstream display

`SourcePermissions.permits_model(at)` requires explicit `model_use` and unexpired permission for generation. Both the operator preflight and core check it before any provider call; the core checks every acquired source. A private evaluation may therefore retain `excerpt_display=False` and `derivative_display=False` without inventing display rights. Generation still returns only `review_required`, and saving requires a separately reviewed `storage_basis`. Model permission alone grants neither retention nor distribution.

The existing combined `permits(at)` remains unchanged: publication and public-reader selection require model, excerpt-display and derivative-display flags plus valid expiry. Review, source/version binding, current export-time checks and public serving remain separate gates. An approving receipt or a forged publication wrapper cannot publish/export a model-only private draft. Permissions remain immutable packet content; flipping flags afterward cannot reuse its original packet/version/provenance/review bindings. Local operator inspection of an authorized stored draft is distinct from public reader display.

An injected provider exposes immutable `ProviderIdentity(provider, model, is_test=False)` and `synthesize(packet, limits) -> dict`. `CallbackProvider(identity, callback)` is a convenience wrapper; it supplies no network implementation or credentials. `is_test=True` forces generated versions to remain synthetic even if a caller marks the input live.

The response has exactly two fields:

```json
{
  "draft": {
    "schema": "extractive-draft-v1",
    "packet_hash": "exact packet fingerprint",
    "title": "Brief title",
    "summary": "Exact cited source quotation.",
    "facts": [{"text": "Exact cited source quotation.", "citations": [{"evidence_id": "E1", "source_version": "version", "quote": "Exact cited source quotation."}]}],
    "interpretations": [{"text": "A qualified possible reading may be useful.", "qualifier": "Possible interpretation, not a forecast.", "citations": [{"evidence_id": "E1", "source_version": "version", "quote": "Exact cited source quotation."}]}],
    "questions": ["What remains unresolved?"]
  },
  "usage": {"provider": "explicit provider", "model": "explicit model", "input_tokens": 100, "output_tokens": 100, "cost_usd": "0.005"}
}
```

This is a shape example, not live research or a real provider receipt. Draft facts are extractive quotations; the summary must equal one of them. Claims require typed citations with exact UTF-8 substring matches and source-version identity. Duplicate/unknown citations, changed quotes and packet/schema mismatches reject the draft. Interpretations require explicit uncertainty and the exact qualifier shown. Empty interpretations are valid; no fake opposing expert is required.

`BudgetLedger` supplies `reserve(call_id, maximum_usd) -> reservation_id`, `settle(reservation_id, measured_usd)`, and `retain_unknown(reservation_id)`. The service's durable ledger must enforce unique call IDs and atomic aggregate authorization; this core does not substitute a new per-request allowance. Reserve before sending. Valid usage is settled even if draft validation fails or actual cost exceeds the ceiling; over-limit usage is recorded without clamping and the draft is rejected. Missing/invalid usage, timeout or failed accounting prevents publication and retains/requires reconciliation of the reservation. Token/cost reports are assertions by the injected adapter, not an independent billing audit.

`ExecutionLimits` requires an explicit positive Decimal cost ceiling. It permits at most 12,000 serialized input characters, 8,000 draft output characters, 4,000 output tokens, a deadline no longer than 30 seconds and exactly one provider attempt. The wrapper makes one callback invocation, does not retry, serializes/freeze-copies returned data within a bound, and discards late responses. **It cannot forcibly cancel external work**: the daemon callback can finish after the deadline. Adapters must enforce their own network timeouts, disable hidden retries and honor output bounds; unknown costs stay reserved. The hosting worker must also limit concurrent calls so repeated timeouts cannot accumulate unbounded background work.

## Financial fact identity and arithmetic

`NormalizedFact` includes ID, entity, metric, definition, Decimal value, unit/currency/scale, period start/end/type/fiscal label, accounting basis, scope, actual/guidance/estimate classification and immutable citations. Basis must be explicit (GAAP, non-GAAP, IFRS or not applicable). A numerical value must occur in its supporting quotation; ratios can normalize a quoted percentage. This checks numeric presence, **not whether the correct row, column or accounting interpretation was selected**.

`comparable_change(previous, current, kind=..., comparison_basis=...)` returns immutable `ComparableChange` with input IDs, formula, result and unit. It requires matching entity, metric/definition, period type, units/scale/currency, accounting basis, scope and fact kind. Periods must be chronological, nonoverlapping and of comparable duration. Year-over-year additionally checks fiscal label and calendar separation.

- `relative_percent`: `(current − previous) / previous × 100`; requires a positive nonzero baseline.
- `percentage_points`: a difference in percent-valued facts, or ratio difference multiplied by 100. It is not a relative growth percentage.
- `difference`: current minus previous in the fact's unit and declared scale.

Arithmetic uses Decimal with precision 34; presentation rounding is downstream. Missing/incompatible inputs raise `ResearchValidationError`, rather than supplying zero. Calculations included in a packet are recomputed, including their identity, to reject modified values or references. Financial calculations remain typed data alongside research; the model is not authorized to invent arithmetic in prose.

## Review is substantive, not an automatic publication switch

Source assertions remain attributed quotations, including statements made by management. A source saying something is not proof that it is true. The reader/export layer must preserve source attribution and distinguish these quotations from app interpretation.

Exact quotation and number-token checks are **structural/lexical checks**, not entailment verification. A title with no numbers can still falsely allege bankruptcy. An interpretation can misuse an existing number, omit a qualifier, mix scale in words, or imply unsupported causality. Prompt separation cannot prove a model ignored every embedded instruction. The tests deliberately demonstrate such a title remains `review_required`; it is not automatically published.

`ReviewReceipt` requires `reviewer_id`, exact `version_id` and `packet_hash`, `reviewed_at`, `approved`, `semantic_entailment_checked`, `numeric_context_checked`, and substantive `notes`. All three approval/check flags must literally be true. Missing/false checks, mismatched packet/version, changed output/provenance, expired permission and out-of-order dates block publication. A properly authenticated reviewer still bears responsibility for the substantive check; the booleans cannot prove a human performed it. The core intentionally has no `auto_approve` path and never calls publication from generation.

## Document adapter and remaining integration

The integrated `documents.ExtractedDocument` has `source_url`, clocks, `raw_sha256`, normalized visible `text`, `parser_version`, `truncated`, `coverage`, and `limitations`. An adapter must verify issuer/filing/URL identity and provide permissions; create a source-version identity bound to the raw hash plus parser/extraction scope. Preserve extraction limitations in `packet.unknowns` or an adjacent coverage receipt. Exact quotes here mean exact excerpts of that normalized extracted text, not byte-exact HTML or a complete filing audit. An 8-K primary document can be only a cover page. Never infer that its missing exhibits or an earnings transcript were reviewed.

The module does not acquire current sources, select a real model, infer facts automatically, authenticate reviewers, persist jobs/versions, expose routes, export v1 responses or run alerts. Those are separately owned integration seams. No successful fixture establishes live provider quality or a complete company report.

Run the offline checks from the repository root:

```sh
python3 -m unittest discover -s tests -p test_research.py -v
```

All sources/providers in these tests are explicitly synthetic fixtures. Coverage includes ordinary disclosure, missing exhibit, conflicting quotes, amendments, empty/extraction-unavailable input, incompatible financial identities, zero baseline, invented/mutated citations and numbers, malicious instructions as data, budget refusal/unknown costs, deadline, immutable provenance, and review/publication bypass attempts. No SEC or external model request is made.

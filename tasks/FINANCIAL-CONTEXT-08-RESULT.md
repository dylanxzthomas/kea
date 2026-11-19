# FINANCIAL-CONTEXT-08: explicit selected YoY figures

November 19, 2026. Branch `gpt/core-research-08`, atop `0a3024f`. Implements operator normalization from root-approved `docs/BRIEF-COMPARISONS.md` in the integration branch (decision `607258a`). No shared schema/native/reader-export edit in this lane.

## Behavior

`operator-generation-v1` accepts optional `financial_context` with exactly `facts` and `comparisons`. Omission preserves the existing untyped path; explicit null/empty/malformed context fails without fallback. `parse_financial_context(value, *, company_id)` returns immutable `FinancialContext` containing 1–6 `OperatorFact` figures and 1–3 distinct `ComparisonRequest` pairs. Every declared figure must participate and all entities match the configured company CIK.

Figure shape follows the approved wire input identity, except citations contain exactly `{source_role, quote}`. Roles are `current` or `baseline`; no source URL, evidence/version ID, result, arbitrary source body, credential or reviewer is accepted. A baseline role requires separately configured/acquired `baseline_source`. **Both previous/current facts may cite comparative columns in the one current filing**, with no baseline_source prerequisite.

Values use canonical signed decimal strings with at most 14 integer/four fractional digits, no exponent/leading plus/leading zeroes/negative zero. Scale is an explicit allowed string 1/1000/1000000/1000000000. Only actual currency/count figures and quarter/year periods are accepted. Currency/basis/scope/metric/definition/fiscal period and other comparison identities must match; baseline value is positive. Dates/durations/YoY interval/nonoverlap are checked. Current signed/zero values and fractional counts remain valid within the specified bounds.

After actual acquisition and before `run_research`, `bind_financial_context(context, *, company_id, evidence_by_role)` resolves exact quotations against acquired excerpt windows, binds original immutable evidence IDs/versions, checks canonical SEC archive issuer and publication day in UTC for **every cited figure**, constructs `NormalizedFact` and calls `comparable_change(kind='relative_percent', comparison_basis='year_over_year')`. Core packet validation also checks cited numeric-value presence and deterministic calculation identity. A temporary validation-only packet is never sent, persisted or published. The resulting actual generation packet contains the typed figures/calculations and preserves all acquired source evidence/limitations.

New contexts whose half-even two-decimal result is outside the approved 14-integer-digit reader range are refused before spending. The result itself is not supplied by the operator or calculated by the model. Selected operator normalization is explicitly described in packet limitations; it does not establish the meaning of headers, units, accounting basis, periods or source assertions. Substantive review is still required.

The whole enriched serialized packet must fit the existing model-input limit; no fact/source is dropped or switched to an untyped packet to fit. Single-attempt budget/cost, explicit source permissions, original clocks/hashes and review-required publication boundaries remain unchanged. The model's extractive summary rules are unchanged; calculation presentation is the separate projection/native lane.

## Existing storage defect fixed

The first real temporary-SQLite typed-figure roundtrip exposed a pre-existing bug: `_construct(cls, value, **changes)` received both the positional snapshot and `value=Decimal(...)` while decoding `NormalizedFact`, raising `TypeError: _construct() got multiple values for argument 'value'`. This prevented any typed-figure version from saving even though empty-figure snapshots passed earlier tests.

Root explicitly authorized the minimal fix: rename only the helper's second parameter from `value` to `snapshot` and update its body. No storage schema/identity/permissions/retention behavior changed. The integration test now generates one comparative-current-filing packet, saves it unpublished, closes SQLite, reopens read-only and verifies the complete immutable research version, typed figures and calculations match exactly.

## Files and verification

- `backend/financial_context.py`: closed parser/normalizer, actual-source binding and deterministic YoY eligibility.
- `backend/generate_research.py`: optional config, role prerequisites and typed packet composition.
- `backend/storage.py`: minimal decoder parameter rename described above.
- `tests/test_financial_context.py`: 17 tests; collection/decimal/identity/date/source/provenance/cost/dry-run boundaries plus real SQLite close/reopen.
- `tasks/FINANCIAL-CONTEXT-08-RESULT.md`: this report.

Checks:

- `python3 -m unittest tests.test_financial_context tests.test_generate_research tests.test_storage`: **64 passed**, including explicit close/reopen after the final test change.
- `python3 -m unittest discover -s tests -p 'test_*.py'`: **297 passed** on this branch before the final extra close/reopen assertion; focused rerun above passed afterward.
- `python3 scripts/check_contracts.py`: **6 existing fixtures passed**. Root's pending comparison fixture/schema are not present on this isolated branch and must be verified after integration.
- `git diff --check`: clean.

All disclosures, permissions, providers and review identities in tests are synthetic. No live SEC/model request, paid provider enablement, actual company metric, semantic/source-rights review, publication, UI/device test or release occurred. Named SEC/model environment settings were absent earlier in this session; no credential values were read or exposed.

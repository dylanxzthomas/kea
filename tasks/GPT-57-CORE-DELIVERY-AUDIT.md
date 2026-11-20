# Core delivery audit — November 20, 2026

Audited base: `6239022b863e584c55abd65ad037930d523af9a1` in an isolated worktree. No new backend blocker was reproduced, so no production behavior was changed.

## Evidence and boundaries

- **Create:** traced durable admission through the prepared and curated-auto coordinators. Execution checks the canonical ledger, active period, issuer, previous-version access and source permissions before acquisition/inference. Exact prepared hashes and captured-snapshot replay remain enforced. Failed/interrupted attempts retain their existing no-retry behavior; successful work reuse does not fabricate a new source-contact clock.
- **Ask:** traced exact-version lookup, fingerprint binding, source access before execution, one reserved provider attempt, measured settlement versus unknown holds, and successful-result validation on reads. Source expiry or changed quotations fail closed rather than returning unchecked text.
- **Return:** exact old request identities remain readable/replayable after admission closes; conflicting bodies still conflict. Private owner reads exclude published versions and revalidate current access. Filing checks remain explicit metadata operations with one in-flight check and the aggregate deadline, separate from stored research refresh or generation.
- **Phone delivery:** the backend supports an explicitly configured HTTPS authority policy and retains bearer authentication. This audit did not verify TLS routing, physical-device installation, session import, phone rendering or reachability. Those remain integration evidence, not conclusions from offline tests.

Validation: `python3 -W error::ResourceWarning -m unittest discover -s tests -p 'test_*.py'` passed **729 tests** in 8.939 seconds. This includes authored generation→ledger→SQLite→private projection, admission shutdown/replay, question result integrity, source expiry, aggregate metadata deadlines, runtime lifecycle and same-grant handoff cases. No source, provider, account or deployed endpoint was contacted.

## Remaining practical limits

Curated layouts do not imply universal filing coverage. Source-only auto briefs have no invented typed financial figures. An unchanged raw/normalized snapshot is provenance evidence, not proof of unchanged business conditions. A new request across a budget-period/policy change is not promised free reuse; exact old UUID replay remains the recovery path. Literal/source/schema validation does not establish semantic correctness of an AI interpretation.

The highest-value next acceptance work is the actual phone path: connect, select one supported filing, explicitly Create, open its exact saved version, Ask a cited question, then save/relaunch/return. Additional backend features would not resolve an unverified device or network delivery gate.

No operator caches, credentials, real ledgers, app containers, model calls or live source calls were accessed. No API schema, native file, budget, source policy or public/private publication gate changed.

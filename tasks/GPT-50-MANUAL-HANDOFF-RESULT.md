# Offline same-grant successor preparation

Isolated branch `gpt/manual-handoff-20` from Root `aa65a58`. New helper/CLI,
authored tests and scoped docs only; no existing API/native/budget implementation
changed. No actual Root ledger/job DB/cache/key/config read, service stop/start,
network, source or provider action occurred in this lane.

`backend/assistant_handoff.py` exposes:

```text
preview(config_path, *, legacy_cost_dbs: tuple, overall_ceiling: Decimal,
        successor_end) -> closed preview summary
prepare(config_path, *, legacy_cost_dbs, overall_ceiling, successor_end,
        destination, writers_stopped=False, old_process_exited=False)
```

`python3 -m backend.assistant_handoff` defaults to read-only preview. An explicit
legacy list or explicit no-legacy assertion is required. No key/environment read,
provider construction, source request, job creation or default initialization.
The prospective cap is `min(current period remaining, ceiling - all known costs)`
using exact settled actuals/full unresolved maxima across all named ledgers/periods.
Inputs are schema/count/size bounded; canonical/legacy path and hardlink duplicates
refuse. The ceiling cannot exceed20; no refunds or hold release occur.

Prepare additionally requires both acknowledgments, the existing exclusive job
worker flock, no queued/running work and an absent destination with private parent.
It validates frozen copied templates/runtime, preserves absolute existing DB/cache
and credential-source paths, rights/model/rates/attempt limits, and sets one exact
adjacent period/cap/initial remaining R. Source configs and old costs are hashed
and checked under canonical immediate transaction, after insertion and after commit;
legacy histories and queue are rechecked. Old rows are never rewritten.

Private stage publication uses atomic absent-directory creation and exclusive
hardlinks, with runtime manifest last. It never overwrites an existing destination.
Before-commit failures roll back/remove only its stage; after-commit failures retain
the allocation/stage for review and refuse automatic rerun/recomputation. The
operator acknowledgment is still essential because standalone writers may not use
the job flock. Filesystem and SQLite are not one atomic resource.

Documentation: `docs/MANUAL-ALLOWANCE-HANDOFF.md`, including exact commands, partial
stage recovery, original-cap restart and cross-period policy/cache limitations.
No activation, actual allowance transfer, scheduler or user-background research was
performed. Root alone executes operational cutover under the existing cumulative
authorization, never another20. Earlier audit and shutdown-gate limitations remain.

Authored acceptance checks cover exact actual/max holds; current-grant and aggregate
ceiling bounds; original old rows/rights/paths/private permissions; adjacent period
and same-cap restart after spending; busy lock/queued/running refusal; default and
real module-entry read-only behavior/no key read; canonical/legacy hardlink refusal;
overlap/bad bounds; credential-source alias refusal; changed writer detection;
staging and post-commit errors; and preserving a raced existing destination.

No real account billing or source/model usefulness is claimed from fixtures.

Checks: `python3 -W error::ResourceWarning -m unittest tests.test_assistant_handoff -q`
**13 passed**; full `unittest discover -s tests -q` with ResourceWarnings as errors
**722 passed**; `python3 scripts/check_contracts.py` **7 reader v1 fixtures passed**.

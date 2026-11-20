# Same-grant continuation after the development deadline

Design audit only. Read source and existing authored test definitions; no actual
ledger/job database, private cache, credential, production process or configuration
was accessed or mutated. No period was initialized, worker/server started, test
execution added, source requested or provider called. Root owns the budget and
authorization decision and any subsequent implementation/operation.

## Conditional feasibility

An adjacent successor period can carry **only the unused portion of the same
cumulative $20 grant**. Existing primitives support this under a verified exclusive
handoff, but do not themselves enforce a grant-wide ceiling across periods/files.
They also do not implement a user-action-only empty-queue handoff automatically.
Do not treat simply editing period timestamps as a complete safe migration.

Root's interpretation that7AM is the development deadline, rather than expiry of
all explicitly user-triggered private use, should be recorded in the handoff.
This is not fresh money, agent permission to keep researching after the deadline,
standing monitoring or inference on connect. If the actual session explicitly
limited the spending grant itself to7AM, this lane cannot override that condition;
Root must review the distinction. No repeated user permission request is warranted
merely because a server-owned period had an earlier arbitrary expiry.

## Existing protections that work

- `PilotBudgetLedger` uses `BEGIN IMMEDIATE` for initialization/reservation and
  rejects overlapping periods. The half-open oldend==newstart boundary is valid:
  proposed2026-11-20T15:00:00Z→2026-11-21T15:00:00Z does not overlap an old period
  ending at the first timestamp.
- Reopening identical boundaries/cap is idempotent. Changing an existing cap
  fails. All old rows remain; `call_id` is globally unique within the canonical
  database, including across periods. A successor cannot settle an old-period
  reservation through the wrong period handle.
- Settled rows count actual cost; reserved/unknown rows count their full maximum.
  Timeout/expiry never frees a hold. Actual settlement is not clamped to a maximum.
- Runtime serve preflight requires an existing matching initialized period/cap,
  active time, canonical private paths and no overlapping period. All generation
  templates and question policy must match. Reserve enforces the final boundary.
- The worker flock protects one owner of the same job DB; recovery marks running
  jobs interrupted without retry/refund. Exact request UUID replay preserves its
  original receipt, including after configuration revisions.

## Required barrier and accounting

1. Stop new admission and **all** grant-associated writers, including old operator
   generation entrypoints, not just the main worker. Finish the active bounded
   attempt or retain its complete unresolved hold. Keep the worker lock until it
   has finished. A timeout does not prove the remote provider never processed it.
2. Require the old process fully exited before the final job/accounting snapshot.
   `BoundedHTTPServer` has daemon HTTP threads and `block_on_close=False`.
   `Runtime.close()` stops listening/claiming and joins the worker, but an already
   admitted HTTP thread can still leave a queued job. Closed port/returned close
   alone is not proof every POST has finished. The all-writer barrier must also
   prevent a concurrent separate operator ledger mutation.
3. Under exclusive operator ownership, inspect all queued/running rows. Do not
   start the successor with unexamined leftovers. Prefer no queued/running jobs;
   Root may explicitly terminalize unstarted old queued jobs using existing
   `JobStore.finish(...blocked, static authorization/budget error)` while retaining
   their identities and receipts. Never rewrite a terminal job or erase history.
4. Compute Decimal commitment across **all rows belonging to this grant**, including
   earlier/private-pilot ledgers and unknown holds, with an explicit origin list.
   Do not use only `current_period.snapshot()`: `_used()` filters one period.
   Do not subtract caps or assume current canonical history contains every earlier
   charge. Avoid double counting migrated rows only with an auditable identity,
   never matching two amounts by appearance.
5. Let `U = sum(settled.actual or unsettled.maximum)` for those existing rows and
   `R = 20 - U`. No upward rounding or credit for uncertain/refundable calls.
   If R<=0, do not initialize a fake positive cap; preserve read-only app access.
   If an existing attempt limit exceeds R, it must not remain an enabled payable
   attempt without an explicitly valid smaller bound. No budget reset occurs.
6. Initialize the one nonoverlapping successor with cap=R, freeze its exact
   manifest/template period/cap and initial remaining ceiling=R, preserve all
   grants/model/source rights and DB paths, then start only at/after15Z. Verify
   zero startup source/provider calls before allowing explicit new user actions.

The calculation and initialization are not one built-in grant transaction. An
uncontrolled writer between them could spend the old allocation and over-allocate
R. Existing per-job flock does not control every operator CLI. This needs an
operationally exclusive barrier or a reviewed atomic grant-transfer controller;
this audit does not introduce either. Likewise, later reconciliation that raises
an old actual above its held maximum can invalidate R: freeze old mutation paths
and require explicit review before any later reconciliation/reallocation. Never
automatically enlarge the successor after a hold becomes cheaper.

## Queue, identity and cache consequences

**Startup drains queued work automatically.** An old queued question has no frozen
budget period in its payload/fingerprint. Starting the new worker can execute it
against the successor policy without a new user action. Old research generally
blocks because its frozen policy fingerprint changed, but that is not an empty-
queue guarantee. Ensure the handoff resolves this before starting, not after.

**Period/cap changes alter prepared/auto fingerprints.** Their immutable configs
include budget boundaries/cap. Prior success reuse and prior failure matching are
fingerprint-scoped. Consequently a new UUID for the same filing after rollover
can reacquire sources and pay for another draft even when source/model/prompt are
unchanged; period-only change also stops matching an earlier failed admission.
Exact old UUIDs still replay, and old saved versions/results remain readable.
Do not claim cross-period same-source no-charge reuse or old-failure blocking is
preserved by the existing coordinator. Root must consciously accept that explicit
new-action consequence or review a separate work-identity solution; no hidden
identity rewrite/cache bypass is proposed here. Questions likewise use job-ID
call identities, so a new UUID is distinct work rather than automatic cache reuse.

**Restart allocation must be idempotent.** Record the original carry-forward
baseline/cap. Once the successor spends, recomputing `20 - all commitments` and
trying that smaller value as its cap will fail the immutable-cap check. Reopen
the exact existing cap and let its ledger account for its own used portion.
Do not create another overlapping period or silently move the successor dates.

Metadata cache hits retain original retrieval/contact clocks and do not establish
a new event. Old source expiry and private/public rights remain enforced. Keeping
the same authenticated endpoint/token/job DB lets pending UUID polls resolve;
startup/catalog/capability reads must not invent a new user Create/Ask request.
No scheduling, automatic check→generate chain, fresh UUID retry or standing scan.

## Minimum offline verification before operational assignment

Use authored temporary databases only:

1. Multiple earlier periods plus a separate legacy ledger, settled and reserved/
   unknown rows; exact cumulative Decimal R, no forgotten/double-counted hold.
2. Adjacent15Z period succeeds; overlap/cap mismatch/zero cap fail; repeat transfer
   initialization and restart after successor spend preserve every row and cap.
3. Simulate late POST after worker stop and queued old question. Handoff resolves
   old pending jobs; successor startup/connection/catalog/GET makes zero model or
   source calls. Running interruption preserves its unknown hold without retry.
4. Delayed active attempt and second writer/controller: old process/worker ownership
   must finish before transfer; no race can allocate the same R twice. Boundary
   reserve immediately before/at15Z behaves half-open with no clamped actuals.
5. Frozen successor manifest/templates use exact canonical DB/period/R; serve is
   unavailable before start and with uninitialized/mismatched cap. One explicit
   user action makes one bounded attempt; old UUID stays exact/no extra charge.
6. Expose the cross-period research fingerprint/reuse/failure behavior described
   above, test global total never exceeds20 under the chosen policy, and prove
   source expiry, saved reading and public publication guards remain unchanged.

These are proposed acceptance checks, not claims they were newly run here. Current
existing budget tests already cover per-period restart/unknown/overlap/adjacency/
call-ID refusal, but not a whole-grant operational rollover or this queue barrier.

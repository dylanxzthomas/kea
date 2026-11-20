# Refuse copying unspent future allowance

Follow-up to `3a80679` from independent review. No actual Root ledger/config/cache,
provider, key or service operation occurred. Only the handoff helper, authored
tests and scoped guide/report changed; no ledger schema, parent retirement, app,
model, funding authorization, scheduler or runtime feature was added.

## Verified blocker and approved correction

The earlier helper allowed preparing an unspent future period and immediately
using its new manifest as another parent. The reviewer reproduced two future
caps of0.95 under one ceiling1 with a legacy0.05 hold. Each period could then spend
its0.95 at its own active start, violating the total grant. Merely nonoverlapping
periods plus commitment accounting did not retire the unused earlier allocation.

Actual preparation now requires the **parent period has ended**, and successor end
is still in the future, on the trusted real UTC clock. Preview can calculate R
early but reports `await_current_period_end` and ready=false. Time is rechecked
under the existing exclusive worker lock and canonical transaction before insertion,
commit and publication. The CLI has no time override; injected helper clocks are
for authored offline tests. This is the approved minimal ended-parent solution,
not a new grant-retirement schema.

Operational consequence: Root can stop writers near06:58 and inspect, then must
wait until07:00/current-period expiry to prepare and start. There is no future
preallocation. A second transfer cannot copy a still-active/unspent successor; once
that parent expires, R is recalculated from its actual costs and all retained
holds. All previous exclusivity, zero-queue, old-row and fail-closed stage recovery
requirements still apply. This assumes trustworthy UTC and stopped cooperative
writers; it is not protection against an operator deliberately faking clock/data.

## Invalid ledger states fail closed

Reserved/unknown rows must have null actual; settled rows must have a valid non-null
actual. Previously an unsettled row with actual>maximum could be ignored while
only maximum was counted. Such a corrupted state now refuses preparation rather
than guessing its meaning. Valid settled costs still count full actual, including
actuals above maximum; no cost is clamped or erased.

The helper additionally checks the existing fixed TEXT/nullability/primary-key
metadata, derived reservation identity and uniqueness of reservation/call IDs in
the complete row snapshot. It does not assume correct data solely because column
names match. Existing normal ledger schema and history are untouched.

## Evidence

- Exact authored chain: ceiling1, legacy hold0.05; ended original parent allows
  first0.95, but its manifest cannot create a second future0.95. After spending
  the first0.95 and reaching its expiry, the computed next remainder is0.
- Staging that crosses the successor end refuses before insertion; expired
  successor previews also refuse. No new parent allocation appears.
- Non-null actual in reserved/unknown, null settled actual, malformed INTEGER
  identity schema and duplicate cross-period call IDs refuse with no allocation.
- Both CLI preview tests now have deterministic authored clocks. The fresh-process
  entry test patches the clock before importing/running the actual `__main__`
  parser; production gains no hidden environment or CLI time bypass.
- **17** focused helper tests passed; **726** full offline backend tests passed
  with ResourceWarnings as errors; all **7** reader v1 fixtures passed.

No original grant rows, holds, previous jobs or immutable caps were reset. Root must
wait for independent review of this correction before any real period allocation.

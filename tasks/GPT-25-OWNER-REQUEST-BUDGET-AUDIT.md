# Owner read-request budget audit

**The twelve-token owner allowance is too small for an ordinary fast single-user path. Owner-only32 plus awaited/coalesced bulk refresh is a focused correction.** Public default12, owner refill1/second, global48/refill8, worker8, peer-map256/expiry300s, loopback/origin/auth/read-only/body/response bounds should remain. No body cache, automatic retry, source/model capability or new user feature is needed.

Read-only static review from root `cbd9765`: `OwnerWorkspaceViews.swift`, `OwnerResearchStore.swift`, owner/public HTTP handlers and limiter, plus the exact `loadMissingLists` extension and reader callsite needed to complete the path. Dedicated branch `gpt/owner-capacity-audit-25`. No real server, key/token/bootstrap file, private DB, source/model request or production edit.

## Paths and math

| Action | Requests, before time-based refill |
|---|---:|
| Connect catalog `/owner/v1/companies` |1|
| Five priority list reads `/owner/v1/drafts?symbol=…` |5|
| Five desk figure reads `/owner/v1/draft?symbol=…&version_id=…` |5 minimum|
| Nominal cold desk subtotal |**11**|
| Company hero then foreground reader |+2 → **13**|
| Same-version five-list pull refresh after nominal cold desk |+5 → **16**|

`loadMissingLists` suppresses already listed/loading/failed symbols. Desk figures read sequentially and skip already held/saved/unavailable versions. However, `.task(id: figureKey)` changes as each of five lists arrives, canceling/restarting `loadFigures`. A canceled request may already have consumed server admission. Under a pessimistic static interleaving, four discarded in-flight attempts plus five completed details yield9 rather than5 detail attempts: **15** cold requests. This is a scheduling envelope, **not a Simulator/runtime measurement**.

If a refresh returns five **new** latest IDs, it can add5 lists plus up to9 figure attempts:14 more, rather than the5 for an unchanged-ID refresh. Pessimistic cold15 + new-version refresh14 + hero1 + reader1 = **31**. Owner32 covers that modeled walk with a small margin. Arbitrarily repeated refresh/navigation can still reach429; it is not an unlimited session allowance. Saved content, fewer drafts, completed reads and actual elapsed time can reduce requests. Existing worker saturation can independently return503; increasing the rate bucket does not expand workers.

The current `.refreshable { prioritySymbols.forEach(owner.loadDrafts) }` launches unstructured tasks then returns immediately, so the refresh indicator does not await network completion and another gesture can cancel/restart pending lists. The proposed **new bulk refresh helper** should start or join known-symbol operations and await their completion. As directed by root/core, preserve legacy `loadDrafts` explicit cancel/restart behavior; do not globally change all button actions to reuse an older operation. Waiters must bind to session and exact request IDs, detach only the canceled caller, release on disconnect/explicit supersession, reject late results and be bounded before launching new reads. Those semantics require core's native async tests; this audit does not claim to execute them.

## Deterministic real-handler proof

[Standalone proof](../research/drafts/owner-request-budget-25-proof.py) invokes the **actual owner handler** using in-memory HTTP sockets, a fixture-only read service, an obviously fictional token and an injected clock/limiter. No socket listener, network, real credentials, DB or provider is used. Candidate32 is injected into the current unchanged handler; this is not a claim that unmerged production code already selects32.

| Frozen-clock request sequence | Requests | Burst12:200/429 | Candidate32:200/429 |
|---|---:|---:|---:|
| Cold desk + hero + reader |13|12 /1|13 /0|
| Cold desk + same-version list refresh |16|12 /4|16 /0|
| Pessimistic cold + list refresh + hero/reader |22|12 /10|22 /0|
| Pessimistic cold + new-version refresh + hero/reader |31|12 /19|31 /0|

Candidate's33rd request is429 with `Retry-After:1`; at0.5 seconds it remains refused, at1 second exactly one request succeeds and an immediate repeat is refused. The unchanged global bucket refuses request49 across two peers before either peer reaches32. The actual public handler with default-shaped frozen limiter still allows12 then refuses13. Candidate owner authentication401, foreign origin403, nonzero request body400 and authenticated POST405 all remain enforced, with `Cache-Control:no-store`. Rejected requests do not invoke the fixture service. The original code consumes global admission even for denied peer attempts; the proof does not add a retry loop that could amplify that cost.

Exact [results](../research/drafts/owner-request-budget-25-proof.json), also `/tmp/owner-request-budget25-proof.json`. Run `PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD" python3 research/drafts/owner-request-budget-25-proof.py`. All assertions pass; `git diff --check` passes. This is deterministic capacity/handler behavior, not actual UI timing or production server traffic.

## Focused alternative and recommendation

Coalescing alone cannot fit even the nominal16-request cold+refresh path into12 tokens. Keeping12 would require deliberate pacing: after an instantaneous11-request cold load only one token remains, so five more list reads need at least four seconds of refill if nothing else reads. Simply making fast reads sequential does not enforce that delay. A cancel-safe paced queue/prioritization system is more machinery and latency than this scoped owner-only allowance; removing useful desk figures or sharing foreground draft bodies would also change product/ownership behavior. Neither is a smaller fix here.

Proceed with core's awaited/coalesced bulk-refresh implementation and an **owner-handler-only default** `RateLimits(peer_burst=32)`. Preserve injected limiter compatibility and public `RateLimits()` defaults. Do not raise global/worker/refill/response capacities or bypass checks after authentication. Core/integration must verify the final owner default, legacy/custom limiter behavior and native waiter/session cancellation races; the existing read-only/error boundaries remain part of the fix. No further scraping or paid evaluation is needed for this conclusion.

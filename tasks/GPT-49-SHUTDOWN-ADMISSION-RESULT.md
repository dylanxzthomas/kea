# Close new admission before HTTP/worker shutdown

Implemented separately from Root `1b3b6fa` in `gpt/shutdown-admission-20`. No actual
ledger/job database, private cache, credential, operator configuration, live source,
network listener, provider or app container was accessed or mutated. Tests use
authored in-memory HTTP connections, temporary SQLite and fake providers only.

## Reproduced failure

Loaded the frozen pre-fix `backend/assistant_api.py` from `1b3b6fa` into an isolated
offline module. An authenticated POST paused inside body reading. Calling the old
`service.close()` returned; releasing the body then produced **HTTP202 and a new
queued job**, with no worker/provider/cost file involved. This demonstrates that
old shutdown did not prevent durable late admission, rather than assuming a race.

The same committed regression with the fixed production handler returns503 and
creates **zero jobs**, makes zero provider calls and creates no cost database.

## Contract and implementation

- A new service instance starts admission-open, preserving explicit pre-start
  submission and existing fixture/assembly behavior.
- `stop_admission()` is idempotent and terminal for that instance. Its `RLock`
  spans the new-request gate check and durable question/research enqueue, so its
  return linearizes after any earlier enqueues and before later new admissions.
  A preceding enqueue finishes; no admitted job is deleted, cancelled or rewritten.
- Capabilities report new work disabled while closing. Exact existing UUID/body
  replay and result reads remain allowed with their original conflict checks.
  A changed valid body for an existing UUID still conflicts; closure is not a way
  to bypass idempotency or silently replace work.
- Valid new POSTs refused by shutdown receive static503 through the dedicated
  `AdmissionClosed` exception. The existing closed error envelope is unchanged;
  no private values are echoed. Authentication still precedes body admission.
  Ordinary expired-period error behavior remains unchanged.
- `Runtime.close()` calls `stop_admission()` **before** HTTP shutdown/socket close
  and worker close. Direct service close also closes the gate. A closed instance
  cannot `start()` again; explicit restart constructs a fresh service/runtime over
  the same persistent stores. Old HTTP threads therefore never see a reopened gate.
- Worker claiming/recovery, process flock, existing active-attempt completion,
  rates, models, budget semantics, public/private/source gates and wire fields are
  unchanged. Already admitted queued jobs can still execute under existing worker
  semantics; this change does not drain or cancel them.

## Acceptance evidence

Seven new tests exercise the actual production service/handler boundaries:

1. Closing new question/research POSTs return503 with no job/provider/cost, and an
   unauthenticated POST remains401 before touching admission.
2. A body-read barrier reproduces the old slow-POST ordering; closure before body
   release now prevents enqueue.
3. A question enqueue barrier proves closure waits for the preceding durable
   enqueue, then refuses subsequent new admission.
4. The same linearization for research preserves its queued job and exact replay,
   while changed filing input still conflicts.
5. Completed question replay/read/conflict yields200/200/409 with exactly the one
   original settled bill and no second provider execution.
6. Terminal closed-instance restart refuses; a fresh instance still permits
   explicit pre-start admission without a model call.
7. Runtime order is admission-stop→HTTP-stop/join→socket-close→worker-close.

Existing runtime tests now use a fresh instance after close, as production Root
restarts already do, and retain active-worker wait/ownership assertions.

Checks:

- `python3 -W error::ResourceWarning -m unittest tests.test_shutdown_admission tests.test_assistant_api tests.test_assistant_runtime -q`:
  **38 passed**.
- `python3 -W error::ResourceWarning -m unittest discover -s tests -q`:
  **709 passed**.
- `python3 scripts/check_contracts.py`: all **7** public reader v1 fixtures passed.

## Handoff remains a separate operation

The report-only same-grant audit is commit `603bf7c`,
`tasks/GPT-48-USER-ACTION-HANDOFF-AUDIT.md`. It covers adjacent periods, full unknown
holds, cumulative accounting, no reset, restart idempotency and changed research
fingerprint/cache behavior. No actual successor period was initialized here.

This admission gate does **not** prove all requests or queued work have drained
merely because a listener closes. Root must still wait for full old process/worker
exit, exclusively inspect queued/running work, preserve every historical row/hold,
and prevent automatic old queued questions executing in a successor window.
Read all grant-associated commitments under the all-writer barrier, allocate only
the original $20 less those actual-or-maximum costs, reopen the exact frozen
successor cap on restart, and consciously review cross-period reuse/failed-attempt
identity behavior. No automatic refill, retry, monitoring or post-deadline agent
research permission is introduced by this fix.

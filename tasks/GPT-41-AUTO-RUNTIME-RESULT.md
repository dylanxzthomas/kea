# Optional curated policies in runtime assembly

Implemented from `f8cd5d2` in separate branch `gpt/auto-runtime-20`.

- `backend/assistant_runtime.py` accepts optional closed
  `auto_policies.schema=curated-auto-policies-v1`, explicit template paths and
  frozen literal rules. Existing root schema/default prepared behavior remains.
- At most 16 distinct issuer CIKs/template IDs, 1–3 noncompeting form rules and
  existing bounded passage rules. Templates reject financial facts, baselines,
  selected exhibits, prior context windows and nonzero offsets. All use the exact
  existing runtime period/cap and at most $0.20 per attempt.
- Auto-only and mixed runtimes use the same SEC client/throttle, canonical cost
  database, private research database and single durable worker. Known prepared
  plans retain precedence. The existing admission-period gate remains in place.
- Configuration-only dry-run now reports declared prepared/curated coverage and
  explicitly disclaims current source layout, source availability, provider access
  and ledger balance. It starts no client, worker or job and reads no credentials
  or database contents.
- The complete optional interface and constraints are documented in
  `docs/CURATED-AUTO-RUNTIME.md`; no real issuer rule is enabled by default.

## Reproduced immediate-read clock bug

An authored runtime→auto→source capture→existing generator→SQLite→result poll
reproduced a succeeded job whose immediate receipt raised
`OwnerProjectionError("Generation clocks are inconsistent.")`. Generation defaulted
to the job clock's microseconds while owner projection used whole seconds. At the
same wall clock `.500000`, completion appeared newer than inspection. This matches
Root's separately observed live symptom; this test makes no claim about the lost
HTTP status from that observation.

The approved fix explicitly passes `research_api.utc_now` to both prepared and
automatic generation during runtime assembly. No validator is weakened and no
future-time allowance is introduced. Separate authored prepared-only and auto-only
tests now succeed through immediate receipt and private projection without sleeping
or retrying, with one metadata read, one body fetch, one fake provider call and
exactly $0.005 committed on the temporary canonical ledger. Both display flags stay
false and the draft remains `unpublished`/`not_verified`. Same request replay makes
no second provider call.

## Validation

- `python3 -W error::ResourceWarning -m unittest tests.test_auto_runtime tests.test_assistant_runtime -q`:
  24 passed (8 new tests, including multiple malformed/schema/period/cap/old-window
  subcases and both immediate-read paths).
- `python3 -W error::ResourceWarning -m unittest discover -s tests -q`:
  661 passed.
- `python3 scripts/check_contracts.py`: all 7 public reader v1 fixtures passed.

No live HTTP/source/model call, key/session/operator-cache access, public enablement
or runtime source rule activation occurred. Fixtures are explicitly authored and
prove plumbing rather than real filing coverage or model usefulness. Root owns
actual policy configuration, source QA, spending authorization and live execution.
Root's newer assistant receipt/event-binding and question grammar changes are
outside this branch and untouched; integration must retain them.

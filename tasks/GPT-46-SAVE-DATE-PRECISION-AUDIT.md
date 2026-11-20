# Private save clock: representation audit

Read-only production-code review plus an authored temporary-file reproduction. No real saved files, cache, credentials, HTTP, provider or user data accessed. The explicitly permitted real-return harness was read as source only; it was not executed. No production code or existing test was changed.

## Diagnosis

`App/OwnerResearchPersistence.swift:11` accepts a native `Date` unchanged. Its encoder writes `savedAt.timeIntervalSince1970` as a JSON `Double`; the decoder at line24 reconstructs from that Unix-seconds `Double`. A current-era native Date's reference-epoch floating-point precision can exceed the Unix-seconds representation's precision. The addition/subtraction between epochs can lose one native ULP even when JSON roundtrips the Unix Double exactly. At initial inspection the comment claimed “full precision,” overstating the implemented contract; Root corrected that comment during this read-only investigation.

Authored reproduction `/tmp/owner-date-roundtrip20.swift` compiled the **unchanged production persistence file**, with a minimal invented draft and no-op validator stub to isolate its actual save codec. It created/read/deleted only a fresh temporary directory. This is not a full draft-validator or production-database test.

| Observation | Actual result |
|---|---|
| Before, native reference seconds | `817500000.500000119209` |
| After reload, native reference seconds | `817500000.500000000000` |
| Difference | `-1.1920928955078125e-7` seconds, about `-0.119` microseconds |
| Native reference Double ULP | `1.1920928955078125e-7` seconds |
| Unix-seconds Double ULP | `2.384185791015625e-7` seconds |
| Persisted numeric value | `1795807200.5` |
| Original/restored Unix Double exact equality | true |
| Original/restored Date exact equality | false |
| 100 further encode/decode cycles | exact stable equality after the first conversion |
| Version ID, anchor and minute-level display | unchanged |

The supplied harness's original exact Date assertion at `/tmp/assistant20-real-return.swift:53` therefore tested a stronger invariant than v2 stores. It does not establish a changed save event, visible timestamp truncation, anchor loss or corrupted draft. At final source inspection Root had already changed this assertion to exact Unix-seconds comparison; this reviewer did not execute that live HTTP harness.

## Equality and user behavior

`OwnerSavedSnapshot` synthesizes `Hashable`, including its `Date`. In the authored check, `Set([original]).contains(restored)` is false because those Dates are unequal. This demonstrates a possible future identity hazard if a caller deliberately keys by the entire wrapper, not a violation of Swift's Hashable rule or evidence of current production navigation failure.

Source searches found no production Set/Dictionary or navigation identity keyed by `OwnerSavedSnapshot`. Its explicit `id` is the draft version. Private routes in `OwnerWorkspace.swift:12–22` carry symbol/version/preferSaved; `OwnerResearchStore.swift:397–405` preserves array order, returns the first readable save and adds new saves at the front. `setAnchor` copies the wrapper without changing its save clock. Current save lookup/reader paths use version ID. The return ledger is separate. A submicrosecond conversion therefore does not reorder these saves or explain a lost Continue/anchor in the inspected code.

## Recommendation before any implementation

**Smallest defensible correction:** compare the exact persisted Unix representation in the harness (`reopened.savedAt.timeIntervalSince1970 == originalSaveTime.timeIntervalSince1970`), keep independent exact version/content/anchor checks, and correct the codec comment to “fractional Unix-seconds Double precision; independent of the shared second-precision ISO strategy.” Retain the meaningful existing .250-inspection/.500-save regression; this issue does not justify reverting to second precision or applying a broad epsilon to access/clock guards.

Canonicalizing **new** snapshot save clocks once via `Date(timeIntervalSince1970: savedAt.timeIntervalSince1970)` is a narrow optional invariant if Root wants exact in-memory Date/wrapper equality across restart. The authored canonical wrapper remained exactly equal and passed Set lookup after reload. It requires no schema migration and would not change the Unix value that v2 already writes. It also cannot recover lost precision, repair old in-memory wrappers, or establish new user value. On the inspected production usage, it is not necessary to fix a demonstrated user-visible bug; prefer the honest persisted-precision assertion/comment unless the exact-wrapper invariant is explicitly chosen.

Do not rewrite existing saved files, draft/version identities, save ordering, return metadata, Date equality globally, or timestamp guards for this finding. No user save needs migration. This report establishes a floating-point representation limit, not the outcome of the real HTTP harness after its assertion is corrected.

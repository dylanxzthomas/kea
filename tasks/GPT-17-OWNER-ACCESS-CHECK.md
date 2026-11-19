# Current-read / local expiry regression

November 19, 2026. Tests/docs only, branch `gpt/owner-access-regressions-17`, base `5d95919b`. Compiled read-only copies of root's current Store/persistence; no root or App implementation edits.

**16 focused access checks passed; all existing 61 Store/bootstrap/persistence checks also passed.** No additional verified bug was found in this tested helper/timer scope.

The focused runner exercises:

- Loading an unsaved finite-expiry fictional draft, then advancing an injected clock past its deadline. The original loaded-state predicate remains true, but `availableDraft(selectedDraft)` and the same pinned candidate correctly return nil.
- `availableSavedDraft` uses the same eligibility rule while retaining original snapshot metadata and exact disk bytes. Nil/expired checks and explicit `refreshAccess` do not call any loader.
- A real-clock 1.5-second source deadline: no manual refresh/clock jump, actual `$readAccessRevision` Combine observation, fulltext eligibility withdrawn with only the original catalog/detail reads. No repeated revision in the short post-deadline observation.
- Disconnect before an unsaved source's real deadline: selected state is cleared and the canceled deadline cannot publish a later stale revision or issue requests.
- A separately saved draft while disconnected: its real deadline still publishes and withdraws fulltext access, with zero client/factory/loader calls and identical retained file bytes.

The authored fixture DTO variants change only their permission-expiry test field; they are not actual company research or full-packet cryptographic proofs. All files live in explicit temporary directories. Each async wait is capped at eight seconds, and real deadlines are created at runtime. This test does not start HTTP or contact the actual owner service on port 8788; injected loaders supply the entire response.

Read-only compile inputs matched root when checked:

- Store SHA-256 `c21df73afafb5930fc673f227e95bb2ca61153f4b27a764716ab4f5894258eeb`.
- Persistence SHA-256 `7aed34478ebb0e1f0927437e3643c782ca259fa57401446fe558c7b4dac96974`.

Reproduction command is appended to `docs/PRIVATE-OWNER-NATIVE.md`; `git diff --check` passed. No key/session file, operator/private database, actual source/model/network request, paid call, review receipt or publication occurred. These results verify the Store seam, **not** that every SwiftUI reader/hero/evidence path consumes it or refreshes on app resume. Root/Fable own those source changes and native runtime acceptance.

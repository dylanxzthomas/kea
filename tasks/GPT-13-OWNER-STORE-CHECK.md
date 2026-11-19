# Independent owner Store/persistence check

November 19, 2026. Reviewed root's new `OwnerResearchStore.swift`, `OwnerResearchPersistence.swift` and `docs/OWNER-NATIVE-STORE.md` read-only. Compiled copies under `/tmp`, leaving root's files unchanged and uncommitted in this lane. This commit owns only a standalone lifecycle runner, extra authored fixtures and scoped documentation.

**31 Foundation lifecycle/persistence checks passed. No verified Store bug was found in the tested scope.**

The runner proves:

- Authenticated directory/list/detail state through injected loaders; list refresh failure keeps the previous response's exact inspection clock and items.
- Private snapshot save/restart retains the independent unpublished/not-verified wrapper, exact draft, citations, comparisons, provenance, unknowns, original false public display flags and anchor. Duplicate saves are idempotent. Saved bytes contain no session token or connection configuration; no reviewed state/cache file is created.
- A different requested version synchronously clears the old selected draft. Cancellation-ignoring late details cannot flash under the new route. Failures preserve saved originals.
- Disconnect cancels/invalidates late list/detail results, clears connected content and keeps saved bytes unchanged. Old-session and post-disconnect catalog results cannot replace directory identity or reconnect the workspace.
- Expired saved sources remain on disk and survive restart, while `availableSavedDraft` refuses fulltext. Existing snapshot bytes are not rewritten on expiry.
- Corrupt JSON and a future envelope version surface recovery warnings and preserve the exact original bytes in the recovery file.
- Failed save and anchor writes report failure while leaving the prior saved in-memory array/anchor unchanged.

Compile inputs matched root when checked:

| Root-owned review input | SHA-256 |
|---|---|
| `OwnerResearchStore.swift` | `c05324ac0bfc7f665ad45d651d2b60574189ac2d3c0e3e86e441ad869cf2cbf9` |
| `OwnerResearchPersistence.swift` | `5a9d70ab3566d4edbf71137b8ef8b7fc2412cd9fceb8257c89f1261e3118e91c` |

Reproduction commands are appended to `docs/PRIVATE-OWNER-NATIVE.md`. `tests/native/write_owner_fixtures.py` creates genuine second-version and expiring-source packets through the same authored fixture generation → save → reopen → owner service projection, using temporary SQLite only. The five-minute expiry fixture must be regenerated for a later rerun.

`git diff --check` passed. No real credentials/operator directories, private database, source/model/API network, paid calls, root code edits, UI, simulator or physical-device tests. Presentation must use `availableSavedDraft` for saved fulltext and retain the independent wrapper/status; this Foundation result does not prove that UI integration.

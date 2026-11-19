# First private-workspace UI integration review

November 19, 2026. Read-only review of root `8db51f8` UI files `OwnerWorkspace.swift`, `OwnerWorkspaceViews.swift`, `OwnerDraftReader.swift`, `OwnerWorkspacePreview.swift`, plus current root Store/persistence review inputs. No UI/root edits. The known reconnect/pinned-session issue, welcome entry and technical-unknown disclosure changes are already owned by root/Fable and are not duplicated here.

## Confirmed: unsaved live drafts bypass expiry at display time

**P2 — source-expiry eligibility is checked on load, but not when using loaded/pinned unsaved text.**

- `OwnerDraftReader.swift:24–37`: `loadedHere` checks requested ID / loaded state / version ID only; body renders it or a connected `pinned` draft without current eligibility validation.
- `OwnerWorkspaceViews.swift:258–262`: company hero similarly returns `selectedDraft` without checking current expiry. The saved branch correctly uses `availableSavedDraft`.
- `OwnerDraftReader.swift:642` onward: evidence sheet renders its passed immutable draft's quotes/full excerpt with no expiry check. An already opened sheet likewise has no expiry/resume invalidation.
- Store `loadDraft` validates at receipt, then retains `selectedDraft`; only the saved-copy accessor revalidates at current time. Remaining connected is not an access-expiry grant.

**Actual state/predicate reproduction:** compiled actual root Store/persistence copies with the existing Foundation models/validator and an authored expiring owner fixture. Injected loaders returned the draft at `expires_at − 1 second`; loading succeeded and the draft was not saved. Advanced the injected clock to `expires_at + 1 second`. `OwnerResearchValidator.validate(selectedDraft, now: clock)` correctly refused it, but `detailPhase == .loaded`, `selectedDraft` remained present, the session stayed connected and the exact UI `loadedHere` predicate still returned true. Runner printed `REPRODUCED`. This is a Foundation state/predicate reproduction plus direct UI code tracing, **not a simulator/runtime screenshot claim**.

Current actual corpus grants have null expiry, so this does not block reading those drafts today. It is a concrete hole in the implemented expiry behavior for supported finite grants. It is independent of the already known cross-session pin issue.

**Narrow repair direction for the existing owners:** use the existing current-read validator for live selected/pinned/company-hero text and evidence-sheet access, and refresh that decision on expiry/resume. Preserve original saved bytes and safe metadata; show the existing unavailable/original-source action. A session-ID pin check alone does not close this case. No new permission, network call, policy/regex gate or review claim is needed. Root/Fable own the actual implementation and native acceptance.

## Scope conclusion

Private data stays in its independent wrapper/routes; the reviewed feed/share path is not used. Saved-row routes use current saved eligibility and unavailable copies avoid displaying their saved title. Connection import is bounded and hands the token directly to the Store; this review did not read any actual session file/token. No other material issue was independently reproduced in the inspected paths. Save/scroll/SwiftUI identity behavior and the active Fable revisions require their runtime checks; this read-only review does not certify them.

No CUA, simulator, actual key/session file, source/model/network request, paid call, human receipt or publication occurred. The tiny reproduction and fixtures stayed under `/tmp`; only this report is committed. `git diff --check` passed.

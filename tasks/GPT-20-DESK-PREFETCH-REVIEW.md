# Private desk figure prefetch: scoped independent review

Reviewed November 19, 2026, against production `App/OwnerWorkspaceViews.swift`, `OwnerResearchStore.swift` and `OwnerDraftReader.swift` at root `61ae7c1` (including the integrated Fable presentation). Read-only code review; no simulator, desktop control, source/model request, credentials or production edits. The separately completed ANT05 audit was not duplicated.

**One material race: background figure prefetch can take the foreground reader's single detail slot before the reader has pinned its draft.** This can leave a requested version on its opening skeleton. Session IDs prevent a wrong-session response from being accepted, but do not arbitrate competing reads within the same session.

## Evidence

- `OwnerWorkspaceViews.swift:81,88–89`: the desk starts/restarts `loadFigures()` when the session or any priority company's newest listed version changes. Independently arriving company lists can therefore restart the task.
- `OwnerWorkspaceViews.swift:119`: each uncached figure read unconditionally calls the navigation-oriented `owner.loadDraft(symbol:versionID:)`; it has no separate background-read ownership.
- `OwnerResearchStore.swift:152–158`: `loadDraft` cancels the current `detailTask`, replaces `requestedDraftID`/the request UUID, clears `selectedDraft`, sets `.loading` and starts its own unstructured task. A prefetch is therefore capable of canceling an in-flight foreground open.
- `OwnerWorkspaceViews.swift:121–125`: cancellation stops the desk's polling/iteration, but does not own or cancel the separate store task already started at line 119. The comment at 107–110 promises no competition with an open draft without enforcing foreground ownership at the actual detail-slot boundary.
- `OwnerDraftReader.swift:72,81–85`: foreground loading runs when version/session/connection task identity changes. Losing the slot to a different version does not change that task identity, so the route does not automatically restart its requested read.
- `OwnerDraftReader.swift:73,78`: pinning happens only after a matching loaded response is observed. It protects an already pinned reader, not a reader whose first response was canceled or displaced before pinning.

## Concrete interleaving

1. An unsaved version A begins opening in the foreground; its request has not completed/pinned.
2. A desk task still active during the navigation/lifecycle overlap, or restarted by another arriving list, calls `loadDraft` for uncached version B.
3. B cancels A, changes `requestedDraftID`, and clears the foreground slot. The canceled A request cannot later reclaim it because the store correctly checks cancellation/request identity.
4. The A route has no saved/pinned result. B cannot satisfy `loadedHere`, which correctly checks the requested version. Because A's route task identity is unchanged, the route can remain on its generic opening skeleton rather than retrying or offering a matching error.

This is a scheduling vulnerability established by the call/cancellation paths, not a claimed recorded simulator reproduction. SwiftUI lifecycle cancellation can reduce the overlap, but the code provides no store-level priority/ownership guarantee. Once a valid A has actually pinned, moving the store slot does not by itself invalidate its same-session reader/save/evidence view. No wrong-version display, publication or source/model spending is alleged.

## Focused repair and checks

Root accepted the finding and will add a separate **session-bound, validated async background read** returning a draft without writing `selectedDraft`, `requestedDraftID`, `detailPhase`, `detailTask` or the foreground request UUID. Fable can await that seam from `loadFigures`, preserving its one-at-a-time behavior, caller cancellation, session check and session-local cache. Reuse the existing expected-symbol/version/source-access validator; do not weaken the reader pinning or retain data across sessions. No new public endpoint, model call, credential persistence or shared-data schema is needed.

Focused verification should hold a background response, open another unsaved version in the foreground, then complete/cancel the background read: the foreground request/draft must remain unchanged and readable/savable, with its evidence sheet still bound to that version. A background completion after disconnect/reconnect must be refused and not populate the new session's cache. Actual navigation/gesture verification remains root's handoff task.

No additional production defect is asserted by this scoped review. The existing single foreground slot is appropriate for its original navigation purpose; optional desk prefetch must not compete for it.

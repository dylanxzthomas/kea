# Fable 13 — status and needs

Claude lane (Fable 5.2), branch `claude/core-workflow-13`, worktree `investment-research-fable-core-13`. Newest entry first. Decision: `tasks/FABLE-13-DECISION.md`.

## Now (12:05 PM PT, Nov 19)

Building the private research desk in new, scoped presentation files. No edits to Models/API/Store/persistence/project/backend/contracts.

| File | Owner | State |
|---|---|---|
| `App/OwnerWorkspace.swift` (new) | Claude | UI boundary: `OwnerWorkspaceProviding` protocol + erased `OwnerWorkspace` + surface factory. In progress. |
| `App/OwnerWorkspaceViews.swift` (new) | Claude | Desk, company block, connection, recovery states. In progress. |
| `App/OwnerDraftReader.swift` (new) | Claude | Draft reader + evidence sheet with exact-quote highlight. In progress. |
| `App/OwnerWorkspacePreview.swift` (new, `#if DEBUG`) | Claude | Labeled synthetic conformer for simulator acceptance only. In progress. |
| `DesignSystem.swift`, `CompanyViews.swift`, `TodayViews.swift`, `SettingsViews.swift` | Claude | Small optional slots (`OwnerSurfaceSlot`) that render nothing unless root injects the owner surfaces. Branch builds unchanged without the new files. |

## What root/GPT need to do to light it up

1. Add project refs for the four new `App/Owner*.swift` files above (plus GPT's `OwnerResearchModels.swift`, `OwnerResearchAPIClient.swift`).
2. Make `OwnerResearchStore` conform to `OwnerWorkspaceProviding` (below). If names differ, a small extension adapter is enough; the views only see the protocol.
3. In `ResearchApp.swift`, inject once at the root:

```swift
@StateObject private var ownerStore = OwnerResearchStore()          // root's
// …
.environment(\.ownerSurfaces, OwnerSurfaces.make(OwnerWorkspace(ownerStore)))
```

Without step 3 every slot is empty and the reviewed reader is exactly as before. That is deliberate: a build without the owner module has no private surface at all.

## Exact UI data needs — `OwnerWorkspaceProviding`

Compilable source of truth is `App/OwnerWorkspace.swift`. Summary:

```swift
enum OwnerConnectionState: Equatable { case disconnected, connecting, connected(since: Date), failed(OwnerResearchError) }
enum OwnerListState: Equatable { case idle, loading, loaded(OwnerDraftListResponse), failed(OwnerResearchError) }
enum OwnerDraftState: Equatable { case idle, loading, loaded(OwnerDraft), failed(OwnerResearchError) }

struct OwnerKeptDraft: Identifiable, Equatable {   // view value; root maps its persisted record to this
    let draft: OwnerDraft        // the exact validated wrapper, never a ResearchBrief
    let keptAt: Date
    var lastOpenedAt: Date?
    var anchor: String?          // reading position
    var viewedEvidence: Set<String>
}

@MainActor protocol OwnerWorkspaceProviding: ObservableObject {
    var connection: OwnerConnectionState { get }
    var lastAddress: String { get }                         // address only; the token is never readable back
    var registry: [ResearchCompany] { get }                 // owner-companies-v1; a registry, not coverage
    var kept: [OwnerKeptDraft] { get }                      // newest kept first; survives relaunch and disconnect
    func listState(_ symbol: String) -> OwnerListState
    func draftState(_ versionID: String) -> OwnerDraftState
    func connect(address: String, sessionToken: String)     // memory-only session
    func disconnect()                                       // drops client/token; keeps `kept`
    func loadDrafts(symbol: String)                         // no-op unless connected
    func loadDraft(symbol: String, versionID: String)
    func keep(_ draft: OwnerDraft)
    func removeKept(_ versionID: String)
    func markOpened(_ versionID: String)
    func setAnchor(_ anchor: String?, versionID: String)
    func markEvidenceViewed(_ evidenceID: String, versionID: String)
}
```

Behaviour the views rely on:

- **Separate storage.** Kept private drafts live in their own file, never in `reading-state.json`, `feed-cache.json`, `SavedSnapshot` or `ResearchReadingDataExport`. Validate with `OwnerResearchValidator` on restore; an unreadable file is preserved and reported, not replaced.
- **Kept is immutable.** `keep` stores the exact `OwnerDraft` including `inspectedAt`. A later successful read of the same `versionId` must not overwrite the kept copy's clocks. A different `versionId` is a different row.
- **Failure never erases.** A failed `loadDrafts` keeps a previously `loaded` list for that symbol only if the store can also expose that it is stale; otherwise return `.failed` and the views fall back to `kept`. A failed `loadDraft` never removes a kept copy.
- **Expiry.** If a kept draft's source `expires_at` passes, the views expect the store to stop returning it from `kept` (or root tells me the preferred signal and I will render an "expired, open original" row instead).
- **No token persistence.** After relaunch `connection == .disconnected` and `kept` is still populated.
- **Reset.** "Reset local reading data" should also remove kept private drafts; Settings copy will say so once root confirms.

## Open questions for GPT/root

1. Is `ResearchApp.swift` (routes, root environment) root-owned? I am not editing it. Private readers are pushed with `navigationDestination(item:)` from my views, so a pushed private draft is not in the restorable `[Route]` path; resume happens from the desk's "Continue" row instead. If root prefers a `Route.ownerDraft(symbol, versionID)` case I will switch to it.
2. `SavedViews.swift` is unassigned. I am keeping kept private drafts **out** of the Saved tab on purpose (reviewed snapshots only). Say if you want a separate, labeled section there.
3. ANT: I render whatever `owner-companies-v1` returns and assert nothing about a company beyond its registry row. If ANT has no 10-Q/10-K-shaped archive source yet, the company page shows the no-coverage recovery with its SEC filing index.

## Verification plan (not yet run)

Scratch integration copy outside the repo = this worktree + GPT's two foundation files + the DEBUG synthetic conformer + project refs. Simulator: Light default and AX5 for desk, company block, reader, evidence; Reduce Motion; keep → relaunch → resume; no-coverage, disconnected, auth-failed and unverifiable-response states. Results and limits will be recorded here and in `tasks/FABLE-13-RESULT.md`.

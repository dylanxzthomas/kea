# Dated previous-response notes after refresh failure

November 19, 2026. Branch `gpt/previous-source-notes-12`, isolated worktree `/Users/dylanszeto/Projects/investment-research-previous-notes-12`, from root `9806c66`.

A successful empty response can explain missing coverage through its notes. Previously, a later failed refresh discarded those notes when no items were retained; with retained items, older warnings could still appear without their own historical label. This change keeps one dated successful-response snapshot and presents it explicitly as previous context, while preserving failure and recovery behavior.

## Interface and lifecycle

In `App/ResearchStore.swift`:

```swift
struct ResponseNotes: Equatable {
    let notes: [String]
    let fetchedAt: Date
    let requestedSymbols: Set<String>
}
var previousResponseNotes: ResponseNotes? // derived, read-only
```

- The private last-success snapshot is set only after actual feed validation and request-identity checks. It uses the same fetch timestamp as `lastSuccessAt` and the existing feed cache, rather than assigning a failure-time date.
- The derived property is visible only in live mode for the exact nonempty current follow set, after failure or while showing a validated saved cache copy. Free-text notes are whole-response context; they are not parsed or attributed to individual companies.
- Successful responses continue to put their own notes in `warnings`. A new connected refresh clears current warnings; failure also clears them, including when earlier items are retained. Failure neither becomes an empty success nor supplies sample content. Retained item timestamps and existing freshness semantics remain intact.
- The next success replaces the private snapshot and hides the previous-response section. A success without notes clears the snapshot. Repeated failures do not append notes or change their date.
- Follow-set changes discard the snapshot. Changing back before a new success does not resurrect it. Server/mode switches and reset clear it, and late completions cannot reintroduce notes through the existing cancellation/request-ID guards.
- Existing validated `feed-cache.json` may seed the snapshot only when both server and requested follow set match. Cached notes never seed current `warnings`; they appear in the historical section instead. No persistence/model/API/wire format or version changed, and no new history file is written.

## Presentation

`PreviousResponseNotes` lives in the owned `App/TodayViews.swift` file and is reused by Company. It shows:

1. “Notes from previous response”;
2. original received date/time and sorted requested tickers;
3. a statement that the notes describe that earlier response, not the latest refresh or the companies' current condition;
4. the actual notes, expanded.

On empty Today, this section follows the existing failed/empty-state recovery actions. With retained Today items it follows the retained notice and Retry. Company uses the section after its Try again / EDGAR actions; company membership is checked before showing whole-response notes. When earlier Company research exists, the same failed-refresh recovery block precedes its rows, so the previous context is not detached from a failure explanation. The latest failure remains prominent and separately described.

## Verification

- **47 asynchronous store lifecycle checks pass**, compiling the actual Foundation/Combine store and controlled loaders. Added cases cover successful empty response → failure, repeated failure without duplication/redating, follow-set change/change-back, late old-follow completion, next successful replacement, success with no notes, retained-item freshness, source/mode/reset isolation with late completions, relaunch after reset, validated matching cache, different server/follows and empty follows. All files are injected temporary stores; no HTTP/provider/model request or actual app container was used.
- **43 existing injected local data-control/export/reset checks pass.**
- **Generic iOS unsigned Debug build succeeds**, including the three edited SwiftUI/store files. Xcode logged CoreSimulator service discovery warnings in this sandbox; the generic device build completed. This is compilation evidence, not simulator or physical-device evidence.
- `git diff --check` passes.

Commands are the existing `tests/native/README.md` async/data-control commands, with outputs `/tmp/previous-notes-12-async-check` and `/tmp/previous-notes-12-data-check`. Build command:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/previous-notes-12-build CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build
```

Build logs: `/tmp/previous-notes-12-build.log` and incremental final check `/tmp/previous-notes-12-build-final.log`. No native app/simulator/desktop control, credential read or live model/network operation was performed.

## Remaining runtime check

Root/actual Claude should verify the integrated empty-with-notes → failed refresh path on Today and Company, including AX5/light/dark: recovery actions precede the dated previous notes; no second current-note copy appears; company scope is clear; changing follows/server/mode and next success remove the older section. This implementation does not claim those UI observations, VoiceOver, physical-device behavior, actual research quality or user retention.

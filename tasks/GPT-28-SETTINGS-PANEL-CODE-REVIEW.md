# Settings trailing-panel native code review

Audited Fable commit **7a4af2e** and its parent diff, read-only. Applied the [redesign skill](/Users/dylanszeto/.agents/skills/redesign-existing-projects/SKILL.md) as a native SwiftUI audit: existing fonts, SF Symbols, theme and components remain; web font/texture/hover prescriptions do not apply. No Fable/root App edits, CUA, simulator/device operation or screenshot claims. Fable's unrelated pending `OwnerDraftReader.swift` edit was not reviewed or changed.

**One concrete usability regression warrants a focused follow-up: retain an always-visible way to close Settings.** No reset/export action regression was found. Interaction isolation and child navigation need explicit hardening/runtime confirmation rather than assumptions from a static review.

## Finding: the only Close/Back control scrolls away (P2)

At `App/SettingsViews.swift:125–127`, the custom header is inside the root `ScrollView`; its only close button is at204–219. This replaces the former persistent navigation-toolbar Done action. After scrolling to reading-data or Developer controls, particularly with large Dynamic Type, the exit control is offscreen. The custom root overlay is not a system sheet or an ordinary pushed root, and supplies no drag-dismiss/pop gesture. Users can scroll back up, and VoiceOver escape exists, but the immediate visible exit is lost. Keep a close/back control outside the scrolling content (or in a persistent safe-area/toolbar region) while retaining the requested trailing presentation. This finding follows directly from composition, not a claimed observed screenshot.

## Interaction/navigation: precise limits and follow-up

`SettingsPanel` at9–30 hides background accessibility elements, but does not explicitly disable the underlying `content`'s hit testing or controls. The opaque NavigationStack may shield steady-state touches; this review did **not** reproduce tap-through. During entry/removal the underlying view remains in the tree and logically enabled. Scope an explicit interaction guard to the background sibling, or provide Fable's touch/keyboard proof for presentation and dismissal transitions; do not claim `.accessibilityHidden` itself is an interaction shield. No change to root/store actions is needed.

The root Settings scroll view hides the navigation bar at180. Pushed Help, Connection, LocalReadingData and OwnerSavedList rely on native navigation back controls and do not explicitly restore bar visibility. Whether the active destination restores that visibility must be checked in Fable's simulator; this is **not** asserted as a reproduced missing-back bug. LocalReadingData has no alternate visible exit if a back bar were absent. Verify each child can return, including canceling a failed connection and returning from private saved versions.

Steady-state VoiceOver intent is present: background accessibility hiding, modal trait and escape action. Explicit focus handoff/restoration is not implemented, so Fable should verify entry focus stays within Settings and dismissal returns to a useful control, including from child pages. The Reduce Motion branch uses opacity and `Motion.fade` instead of trailing movement;0.3-second snappy/default and0.18-second fade are declared values, not measured recordings. Mid-transition preference changes, focus and touch behavior were not observed here.

## Preserved actions, environment and accessibility

- Sample selection still changes source then closes; connection success invokes the supplied close callback. Help still routes through the existing router. Child native back behavior remains the runtime item above.
- Export preparation, document format, destination picker/completion status and error handling retain the former code. No export scope or automatic destination was added.
- Reset still requires a system alert with Cancel and destructive Reset, calls the same store reset, clears scene navigation and all public tab stacks, routes Today and closes. Failure remains visible. Theme/private-owner scope statements remain; no private-owner data is newly reset/exported. The launcher lost its `.destructive` role but the actual confirmed Reset retains it; this is not a missing destructive confirmation.
- The panel is a sibling overlay within the root environment. **Merge only the one-line ResearchApp presentation change.** Fable's older app snapshot lacks root's newer owner-store injection; root's `.environmentObject(ownerStore)` and newer lifecycle code must remain. Wholesale replacing ResearchApp would lose that required environment. No new project file/library is necessary.
- Rows use minimum52-point height, multiline text and vertical title/value layouts at accessibility sizes; the close target is at least44 points. Theme tabs retain the existing horizontally scrollable Dynamic Type/selection semantics. These are code affordances, not measured contrast/VoiceOver/AX5 layout passes. Source labels, private review/unpublished warnings and Debug-only preview navigation remain.

## Verification and merge disposition

Frozen copies of the three changed files from7a4af2e were written only under `/tmp/settings-panel28-static/`; `xcrun swiftc -frontend -parse` on those copies exits0. This is a syntax check, **not** a typecheck, app build or runtime/a11y test. No duplicate full build was run. `git diff --check` passes for this report.

Request the small persistent-close follow-up and background interaction protection/confirmation before treating the new custom presentation as complete. Apart from those items and the explicitly unverified child-navigation/focus checks, no concrete data-control or integrated-root environment blocker was found. Root owns the newer injection/cache fixes and final integration; Fable owns actual visual/interactive validation. This report neither replaces that runtime evidence nor authorizes any data-reset/export action.

# ACCESSIBILITY-03 result

Scope: source-based accessibility and recovery audit of Today, Companies, company research, Saved, Evidence and Help, based on `3050859`. No DesignSystem or BriefViews changes.

## Changes

- Accessibility Dynamic Type sizes use vertical layouts for company identity/coverage, company rows, compact brief metadata, revenue segments, metric values/details and paired recovery actions. Company names and saved/publication dates can wrap. The connection disclosure has a 44-point minimum target.
- Saved snapshots have an explicit spoken order: sample/coverage, company, title, saved date, publication date, changed-version notice. Metric labels speak units and distinguish percent from percentage-point changes. Interpretation labels state the stance and that it is an interpretation, not a forecast. Evidence dates are individually labeled; original-source links name the source.
- Saved removal feedback uses a safe-area inset rather than covering list content. Its eight-second timeout is disabled while VoiceOver is enabled; Undo and an explicitly labeled Dismiss control remain available. A cancelled timeout cannot dismiss the current notice.
- Today with follows but no source selected now has a Settings action instead of an empty feed. Unsupported searches offer a clear-search action. Company empty/error states offer source selection, Follow or Refresh as appropriate. Today/Saved/Help recovery buttons open the destination tab root rather than a previously pushed route. Unknown evidence citations offer a return action and are not recorded as viewed sources.

Sample labels, source excerpts, source publication/retrieval timestamps, saved snapshot identity and data persistence were preserved. No content or coverage was invented.

## Validation

- `git diff --check`: passed.
- Generic iOS Debug compile with signing disabled and `OTHER_SWIFT_FLAGS=-Xfrontend -disable-sandbox`: **BUILD SUCCEEDED**. Log: `/tmp/research-accessibility-03.log`.
- Existing Foundation-only native contract/validator/sample-label/local-state checker: passed. It operates on repository fixtures and temporary test state; no actual reading data was accessed. Log: `/tmp/research-accessibility-native-check.log`.
- Source audit checked semantic reading order, independent company/open-brief/Follow actions, labeled controls, minimum target changes, large-type branches, explicit sample scope and empty/failure recovery.

The native checker does not exercise SwiftUI accessibility, routing taps, screen geometry or VoiceOver behavior. The generic build is compilation only. No simulator, physical-device or actual VoiceOver run was performed; CoreSimulator services are unavailable and the Mac is locked. Before release, verify largest accessibility sizes, long company/source titles, VoiceOver focus after opening/dismissing sheets, coverage jump focus, Saved swipe/custom actions and removal notice with VoiceOver toggled during its timeout. The shared `RouteUnavailableView` recovery button layout is outside this lane and still needs large-type visual review.

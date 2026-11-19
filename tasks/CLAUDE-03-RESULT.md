# CLAUDE-03 result: integrated runtime QA

Executed November 18, 2026 on branch `claude/integrated-qa-03`, base `cbf58e7`, in `/Users/dylanszeto/Projects/investment-research-claude`. Not merged, not published. No account, payment, SDK or permission was added.

These files are unchanged: `OnboardingViews.swift`, `ResearchStore`, `ResearchPersistence`, `ResearchModels`, `ResearchAPI`, `ResearchSamples`, `backend/`, `contracts/`, `scripts/` and project generation. Root's state fix `43f74b9` and API validation `9f6db30` were not touched or merged here.

## Test setup

- **Builds.** Every screenshot comes from a **Debug simulator build of this branch**: base `cbf58e7` plus the uncommitted presentation fixes listed below, applied in stages. The table says which screenshots predate which fix.
- **Devices.** iPhone 17 simulator, iOS 27.0, 402 pt wide, UDID `170270D6-…`. Narrow width used the iPhone 17e simulator, 390 pt wide, a fresh install; this is the narrowest iPhone simulator installed.
- **Isolated state.** All app state was simulator-only. The app was uninstalled and reinstalled at the start. The reset test removed only simulator test data, and the one export went to the simulator's own "On My iPhone" storage. No real-device data, earlier exports or server databases were touched.
- **No live services.** No SEC, model or paid service was called.
  - Connected-failure state: the default `127.0.0.1:8787` with nothing listening.
  - Empty-feed state: the existing read-only `backend.pilot_api` against a new empty database (`operator_cli init`) on `127.0.0.1:8799`, in the session scratch directory, stopped afterwards.

## Workflows walked

| Workflow | Result |
|---|---|
| Fresh welcome → **Explore sample research** | One tap opens the fictional brief directly. No company setup, signup, permission or paywall. "Fictional scenario" stays visible in the lead, and "Sources in this brief" sits beside it. |
| Brief → evidence → back | The evidence sheet opened from the lead. After Done the reader stayed at the same position, and E1 was marked viewed. |
| Save → Saved → reopen → terminate/relaunch → reopen | Saved shows the snapshot with its Sample tag. Reopening returned to the same reading position, before and after a cold relaunch, and the viewed evidence was kept. |
| Claim labels | **Defect, fixed.** Every cited claim said "Fact", which states a cited claim as independently verified. Each now reads **Source statement**, or **Filing field** for filing-metadata items, beside its citation. Interpretations keep "Interpretation". |
| Settings → Review local reading data | Counts were accurate: 2 follows, 1 saved snapshot, 1 history record, 1 evidence passage opened. Source settings were shown. |
| Export via system picker | The real `fileExporter` picker opened on simulator storage. Save wrote `Research-reading-data.json` (2,925 bytes; keys `format`, `exportedAt`, `reading`, `exclusions`), and the status said so. **Cancel** closed the picker with no message: it reported neither success nor failure, which is correct. An explicit "canceled" message would need `onCancellation`, which requires a `WritableDocument` change in the private document type; not done. |
| Reset: cancel, then confirm | **Defect, fixed.** The reset dialog appeared as a popover with no visible Cancel (only tapping outside dismissed it). It is now an alert with **Cancel** and **Reset**. Cancel kept the data. Reset left a state file of empty defaults (no follows, saves or reads; onboarding not complete), removed the feed cache, kept the earlier export, kept the theme, and returned to welcome. Cold relaunch stayed on welcome. A new sample start showed a clean feed with no restored navigation. |
| No companies followed | "Pick a few companies" with **Choose companies**. |
| Unsupported search ("Berkshire") | "No supported match…", an explanation of the curated scope, and **Clear search**. |
| Connected service unavailable | "Couldn't refresh Today", "Nothing was replaced with sample content", **Try again** and **Connection settings**. **Defect, fixed:** the status said "Connected · refresh failed" when nothing was reached; it now reads "Research server · …". |
| Connected, empty response | The server's coverage notes were shown, with **Refresh** and **Browse companies**. The headline and message were rewritten to say what an empty result does and doesn't mean (screenshot 09 predates this). |
| Missing-route recovery | Not exercised at runtime. `RouteUnavailableView`, which offers Go to Today and Companies, was read but never triggered. |

## Appearance and Dynamic Type

- **Dark**, the default, and **light**: Today, reader, Settings, company page and financials were captured.
- **AX5** is `accessibility-extra-extra-extra-large`, the largest size, set with `simctl ui content_size`. On the iPhone 17 it covered Today, Companies, the company page, financials, Saved and Undo. On the iPhone 17e it covered welcome.

Defects found at AX5, all fixed in owned files:
1. **Row marks overflowed into the gutter and showed through the pinned filter tabs.** The mark grows to 56 pt inside a fixed 44 pt frame; the frame is now a minimum (`TodayViews.swift`).
2. **The follow glyph outgrew its circle** in Companies. The circle and glyph now scale together, capped (`DesignSystem.FollowButton`).
3. **The selected underline tab could sit off screen.** The tabs scroll sideways, but nothing brought the selection into view. `TextTabs` now scrolls to the selection on appear, on change and on text-size change (not re-captured after this change).
4. **The wordmark's square stayed at 18 pt while the word grew** (screenshot 13). It now scales with the word.
5. **The primary button's capsule cut off wrapped labels** ("Explore / sample / research"). Accessibility sizes now use a rounded rectangle (screenshot 18).
6. **Saved: the "Published …" date ran past the right edge.** The badge row stacks at AX sizes so the date wraps (not re-captured).
7. **Saved: the swipe Remove button was white with an invisible white glyph in dark mode**, because the app-wide ink tint overrode the destructive role. It is now tinted red (not re-captured).
8. **Company page: Follow appeared twice** (header and Overview) when a company wasn't followed. The duplicate is removed and the copy points to the header Follow.

The financials table at AX5 stacks each metric, reading "Revenue / Q3 FY-X: 112 / …", with no digit-by-digit wrapping.

## Reported to root (not owned, not changed)

- **`OnboardingViews.swift` at AX5 on narrow width (iPhone 17e).** The bottom `safeAreaInset` (primary button, both optional actions, note) covers about 80% of the screen, so the welcome content shows as a sliver above it. "Choose companies" also truncates to "Choose comp…".
  - Suggested fix: at accessibility sizes, pin only the primary button and move the optional actions and note into the scroll content.
  - I attempted this edit, but it was blocked because this file was earlier marked as another lane's, so it is left for the owner.
  - The button shape is fixed separately in `DesignSystem`.
- **Saved Undo restore was not confirmed.** Remove showed the Undo bar, which reflows correctly at AX5 (screenshot 19). My Undo tap came after the bar's 8-second auto-dismiss, because each screenshot round trip takes several seconds, so the item stayed removed. The code path (`store.undoRemove`) looked correct when read. Re-test by hand within 8 seconds.
- **Cold launch** was measured with `simctl launch` and screenshot polling, 3 runs per configuration on the iPhone 17. "Visible" includes about 0.5 s of capture time.
  - Release: 1.02 s, **6.99 s**, 0.78 s.
  - Debug: 0.75 s, 0.75 s, **5.04 s**.
  - Most launches show content within about 1 s. Each configuration had one 5–7 s outlier, so the delay is **not Debug-specific**. Three runs can't tell whether it comes from the app or the simulator's capture. The cause is **unverified**; an Instruments launch trace would settle it.

## Checks run (Xcode 27.0 / iOS 27 SDK, final working tree)

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; `project.pbxproj` unchanged |
| Generic iOS unsigned Debug build (BUILD-STATUS command) | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned Release build | BUILD SUCCEEDED, no App warnings |
| Simulator Debug build (iPhone 17 and 17e destinations); simulator Release build | BUILD SUCCEEDED |
| `tests/native/native_fixture_check.swift` | PASS; **56** `ok` lines counted this run |
| `tests/native/data_controls_check.swift` | PASS: 38 injected export/reset checks |
| `python3 scripts/check_contracts.py` | 5 responses checked, no network |
| `python3 -m unittest discover -s tests` | Ran 233 tests, OK |

## Screenshots (`tasks/CLAUDE-03-screenshots/`)

All are from this branch's Debug simulator build. "Pre-fix" means captured before the noted fix landed.

| File | Device / mode | Shows |
|---|---|---|
| 01-welcome-dark | 17, dark | Fresh welcome |
| 02-first-read-brief-dark | 17, dark | Brief after one tap |
| 03-evidence-from-lead-dark | 17, dark | Evidence sheet from the lead's source link |
| 04-today-after-relaunch-dark | 17, dark | Today after cold relaunch, read/saved state kept |
| 05-saved-reopen-after-relaunch-dark | 17, dark | Saved snapshot reopened at its reading position after relaunch |
| 06-settings-data-controls-dark | 17, dark | Your reading data section (pre-fix: reset was a popover) |
| 07-export-system-picker-dark | 17, dark | Real system export picker |
| 08-reset-confirm-alert-dark | 17, dark | **Fixed** reset alert with Cancel and Reset |
| 09-connected-empty-feed-dark | 17, dark | Empty pilot response with notes and actions (pre-fix: "Connected" label and older copy) |
| 10-unsupported-search-dark | 17, dark | Unsupported search recovery |
| 11-today-sample-light | 17, light | Today in light mode |
| 12-reader-source-statements-light | 17, light | **Fixed** "Source statement" claim labels |
| 13-today-ax5-dark | 17, AX5 | Pre-fix: small wordmark square, header filling the screen |
| 14-company-financials-dark | 17, dark | Company financials tab (default size) |
| 15-financials-ax5-dark | 17, AX5 | Stacked metric rows |
| 16-today-pinned-tabs-ax5-fixed-dark | 17, AX5 | **Fixed** mark alignment under pinned tabs |
| 17-companies-follow-ax5-fixed-dark | 17, AX5 | **Fixed** follow circle |
| 18-welcome-ax5-narrow-17e | 17e, AX5 | **Fixed** primary button shape; onboarding inset issue for root |
| 19-saved-undo-ax5-dark | 17, AX5 | Undo bar after Remove |

## Not verified

- VoiceOver: not run.
- Physical device: not run.
- Interaction on the iPhone 17e: the simulator tool's access request for that device went unanswered, so only rendering was checked there.
- Re-captures after the `TextTabs` scroll-into-view, Saved date wrap and swipe tint fixes: these were built but not re-captured. The final build passed, but those three were not viewed after the change.
- Missing-route recovery at runtime.
- Light mode at AX5: only dark was captured at AX5.
- Export cancellation message (no API change was made).
- Undo restore, and the cause of the launch outliers (above).

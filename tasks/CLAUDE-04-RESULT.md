# CLAUDE-04 result: native motion and remaining UX defects

Executed November 18, 2026 on branch `claude/motion-polish-04` (base `94cca9d`). Not merged or published. No third-party SDK, animation asset, account, permission or payment was added. Store, persistence, models, API, samples, backend, contracts, scripts and project generation are unchanged. `OnboardingViews.swift` was edited under this task's explicit reassignment.

## Motion pass

The motion language is defined once in `DesignSystem.swift` as `Motion` plus `withMotion(...)`.

**Principle:** motion confirms a real state change and never decorates idle content. With **Reduce Motion** on:
- movement becomes a short cross-fade;
- the press-scale effect is off;
- symbol replacement becomes an opacity change.

| Interaction | Motion and feedback | Reduce Motion |
|---|---|---|
| Primary / secondary buttons | Press: 0.97 scale (0.16 s snappy) plus dim (primary) or surface wash (secondary) | Scale off; dim/wash kept |
| Rows (Today brief, Companies) | `RowPressStyle`: rounded surface wash behind the row while pressed. No scale, so text never shifts. | Same (no movement) |
| Follow / unfollow | State change animates; `checkmark`/`plus` symbol replaces in place; selection haptic; VoiceOver announcement ("Following NVIDIA" / "Stopped following …") | Symbol cross-fade |
| Save / unsave in reader | Bookmark symbol replace; success haptic on save, selection haptic on unsave; VoiceOver announcement ("Saved this version to this device") | Symbol cross-fade |
| Filter and section tabs | Underline glides between tabs (matched geometry); selected tab scrolls into view; selection haptic | Cross-fade |
| Disclosures: sample label, server notes, connection details, "What this covers", Show all facts / sources | Content slides from its header and fades (0.22 s); "What this covers" chevron rotates | Fade only |
| Today, from loading to content | Fades on a change of content *category* (setup / loading / failed / empty / items). Routine updates such as read state don't animate, so content doesn't jump. | Fade |
| Saved remove / Undo | Undo bar moves up from the bottom; Undo animates the row back; VoiceOver announcement "Restored to Saved" | Bar fades |
| Loading skeleton | **Removed the infinite pulse.** The skeleton is now static; the "Checking N companies…" line carries status. | n/a |

**Content left untouched:** no animated numbers, prices or figures, no delay before first value, no looping motion (`repeatForever` no longer appears in `App/`), and no change to the Sample and source labels.

**Double taps:** follow and save toggles go straight to idempotent store toggles, so a double tap ends in a consistent state. Undo is guarded in the store. The "Explore sample research" path is unchanged.

## Defects fixed

1. **AX5 onboarding on narrow width (iPhone 17e).** At accessibility sizes only the primary action stays pinned. The optional actions and the "Fictional examples…" note move into the scrolling content. The welcome text is readable above the button (screenshot 01); the actions appear when scrolled (02). The optional actions now wrap ("Choose / companies") instead of truncating to "Choose comp…".
2. **AX5 wordmark hyphenated as "Re-/search"**, a regression from the CLAUDE-03 scaled mark. The mark's growth is now capped, the word stays on one line, and its text size is capped at accessibility1. The accessibility label still reads "Research" (screenshot 09).
3. The static loading skeleton replaces the infinite pulse (see above).

## Re-verified on the simulator

The undo and missing-route flows ran on the iPhone 17e, at default text size; the tab, date and wordmark checks ran on the iPhone 17 at AX5.

| State | Result | Evidence |
|---|---|---|
| **Undo restoration** | **Verified.** Remove → wait 1.5 s for the bar to settle → Undo, with no screenshot in between. Disk trace: `22:09:59.339 saved=[]` then `22:10:01.143 saved=['NVDA']`. The restored row is on screen. | 05, 06, `undo-disk-trace.txt` |
| Undo, earlier attempt | One earlier run tapped Undo about 0.5 s after Remove, while the bar was still sliding in; the tap missed and the bar later auto-dismissed. This was a test-timing miss, not a store fault. Reported so nobody mistakes it for a pass. | trace only |
| **Missing-route recovery** | **Verified at runtime.** I opened an unsaved MSFT sample brief, then switched source to the unreachable connected server (`127.0.0.1:8787`), so Today's stack held a route that no longer resolves. It showed "This brief isn't here anymore" with **Go to Today** and **Companies**. Go to Today cleared the stack and showed the honest "Couldn't refresh Today" state with Try again / Open Saved (1). | 07, 08 |
| CLAUDE-03 late fix: swipe Remove in dark mode | Verified: red button with visible glyph | 04 |
| CLAUDE-03 late fix: Saved date wrap at AX5 | Verified in **light AX5**: "Published Nov 6, 2026" wraps within the screen width | 12 |
| CLAUDE-03 late fix: selected tab kept in view | Verified: with Updates selected at default size, switching to AX5 keeps Updates and its underline in view (the "Earnings" tab is cut off on the left) | 10, 11 |
| Tab restore after relaunch | **Not verifiable this way.** After `simctl terminate` and relaunch, Today came back on "All", meaning the scene-stored filter wasn't restored in that path. The view code was not changed for this. It may be the simulator not archiving scene state on a forced terminate; untested on a device. | — |
| Light at AX5 | Today, the tab row and Saved were captured in light at AX5 | 09–12 |

## Devices and build

- **Build:** Debug simulator build of this branch's working tree. All screenshots were taken on the final code, except that 01–08 predate the wordmark cap, which only affects the Today header.
- **iPhone 17e simulator** (iOS 27.0, 390 pt wide): onboarding at AX5, first read, Saved/Undo, missing route.
  - This time the simulator tool's access request for this device was granted, so taps ran there.
  - Fresh install: the app was uninstalled and reinstalled on the 17e at the start.
- **iPhone 17 simulator** (iOS 27.0): light AX5 Today/tabs/Saved. It kept its existing simulator test data and received the new build.
- Screenshots were bounded by a 20-second capture timeout. No stall recurred. The first capture after an input often returned the previous frame, so evidence frames were taken as a second capture.
- No real user data, server database, SEC/model API or paid service was touched. The connected-failure state used a loopback address with nothing listening.

## Checks (final working tree)

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; `project.pbxproj` unchanged |
| Generic iOS unsigned Debug and Release builds (BUILD-STATUS command) | BUILD SUCCEEDED, no App warnings |
| Simulator Debug builds (iPhone 17, iPhone 17e) | BUILD SUCCEEDED |
| `tests/native/native_fixture_check.swift` | PASS; 65 `ok` lines this run |
| `tests/native/data_controls_check.swift` | PASS: 43 injected checks |
| `python3 scripts/check_contracts.py` | 5 responses checked |
| `python3 -m unittest discover -s tests` | Ran 233 tests, OK |

## Screenshots (`tasks/CLAUDE-04-screenshots/`)

| File | Shows |
|---|---|
| 01-welcome-ax5-narrow-17e-dark | Fixed onboarding: content visible, only the primary action pinned |
| 02-welcome-ax5-narrow-17e-scrolled-actions | Optional actions wrapped and the note, in the scrolling content |
| 03-first-read-ax5-narrow-17e | One-tap first read at AX5 on the narrow phone |
| 04-saved-swipe-remove-visible-dark-17e | Swipe Remove visible in dark mode |
| 05-saved-undo-bar-17e | Undo bar after Remove |
| 06-saved-after-undo-restored-17e | Row restored by Undo |
| 07-missing-route-recovery-17e | Missing-route screen reached at runtime |
| 08-missing-route-go-to-today-17e | After Go to Today: honest failure state with recovery actions |
| 09-today-ax5-light-wordmark | Light AX5 Today with the fixed wordmark |
| 10-tab-updates-selected-ax5-light | Updates selected at AX5: underline and filtered content |
| 11-tab-kept-in-view-after-ax5-switch-light | Selected tab stays in view after the switch to AX5 |
| 12-saved-date-wraps-ax5-light | Saved date wraps at light AX5 |
| undo-disk-trace.txt | Saved-state disk trace during Remove → Undo |

## Not verified

- **Motion itself:** static screenshots can't show animation curves or haptics. Haptics don't play on the simulator. Motion behavior is checked by code and build only.
- **Reduce Motion at runtime:** the `simctl` tooling has no switch for it. Its code paths compile but were not observed.
- **VoiceOver:** the announcements and the Undo timer exemption under VoiceOver are code paths only.
- **Physical device:** none.
- **Filter restore after a real relaunch:** see the table above.
- **Company and reader page transitions:** these use standard `NavigationStack` pushes. No custom zoom or matched-geometry transition between screens was added, which keeps native back-swipe behavior.

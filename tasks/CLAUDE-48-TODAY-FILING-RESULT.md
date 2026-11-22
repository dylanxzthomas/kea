# CLAUDE-48 result: latest automatic SEC filing on Today

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-today-filing-48` from `10482be`. Implementation commit `ce06e0a`. No paid calls, credentials, model calls, quote or news feeds, private runtime or physical iPhone.

## What it does

When the private desk is connected, Today shows one card, "Latest SEC filing", above the Private desk entry. It is the same filing Updates features (`OwnerFilingWatch.lead`): the newest ready brief, or a more recent filing whose reported figure verified.

- **Company and kind:** "NVIDIA earnings release", "Anthropic prospectus", "TSMC monthly revenue". The company comes from the authenticated registry.
- **Reported change, only when verified:** the comparable-quarter revenue change (`sec-earnings-revenue-v1`) or TSMC's monthly change (`sec-tsm-monthly-revenue-v1`), with its period. Nothing is shown when no figure verified. A brief's own AI-calculated comparison is not used here.
- **Exact brief title, only if already readable on this device:** a private save of that exact version, or that version open in the desk. Today never requests a brief for its title. When used, the card adds "Title from your private AI brief · review not verified" and keeps the filing kind in the detail line.
- **Original date and source:** ticker, form, and the SEC publication time as filed, plus "Kea brief ready" or "Kea brief in progress".
- **One tap:** the card opens the Updates tab at its root, where the same filing leads with its brief and original SEC link. Today's stack and Saved are not touched.

## When it shows, and when it reads

- It renders only a receipt read and validated in the **current connected session**. The check happens at render time, so a disconnected or replaced session shows nothing.
- Disconnected, first-run, sample-only and no-result Today are unchanged: no card, no placeholder, no error row.
- One read per session while Today is unchanged. A return to Today reads again only after 120 seconds. Pull to refresh reads immediately. There is no timer.
- If a later read fails, the same session's filing stays, marked "Couldn't refresh. Read h:mm." A failed connection shows nothing.
- The read is not tied to the view's task, so leaving Today mid-read does not drop a valid result. The result is discarded if the session ended or changed meanwhile.

## Files

| File | Change |
|---|---|
| `App/TodayViews.swift` | `TodayFiling` and `TodayFilingReadPolicy` (pure, in a `FOUNDATION TODAY FILING` block), `TodayFilingModel`, the zero-size reader, the section and the card. Pull to refresh also re-reads the monitor. |
| `App/AutomatedFilingUpdates.swift` | The filing-kind wording moved, unchanged, into `OwnerFilingWatch.Item.filingTitle` so Today and Updates name a filing the same way. |
| `tests/native/check_today_filing.py`, `today_filing_check.swift` | New off-device check. |

No new App file, so the project file is unchanged. No backend, API, store or navigation-destination change.

## Checks

**Off-device (authored values only):** `python3 tests/native/check_today_filing.py`: 29 passed. It covers selection matching Updates, exact amounts and period, original date and SEC source kept, unverified figures never shown, registry mismatch, session binding and read spacing. Neighbouring checks still pass: Updates lead 11, Updates reconnect 9, reported revenue watch 47. It is not registered in a CI file; the sibling checks aren't either.

**Builds from the committed code:** Debug simulator and unsigned Release `generic/platform=iOS` both succeeded. The Release binary contains none of the harness strings.

**Real taps.** The simulator-control tool was not granted, so I used Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27). The harness is a temporary copy outside the repository: a UI-test target, plus `OwnerResearchLoaders` injected at launch with authored, invented filing-monitor receipts. Each run starts from a fresh install. The app talked to no server. Connecting and disconnecting went through the real Private desk connection sheet.

| Flow, by taps | Dark, default text | Light, largest text (AX5), Reduce Motion |
|---|---|---|
| First run: Welcome → Browse companies → Today has no card; Updates still offers Connect; no monitor read | Passed | Not run |
| Connect → card shows "NVIDIA earnings release, +74.5%, quarter ended…, NVDA · Form 8-K · Filed…"; one read; idle and tab switches do not read again; pull reads once more; with a company pushed in Updates, the card still lands on the Updates root with the same filing; Today unchanged on return | Passed | Passed |
| Ready brief not yet read on this device → "Anthropic prospectus", "Kea brief ready", no figure, no title claim | Passed | Not run |
| TSMC monthly revenue lead | Passed | Not run |
| No result: empty receipt, notices only, desk without the monitor → no card, one read each, Today's entries remain | Passed | Not run |
| Session change: disconnect removes the card with no further read; a new session shows only its own filing | Passed | Not run |
| Connection loss: a failed re-read keeps the filing, marked; a failed connection shows no card and no read | Passed | Passed |
| Card reachable, at least 44 pt, within the screen width, tappable → Updates | Passed | Passed on the fourth attempt, see below |
| Brief title appears only after opening and saving that exact brief; the private save is still in Saved afterwards | Passed | Passed |
| Sample mode on: no card until connected; the card sits above "Sample data · fictional" and carries no sample wording; gone again after disconnect | Passed | Not run |

I looked at the screenshots for each row. At AX5 every line of the card wraps in full with nothing clipped.

## Things to know

1. **Largest-text test, three failed attempts.** Each time the script's tap on Connect in the connection sheet did not register: the desk stayed "not connected" and no connection was logged, so the card was never the thing under test. It passed once the script paused 0.6 s before tapping. I did not establish whether a person could hit the same thing by tapping Connect immediately after scrolling that sheet at AX5. The sheet is not part of this change.
2. **Appearance on my simulator.** A fresh install came up Light until the harness passed the appearance explicitly. I believe that is a preference left on this reused simulator from earlier Light testing. Not confirmed.
3. **Test runner.** `xcodebuild` sat for many minutes after the last test finished, so the runner script stops its own process once the suite reports. The disk had about 120 MB free at one point; I deleted my own scratch builds and result bundles. Screenshots are kept in my scratchpad, not in the repository.

## Not verified

- The real private runtime. The task excluded it; real receipts are exercised only through the store's existing validation and the shared lead rule.
- The 120-second re-read after returning to Today or to the foreground, by taps. The spacing rule is covered off-device; by taps I confirmed no re-read over about 15 seconds of tab switches, and the pull.
- The card's fade on arrival, frame by frame. In the connect path it arrives under the desk cover.
- VoiceOver speech. The label, hint and button role were checked through the accessibility hierarchy.
- iPad, and the physical iPhone.

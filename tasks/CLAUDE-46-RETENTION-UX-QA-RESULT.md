# CLAUDE-46 result: reopen, offline and accessibility QA with real taps

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-retention-qa-46` from `7c16b61`. No paid calls, operator credentials, staged brief content or physical device.

## How the interactions were driven

The simulator-control tool was never granted access, so I used **Xcode UI testing**, model-free, on the Claude-owned simulator "Claude38 Kea Combined" (iPhone 17, iOS 27).
- **The harness is outside the project:** a temporary copy of this worktree in my scratchpad. Its project generator was patched to add a `KeaUITests` UI-testing target, and a test file taps the real Debug app.
- **The shipping project, generator and scheme are unchanged.**
- Each run starts from a fresh install with no connection, so the private paths are exercised in their disconnected state. The app talked to no server.

## Interactions verified (actual taps)

| Flow | Result |
|---|---|
| Welcome → **Browse companies** → Companies list → NVDA Overview (sourced About) → **Financials** tab → **Switch company** → TSM, still on Financials → Back → Companies list | Passed |
| Terminate and relaunch → lands in the app (tab bar), not Welcome | Passed. It reopens on Today; iOS discards SwiftUI scene state after a force-quit, which is expected. |
| Today without a feed → **Browse companies** → Companies list | Passed |
| Companies → NVDA, then Today → **Settings** (opens from the trailing edge) → **Back** → Today; Companies still on its NVDA route | First run **failed** (finding 1), passed after the fix |
| Updates disconnected → **Connect** opens the verified connection sheet → swipe down → Updates; **Open Private desk** → desk → **Close** → Updates | Passed. The first-time copy was misleading (finding 3); fixed. |
| Saved → **Private research** → "No private versions are saved on this device." | Passed |
| Largest accessibility text (AX5): Today Browse companies, Updates Connect and Companies → NVDA, all reachable with scrolling and tappable | Passed |
| Today → **Settings** → scroll to Coverage and Not in this build (current copy) → **Back** | Passed after fix 4 |

## Findings and fixes

1. **Settings' back control was named differently from what it shows** (`App/SettingsViews.swift`).
   - It displayed "Back" but its accessible name was "Close Settings". Voice Control ("Tap Back") and UI automation couldn't find it by its visible word, and its accessible name didn't contain the visible label.
   - Now it's labeled "Back", with the hint "Closes Settings and returns to where you were" and input labels "Back" and "Close Settings". Its look and behavior are unchanged.
2. **Today's empty-state primary button had an 18 pt tap target** (`App/TodayViews.swift`, `TodayEmptyState`).
   - The padded, filled 44 pt capsule was applied outside the `Button`, so only the text was tappable. The UI hierarchy showed "Browse companies" at 134×18 pt.
   - The capsule is now the button's label, with a matching content shape. The same component also serves "Choose companies" and the other empty states.
3. **Disconnected Updates said "Reconnect" to someone who had never connected** (`App/UpdatesViews.swift`).
   - Now it says "Connect your private desk to see filing updates and Kea briefs." when nothing is remembered. "Reconnect…" is kept for a remembered connection, and the failure copy is unchanged.

4. **Settings coverage copy was outdated** (`App/SettingsViews.swift`, from the note added to the task).
   - **Before:** it called full financials and company overviews fictional, and listed "Alerts and background monitoring" as missing.
   - **Coverage now says:**
     - Company pages show reported SEC figures in Financials, each linked to its original filing, and sourced issuer profiles in About. Only sample mode's figures and overviews are fictional.
     - The private desk's server checks supported companies' SEC filings automatically and can prepare briefs for new ones. Updates shows what it found and when it last checked.
   - **"Not in this build" now lists:** Phone alerts and news; Current quotes without a connected market feed; Ratings and estimates; Trading or brokerage connections.
   - The sample-mode coverage line on company pages, which is still accurate, is unchanged.

Nothing else was changed. Labels for sources and times, navigation stacks, credential handling and the permission and exact-version rules are untouched.

## Checks

- **UI tests (harness):**
  - First run: 6 of 7 passed (Settings Back failed).
  - Rerun on a fresh install after fixes 1–3: **7 of 7 passed**. That run also asserted the Today button's tap target is at least 44 pt, the visible-name Back, and the "Connect" first-time copy.
  - Final run on a fresh install, all four fixes, plus a test that scrolls Settings and asserts the new coverage and "Not in this build" text and the absence of the old copy: **8 of 8 passed**.
- **Native checks:** `check_settings_panel_lifecycle` passed; `check_updates_reconnect`: 9 passed.
- **Builds:** Debug simulator and unsigned Release `generic/platform=iOS`: both succeeded.

## Not verified

- Connected flows: these need the private connection. Codex verified connected taps separately.
- VoiceOver speech itself; the labels were checked through the accessibility hierarchy.
- Reduce Motion.
- The physical iPhone.

# CLAUDE-42 result: the first useful company fact sits higher on iPhone

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-company-hierarchy-42` from `a99279a`. No backend, Updates or shared-script edits. No credential files, paid calls or physical iPhone.

## Changes

**`App/CompanyViews.swift`**
- **Heading.** The heading uses `ResearchCompany.displayName`, a short recognizable name.
  - TSM shows "TSMC"; "Anthropic, PBC" shows "Anthropic"; common corporate suffixes are dropped.
  - Alphabet Class A and Class C stay distinct, and the name is never empty.
  - The full legal name is in the heading's VoiceOver label ("Taiwan Semiconductor Manufacturing Company Limited, ticker TSM") and in a new "Registered name" line in About, shown only when it differs.
  - The repeated ticker line under the name is gone; the navigation title already shows the ticker.
- **Follow.** It sits beside the name when it fits, as the existing 44 pt capsule. Otherwise it goes under the name, and always under it at accessibility sizes. The sample label is unchanged.
- **Overview order.**
  1. The connected verified report (`CompanyLatestReportSection`) when there is one; it renders nothing otherwise.
  2. The compact market state.
  3. About.
  4. Kea research.
  5. Latest.
- **Switcher.** Company switcher options use the short name.

**`App/CompanyMarketViews.swift`.** The market state's next action ("Reported financials") is now a compact link (footnote, focus color, 44 pt row) instead of a tall outlined button. The Try-again button on failure is unchanged.

**`App/OwnerWorkspaceViews.swift`, `App/OwnerWorkspace.swift`.** The private workspace company heading and its switcher use the same short-name rule. The heading's VoiceOver label carries the legal name and ticker. Route state, saves and connected gating are untouched.

**Rule check.** `displayName` lives in a marked Foundation block (`BEGIN/END FOUNDATION COMPANY DISPLAY NAME`), checked by `tests/native/check_company_display_name.py`.

## Checks actually run

- `check_company_display_name.py`: **8 passed**.
- Existing checks passed: `check_company_market`, `check_company_latest_report`, `check_owner_saved_open`, `check_updates_reconnect`, `check_settings_panel_lifecycle`, and the full private-owner suite (`scripts/check_owner_native.py`).
- Debug simulator build and unsigned Release `generic/platform=iOS` build: both succeeded.
- **Screenshots (headless).**
  - Simulator gestures are still blocked; access to the Claude-owned simulator was never granted.
  - To capture real company screens I built a **temporary QA copy outside the shipping project**: an rsync of this worktree into my scratchpad, plus a launch argument that opens a company page. I installed it on Claude38, took `simctl io` screenshots, and deleted the copy afterwards.
  - Not connected, Dark, default text:
    - **TSM:** "TSMC" with Follow on one line, then the tabs, a two-line market state with the compact link, and the sourced About summary and facts. All of that is in the first viewport, with "Registered name: Taiwan Semiconductor Manufacturing Company Limited" in About.
    - **ANT:** the same, with "Anthropic" and the registered name "Anthropic, PBC".
    - **GOOG:** "Alphabet Class C" (share class kept). Follow falls back under the name because the name plus Follow is wider than the row. About shows the share-class fact. There is no registered-name line, because the names match.
  - **TSM at AX5:** the name, a 44 pt Follow capsule and the tabs fit before the market state; nothing is clipped. About starts below the first screen, which is expected at that size.

## Not verified

- **Gestures:** Follow taps, switching companies with Overview or Financials kept, About links.
- **Connected verified report at the top:** it needs the private connection. Its code path is the integrated section, now placed first.
- VoiceOver listening.

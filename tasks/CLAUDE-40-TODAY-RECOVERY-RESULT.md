# CLAUDE-40 result: real companies reachable from Today

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-real-company-first-look-39`, after the integrated Browse companies commit `5a9dcad`. No synthetic gallery and no paid calls.

## Changes

- **`App/TodayViews.swift`.** On Today with followed companies but no feed configured (`store.mode == nil`), the empty state is now:
  - title "Browse your companies", with the `list.bullet` symbol;
  - message: "Company profiles and original SEC filings are ready now. For research briefs, …", ending "open the Private desk above or choose a research source" when the desk entry is shown on Today, or just "choose a research source" when it isn't.
  - **Browse companies** as the primary action: it clears the Companies stack and opens the normal Companies tab, the same route as Welcome.
  - **Choose a research source** kept as the secondary action; it opens Settings as before.
  - The existing empty-state layout stacks both actions at accessibility sizes.
- **Unchanged.**
  - The Private desk entry and its Continue/saved rows above.
  - "Pick a few companies" (nothing followed) and the "Optional feed" variant when the desk entry is shown. Both already route to the Companies tab.
  - The sample and live-feed states.
- **`App/OnboardingViews.swift`.** Welcome's Browse companies icon is now `list.bullet` instead of `building.2`, per Dylan's feedback against building imagery. No building symbols remain in `App/`.

## Checks actually run

- **Builds:** Debug simulator and unsigned Release `generic/platform=iOS`: both succeeded.
- **Existing checks:**
  - `tests/native/check_settings_panel_lifecycle.py`: passed (Settings presentation and return, used by Choose a research source).
  - `data_controls_check`: 43 passed (store reset and local state).
- **On screen:** headless `simctl io` screenshots on the Claude-owned "Claude38 Kea Combined" simulator, Dark appearance.
  - Welcome: Browse companies shows the list icon under Open private desk.
  - Today, default text: the Private desk card, then "Browse your companies" with the list symbol, Browse companies (primary) and Choose a research source (secondary), side by side or stacked to fit.
  - Today, AX5: the page wraps with nothing clipped. The empty state starts below the first screen, after the Private desk card. Its stacked buttons weren't seen, because I can't scroll without tap access. The Companies tab in the tab bar stays one tap away.
  - To reach Today on a fresh install I used the documented `owner.finishOnboardingAtNextStart` simulator preference, and deleted it afterwards.

## Not verified

- **Gestures:** no taps on Browse companies or Choose a research source. Simulator tool access to Claude38 has not been granted.
- VoiceOver listening.

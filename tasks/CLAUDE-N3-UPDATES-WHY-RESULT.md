# CLAUDE-N3 result: Say why each update appears, and pair figures with their change

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-updates-why-n3`, from `c2feee9` (CLAUDE-N2). Not pushed. Presentation only.

Changed:
- **`App/UpdatesViews.swift`:** the `UpdatesWhy` Foundation block, the reason line and change pill on "What changed" cards, and the scopes passed by callers.
- **`App/AutomatedFilingUpdates.swift`:** passes its archive scope through (`archiveScope`).
- **New check:** `tests/native/check_updates_why.py` with `updates_why_check.swift` (11 cases).
- This note and `tasks/CLAUDE-N3-screens/`.

## What changed

- **Each "What changed" card says why it's there** (Robinhood B9), after the filing date. The reason comes only from the scope that produced the card:
  - signed out: "You follow NVDA" for followed companies;
  - "You follow MU on Nasdaq" for an exact listing followed on this iPhone or through the connected service;
  - connected, a watchlist scope: "On your watchlist";
  - connected, all monitored: "On your private desk".
- **No reason is invented.** Another share class of the same issuer doesn't count as the followed listing.
- **Change pill:** a year-over-year line now shows Kea's change pill with "year over year", as on Today and in the 118/119 readouts. Per-share and other changes stay as text, and the spoken label is the original sentence.

## What ran

- **Checks:**
  - iPhone source typecheck: zero errors;
  - `check_updates_why.py`: 11 passed;
  - `check_updates_upcoming.py`, `check_updates_reconnect.py` (9) and `check_filing_hero.py`: passed.
- **Simulator UI test (own "Fable13 iPhone 17"): passed.**
  - **Signed out**, following NVDA, AAPL, TSM, GOOG, MSFT and PLTR, plus MU as an exact listing: "Filed Nov 17, 2026 · You follow NVDA", "… · You follow TSM", "… · You follow MU on Nasdaq", "… · You follow AAPL", "… · You follow GOOG". Four change pills.
  - **Connected** (authored listing-watch receipt with PLTR and NVDA): "On your watchlist" for watchlist companies; "You follow NVDA on Nasdaq", "You follow MU on Nasdaq" and "You follow PLTR on Nasdaq" for followed listings.
- **Not run:** a portfolio "You hold" reason. Holdings scope is root's, and this card has no holdings input. Also not run: VoiceOver and a physical iPhone.

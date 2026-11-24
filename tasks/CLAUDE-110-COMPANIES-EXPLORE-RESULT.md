# CLAUDE-110 result: Companies Explore cards and today's moves

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-companies-explore-110`, from 109 (`2549f32`). Not pushed. Claude started this under the user's instruction to lead native UI/UX and keep building. It needs root's review because `CompaniesView` and `CompanyRow` sit at the top of `CompanyViews.swift`, the file root is also changing for Company Overview. The company hub below them is untouched.

## Reference decisions

- The Robinhood Search/Discover screen (Set B1 and the "Now" tab) opens with shortcut cards and chip rails.
- Its lists (A2, A8) put a filled change pill on each row.
- The Cosmos board's small bento tiles shape the cards.

Kea keeps its own colors (ultramarine gains, caution losses) and adds no market data it doesn't have.

## What changed

- **Explore cards.** "Stock screener", "Screen and compare stocks" and "Portfolio" were three stacked full-width buttons (`00-before-companies.png`). They are now one horizontal rail of `KeaGlanceCard`s with a short description each: "Rank by reported growth and margins", "Reported figures side by side", "Holdings and value". They have the same routes and accessibility identifiers as before.
- **Shared components** (`App/KeaComponents.swift`): `KeaGlanceCard` and `KeaGlanceRail`, with equal-height cards, one icon slot and a rail that bleeds past the edge to show it scrolls. Today's glance strip from 109 now uses them.
- **Today's moves on followed rows.**
  - With the private desk connected and the app active, `CompaniesView` makes **one** `readMarketQuotes` read per visit for the followed companies. There's no polling. The read is keyed by session and symbols, and a stale reply is dropped.
  - Pills appear only for quotes from the newest Eastern market day (`WatchlistHeatmap.map`, the same rule as Today). A company with no same-day price shows no pill.
  - Each row's spoken label adds the move: "…, following, up 2.35% since previous close".
  - Unconnected, sample and search-only states are unchanged.
- **`CompanyRow(company:move:)`:** `move` defaults to nil, so other callers are unaffected (there are none today).

## What ran

- **iPhone source typecheck:** zero errors or warnings, including after the final icon-slot change.
- **`check_watchlist_heatmap.py` and `check_today_filing.py`: passed.**
- **Simulator UI-test taps: passed.** These ran in a scratch copy with a temporary `KeaUITests` target, on my own "Fable13 iPhone 17", with the authored quotes TSM +4.80, NVDA +2.35, GOOG +0.45, AAPL −1.20, and ANT unpriced.
  - **Connected, quotes:** all three cards present. Pills on NVDA, TSM, GOOG and AAPL with the spoken labels above, none on ANT.
  - **Round trips:** Stock screener opened ("Stock screener") and Back returned. The NVDA row opened the company. Today's rail still shows Portfolio and Upcoming.
  - **No quotes:** no pills, cards present.
  - **Also checked:** light appearance and Accessibility Large.
  - **Not re-run:** the last change, a fixed 22 pt icon slot for baseline alignment, was checked by typecheck only.
- **Not run:** a live quote provider, VoiceOver, a physical iPhone and a Release build.

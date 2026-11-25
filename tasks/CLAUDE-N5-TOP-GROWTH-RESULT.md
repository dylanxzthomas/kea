# CLAUDE-N5 result: "Top growth" on Today's glance strip

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-top-growth-n5`, from `4bd690a` (CLAUDE-N4). Not pushed. Presentation only.

## Reference

Robinhood A1: home pairs the value with small glance cards such as "Top mover". Kea uses verified filed figures, not prices, for its version.

## Changed

- **`App/TodayViews.swift`:**
  - `FollowedRows.topGrowth`: the followed company with the largest verified year-over-year change, only when at least two have one;
  - a "Top growth" `KeaGlanceCard` first in Today's strip (signed out and not in sample mode), e.g. "NVDA +103.2% revenue YoY". It opens that company and has a full spoken label.
- **`tests/native/followed_rows_check.swift`:** 3 new cases, 15 in total, covering the largest change, a single figure not counted as a ranking, and no card without a verified change.

## What ran

- **Checks:** iPhone source typecheck: zero errors. `check_followed_rows.py`: 15 passed.
- **Simulator (own "Fable13 iPhone 17", signed out, included data):** the card reads "Top growth among followed companies: NVIDIA, +103.2% revenue year over year", and tapping it opened NVDA (`n5-today`, `n5-opened`).
- **Not shown on the connected private watchlist:** its figures load asynchronously, row by row. Adding it there is a follow-up.

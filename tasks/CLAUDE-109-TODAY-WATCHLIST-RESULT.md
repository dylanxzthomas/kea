# CLAUDE-109 result: Today watchlist design

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-today-watchlist-design-109`, from `84fb1d7` (full Geist typography). Not pushed. No provider configuration, paid call, publication or device install.

Changed: `App/TodayViews.swift` and `App/UpdatesViews.swift` (section memory only), plus a new `App/WatchlistHeatmap.swift`, new checks, screenshots and this note. Not changed: `PrivateWatchlistViews.swift` (sorting, Edit and saved order kept as they were), models, stores, backend and Portfolio views. `TodayFilingCard` keeps Portfolio's existing behavior.

## Reference decisions

Robinhood Set A (home), from the user's screenshots; personal amounts not reproduced:
- **A1:** value hero, then small glance cards ("Top mover", "Earnings").
- **A2:** holdings rows with a filled change pill.
- **A10 and the Set B "Now" sectors:** equal-weight heatmap tiles.

Cosmos [finance-app board](https://www.cosmos.so/dylanszeto/finance-app): one fluid ultramarine-to-cyan field, one large Light figure, mono labels, bento tiles.

Kea keeps its own color system: brand ultramarine for gains and the existing caution color for losses. It never uses green or red, and invents no data.

## What changed on Today

Before: the lead filing sat on a flat card with a small figure, Portfolio and Watchlist digest were stacked full-width pills, the market section disappeared without a feed, and watchlist rows had no visible change marker (`00-before-today.png`).

1. **Lead disclosure as the hero.** `TodayFilingCard(hero: true)`:
   - the brand `keaFluidField()`, a mono kicker ("WATCHLIST FILING · NVDA") and the headline;
   - one Geist Light focal figure (`@ScaledMetric` 52) with what it measures and the period;
   - the original filing identity ("NVDA · Form 8-K · Filed …") and an explicit review line: "Reported in the SEC filing · no AI interpretation", or the AI-brief line when a brief title is shown.

   It still opens the exact filing in Updates, keeps one combined accessibility label, and keeps the stale-read notice. The other filings stay compact rows.
2. **Glance strip** (`TodayGlanceStrip`) replaces the two stacked pills, with compact cards for Portfolio, Watchlist digest (when the watchlist applies) and **Upcoming reports**. The last is new: it opens Updates directly on Upcoming, via the same `@AppStorage` key that Updates now uses for its tab.
3. **Market moves as tiles or a list.** A remembered pill toggle (`WatchlistLayoutToggle`). Tiles (`WatchlistHeatmapGrid`):
   - every watchlist member priced on the newest Eastern market day, the same rule as the ranked list (`WatchlistMarketRanking.marketDay`);
   - largest gain first; equal sizes, because Kea has no market-cap source;
   - color intensity full at ±5%;
   - members not priced that day are named in the legend, never shown as flat;
   - each tile's spoken label reads like "TSMC, TSM, up 4.80% since previous close".

   The list keeps the top-4 movers, now with the same change pill. With no quotes, the section stays hidden as before. Sample mode keeps its "Sample market moves" title.
4. **Watchlist rows (A2).** Name, Geist Mono ticker and "Revenue · Quarter ended …" on the left; the filed amount and a filled **"+62.5% YoY"** pill on the right. "YoY" keeps it from reading as a day move. At accessibility sizes the row stacks and drops the chevron. The SEC filing link, row identity and ranking preference are unchanged.
5. **Typography fix.** The leftover system `.subheadline.weight(.semibold)` inside a ternary now uses `.kea(...)`. It's in `TodayFilingCard`; Portfolio's similar ternary is left for root.

## What ran

- **`tests/native/check_watchlist_heatmap.py`: passed.** It covers same-day scope, the previous market day and no-price cases named as unpriced, a stray symbol excluded, ordering and ties, direction, intensity floor and full scale, percent text, spoken labels and the legend. It caught a real bug, a spoken "up +2.35%", which I fixed in the code.
- **Passed:** `check_today_filing`, `check_updates_upcoming`, `check_updates_reconnect`, `check_earnings_calendar`, `check_calendar_results`, `check_linked_calendar_scope`, `check_linked_dividends` and `check_portfolio_changes`.
- **iPhone source typecheck:** zero errors or warnings.
- **Simulator UI-test taps: passed.** These ran in a scratch copy with a temporary `KeaUITests` target, on my own "Fable13 iPhone 17". Authored receipts: the NVDA Q3 release and the AAPL 10-K. Authored quotes: TSM +4.80, NVDA +2.35, GOOG +0.45, AAPL −1.20; ANT unpriced.
  - **Connected, quotes:** hero, three glance cards, tiles in order with ANT named, list toggle with pills, NVDA row "Revenue · Quarter ended Oct 26, 2026, USD 57.01B, +62.5% year over year".
  - **Round trips:** NVDA row → company Overview → Back to Today. Lead → "Filing update" in Updates. Upcoming card → the Upcoming section.
  - **Unavailable data (no quote feed):** the lead and filings still show, and the market section and toggle are hidden.
  - **Also checked:** light appearance, and Accessibility Large reflowing tiles to two columns with stacked rows.
- **Not run:** a live desk or quote provider, VoiceOver, a physical iPhone and a Release build. Portfolio's own use of `TodayFilingCard` was not re-checked in the simulator; it takes the default, non-hero path, unchanged.

## For root

- **`KeaChangePill` and `WatchlistLayoutToggle`** are reusable. Portfolio's holdings rows could adopt the same pill.
- **Sparklines (A2) need per-symbol chart points.** The quote batch deliberately carries none, so adding them would mean one chart read per row. That's a provider-cost decision for root.

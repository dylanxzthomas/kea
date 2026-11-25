# CLAUDE-117 result: Keep followed companies reachable without a quote or report

Actual Claude Opus 5.5, November 25, 2026, included allowance only. Branch `claude/kea-watchlist-continuity-117`, from `c14bbeb`. Not pushed. No paid call, provider, signing or install on a device.

Changed: `App/TodayViews.swift`, plus the new `tests/native/check_followed_rows.py` and `followed_rows_check.swift`, this note and `tasks/CLAUDE-117-screens/`. `PrivateWatchlistViews.swift` did not need a change. No authored fixture is in the app; the simulator fixtures lived only in a scratch copy.

## Observed first (base code, own simulator "Fable13 iPhone 17")

Today was signed out, with the research store in live mode and an empty feed. The device followed NVDA, PLTR, GOOG and GOOGL, and had exact listings for NVDA (Nasdaq) and MU (Nasdaq). PLTR stands in for a company a live directory returns without included SEC history.

- **Followed companies** listed NVDA, GOOG and GOOGL. **PLTR was followed but had no row anywhere** (`00-before-followed-more.png`).
- The cause: rows were built only for followed companies with a qualifying included figure (a `compactMap`). The "Followed stocks" section then deduplicated against that shortened list.
- With the seven curated companies NVDA, ANT, TSM, COST, GOOG, GOOGL and AVGO followed, every row appeared, because all of them have included figures. The gap affects directory companies beyond the included histories.

## What changed

- **Every followed directory company keeps its row** (`FollowedRows.companies`). The included fiscal figure, its period label, the YoY pill and the "SEC filing" link show wherever a figure qualifies. Without one, the row reads "No included filed figure · research and filings" and still opens the company's research. "Included SEC figures" is shown when at least one row has a figure.
- **One merge rule for both follow sources** (`FollowedRows.extraListings`). An exact listing followed on the device or through the connected service is dropped when the same issuer and ticker already appears under Followed companies, so a stock in both shows once. Another share class of the same issuer (GOOG and GOOGL) keeps its own row.
- **Unfollow from Today.** Each followed-company row has a menu with "Unfollow …", matching the existing "Remove from watchlist" on exact listings. It uses the existing `toggleCompany`.
- **Unchanged:**
  - device follows, the private monitoring path (`TodayRevenueRow`) and sample mode;
  - routes: `.company(symbol)` for directory companies and `.secListing(listing)` for exact listings;
  - the row and typography components;
  - the shared `WatchlistRevenueRow` text for a connected row that hasn't loaded yet, which is still "Revenue unavailable". The new wording is only for the included rows.

## What ran

- **iPhone source typecheck:** zero errors. One existing warning in `PortfolioPositions.swift` is not from this branch.
- **New `check_followed_rows.py`: 7 checks passed.** It covers:
  - followed companies kept in directory order, with an unknown ticker skipped;
  - a row kept regardless of figures;
  - GOOG and GOOGL kept separate;
  - a repeated directory entry listed once;
  - NVDA followed both ways shown once, with GOOGL beside GOOG and MU once.
- **Passed:** `watchlist_research_sort` and `private_watchlist` (follow persistence, class aliases, exact issuer binding, independent sample and public following, compiled with their sources), plus `check_today_filing` and `check_watchlist_heatmap`.
- **Simulator UI-test taps: all 4 passed.** These ran on the change, after a fresh install and in a scratch copy.
  1. **Signed out, paths:** Today → Followed companies (NVDA, GOOG, GOOGL, PLTR) → tap NVDA (opens "NVDA", Back reads "Today") → back with 4 rows → tap PLTR (opens "PLTR") → back with the same 4 rows → PLTR's menu → "Unfollow PLTR" → 3 rows → relaunch → PLTR is still gone. MU stays under Followed stocks; the NVDA exact listing does not appear twice.
  2. **Connected exact listing:** a private desk connected to an authored listing-watch receipt (the contract-example shape from `sec_listing_watch_check.swift`). PLTR appears under Followed stocks and opens "PLTR", and returning keeps it. The NVDA listing is not duplicated.
  3. **Sample regression:** sample mode shows no included Followed companies section and keeps its "Sample data" label.
  4. **Light mode.**
- **Not run:** a live research directory, VoiceOver, a physical iPhone and a Release build.

## For root (Codex)

- **"(as reported)" figures:** `WatchlistRevenue.displayAmount` shows "115,844 million (as reported)" for NVDA's included earnings release, because that figure carries no currency. It isn't as scannable as "USD 127.58B" on the other rows. The function is in `CompanyLatestReport.swift`, outside this task.

## Screens (`tasks/CLAUDE-117-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | PLTR missing on the base |
| `01`, `02` | Followed companies with the PLTR row |
| `03`–`05` | Opening NVDA and PLTR |
| `06`, `07` | After unfollow, and after relaunch |
| `08`, `09` | Connected, PLTR opened |
| `10` | Sample mode |
| `11` | Light mode |

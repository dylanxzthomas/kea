# CLAUDE-N2 result: Followed companies as a sortable table

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-watchlist-table-n2`, from `a5b80c7` (CLAUDE-N1). Not pushed. Presentation only.

Changed: `App/TodayViews.swift` and `tests/native/followed_rows_check.swift` (5 new cases, 12 in total), plus this note and `tasks/CLAUDE-N2-screens/`.

## What changed

Signed-out Today › Followed companies has a Rows / Table switch beside its title (Robinhood A9). It is remembered on the device (`kea.today.followed.layout`), and Rows remains the default.

- **Table columns:**
  - **Company:** the ticker in Kea's data type with the name, and the filed period under it ("Qtr ended Oct 25, 2026", "FY ended Sep 26, 2026");
  - **Revenue:** the same readable amount as the rows;
  - **YoY:** the existing change pill.
- **Missing figures:** a company with no included figure shows "No included figure" with dashes, and still opens its research.
- **Sort menu**, available in Table (`kea.today.followed.sort`): Followed order, Company A–Z, Latest period, Year-over-year change. Rows without the sorted value go last, in followed order. Revenue is not a sort, because followed companies report in different currencies (USD and TWD).
- **Accessibility:** each row is one element whose label gives the name, ticker, period, revenue and change. At accessibility sizes Today always uses the full rows.
- **Unchanged:**
  - the row layout, the unfollow menu, the company routes and Followed stocks;
  - data selection (`FollowedRows.companies`).

## What ran

- **iPhone source typecheck:** zero errors.
- **`check_followed_rows.py`: 12 passed.** The new cases cover followed order unchanged, A–Z by name, highest change first with no-change rows last, latest period first with ties in followed order, and revenue never offered as a sort.
- **Simulator UI tests (own "Fable13 iPhone 17", signed out, included SEC data, PLTR as a company with no included figure): all passed.**
  - **Rows → Table:** NVDA, TSM, GOOG, MSFT, AAPL, PLTR.
  - **YoY sort:** NVDA +103.2%, TSM +50.9%, GOOG +24.7%, MSFT +18.8%, AAPL +15.1%, then PLTR.
  - **A–Z** (set as a launch default): GOOG (Alphabet), AAPL, MSFT, NVDA, PLTR, TSM.
  - **Latest period:** NVDA (Oct 25), then TSM, GOOG and MSFT (all Sep 30, in followed order), then AAPL (Sep 26), then PLTR.
  - **Open and return:** opening NVDA from a table row and going back kept the table. After a relaunch the table is still selected.
  - **Light mode:** checked.
  - **Accessibility Large:** 6 full rows and no table.
- **Not run:** VoiceOver, a physical iPhone and a Release build.

## For root

- **Connected private watchlist:** the private watchlist on a connected desk (`PrivateWatchlistViews.swift`) already has its own sorts. It could adopt the same table, but this pass doesn't change it.

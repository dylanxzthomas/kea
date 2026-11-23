# CLAUDE-66 result: Today watchlist research sorts

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-watchlist-research-sort-66` from `bffa228`; `c238a19` is preserved on `claude/kea-company-filing-browser-65`.

Not used: publisher or provider services, credentials, budget, sample fixtures, release project generation, deployment, provider calls or paid credits. No generic or simulator build was run (disk is low).

## Files

- `App/PrivateWatchlistViews.swift`:
  - `WatchlistSort` and `WatchlistArrangement` (Foundation);
  - `WatchlistRankPreference`;
  - the sort control and arrangement in `PrivateWatchlistSection`.
- `App/TodayViews.swift`:
  - the watchlist renders one `ForEach` over the arranged rows;
  - new `WatchlistGroupHeading`;
  - `TodayRevenueRow` reports the figure it already shows, and keeps its last verified figure when a refresh returns nothing.
- `tests/native/watchlist_research_sort_check.swift` (new).

No new App file was added, so no project regeneration is needed.

## Behavior (Today → Today watchlist, connected private desk only)

### Control

- A compact segmented control under the header: **Your order · Latest · Growth**. At accessibility sizes it becomes a menu.
- It appears when two or more companies are followed.
- **Your order** is the default. The choice is stored under its own key (`kea.today.watchlistSort.v1`); the followed selection (`kea.today.privateWatchlist.v1`) and its order are never rewritten. Edit still edits the saved order.
- A one-line summary under the control states the active order.

### Your order

The saved manual order, unchanged.

### Latest

- Any verified period (month, quarter or year) is ordered by period end, newest first, and each row keeps its existing period label.
- Companies still loading, or with no reported revenue, go last under **"No verified period yet"**, in saved order.

### Growth

- Ranked only by comparable-quarter year-over-year change, as `WatchlistRevenue` already supplies it: period `.quarter` with a non-NaN `change`. Negative growth ranks below positive.
- **Below "Not ranked by quarterly growth":**
  - **What lands there:** monthly (TSM), annual (e.g. ANT), quarters without a comparable prior-year quarter, unavailable figures, and companies still loading.
  - **How it looks:** a short explanation, then the companies in saved order. They stay fully tappable, with their own figure and SEC link.
- **When nothing ranks yet:** "Ranking as reported figures load…" while rows are still loading, and "No followed company has a comparable quarterly growth figure yet." once all rows have finished.

### Data and stability

- **No new requests:**
  - Each `TodayRevenueRow` publishes the figure it already shows, through a preference keyed by private session and exact listing (ticker and CIK).
  - The section ranks from those values.
  - Rows sit in one `ForEach` keyed by listing, so a row keeps its identity and loaded state when it moves between positions or groups. Re-sorting never starts another read.
- **Tied to the current session and listing:**
  - Entries for another session or listing are ignored and pruned.
  - A session change prunes old entries, and the row identity (which includes the session) reloads.
  - Sample mode never shows this section (`PrivateWatchlistSelection.isActive`).
- **Stable order:**
  - Manual order breaks every tie and orders the unranked group.
  - While rows load, unloaded ones stay in saved order at the end and move up as their figures arrive.
  - A refresh that returns nothing keeps that row's last verified figure for this session, so a transient failure doesn't reorder the list.
  - Unfollowing removes only that row; the others keep their relative order.
- **Unchanged:**
  - Every followed company stays visible in every sort.
  - Each row's original "SEC filing" link, company tap and "Browse all companies" remain.

## Checks

- **`tests/native/watchlist_research_sort_check.swift`: passed, three runs.**
  - **Build:** the Foundation-only `App/*.swift` sources, excluding `CompanyCashGeneration.swift`, plus `App/PrivateWatchlistViews.swift`, with `-swift-version 5 -parse-as-library -D DEBUG`.
  - **Sorts:** manual default; latest with missing dates last; growth with monthly, annual, no-change and NaN figures unranked; negative growth; each company exactly once; duplicate listing.
  - **Order stability:** ties in saved order; nothing loaded; partial load; finished-without-figure; refresh identity; unfollow.
  - **Isolation:** another session's and another listing's figures are ignored; pruning works; the saved selection is untouched.
- **Mutation sanity:** each of these made the check fail:
  - dropping the quarter-only rule;
  - reversing the tie order;
  - ignoring the session in lookups.
- **Existing checks:** `private_watchlist_check.swift` passed, and `check_today_filing.py` passed 35 checks.
- **iPhone typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`. The edited files have no warnings.

## Still needs a simulator test (connected private desk)

1. Today with NVDA, TSM, AAPL, GOOG and ANT followed. The control shows **Your order**, and the rows are in the saved order.
2. **Latest:** TSM's monthly figure (if newest) leads, each row keeps its "Month/Quarter/Year ended" label, and any row without a figure sits under "No verified period yet".
3. **Growth:** NVDA and AAPL (quarterly year-over-year) rank first. TSM (monthly) and ANT (annual) sit under "Not ranked by quarterly growth"; tap them to confirm they still open the company, and confirm their SEC links.
4. Switch sorts quickly while rows are still loading. Rows move without flicker into "Revenue unavailable", and the network log shows no extra financial-history or report reads per switch.
5. Pull to refresh. The order holds, and the figures update in place.
6. Edit: unfollow AAPL, then Save. The others keep their order, and Your order still matches the saved list. Re-add and reorder in Edit; Growth is unaffected, and Your order follows the edit.
7. Disconnect and reconnect, or switch private session. No ranks from the old session remain.
8. Large text (AX3+): the control becomes a menu, and group headings wrap.
9. VoiceOver: the control and group headings are announced.

Not verified here: any simulator or device run, or real figures (synthetic only).

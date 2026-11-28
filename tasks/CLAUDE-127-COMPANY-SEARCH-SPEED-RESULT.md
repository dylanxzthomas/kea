# CLAUDE-127 result: first ticker query responsiveness

Run by Claude Opus 5.5 on included allowance, November 28, 2026, in `/Users/dylanszeto/Projects/kea-claude-company-search-speed-127` on `claude/kea-company-search-speed-127` from `f9a063c`. No paid model calls, live phone, shared simulator, brokerage account, network reads or private files.

## Measured operation

The first Companies search keystroke rendered `SECListingSearchSection`, whose body called `IncludedReportedScreens.listings(matching:)` on the main thread. The first call initializes the bundled listing directory: `IncludedArchiveDirectory.bundled` reads `Listing-directory.json` and SHA-256 hashes `Stock-screens.json` (2.1 MB) and `Listed-histories.json` (3.8 MB) to verify it. The same body runs in the Switch company picker.

I measured on this Mac with `swiftc -O -wmo`, from a fresh process each time, on the bundled files. iPhone Debug builds will be slower, so treat these as relative.

| | Main thread, first keystroke | Later keystrokes |
|---|---|---|
| Before (synchronous `listings(matching: "ASML")`) | 21.9–42.7 ms across eight cold runs | 0.34–0.41 ms |
| After (`IncludedListingSearch.phase`) | 0.0008–0.0018 ms | 0.344–0.352 ms (unchanged match) |

After the change, the directory warmup ran off the main thread in 11.6–14.0 ms. That run followed the "before" run, so the files were already in the page cache. It doesn't compare directly to the cold figures above.

## Change (`App/CompanyViews.swift` only)

`IncludedListingSearch` is a Foundation block (`// BEGIN FOUNDATION INCLUDED LISTING SEARCH`).

- **`phase(for:prepared:)`** returns:
  - `.ready(matches)` for a result prepared for this exact query
  - `.ready(IncludedReportedScreens.listings(matching:))` once the directory is ready
  - `.preparing` otherwise

  It never reads the directory on the calling thread. A result prepared for another query is never returned.
- **`prepare(_:)`** runs the existing `listings(matching:)` in a detached task. It marks the directory ready only after a valid query has initialized it. An invalid query returns empty without marking anything ready, because `listings(matching:)` returns early for it without reading the directory. Marking it ready would have made the next keystroke do the cold read on the main thread.
- **`needsPreparedResult(query:rendered:prepared:)`** decides whether the section's task must store a result. It depends on the phase the view rendered, not on readiness when the task runs.
- **`prepareDirectory()`** does the same read once, ahead of the first keystroke.

View changes:

- **`SECListingSearchSection`**:
  - Its body now reads `phase` instead of calling `listings(matching:)`.
  - Its body computes `phase` once. A `.task(id: phase == .preparing)` stores matches, prepared off the main thread, for any render that showed `.preparing`. This holds even if the Companies warmup finished between that render and the task. The readiness flag isn't view state, so a task that only checked it would have exited and left the searching row on screen. The section is already rebuilt per query (`.id(Key(session:query:))`), and the task checks cancellation and the query, so a quick query change or leaving the tab never shows another query's result.
  - While preparing with nothing else matched, the status shows the existing searching row ("Searching included SEC listings" signed out, "Searching SEC listings" connected). It doesn't show "No included SEC listings match", so a verified empty result stays distinct.
- **`CompaniesView`** prepares the directory with `.task` when Companies appears, except in sample mode, which doesn't search SEC listings. In normal use the first keystroke then matches synchronously, as before, with no spinner.

What didn't change:

- Matching, ordering, the 12-result limit and listing identity still come from `IncludedReportedScreens.listings(matching:)`. Funds, curated directory matches, the connected SEC search task and its 350 ms debounce, and the routing in `open(_:)` are unchanged.
- No network read, animation or delay was added.

## Checks actually run

- **`python3 tests/native/check_included_listing_search.py` (new)** compiles the block with the owner sources and copies the three bundled files beside the binary. It runs twice, each time in a fresh process:
  - **`--before`** times the replaced synchronous call.
  - **The default run** checks the following:
    - A cold `phase` is `.preparing`. It is neither empty nor stale, even when a result for another query is offered, and calling it leaves the directory unread.
    - Five concurrent first queries each return their own query's matches.
    - For 20 queries, both `phase` and `prepare` equal `listings(matching:)`. The queries cover tickers, prefixes, lowercase, names, a fund ticker, a digit and no match.
    - A no-match query is `.ready([])`, and an invalid query stays empty.
    - "ASML" leads with the bundled ASML history listing. "GOOG" finds GOOGL under its own share class and issuer and never relabels it as GOOG.
    - Five invalid queries (empty, spaces, a leading space, a control character, 97 characters) passed to `prepare` return empty results and leave the directory unread and not ready.
    - A render that showed `.preparing`, followed by the warmup finishing, still needs a stored result. After that result is stored, the next render is `.ready` and needs nothing more. A result for another query doesn't count.
- **Mutation runs:** each failed the new check at its own assertion, and the file was restored after each.
    - With the readiness guard removed from `phase`, so the body reads the directory synchronously again, it failed at "a cold phase must be preparing".
    - With the invalid-query guard removed from `prepare`, it failed at "invalid query \"\" marked the directory ready".
    - With the task decision gated on `!isDirectoryReady`, as in the first draft, it failed at "a preparing render must still store a result after the warmup finished, or the spinner stays".
- **Existing checks** passed against the main change: `check_sec_listing_series.py`, `check_sec_listing_profile.py`, `check_sec_peer_comparison.py`, `check_company_comparison.py`, `check_screener_scope.py`, `check_sec_listing_statements.py`, `check_saved_comparisons.py` and `check_included_listing_snapshot.py`. The two review fixes touch only the new block and `SECListingSearchSection`, which none of those checks compile or read, so I didn't rerun them after the fixes.
- **iOS typecheck,** run again after the review fixes: `xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.0-simulator -swift-version 5 -parse-as-library App/*.swift` reported no errors and wrote no build products.

The disk had 130–370 MB free during this run, and one first compile failed with "No space left on device". The new check now compiles with `-wmo`, which leaves fewer temporary object files.

## Found, not changed

- **The peer comparison picker** (`CompanyViews.swift`, the `results` property near the "Same SEC industry" section) still calls `listings(matching:)` in its body. It's warm when Companies was visited first, because Companies now prepares the directory. A cold deep link straight into comparison would still pay the first read there. It's a small follow-up using the same `IncludedListingSearch.phase`.
- **Other owners' files:**
  - `PortfolioPositions.swift` calls `IncludedReportedScreens.listings(matching:)` at its search (around line 6707).
  - `IncludedFinancialHistory.swift` keeps the directory as lazy `static let`s. If the main thread touches them while the background read is running, it waits for that read to finish, at worst about the same time it would have paid itself. Exposing an explicit `prepare` there would be cleaner and belongs to that file's owner.

## Still needs simulator or device verification

- Typing a real ticker (for example ASML) as the first keystroke after launch, signed out and connected, and confirming the exact listing appears with no visible searching row when Companies has been open for a moment.
- Typing immediately on a cold launch, and fast query changes or a tab exit mid-preparation, to see the brief searching row and confirm no stale rows.
- An Instruments hitch or Time Profiler trace of the first keystroke and of back navigation on an iPhone build.
- The Switch company picker's first query when opened before Companies.

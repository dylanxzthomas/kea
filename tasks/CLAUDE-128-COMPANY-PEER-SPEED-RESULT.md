# CLAUDE-128 result: SEC peer picker first entry

Run by Claude Opus 5.5 on included allowance, November 28, 2026, in `/Users/dylanszeto/Projects/kea-claude-company-peer-speed-128` on `claude/kea-company-peer-speed-128`. Head before editing was `1d650b6` (task prep on `2eaa135`). No paid model calls, live phone, simulator, brokerage or account data, secrets, network reads or private files.

## Which cost was material

`SECPeerComparisonSection.results` did both jobs in the view body:

- **Empty query:** derived suggestions with `SECPeerComparison.suggestedPeers(for: first, in: IncludedListedFinancialHistory.listings)`.
- **Typed query:** called `IncludedReportedScreens.listings(matching:)`.

The first use of either reads `Listing-directory.json` and SHA-256 hashes the 2.1 MB screens archive and the 3.8 MB histories archive (`IncludedArchiveDirectory.bundled`). On the first entry from a holding into Compare, the empty query renders first, so it pays.

I measured on this Mac with `swiftc -O -wmo`, from a fresh process, on the bundled files. iPhone Debug builds are slower, so treat these as relative.

| First entry into Compare | Before | After |
|---|---|---|
| Empty-query render, main thread | 22.4–26.7 ms (cold directory, three runs) | 0.0010 ms |
| First typed query after that | 0.64–0.98 ms (directory already read) | matches in place, about 0.35 ms (CLAUDE-127 figure) |
| Off the main thread | none | 13.2 ms for suggestions and directory warmup |

**The empty-query suggestions are the material cost.** The typed query was cheap once the suggestions had initialized the directory. It only paid the cold read if nothing else had touched the directory first. The off-main 13.2 ms ran after the "before" process had warmed the file cache, so it doesn't compare directly to the cold figures.

## Change (`App/CompanyViews.swift` only)

- **New Foundation block `INCLUDED PEER SUGGESTIONS`:**
  - `IncludedPeerSuggestions.phase(for:prepared:)` returns suggestions prepared for this exact first stock. Once `IncludedListingSearch.isDirectoryReady`, it returns the same `suggestedPeers` derivation. Otherwise it returns `.preparing`, and it never reads the directory on the calling thread.
  - `prepare(_:)` warms the directory through `IncludedListingSearch.prepareDirectory()`, then derives the suggestions in a detached task. A typed query afterwards matches in place.
- **`SECPeerComparisonSection`:**
  - Keeps `includedSuggestions` and `includedSearch` state.
  - The body computes `includedState` once per render: the suggestion phase for the empty query, or the match phase for a typed one. That same value drives the rows shown and keys one `.task` through its `IncludedRequest` (first stock, trimmed query, and whether this render showed preparing). That task stores a result for any render that showed preparing, including when the directory became ready in between (the CLAUDE-127 stuck-spinner case). It checks cancellation, the first stock and the current query before storing.
  - A typed query uses `IncludedListingSearch.phase`. An invalid query is a verified empty result, never preparing.
- **Truthful pending states:**
  - The empty query shows "Finding suggested peers" while preparing. A stock with no suggested group shows no group, as before.
  - A typed query that's still preparing shows the existing "Searching SEC listings" row when signed out or when the connected search returned nothing yet to show. It doesn't show "No SEC listings match".
  - Connected rows that are already verified come from the connected phase itself, so they stay visible while the bundled archive is read. Only the status row is held at searching. (Review fix: the first draft took the rows from the held status and hid them.)
  - Connected failures ("isn't available", "couldn't be read" with **Retry search**) still show.
- **No other query or session replaces what's shown.** Included results are keyed by query or first stock, and connected results keep their existing `SearchRequest` (session, query, attempt) match.
- **Unchanged:** the SEC industry peers, peer rejection (`peerOption` / `rejection`), connected search, retries, sources and `PortfolioPositions`.

## Checks actually run

- **`python3 tests/native/check_included_peer_suggestions.py` (new).** It compiles the `SEC PEER COMPARISON`, `INCLUDED LISTING SEARCH` and new blocks with the owner sources and copies the three bundled files. It runs twice, each in a fresh process:
  - **`--before`** times the replaced main-thread derivation, then the first typed query.
  - **The default run** checks the following:
    - A cold entry is preparing, the directory stays unread, and another first stock's suggestions are never shown.
    - The first typed query after `prepare` matches in place.
    - For all 66 bundled first stocks, `phase` and `prepare` equal the replaced derivation. Eight of them have a suggested group.
    - No suggestion is the same listing, the same issuer, rejected, or outside the bundle.
    - ASML on another venue gets no group.
- **Mutation run:** with the readiness guard removed from `IncludedPeerSuggestions.phase`, so the body derives suggestions synchronously again, the new check failed at "a cold entry must be preparing, not 'no suggestions'". The file was then restored.
- **Existing checks passed:** `check_included_listing_search.py` (CLAUDE-127, re-measured at 25.8 ms before and 0.0006 ms after), `check_sec_peer_comparison.py`, `check_sec_listing_statements.py`, `check_sec_listing_series.py` and `check_company_comparison.py`. The later review fix changed only `SECPeerComparisonSection` view code, which none of these compile, so I didn't rerun them after it.
- **iOS typecheck,** run again after the review fix: `xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.0-simulator -swift-version 5 -parse-as-library App/*.swift` reported no errors and wrote no build products.

## Limitations and what still needs a device

- **No simulator run.** There's no separately named device for this lane, and the disk had 650–860 MB free. The view-state wiring (the `includedState` task key, the pending rows, verified connected rows during the archive read, and their transitions) is covered by the typecheck and by the Foundation checks of the phases it reads, not by a rendered UI test.
- **To check on an iPhone:**
  - The first entry from a holding into Compare, signed out and connected: suggestions should appear after a brief "Finding suggested peers".
  - Typing immediately, fast query edits, and switching sessions while connected.
  - An Instruments hitch or Time Profiler trace of that entry.
- **Other owners' files, unchanged:** `IncludedFinancialHistory.swift` keeps the directory as lazy `static let`s. If the main thread touches them while the background read is running, it waits for that read, at worst about what it would have paid before. `PortfolioPositions.swift` has its own included search.

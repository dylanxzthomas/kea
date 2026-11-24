# CLAUDE-105 result: Overview previews for filings, insider activity and same-industry companies

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-overview-previews-105`, from integration `e4f300c`. Not pushed. Scope comes from GPT/root's answer to [CLAUDE-104](CLAUDE-104-SEEKING-ALPHA-STOCK-PAGE-RESULT.md): P1 and P2 as presentation-only work owned by Claude. P3 (moving the Overview buttons) was not part of that approval and was not done.

Not changed: backend, contract, `OwnerResearchStore`, `OwnerResearchModels`, `OwnerFilingWatch`, routes, the insider screen, the Compare peer picker or the Sources filings section.

## What it does

**Curated company Overview** (`CompanyHub`), after About and issuer headlines, before "Kea research":
- **Latest filings:** up to 3, from the retained receipt through `OwnerFilingWatch.recentFilings`, the same path Sources already uses. "All sources" switches to the Sources tab.
- **Insider activity:** first confirms the exact SEC listing with `exactListing(for:)` (same ticker and CIK against the shared SEC catalog), then reads `readListingInsider`. It shows the latest 3 dated Form 4 transactions (kind, reporter, shares, transaction and reported dates). "All insider transactions" opens the existing full screen.
- **Same industry:** `readIndustryPeers` for the confirmed listing. It lists only companies Kea supports, and only when exactly one supported company has the candidate's ticker **and** issuer CIK. Each opens that company's page.

**Wider SEC listing page** (`SECListingReader`), after About and before the jump bar:
- Latest 3 filings from the **already-loaded listing receipt** (no new read), newest first, each linked only through this issuer's own SEC folder. "All filings" scrolls to the existing Filings section.
- The same insider preview and peer rail for that exact listing.

**Purchase and sale counts appear only with verified coverage of the whole window.** The window is 90 days ending on the day of the recent Form 4 check. Counts are shown only when all of these hold; otherwise the preview says why totals aren't shown and still lists the dated rows:
- a recent check exists and has no unread reports;
- the quarterly data sets are contiguous back to a quarter that starts on or before the window;
- the page isn't truncated inside the window (when there are more rows, the page must already reach a filing from before the window);
- no Form 4/A falls in the window, since an amendment can restate an earlier report.

Counts are transactions, not summed shares, because rows can name different securities.

**Loading and reuse:**
- One loader per page (`CompanyOverviewActivity`) starts when the always-present section directly below the previews first appears: "Kea research" on Overview, the Financials/Compare/Analysts/Filings jump bar on the listing page. The previews themselves render nothing until they have verified content, so a hidden preview leaves no gap.
- Results are cached per private session plus the exact listing (or company and CIK), for at most 30 minutes, with up to 64 entries. Another session's entries are dropped on the next write, and a reply that arrives after a disconnect, session switch or company change is discarded.
- **Hidden** when disconnected, when the listing can't be confirmed, or when a read fails or is unverified. The existing public SEC and investor-relations links in About remain when disconnected.

**Fixed during verification:** the first UI run showed no previews. Each preview had put its `.task` on an empty `Group`, which SwiftUI drops when the Group has no children, so no read ever started. Loading moved to the shared model above. The fix was then confirmed in the simulator.

## Files

- **New:** `App/CompanyOverviewPreviews.swift`. Foundation rules (`CompanyOverviewPreview`) sit at the top; the session cache, the `CompanyOverviewActivity` loader and the views are under `#if canImport(UIKit)`.
- **Edited:** `App/CompanyViews.swift`: the preview view and loader trigger on Overview and on `SECListingReader`, a `@StateObject` loader on each, and an `AppRouter` environment object on `SECListingReader`.
- **Project:** `Kea.xcodeproj/project.pbxproj`, regenerated with `scripts/generate_project.py`. This is root-owned config, so please review the 4+/2- line diff.
- **New tests:** `tests/native/company_overview_preview_check.swift` and `tests/native/check_company_overview_preview.py`.

## What ran

- **`python3 tests/native/check_company_overview_preview.py`: passed.** Every insider and peer fixture first passes the store's own `validate`. The cases cover:
  - verified totals, and that a pre-window trade is excluded;
  - a quiet window;
  - each withheld case: no recent check, unread reports, a data-set gap, a window older than the data sets, truncation inside the window, an amendment in the window;
  - truncation that already reaches past the window;
  - no ownership source;
  - quarter arithmetic, including the year boundary;
  - exact row text;
  - filing order and tie-breaking, plus rejecting another issuer's folder and unchecked filings;
  - peers: exact supported matches only, SEC order kept, the limit, an ambiguous duplicate dropped, no supported peer, and unclassified.
- **Mutation checks:**
  - letting an ambiguous supported duplicate through failed the check (line 163);
  - dropping the truncation rule failed it ("truncated inside window").
  - Both mutations were reverted and the file confirmed with `cmp`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` reported zero errors or warnings.
- **Existing `check_sec_insider_history.py`: passed.**
- **Simulator UI-test taps: passed.** These used a scratch copy outside the repository with a temporary `KeaUITests` target, on my own simulator "Fable13 iPhone 17", in dark mode. Authored desk replies used invented Form 4 rows and peer candidates under the real NVDA, AMD, TSM and INTC tickers and CIKs. No server, SEC or model request was made. On NVDA Overview:
  - the insider preview showed "1 purchase and 2 sales with transaction dates Aug 25, 2026 to Nov 23, 2026" and the three newest rows; the July row was correctly absent;
  - the Same industry rail showed only AMD and TSM: INTC isn't covered by Kea, and NVDA itself is excluded;
  - "All insider transactions" opened the full screen, and Back returned to Overview;
  - tapping AMD opened Advanced Micro Devices.
  - A follow-up run confirmed the equal-height, top-aligned peer cards. Screenshots are in `tasks/CLAUDE-105-screenshots/`.
- **Not exercised in the UI:** the curated "Latest filings" preview, which had no authored filing-watch receipt (its rule is the existing tested `recentFilings` path), and the wider SEC listing page previews (their filing selection is covered by the native check).
- **Not run:** a live private desk, a real SEC read, VoiceOver, a physical iPhone, the full `scripts/check_owner_native.py` suite (no shared file changed) and a Release build.

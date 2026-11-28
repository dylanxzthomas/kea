# CLAUDE-126 result: company navigation speed

Run by Claude Opus 5.5 on included allowance, November 27, 2026, in `/Users/dylanszeto/Projects/kea-claude-company-switch-speed-126` on `claude/kea-company-switch-speed-126` from `3e28ecb`. No paid model calls, live phone, shared simulator, brokerage account or private files.

## How the bottleneck was found

I followed the render path from Companies search, the ticker switcher (`SECListingView.switchCompany`) and the curated Company Overview (`CompanyHub`). Then I timed each data call those bodies make, on the bundled receipts, in a scratch harness built from the app sources with `swiftc -O` on this Mac. Optimized macOS numbers understate iPhone Debug builds, so treat them as relative.

**Cold one-time loads.** The bundled screens archive takes about 255–280 ms to load the first time, and the listed histories about 127 ms. The exact-listing route already prepares these off the main thread (the earlier deferral), so I didn't touch them again.

**Repeated per-render work (fixed here).** `IncludedSECListingReader.body` rebuilt its figures on every render:
- It scanned the screens archive six or more times through `facts`, `latestFact` and the `available` filter.
- It verified bundled earnings items again.
- For ASML and Spotify, it ran `EarningsCalendarEvent.includedFiledResult`, which revalidates the entire filed receipt.

`SECListingReader.includedPreview` (the connected reader while loading, missing or failed) ran `includedFiledResult` on every render too. That reader observes `OwnerResearchStore`, so it re-renders on each store update during the read.

Measured per render before the change:

| Listing | Included reader body | Connected loading preview |
|---|---|---|
| ASML | 6.98 ms | 5.21 ms |
| SPOT | 6.74 ms | 4.80 ms |
| MRVL | 1.08 ms | 4.98 ms |
| CRWD | 1.80 ms | ~0 |
| ADI | 0.94 ms | ~0 |
| All 66 bundled history listings | mean 1.7 ms, max 7.0–7.2 ms | mean 4.6–4.7 ms, max 7.6–9.1 ms |

## Change (`App/CompanyViews.swift` only)

`IncludedListingSnapshot.prepare(_:now:)` (a Foundation block) gathers what one exact-listing screen reads:
- per-period facts and the latest fact
- the newest verified release
- the filed result (interim or preview)
- the validated history
- whether comparable figures exist

`IncludedSECListingRoute` builds it in its existing detached task, replacing the yes/no availability check, and passes it to `IncludedSECListingReader`. `SECListingReader` prepares its own copy in a detached `.task(id: listing)` for the loading preview.

Every lookup still keys on the exact listing id, so ticker, venue and issuer checks are unchanged. Navigation, typography, motion and source links are untouched.

Measured on the same input (the check's "before" adds both readers' work together):

| Listing | Before, per render | After, per render | One-time preparation, off the main thread |
|---|---|---|---|
| ASML | 13.0 ms | 0.0012 ms | 5.8 ms |
| SPOT | 13.2 ms | 0.0012 ms | 5.7 ms |
| MRVL | 6.9 ms | 0.0014 ms | 5.5 ms |
| CRWD | 2.8 ms | 0.0012 ms | 0.9 ms |
| ADI | 1.3 ms | 0.0009 ms | 0.5 ms |

The first preparation, including the cold archives, took 407 ms off the main thread.

## Checks actually run

- `python3 tests/native/check_included_listing_snapshot.py` (new) passed. For 72 listings (all 66 bundled histories plus screen-only listings), the snapshot equals the replaced per-render calls: periods, facts, latest fact, release, interim, preview, history and comparability. The same ticker on another venue or another issuer gets none of a listing's figures. The check also prints the timings above.
- These existing checks passed: `check_sec_listing_series.py`, `check_sec_listing_profile.py`, `check_sec_peer_comparison.py`, `check_company_comparison.py`, `check_screener_scope.py`, `check_sec_listing_statements.py`, `check_saved_comparisons.py`.
- `xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.0-simulator` over `App/*.swift` reported no errors and wrote no build products.

## Workflow coverage

- **Covered by the Foundation check:** the signed-out exact-listing open and the first switch between exact listings (the route's prepared snapshot), and the connected listing's loading preview.
- **Curated Company Overview:** I traced it but didn't change it. Its synchronous calls in `CompanyViews.swift` are lookups. The one cold cost found is in other owners' files (below).

## Found, not changed

- **Companies search, first keystroke.** `SECListingSearchSection.body` calls `IncludedReportedScreens.listings(matching:)`. The first call reads `Listing-directory` and SHA-256 hashes both bundled archives on the main thread: about 28 ms cold here. Later keystrokes cost about 0.36 ms. This is a `CompanyViews.swift` follow-up candidate, best done by preparing the directory in a detached task when Companies appears.
- **Other owners' files:**
  - `IncludedFinancialHistory.swift`: the cold loads above. `IncludedArchiveDirectory.bundled` re-hashes 6+ MB on first use.
  - `PortfolioPositions.swift`: `CompanyPositionsEntry` still reads the manual file in its `@State` default on each view init. It measured about 0.02 ms with no file; a large manual file wasn't measured.

## Still needs simulator or device verification

- How smooth navigation feels with Instruments' Time Profiler or hitches instrument on the iPhone, especially an ASML or Spotify exact-listing switch, signed out and connected.
- The connected reader's included preview now appears after a short off-main preparation, not in the first frame.

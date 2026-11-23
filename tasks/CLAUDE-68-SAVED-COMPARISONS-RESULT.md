# CLAUDE-68 result: saved comparisons

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-saved-comparisons-68` from `7b4803e`; CLAUDE-67 is preserved on `claude/kea-screener-universe-67`.

Not changed or used: network, paid model calls, app target, release, build or deployment. The checks use authored figures only, with no user positions or real settings.

## Files

- **`App/CompanyViews.swift`:**
  - new marked block `FOUNDATION SAVED COMPARISONS`, containing `SavedComparison` and `SavedComparisonLibrary`;
  - the Saved comparisons menu, reopen, save/rename alert and manager sheet in `CompanyComparisonDesk`.
- **New:** `tests/native/saved_comparisons_check.swift` and `tests/native/check_saved_comparisons.py`.
- **Repaired:** `tests/native/check_company_comparison.py` and `tests/native/company_comparison_check.swift` (details below).
- **Updated:** `tests/native/check_screener_scope.py`. Its pinned count of `selections` mutations is now 6, because reopening a saved comparison sets the selection. Scope code still adds none, and the check now also asserts where the new mutation is.

## Behavior (Compare → Screen and compare, private desk connected)

### Menu

- A compact **Saved comparisons** row appears above the comparison table. Its menu shows "Save" when nothing is saved yet, or "N saved".
  - Each saved comparison is listed as "Name · Annual/Quarterly"; tapping one reopens it.
  - **Save this comparison…** appears when the manual comparison has two or more companies, each exactly one covered listing.
  - **Rename or remove…** opens a sheet listing each group with its period and tickers, with Open, Rename and Remove buttons (swipe to delete also works).

### Save

- Asks for a name: trimmed, 1–60 characters, no control characters.
- **Rejected:**
  - a name already used, ignoring case, accents and spacing;
  - fewer than two listings, or more than the four-company limit;
  - any ticker that isn't exactly one covered listing.
- **Stored:** only `id`, `name`, `period` and `listings` (ticker and CIK each), under `kea.comparison.savedGroups.v1`. No figures, positions or private desk content.

### Reopen

- Sets the saved Annual or Quarterly period.
- If a named screen with a different period was active, it returns to "All companies", as a manual period change already did.
- **Selections:**
  - It selects the saved listings still covered under the exact same ticker *and* CIK, up to the selection limit.
  - Their figures come from the current verified loads; nothing is cached in the group.
- **Missing listings:** "Opened <name>" is shown, plus one line per missing listing, e.g. "GOOGL (SEC issuer 0001652044) isn't available for comparison now. It wasn't replaced."
  - Another share class (GOOG for GOOGL) or a relisted ticker under another CIK is never substituted.
  - The note shows while the reopened selection is unchanged.

### Unchanged

- The manual selection limit (4), peer shortcuts (NVDA, AMD, AVGO), CSV export, named screens and the CLAUDE-67 screener scope all work as before.
- Scope doesn't change saved groups, and saved groups don't change scope, screens, the watchlist or portfolios.
- Figures still load for every covered company, so the desk keeps browsing and updating while connected.

### Not changed

- Existing manual selections aren't migrated into groups.

### Sample mode

- Shows no saved-comparison row, names or selections, and saving is impossible.

## Acceptance checks

- **`python3 tests/native/check_saved_comparisons.py`: passed.** It compiles the active comparison models (`ComparisonFigures`, filters, CSV export, screener scope and saved comparisons) with the cash-generation feature sources. It covers:
  - **Grouped-listing identity:**
    - NVDA, AMD and AVGO are saved with Quarterly;
    - duplicates collapse;
    - GOOG and GOOGL can be saved together as separate listings.
  - **Unavailable listing:**
    - AVGO missing from coverage;
    - GOOGL missing and *not* swapped for GOOG;
    - AVGO relisted under another CIK, so not matched;
    - empty coverage.
  - **Save, rename and remove rules:** blank and long names, duplicate names (case-insensitive), too few or too many listings, an unknown ticker, ambiguous coverage, renaming a missing group, and changing only the case of the group's own name.
  - **Persistence and relaunch:**
    - encode and decode round-trip;
    - no figure, position or cost fields in the stored JSON;
    - corrupt entries dropped individually (bad period, bad CIK, duplicate ID or name, too many listings, malformed), with valid groups surviving;
    - empty or invalid data gives an empty library;
    - remove then reload.
  - **Independent scope:** separate storage keys; scope resolution is unaffected; a group reopens against coverage, not the current screener scope.
  - **CSV export:** works for a reopened group, and unavailable listings aren't exported.
  - **Static checks on the desk:**
    - the row is gated by `!demo`;
    - saved-comparison code doesn't touch scope, screens, the watchlist or `PositionBook`, and scope code doesn't touch saved groups;
    - reopening applies `prefix(comparisonLimit)`;
    - `LoadKey` doesn't depend on groups or scope.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - matching listings by ticker only;
  - all-or-nothing loading;
  - removing the sample gate.
- **Existing checks:**
  - `python3 tests/native/check_company_comparison.py` (repaired) passed.
  - `python3 tests/native/check_screener_scope.py` passed.
- **Full iOS Swift typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`.

## Harness repair (from CLAUDE-67)

`check_company_comparison.py` now also compiles `FEATURE_SOURCES["company_cash_generation"]` (`CompanyCashGeneration.swift` and `CompanyScorecardViews.swift`), which the screener's `ComparisonFigures` needs. `company_comparison_check.swift` now calls the current `ComparisonFigures(sample:symbol:period:)` initializer.

With no expectation changed, it passes again. It covers screening, saved-screen migration, CSV export and figure projection, and now also compiles the scope and saved-comparison blocks in the same extracted region.

## Not verified

- No simulator run (disk at 100%).
- **Suggested walkthrough:**
  1. Select NVDA, then **Add AMD and AVGO**, then switch to Quarterly.
  2. Saved comparisons → **Save this comparison…** → "AI chips".
  3. Change the selection and period, then reopen "AI chips". Quarterly and the three companies return, with figures loading.
  4. Relaunch the app and reopen. The group is still there.
  5. Rename or remove from the sheet.
  6. Switch the screener scope to a portfolio. The comparison and groups are unaffected.
  7. Export CSV.
  8. Sample mode shows no saved row.
  9. Large text and VoiceOver on the menu.
- **Real data:** not exercised. Unavailable listings were tested with authored coverage only.

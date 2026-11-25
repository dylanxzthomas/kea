# CLAUDE-119 result: Listed-company Financials first view

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-listed-financials-first-view-119`, from `a8a6a0a`. It includes a cherry-pick of root's `191a007` (single comparison helper), applied as `1833fe7`. Not pushed. No paid call; all data is included SEC figures.

Changed:
- **`App/CompanyViews.swift`:** `SECListingFinancials` only (readout, period chips and their order) and an identifier on its metric picker.
- **`App/OwnerFinancialHistoryView.swift`:** a new `StatementPresentation.comparedTitle`, also applied to the 118 readout to fix "vs year ended jan 31, 2025".
- **`tests/native/statement_presentation_check.swift`:** one new case, 34 in total.
- This note and `tasks/CLAUDE-119-screens/`.

## One helper

The year-over-year change uses root's `OwnerFinancialHistory.Metric.yearOverYear(for:in:)`, the single helper from `191a007`. There is no second copy, and `ReportedChange` now only formats the percent.

## Observed first (base `1833fe7`, own simulator "Fable13 iPhone 17")

The route was Companies search "ADSK" → Autodesk listing → "Financial history".
- **Order:** Annual/Quarterly and Metric came first. Next was the plot, then a "Chart period" menu, then a detail card ("Revenue · USD 7.21B · Fiscal year Feb 1, 2025 – Jan 31, 2026 · US dollars · US GAAP · reported 7206000000 · Original 10-K"). So the selected figure sat below the plot, after a second control.
- **No change:** no year-over-year comparison was shown.
- **Workday** was the same.

Screens: `00-before-adsk.png` and `00-before-wday-light.png`.

## What changed

- **A readout directly under the period and metric controls** (Robinhood's amount-and-change pairing, as in 118). It shows, in order:
  - "Revenue · Year ended Jan 31, 2026";
  - one Light amount, "USD 7.21B";
  - the change pill with what it's compared to, "+17.5% vs year ended Jan 31, 2025", or "No verified year-over-year comparison for this period";
  - units, basis and the exact figure: "US dollars · US GAAP · reported 7206000000";
  - "Original 10-K · Filed Mar 3, 2026".
- **Period chips replace the menu,** newest first. They are buttons, and each spoken label names the full interval. Scrubbing the bars still selects a period.
- **Kept as they were:**
  - the bars and their spacing, real gaps (10-Q-only quarters, ASML/Spotify interim gaps) and the KLA split note;
  - each issuer's currency and basis;
  - the per-listing selection storage (`kea.secListingSeries.v1`);
  - the "All N fiscal years" rows with their filing links, margins and growth.
- **Removed:** the old detail card, whose information is all in the readout.

## What ran

- **Checks:**
  - iPhone source typecheck: zero errors;
  - `check_statement_presentation.py`: 34 passed;
  - `check_sec_listing_series.py` and `check_sec_listing_statements.py`: passed.
- **Simulator UI tests: all passed.**
  1. **ADSK annual:** "Revenue · Year ended Jan 31, 2026 · USD 7.21B · +17.5% vs Jan 31, 2025 · Original 10-K · Filed Mar 3, 2026".
  2. **Earlier year:** "Year ended Jan 31, 2025 · USD 6.13B · +11.5%".
  3. **Incomparable period:** the oldest, fiscal year ended Jan 31, 2017, reads "No verified year-over-year comparison for this period".
  4. **Quarterly:** "Three months ended Jul 31, 2026 · USD 2.05B · +16.1%".
  5. **Metric switch:** changing Metric to Operating income opens at its newest quarter ("USD 599M · +34.9%"), with no stale period.
  6. **Filing round trip:** the 10-Q opened in the in-app browser and closed back to the same selection.
  7. **Narrower iPhone:** on a temporary iPhone SE (3rd generation) simulator, 375 pt wide (deleted afterwards), ADSK reads in full and an earlier chip ("Jan 2024 · USD 5.5B · +9.8%") works.
  8. **WDAY light and Accessibility Large:** "Year ended Jan 31, 2026 · USD 9.55B · +13.1% vs year ended Jan 31, 2025".
- **Not run:** a connected service, VoiceOver itself, a physical iPhone and a Release build. The iPhone update is root's.

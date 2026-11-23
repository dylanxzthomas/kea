# CLAUDE-73 result: quarterly revenue history in Compare

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-compare-revenue-history-73` from `2e6e5f0`.

Not done or used: market credentials, network or provider calls, Release builds, signing or device installs.

## Files

- **`App/CompanyViews.swift`:**
  - `import Charts`;
  - new Foundation `QuarterlyRevenueGrowth` (inside the comparison region the harnesses compile);
  - `ComparisonFigures.quarterlyGrowth` (quarterly figures only, from the same receipt), kept when a supplemental report replaces the latest quarter;
  - new SwiftUI `QuarterlyGrowthComparison`, shown under the comparison table.
- **`tests/native/company_comparison_check.swift`:** a new `growthChecks()` section. All earlier assertions are unchanged.

## Behavior (Compare, Quarterly, 2–4 selected companies, private data)

### Data

- For each selected company, Compare uses the validated Financials receipt it already loads, with no new requests. The receipt must name the exact ticker and CIK.
- **Series:** one revenue series per company, so currency and accounting basis are consistent; both are shown beside the ticker.
- **Standalone quarters only:**
  - A period counts only if it lasts 77–105 days, so six- and nine-month year-to-date facts never count.
  - Each needs a non-negative exact value and an HTTPS `www.sec.gov` filing.
  - An interval with conflicting values is dropped, both as a current quarter and as a prior; identical repeats are fine.
- **Growth:** compared against exactly one prior quarter ending a year earlier (±7 days) with a duration within 7 days. The prior value must be positive. Otherwise that quarter is missing, never estimated. The 8 most recent comparable quarters are kept.
- **Dates:** each company keeps its own real quarter-end dates (e.g. NVIDIA's late-January fiscal calendar beside calendar quarters). Nothing is aligned, interpolated or ranked.

### Section "Quarterly revenue growth"

- **Explanation:** a one-line note says what's compared and that gaps are quarters without a comparable figure.
- **Chart** (hidden at accessibility text sizes):
  - **Layout:** real quarter-end dates on the x axis, labelled month and year, and growth % on the y axis with a 0% rule. One colour per company, with a legend.
  - **Gaps:** lines connect only consecutive quarters (77–105 days apart), so a missing quarter breaks the line.
  - **Touch selection:** uses `chartXSelection` and selects the nearest actual quarter end across the companies.
  - **Accessibility:** the chart is hidden from VoiceOver; the list below carries every value.
- **Per company:**
  - ticker, currency and basis;
  - a trend line, e.g. "Accelerated: +30.0% → +35.0% (quarters ended Jun 30, 2026 and Sep 30, 2026)", or Slowed or Unchanged. It's shown only when the latest two comparable quarters are consecutive; otherwise the reason is stated;
  - a compact row of quarter chips ("Sep 30, 2026 +35.0%"), each with an accessible label. This is the fallback when the chart is hidden and works everywhere.
  - "No comparable standalone quarters in the loaded filings." when there's nothing, or "Reading filings…" while loading.
- **Selected quarter detail:**
  - the quarter's exact start–end and revenue, and the prior-year quarter's exact start–end and revenue;
  - growth and basis;
  - **Quarter filing** and **Prior-year quarter filing** links, or one "Original filing (both quarters)" link when the same document holds both.
- **Selection reset:** cleared when the selected companies change.

### Unchanged

- The table figures (revenue, growth, margins, EPS), filters, named screens, scope, saved groups, peer shortcuts, the selection limit, CSV export and loading.
- **Sample:** the section isn't shown in the fictional sample (`!demo`), and sample figures carry no history.
- **Annual period:** no history is shown.

## Checks

- **`python3 tests/native/check_company_comparison.py`: passed.** The new cases cover:
  - **Growth figures:**
    - eight most recent comparable quarters, oldest first;
    - exact current and prior intervals, values and percentages;
    - both filing URLs.
  - **Trend:** accelerated, slowed, unchanged; a missing prior breaks the trend (not consecutive).
  - **Rejected inputs:**
    - six- and nine-month year-to-date facts with their prior-year counterparts (no extra points);
    - conflicting restated quarters, while identical repeats are kept;
    - two candidate priors (a shifted 52/53-week quarter);
    - a zero prior;
    - another listing's receipt (wrong CIK or ticker);
    - an off-site filing URL;
    - an empty history.
  - **Dates:** a fiscal calendar keeps its own dates, and touch selection picks a real quarter end.
  - **Figures wiring:** quarterly figures carry the history from the same receipt; annual and sample figures carry none.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - counting non-quarter durations. This one first survived, so I added prior-year year-to-date facts to the test;
  - keeping conflicting intervals;
  - accepting several priors;
  - ignoring the listing.
- **Other checks:**
  - `python3 tests/native/check_screener_scope.py` and `python3 tests/native/check_saved_comparisons.py` passed.
  - `python3 scripts/check_owner_native.py` passed.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.

## Limits

- **Not run:** simulator or device, so the chart's rendering, touch selection, legend colours in light and dark, and large-text layout weren't seen.
- **History depth:** depends on how many quarterly revenue points each live receipt (recent depth) includes. Eight comparable quarters need about three years of quarters.
- **Supplemental reports:** where one (e.g. TSMC 6-K) replaces the latest quarter in the table, the history still comes only from the Financials receipt, so it may end a quarter earlier than the table.
- **Suggested walk:**
  1. Compare NVDA, AMD and AVGO, then switch to Quarterly.
  2. Read each trend line.
  3. Tap and drag on the chart; the detail shows the nearest real quarter.
  4. Tap a chip and open the quarter and prior-year filings.
  5. Remove a company; the selection clears.
  6. Annual and sample mode show no history.
  7. Accessibility text: the chips replace the chart.

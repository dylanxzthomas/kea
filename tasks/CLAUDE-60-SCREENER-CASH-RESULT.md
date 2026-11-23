# CLAUDE-60 result · Screen for cash generation

An actual Claude Opus 5.5 run, in the Claude Code desktop app on November 23 2026, using included allowance only.

- **Branch:** new branch `claude/kea-screen-cash-flow-60`, created at integrated commit `272073c` in the worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`. `claude/kea-price-alerts-56` (with `0a3ca5b`) is untouched.
- **Read for semantics, not edited:** `App/CompanyScorecardViews.swift`, `App/OwnerFinancialHistory.swift`, `App/ResearchSamples.swift`, `App/OwnerResearchStore.swift` and `backend/financial_history.py` (`_cash_flow_statements` prefers the longest interval, so many 10-Q statements are six- or nine-month year-to-date figures).
- **Not used:** simulator, `xcodebuild`, providers, quotes, credentials, network, paid API, app target or project file.

## Files

- `App/CompanyCashGeneration.swift` (new, Foundation only):
  - `CashGeneration`, the same-filing free cash flow margin and its unavailable reasons.
  - The `ScreenableFigures` protocol.
  - `SavedCompanyScreen` and `NamedCompanyScreen`, moved here unchanged apart from the cash fields, so their decoding can be checked.
- `App/CompanyViews.swift`: comparison and screener only.
- `tests/native/company_cash_generation_check.swift` (new).
- `tasks/CLAUDE-60-SCREENER-CASH-RESULT.md`: this report.

## Matching rule

Free cash flow margin = (operating cash flow − capital expenditure) ÷ revenue. It is computed against the same revenue point the comparison already uses (the newest annual or quarterly point). A margin is produced only when all of these hold:

- Revenue parses exactly and is greater than zero.
- Operating cash flow and capital expenditure share the revenue point's accession, period start, period end, currency and accounting basis. They come from either of two sources:
  - a filed cash flow statement report (Company Facts statements, and for annual periods TSMC's original 20-F statements), which carries both lines; or
  - the `operating_cash_flow` and `capital_expenditure` series, as a fallback, when both points match exactly.
- Capital expenditure is a non-negative outlay.
- If both sources match, they agree on both values. If they disagree, no margin is shown.

When a margin can't be computed, the reason is given:

| Reason | When |
|---|---|
| Revenue not positive | Revenue is zero or negative. |
| Multi-quarter cash flow | A 10-Q statement from the same filing and period end covers six or nine months. It is never divided by one quarter's revenue. |
| Incomplete | Only one of the two cash flow lines matched. |
| No same-filing cash flow | No cash flow from the same filing, interval, currency and basis. |
| Conflicting | The same-filing sources disagree. |
| Not in report | A newer supplemental latest report replaced the history period; it carries revenue only. |
| No sample figures | The sample has no matching cash flow for this ticker or period. |

Nothing is summed, differenced, annualized, converted or carried across filings.

- **Source:** an original filed primary document (TSMC's `tsm-20251231.htm`) is preferred over a filing index for the same figures. Otherwise the cash flow filing index is used.

## Screener and comparison

- **Saved screens:**
  - There is a new optional "Minimum free cash flow margin" threshold (the same toggle and stepper as the others, with a footer explaining the rule) and a new sort, "Free cash flow margin".
  - A company with no margin is excluded only while that minimum is on. Sorting by it keeps such companies and lists them last, the same as the existing sorts.
- **Prior behavior kept:** screens saved earlier have no `cashMargin` key, decode with no cash minimum, and filter and sort exactly as before. The single-screen legacy format still migrates. A screen without a cash minimum encodes with no new key.
- **Preset:** a new "Free cash flow margin > 0%" filter. The existing presets are unchanged.
- **Screen rows:** a row shows a "free cash flow margin" or "unavailable" line only when the active filter or screen reads cash. Otherwise rows look as before.
- **Comparison grid:**
  - A new "Free cash flow margin" row shows the percentage, or "Unavailable".
  - In reported mode, a new "Cash flow source" row shows "Same filing" when the cash flow filing is the revenue filing, or a "Cash flow" filing link otherwise (for example TSMC's primary 20-F document).
  - A footnote states the method and gives each selected ticker's unavailable reason.
- **CSV:** four columns are appended after the existing ten, so the existing column positions don't move: `Operating cash flow`, `Capital expenditure`, `Free cash flow margin percent`, `Cash flow source`. When there is no margin they are blank, not zero. Sample rows say `Fictional sample`.
- **Sample:**
  - A labeled fictional value appears only for annual NVDA, TSM, GOOG, ANT, COST and MSFT. These are the tickers whose sample revenue and scorecard cash flow lines are authored together, and the values equal the sample scorecard's free cash flow margin.
  - The grid marks them "(fictional)" and the banner names them. Quarterly samples and other tickers show unavailable.

## Checks run

### Commands

From the worktree root, with `SRC` set to `scripts/check_owner_native.py`'s `SOURCES` plus `App/CompanyCashGeneration.swift`, `App/CompanyScorecardViews.swift`, `App/ResearchSamples.swift` and `App/CompanyLatestReport.swift`:

```sh
xcrun swiftc -swift-version 5 -parse-as-library $SRC tests/native/company_cash_generation_check.swift -o "$SCRATCH/check" && "$SCRATCH/check"
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

### Results

- **Foundation check:** passed, 57 assertions. It covers:
  - the annual same-filing margin and its exact inputs
  - zero and negative revenue
  - mismatched accession, interval, period end, currency and basis
  - missing or negative lines
  - annual and quarterly separation
  - six-month 10-Q cash flow against quarter revenue, and the three-month match
  - the series fallback, including capex from another filing or currency
  - agreement and conflict between sources
  - the TSMC primary document, and its preference over the index
  - no currency conversion
  - CSV header and values, with blanks when unavailable
  - sample agreement with the scorecard and sample labeling, plus no quarterly or unauthored sample
  - legacy saved-screen and library decoding, unchanged filtering, and encoding with no new key
  - minimum versus sort-only exclusion, and round trip
- **iOS 17 simulator typecheck:** all `App/*.swift` at `272073c` plus these changes passed with 0 errors, and reported no warnings in the two changed app files.
- **Mutations:** nine deliberate mutations, all caught. The first run missed "prefer filing index", so I added the both-sources TSMC case:
  - ignore statement accession
  - divide year-to-date cash flow
  - ignore statement currency
  - ignore conflicts
  - allow a quarterly sample
  - ignore the cash minimum
  - exclude missing margins when only sorting
  - prefer the filing index
  - match series points from any accession

## For the integration owner

- **Wiring the check:** to add it to `scripts/check_owner_native.py`, add this to `FEATURE_SOURCES`:

  ```python
  "company_cash_generation": ("App/CompanyCashGeneration.swift", "App/CompanyScorecardViews.swift", "App/ResearchSamples.swift", "App/CompanyLatestReport.swift"),
  ```

- **Project file:** none needed. `scripts/generate_project.py` picks up `App/*.swift`.
- **Routes:** the company and watchlist routes into `CompanyComparisonDesk` are unchanged. The initializer signature and `openFinancials` callback are the same.

## Gaps and not verified

- **Simulator and devices:** no simulator UI, real taps, VoiceOver, large text or horizontal-scroll layout check of the wider grid and footnote. No live owner-desk read either, so it's unchecked how many real issuers' latest revenue point has a same-filing statement. The likely outcome: many Q2 and Q3 quarterly rows will be "multi-quarter" and so unavailable, and annual 10-K rows should match.
- **Downgrade:** a screen saved with the new cash minimum or sort decodes in this build only. An older build would fail to decode the whole saved-screen library. This is only a concern if builds are mixed.
- **Prior-year margin:** only the current period's margin is computed. There is no prior-year margin or margin change.
- **CI:** the check is not in CI or `scripts/check_owner_native.py`.

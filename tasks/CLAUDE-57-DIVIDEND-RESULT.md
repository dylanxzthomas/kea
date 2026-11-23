# CLAUDE-57 result · Dividend research

Actual Claude Opus 5.5 run in the Claude Code desktop app on November 23 2026, on included allowance.

- **Where:** worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`, branch `claude/kea-price-alerts-56`, after notebook commit `dcb31f2`.
- **Inputs read, not edited:** the root checkout `/Users/dylanszeto/Projects/kea-development` at `80b283f`, which carries the extended-history API, notebook and cash flow statements. I read its `OwnerFinancialHistory.swift`, `OwnerFinancialHistoryView.swift`, `OwnerResearchStore.swift` and `backend/financial_history.py`.
- **Nothing else used:** no new source access, API cost, third-party package, back-end edit, generic `xcodebuild` output or simulator.

## Files

- `App/CompanyValuationViews.swift`, the only app file changed.
- `tests/native/company_dividend_history_check.swift`, new.
- `tasks/CLAUDE-57-DIVIDEND-RESULT.md`, this report.

The file uses `FinancialHistoryDepth` and `readFinancialHistory(for:depth:)`, which exist on the root/integration branch. It does not compile against this Claude branch's older `OwnerFinancialHistory.swift`, which the task anticipated. It is meant to replace the root copy directly; that copy is identical to this branch's old version.

## Behavior

### Foundation model: `DividendDeclarationHistory`

- **Comparable growth.** Company Facts keeps the latest filing for each period (`_latest_points` in the backend). A 10-K's restated comparative years therefore share one accession and one share basis. Year-over-year change is quoted only between adjacent fiscal years from the same accession; 52/53-week years count as adjacent. Otherwise the row says it was not compared: the prior year is from a different filing, or it was zero.
- **Multiyear figure.** The newest run of consecutive same-filing years gives a total change. A run of three or more years also gets a compounded yearly rate. There is no growth figure across filings or across possible splits.
- **Gaps.** An absent fiscal year becomes an explicit gap row ("not reported or not tagged; not a zero"). Growth is never bridged across a gap. An explicitly filed `0` is kept and blocks a percentage baseline.
- **Payout ratio.** Declared dividends ÷ diluted EPS only when both share period start and end, unit, accounting basis and accession. Otherwise the row reads "No same-filing EPS" or "Diluted EPS not positive".
- **Quarterly change.** Change against the year-earlier quarter is shown only when both quarters are in the same 10-Q.
- **Receipts.** Each row keeps the exact filed value text and the form, filed date, accession and original SEC URL. A "Filings in this history" list groups the receipts by accession.

### Reader

- **Range picker.** A Recent/Long term picker reads five or ten fiscal years (eight or twenty quarters). If long term fails with HTTP 400 or isn't available, it falls back to the recent read, using the same rule as Financials, and says so.
- **Year rows.** Each year row expands to its receipt: period, as-filed value, form/filed date, accession, matched EPS and the original filing link.
- **Wording.** Labels say "Dividends declared per share" and state that these are not paid amounts, ex/payment dates, market yield or split-adjusted figures.
- **Latest-year ratios.** These keep the existing AAPL/NVDA quote-share restriction and now need same-filing EPS. They carry a note that a later split would change them. The quote-unavailable compact text is unchanged. When a quote exists but the share basis isn't confirmed, a separate "can't be verified" line appears.
- **Missing dividends.** If EPS exists but no dividend tag does, the reader says that this isn't the same as no dividend.
- **What-if scenario.** Unchanged, except the input label is now "Dividends per share" rather than "Cash dividends paid per share".

### Sample

The fictional mode is separate and gets a five-year declared history: three years in one "Sample 10-K" and two older pre-split years from an earlier sample filing. Sample filings have no URL and are labelled fictional. Sample "paid" wording became "declared" for consistency. Real and sample data never mix.

## Checks run (lightweight only)

### Setup

The scratch copy was `cp -R /Users/dylanszeto/Projects/kea-development/App` into my scratchpad, minus `Assets.xcassets`. I replaced `CompanyValuationViews.swift` with this branch's copy. From that scratch root, with `SRC` set to the `SOURCES` list in `scripts/check_owner_native.py` plus `App/CompanyValuationViews.swift`:

```sh
xcrun swiftc -swift-version 5 -parse-as-library $SRC tests/native/company_dividend_history_check.swift -o /tmp/company_dividend_history_check && /tmp/company_dividend_history_check
xcrun swiftc -swift-version 5 -parse-as-library $SRC tests/native/company_valuation_check.swift -o /tmp/company_valuation_check && /tmp/company_valuation_check
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

### Results

- **Dividend check:** passed, 54 assertions. It covers:
  - same-filing growth, no growth across filings or possible splits, and the span with its compound rate
  - gap rows and filed zeros
  - payout matching across period, filing, unit and basis
  - 52/53-week adjacency
  - quarter change within one 10-Q
  - unavailable or quarterly-only metrics
  - ten-year extended depth
  - sample separation
- **Existing valuation check:** passed, unchanged.
- **iOS 17 simulator typecheck:** passed with 0 errors over all of root `App/*.swift` with this file substituted, and no warnings in this file.
- **Mutations:** five deliberate mutations were each caught by the dividend check:
  - drop the accession check on growth
  - match EPS without the accession
  - drop gap rows
  - ignore the EPS unit/basis
  - let the span cross filings

## Not verified

- **Simulator and devices:** no running simulator app, real taps or screenshots, and no VoiceOver or large-text pass. The integration owner runs the combined normal simulator app.
- **Live data:** no live owner-desk response was read. Whether each issuer's real Company Facts actually yields three-year same-filing runs is unchecked. The behavior follows the backend's latest-filing-per-period rule as read from source.
- **CI:** the new check isn't wired into `scripts/check_owner_native.py` or CI. That script belongs to the integration owner. Its `CHECKS` tuple only runs `owner_*` names, so the check would need its own entry with `App/CompanyValuationViews.swift` added to `SOURCES`.

# CLAUDE-59 result · Cash flow period comparison

An actual Claude Opus 5.5 run, in the Claude Code desktop app on November 23 2026, using included allowance only.

- **Branch:** worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`, branch `claude/kea-price-alerts-56`, after `6b1c777`.
- **Root read, not edited:** `/Users/dylanszeto/Projects/kea-development` at `7de850d` plus its uncommitted working tree at the time (Codex's in-progress edits to `OwnerFinancialHistory.swift`, `OwnerFinancialHistoryView.swift`, `EarningsCallViews.swift`). I relied on `OwnerFinancialHistory.CashFlowStatements.Report`, `Report.Field`, `amount(_:)`, `freeCashFlow` and `cashFlows(for:depth:)`, and reused `CompactSECFilingLink`, `Hairline`, `Palette`, `ResearchDate.display` and `ownerClock`.
- **Not done:** no simulator, `xcodebuild`, generic build, network, quotes, providers or paid API. No project file, Financials view or backend edit.

## Files

- `App/CashFlowComparisonViews.swift` (new): the Foundation model `CashFlowComparison`, plus `CashFlowComparisonSection` under `#if os(iOS)`.
- `tests/native/cash_flow_comparison_check.swift` (new): a Foundation check over authored reports.
- `tasks/CLAUDE-59-CASH-FLOW-RESULT.md`: this report.

This branch predates the root cash flow fields, so the new file only compiles next to the root `App/`. That is the same arrangement as CLAUDE-58.

## Rules implemented

- **Lines.** Every `Report.Field` in statement order: operating, investing, financing, capital expenditure, dividend payments and common stock repurchases. Free cash flow is last, calculated within each filing as operating cash flow less capital expenditure (the root `freeCashFlow`). A line that is absent from both columns is skipped. A line that is present in only one column shows "Not available" in the other.
- **Published values.** Each column shows the value exactly as filed. Decimal places come from the published text, and free cash flow uses the longer precision of its two inputs.
- **Differences.** Change is the current value less the prior value, and it appears only when both values exist. Otherwise the row reads "Needs both periods". Spending rows are labelled "Change in spending", and a positive change means more was spent. Nothing is labelled favourable or unfavourable, and no colour is applied.
- **Percentages.** A percentage appears only when the prior value is positive and the current value is non-negative. A negative or zero baseline, or a value that turns negative, keeps only the signed absolute difference.
- **Comparability.** A prior report is offered only if all of these hold:
  - It comes from the same SEC issuer (read from the `/Archives/edgar/data/<issuer>/` path).
  - It has the same currency (`unit`) and the same accounting basis.
  - It ends before the current period starts, so the two never overlap.
  - Both intervals are the same kind (3, 6 or 9 months, or a fiscal year), using the root validator's day ranges.
  - Their lengths differ by no more than 7 days. That allows 52/53-week years and 13/14-week quarters, but never compares a 3-month report with a 6-month year-to-date report.
- **Defaults.** The current column defaults to the latest period. The prior column defaults to the comparable report ending within 14 days of one year earlier, or else the most recent comparable report. The investor can pick any listed current period and any comparable prior, such as a sequential quarter. A stale or invalid choice falls back to the default, and the choices reset whenever the report list changes (for example, Annual ↔ Quarterly).
- **One period, or no match.** With one report, the section says there is nothing to compare yet and shows a single column. With several reports but none comparable, it says no earlier report matches this period's currency, accounting basis and length.
- **Receipts.** Each column shows its period dates and length, form, filing date, currency and basis. TSMC's original 20-F rows also show `Retrieved`. Each column links its exact source: `documentUrl` when present, otherwise the filing index, and only on `https://www.sec.gov`. When both columns come from the same document (TSMC's 2026 20-F presents 2025, 2024 and 2023), one link reads "Filing for both periods", with a note that the prior period is as presented in that filing and can differ from its original. When the two lengths differ by more than a day, a note gives both day counts.
- **Layout.** The section is one collapsible "Compare cash flow periods" group with two menu pickers. Each line is a compact label/value stack (current, prior, change) that fits an iPhone width, and it switches to stacked text at accessibility sizes. Each line is read as one combined accessibility element.

## Interface for the integration owner

In `OwnerFinancialHistorySection.content`, place this right after `cashFlowStatement(history, depth: depth)`, in both the available branch and the `filedCashFlowStatements`-only branch:

```swift
CashFlowComparisonSection(reports: history.cashFlows(for: period, depth: depth), period: period)
```

The section renders nothing when there are no reports. `CompactSECFilingLink` needs the `OwnerResearchStore` environment object, which Financials already provides. `scripts/generate_project.py` picks up `App/*.swift`. To run the check in CI, add it to `FEATURE_SOURCES` in `scripts/check_owner_native.py`:

```python
"cash_flow_comparison": ("App/CashFlowComparisonViews.swift",),
```

No additive API field is needed.

## Checks run

### Commands

`SRC` is `scripts/check_owner_native.py`'s `SOURCES` (19 files), read directly from the root checkout. I made no copy, because disk had about 220–330 MB free.

```sh
xcrun swiftc -swift-version 5 -parse-as-library $SRC App/CashFlowComparisonViews.swift tests/native/cash_flow_comparison_check.swift -o <scratch>/cash_flow_comparison_check && <scratch>/cash_flow_comparison_check
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" <root>/App/*.swift App/CashFlowComparisonViews.swift
```

### Results

- **Foundation check:** passed, 73 assertions. It covers:
  - TSMC's standalone 20-F receipt (three periods, one accession, `documentUrl`) through the root `cashFlows(for:depth:)`: the defaults, every line's values and differences, the shared source, investor choices and fallbacks
  - a 20-F original next to an older Company Facts period from another filing
  - 52/53-week years, leap years, a gap over a week, and 13/14-week quarters
  - year-to-date interim reports: 6-month versus 6-month only, a year-ago quarter preferred over the sequential one, and a 9-month report with no match
  - mismatched currency, basis, issuer, overlapping periods, interval kind, a non-SEC host, and strict dates
  - one report per period, with the later filing winning
  - zero, one and two periods, with missing rows on either side, free cash flow missing an input, and spending from a zero baseline
  - number, sign and percentage text, including large grouped values
- **Typecheck:** the iOS 17 simulator typecheck over all root `App/*.swift` plus this file passed, with no errors or warnings.
- **Mutations:** four deliberate mutations, each caught by the check:
  - ignore the interval kind (caught only after I added the 105/110-day edge assertion)
  - allow a percentage from any non-zero baseline
  - loosen the length tolerance to 30 days
  - skip the year-ago preference

## Not verified

- **Rendering:** the section was not rendered in the simulator. I did not check layout at iPhone width, Dark Mode, large text or VoiceOver.
- **Live data:** I did not run it against live Financials responses. Codex is checking live data separately.
- **CI:** the check is not yet in CI or `scripts/check_owner_native.py`.
- **This branch alone:** the branch does not compile without the root's `CashFlowStatements` model.

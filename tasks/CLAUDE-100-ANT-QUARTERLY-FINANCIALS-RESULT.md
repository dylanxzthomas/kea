# CLAUDE-100 result: Anthropic quarterly Financials

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-anthropic-quarterly-financials-100`, from `3349edd`. Not pushed.

Not changed or used: `OwnerFinancialHistory.swift`, shared transport, CIK classification, backend, sourcing or consolidated tests.

## Changes (`App/OwnerFinancialHistoryView.swift`)

- **`ANTQuarterReading`** (Foundation, the `ANT QUARTERS` block):
  - **Source:** reads only the validated `OwnerProspectusFinancials` from `readANTQuarterlyProspectus()`. The latest quarter leads, and an unknown selection falls back to it.
  - **Labels and comparison:** quarter labels ("Q3 2026") and the same quarter one year earlier, only when the filing reports it, so Q1 2026 to Q3 2026 have one and the 2025 quarters don't.
  - **Lines:** Revenue, Operating income (loss) and Net income (loss), plus the separate change in fair value of convertible notes, derivative liabilities and SAFEs.
  - **Changes:** each signed change is simply the difference of two filed values. USD amounts are formatted as billions or millions ("$16.956B", "-$567M", "+$15.574B").
- **`OwnerANTQuarterlyView`:** on ANT Company → Financials, above the existing audited annual card.
  - **Header and chart:** "Quarterly results · Unaudited · consolidated · US GAAP · USD", and a revenue bar chart of all seven quarters. Tap a bar or use the Quarter menu to select instantly; the selected bar is highlighted.
  - **Selected quarter:** its exact start and end dates, then each line as a `FinancialNumberText` with "+/−change vs Q3 2025 (prior value)" where a same quarter exists, or a note that the filing has none.
  - **Financing revaluation:** listed under "Financing revaluation, separate from operating results".
  - **Source:** "From the final prospectus filed … · unaudited quarterly figures, consolidated, USD" and **Open the original prospectus**.
  - **Other servers:** an older server (no route, or `unavailable`) shows nothing here. A failed read shows a short status with Try again. The audited annual card always remains.
  - **Nothing invented:** no synthetic numbers or trading judgment.
- **Parent:** for ANT, Financials now shows the quarterly view, then the existing `OwnerANTFiledAnnualView`. The annual data is unchanged.
- **New:** `tests/native/ant_quarterly_financials_check.swift` and `tests/native/check_ant_quarterly_financials.py`.

## What ran

- **`python3 tests/native/check_ant_quarterly_financials.py /tmp/kea-ant-quarterly-private-shape.json`: passed.** It ran against an authored seven-quarter fixture that passes the real `validate`, and against root's read-only capture, which isn't committed. It covers:
  - **Selection:** latest-first selection and fallback; all seven quarter labels.
  - **Sep 2026:** revenue $16.956B against $1.382B a year earlier (+$15.574B), operating loss $567M, net loss $23.291B, and the separate −$21.936B fair-value change (against −$9.165B).
  - **June 2026:** a $974M operating profit with a net loss, and its prior quarter.
  - **No prior:** Q4 2025 and Q1 2025 have none.
  - **Formatting:** signed USD.
  - **Older servers:** `nil` and `unavailable` give no reading.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with zero errors or warnings.
- **Not run:**
  - **Consolidated suites:** not run (root's).
  - **Simulator:** not run. ANT → Financials needs checking: chart tap and menu selection, large text, and the source link.

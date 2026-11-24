# CLAUDE-99 result: compare saved DCF cases in one place

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-dcf-case-comparison-99`, from `e31bd66`. The root worktree wasn't touched.

## Changes (`App/CompanyValuationViews.swift`)

- **`DCFCaseComparison`** (Foundation):
  - **Columns:** built only from the saved cases the editor already reads (`DCFScenario.read` with its currency filter), in Base, Downside, Upside order, using the exact `calculate()` engine. It exists only when two or more valid cases are saved. Nothing is seeded, defaulted, priced, quoted or saved.
  - **Basis:** per ADS only for TSM's saved ADS cases, matching the editor's restore rule.
  - **`changes`:** each case is compared against Base, or against the first saved case when Base isn't saved. It lists input differences in percentage points (annual growth, discount rate or WACC, terminal growth), plus changed starting cash flow, net debt or share count.
  - **Value differences:** enterprise value only in the same currency; per-unit value only in the same currency and on the same share or ADS basis. Otherwise it records the currency or basis difference and doesn't compute a difference, conversion or upside.
- **Compare cases link:** in Your scenarios, with two or more valid cases (`company.dcf.scenarios.compare`). It's a native navigation link, so Back returns to the editor with its inputs and saved cases untouched. With one case, the editor's single path is unchanged.
- **`DCFCaseComparisonView`** (read-only):
  - **Per case:** the case label, currency and per-share or per-ADS basis; annual growth, WACC and terminal growth; enterprise value; and equity and per-unit value only when net debt and the share count allow. Otherwise it explains what to add.
  - **What changed:** one plain sentence per case, for example "Downside uses annual growth 2 points lower, discount rate 1 point higher compared with Base, giving enterprise value … lower and value per unit … lower." Mismatched currency or basis is stated rather than compared.
- **Unchanged:** editing, the scenario storage keys (`kea.dcf.v1.<symbol>.<cik>`), the Treasury reference and the reported inputs.
- **New:** `tests/native/dcf_case_comparison_check.swift` and `tests/native/check_dcf_case_comparison.py`.

## What ran

- **`python3 tests/native/check_dcf_case_comparison.py`: passed.** It covers:
  - **Real save path:** the JSON save read back through `DCFScenario.read`; the exact engine; and growth −2 and discount +1 points, with enterprise and per-share differences.
  - **Too few cases:** a single case, an invalid saved case, malformed JSON, and non-JSON give no comparison.
  - **Mismatched currency:** only the growth input and the currency mismatch, with no value difference.
  - **Mismatched basis (TSM ADS vs share):** the enterprise difference is kept, with no per-unit difference. The ADS flag is ignored for other tickers.
  - **Enterprise only:** compared on enterprise value only.
  - **No Base:** the reference is the first saved case, and no third case is assumed.

  My first run failed because the fixtures used floating-point `Decimal` literals (0.07 − 0.05 isn't exactly 0.02). They now use exact decimal strings, as the editor does.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with zero errors or warnings.
- **Not run:**
  - **Long combined suites:** not run.
  - **Physical device or simulator:** the UI check is root's job: with two or three saved cases, open Compare cases, read it at large text sizes, then go Back to the editor.

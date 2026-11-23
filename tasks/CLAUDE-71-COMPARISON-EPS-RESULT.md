# CLAUDE-71 result: compare reported diluted EPS

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-comparison-eps-71` from integration revision `87b8abb`; CLAUDE-70 (`f674d8e`) is preserved on `claude/kea-filing-alert-topics-70`.

Not changed or used:
- backend, alert types, app target, deployment, credentials or production state;
- Release builds, signing or installation (left to integration for the consolidated device build);
- network or paid calls.

## Files

- **`App/CompanyViews.swift`:**
  - new `ComparisonEPS`, placed after `ComparisonFigures` inside the region the comparison harnesses compile;
  - `ComparisonFigures.eps` and `epsSource`;
  - the loader binds the company;
  - three new table rows and EPS notes;
  - extended CSV.
- **`tests/native/company_comparison_check.swift`:** a new EPS section. All earlier assertions are unchanged.

## Behavior (Compare → comparison table)

### Data

- EPS comes from the same validated Financials receipt the comparison already loads per company. There are no new requests.
- **Supplemental reports:** where a supplemental report (TSMC 6-K, Anthropic 424B4) replaces the figures, EPS shows "Not in this report".

### Binding

- **Listing:** `ComparisonFigures(history:quarterly:company:)` requires the receipt to name the displayed ticker *and* CIK; otherwise EPS shows "Unavailable".
- **Fiscal interval:** EPS must match the displayed revenue period's exact start and end. An EPS row with only the same end date doesn't count.
- **Unit and source:** the unit must be `<ISO currency>/shares`, and the source must be an HTTPS `www.sec.gov` link.
- **Disagreeing rows:** rows for the interval with different values show "Filings disagree". Identical repeats are fine.

### Rows

- **Diluted EPS:** e.g. "USD 2.94". If the EPS basis differs from the revenue basis, it's appended, e.g. "USD 2.94 (IFRS)".
- **EPS vs prior year:** e.g. "+1.75 from 1.19 (Jan 28, 2024)". The prior is exactly one period of the same series, ending a year earlier (±7 days) with a duration within 7 days. Otherwise it reads "No comparable prior". The change is an absolute per-share figure, so loss periods stay meaningful.
- **Missing EPS:** the cell says why ("Not reported", "Not for this period", "Filings disagree", "Not in this report", "Unavailable", or "None (fictional)" in the sample). The company's other figures are unaffected.
- **EPS source** (live only): "Same filing", or an **EPS filing** link to the separate validated statement's original document.
- **Dates, basis and currency** stay visible through the existing "Period ending" and "Basis" rows, plus the currency in each EPS value.
- **Note:** "Diluted EPS is each company's own reported figure for the period shown, with the prior-year change from the same series. It isn't ranked across companies.", followed by one line per company without EPS (not for the fictional sample). There's no ranking, sorting or screening by EPS, and no implied share counts.

### CSV

Seven columns are appended after the existing ones, so earlier column positions are unchanged:

- Diluted EPS
- EPS unit (e.g. "USD per diluted share")
- EPS accounting basis
- EPS prior-year period end
- EPS prior-year change per share
- EPS original source
- EPS note: the missing reason, "No comparable prior-year period", or "No figures"

The existing `=+-@` formula escaping still applies.

### Sample

- Fictional figures carry no EPS ("None (fictional)"). The CSV says "The fictional sample has no EPS." alongside "Fictional sample".

### Preserved

- Saved peer groups, named screens, screener scope, peer shortcuts, the selection limit and CSV export. The three comparison checks pass unchanged.

## Checks

- **`python3 tests/native/check_company_comparison.py`: passed.** It now also covers:
  - **Bound EPS:** same-filing EPS for the exact interval, with currency, unit, basis, and the prior period, value, change and source.
  - **Separate statement:** EPS from a separate statement keeps its own link.
  - **Missing EPS:** no EPS metric, which keeps revenue and growth; another period only; the same end with a different start; conflicting restated values; identical repeats allowed; an off-site URL; a non-per-share unit.
  - **Prior year:** none; two disagreeing priors; a quarter-length stub; a loss prior giving an absolute change.
  - **Listing:** an IFRS basis shown; another listing's receipt (wrong ticker or CIK) not bound.
  - **Sample:** a fictional sample row has no EPS.
  - **CSV:** the EPS header, values, unit, basis, prior, source, missing notes, and "No figures"; every row has the header's column count, checked with an RFC 4180 field counter; the fictional CSV note.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - matching by end date only;
  - ignoring the listing;
  - accepting several priors;
  - never giving a separate source link.
- **Other checks:**
  - `python3 tests/native/check_screener_scope.py` and `python3 tests/native/check_saved_comparisons.py` passed.
  - `python3 scripts/check_owner_native.py` passed (full suite).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings.

## Remaining boundaries

- **Not run:** simulator, device, Release build, signing and installation, which are left to the consolidated integration build.
- **Real data:** not exercised; the EPS checks use authored NVIDIA-shaped rows. Which companies show EPS depends on each live Financials receipt's `diluted_eps` supplemental metric.
- **Quarterly:** uses the quarterly EPS series by the same rules. A company whose quarterly EPS isn't in the receipt shows "Not reported" or "Not for this period".
- **Suggested walk:**
  1. Compare NVDA, AMD and AVGO, Annual, then Quarterly.
  2. Check the EPS, EPS vs prior year and EPS source rows, and open an EPS filing link where it differs.
  3. Export CSV and confirm the EPS columns.
  4. Reopen a saved group.
  5. Change the screener scope; the table is unchanged.
  6. Sample mode shows "None (fictional)".
  7. Large text: the table scrolls horizontally.

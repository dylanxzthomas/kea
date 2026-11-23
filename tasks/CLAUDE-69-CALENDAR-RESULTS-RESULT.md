# CLAUDE-69 result: verified results in the earnings calendar

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-calendar-results-69` from `3ca3bb5`; CLAUDE-68 is preserved on `claude/kea-saved-comparisons-68`.

Not changed or used: backend, `App/CompanyViews.swift`, project generation, private runtime, deployment, network, real user records and paid calls.

## Files

- **`App/EarningsCalendarViews.swift`:**
  - new `EarningsCalendarResult`;
  - `EarningsCalendarEvent` gains `result` and `resultWithheld`;
  - `releases(_:archived:companies:now:)`;
  - the row summary and **Reported results** detail;
  - loading the archived releases from the existing history reads.
- **New:** `tests/native/calendar_results_check.swift` and `tests/native/check_calendar_results.py`.
- **`tests/native/check_earnings_calendar.py`:** now also compiles `App/CompanyLatestReport.swift`. Since CLAUDE-66, `PrivateWatchlistViews.swift` uses `WatchlistRevenue`, which lives there, so this runner no longer compiled. No expectation changed.

## Behavior (Updates → Earnings calendar → Reported)

### Data

- Reads only the receipts the calendar already loads:
  - the filing-watch receipt;
  - each covered company's financial history (one read per company, as before), whose validated `earningsReleases` now also feed release rows.
- One row per filing (`sec:<CIK>:<accession>`). There are no new requests.

### Result

- **Source of figures:** `OwnerFilingWatch.Item.verifiedRevenue` and `verifiedDilutedEPS` on that filing item only. These existing validators bind figures to the issuer, accession, 8-K, exhibit folder, source hash and comparable quarters.
- **Pairing:** revenue and diluted EPS are paired only when they share the exhibit, currency and both quarter ends. Otherwise EPS isn't shown, and the detail says why.
- **Partial results:** a revenue-only result is shown. EPS-only is supported by the pairing rule, although the current EPS validator always requires the same verified exhibit as revenue.
- **Year over year:** compares only the two quarters in that exhibit. Revenue shows the percentage change; EPS shows the per-share change, so loss quarters stay meaningful.
- **Never shown:** estimates, surprises, price impact or availability claims.

### Conflicts

- **Two records of the same filing** (monitor and archive) must agree on ticker, form, document and filing date, and must carry identical verified figures.
- If they don't, the row stays, shows "Reported figures differ between records of this filing, so none are shown.", and shows no period or figures.
- A filing ID naming another issuer, or an uncovered company, never appears.

### Row and detail

- **Row:** unchanged date, "TICKER · Earnings release", and "Period ended …", plus one terse line, e.g. "Revenue USD 57.01B, +62.5% YoY · Diluted EPS USD 1.30".
- **Row links:**
  - The row still opens company research in the Updates tab, so calendar return context is unchanged.
  - **Original SEC document** now opens the filing's own document. Previously, for releases with verified revenue, this link opened the exhibit.
- **Reported results** (collapsed by default) shows:
  - the quarter end compared with the prior-year quarter end from the same exhibit;
  - revenue current, percentage change and prior;
  - diluted EPS current, per-share change and prior, or why it's missing;
  - a separate **Original earnings exhibit** link to the exact exhibit URL.

### Unchanged

- Upcoming issuer dates (TSMC monthly sales, the Broadcom call), reminders, TSMC monthly revenue results, the TSMC filed quarter, 10-Q/10-K filing rows, filters, month navigation and samples. Upcoming and sample events never carry results.

## Checks

- **`python3 tests/native/check_calendar_results.py`: passed.** It uses authored, SEC-shaped receipts decoded through `ResearchJSON` and covers:
  - **Same-filing pairing:** NVDA revenue and EPS; YoY equal to the exhibit's own quarters; the EPS change; the summary text.
  - **Exact exhibit opening:** the result's exhibit is the exact exhibit URL, and the row's source is the filing document, kept distinct.
  - **Partial figures:** revenue-only (no EPS, or EPS from other quarters); EPS-only via the pairing rule; EPS withheld for another exhibit, quarter or currency; a loss-per-share change.
  - **Unavailable figures:** a bad source hash, or no figures. The release row remains, with no result and no period.
  - **Conflicting issuers:** a filing ID naming another CIK; an uncovered company.
  - **Archived releases and conflicting records:**
    - an identical monitor and archive record makes one row;
    - an archive-only release adds its row;
    - a record with different amounts, document or filing date is withheld.
  - **Unchanged upcoming dates:** the schedule count, Upcoming and Reported filtering, `monthlyResults` and samples all carry no results.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - taking the first result despite conflicts;
  - pairing EPS from another exhibit;
  - linking the row to the exhibit instead of the filing.
- **Existing checks:**
  - `python3 tests/native/check_earnings_calendar.py` (sources repaired) passed.
  - The reporting reminder check (`check_owner_native` feature `reporting_reminder`, compiled and run alone) passed 83 assertions.
- **iOS Swift typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`.

## Not verified

- **UI walk:** not run. The disk is at 100% (about 2.8 GB free), and no current derived data exists for this base, so a walk would need a new build.
- **Suggested walk** (connected private desk):
  1. Updates → Earnings calendar → **Reported** → November 2026.
  2. The NVDA, AAPL and GOOG earnings release rows show the one-line result.
  3. Expand **Reported results**: quarter ends, revenue and EPS with their prior values, and **Original earnings exhibit** opening the exact `.htm` exhibit.
  4. **Original SEC document** opens the 8-K.
  5. Back returns to the calendar month and filter.
  6. **Upcoming** still shows TSMC and Broadcom dates and reminders.
  7. The sample calendar is unchanged.
  8. Large text: rows wrap.
- **Real receipts:** not exercised. Which companies show results depends on the monitor and archive (currently AAPL, GOOG and NVDA are verified issuers).

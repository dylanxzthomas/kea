# CLAUDE-64 result: reported earnings scorecard

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-reported-earnings-scorecard-64` from `3a66f10`. The Saved search commit `04a6068` is untouched on `claude/kea-saved-research-search-63`. No backend or contract changes, model or provider calls, credentials, private user data, production data or physical device.

## Files

- `App/AnalystCoverageViews.swift`: the new `ReportedEarningsScorecard` model (Foundation) and the reworked Earnings & estimates view.
- `tests/native/reported_earnings_scorecard_check.swift`: new focused Foundation check.
- `tests/native/analyst_coverage_check.swift`: one stale count corrected. It expected 10 issuer earnings periods; `3a66f10` lists 15, so the check failed before this change.

## Behavior (Company → Research → Earnings & estimates)

### Reported quarters (connected)

The section comes first and is built from the single validated Financials history read the screen already makes. There is no extra request; the estimate comparison reuses the same read.

- **Identity:** the history must match the company's exact symbol and SEC issuer ID (CIK), or the section stays unavailable.
- **Quarters:**
  - Each row is a fiscal quarter of 77–105 days with an exact decimal value.
  - Its original filing must be an HTTPS `www.sec.gov` URL with no credentials or query, filed on or after the quarter end.
  - When two rows for the same interval conflict, both are dropped.
  - The 8 most recent quarters are shown, newest first.
- **Pairing:** revenue and diluted EPS appear as one result only when fiscal interval, accession, filing URL, accounting basis and currency all agree.
  - Otherwise both are shown with their own form, filed date, accession and "Original SEC filing" link, and a note explains the split.
  - Revenue-only and EPS-only quarters are kept and labelled.
  - A coverage line counts quarters with both figures from one filing, single-metric quarters and quarters from separate filings, and shows when the SEC data was retrieved.
- **Prior year:** the comparison uses exactly one reported quarter of the same series, so currency and basis agree.
  - That quarter must end one year earlier within 7 days, to allow for 52/53-week fiscal years, and have a duration within 7 days.
  - Revenue shows year-over-year growth only from a positive base. Otherwise it gives the prior amount and says growth isn't calculated.
  - EPS shows the absolute per-share change and the prior value, which keeps loss quarters meaningful.
  - A "Prior-year SEC filing" link opens the prior quarter's own filing.
  - With zero or several candidate quarters, it says no comparable quarter is available.
- **Quarter control:** compact chips (month and year of the quarter end) select a quarter on this screen only. Each chip's accessibility label is "Quarter ended <date>".
- **Numbers:** `FinancialNumberText` keyed by issuer, metric, interval, currency, basis and accession, so switching quarters replaces values rather than animating between them. The compact amount (e.g. USD 57.01B) is shown with the exact reported amount beneath it.
- **Unavailable or disconnected:** a plain explanation and the existing "Browse SEC filings" link.

### Unchanged or kept separate

- **Earnings-exhibit EPS path:** unchanged (`CoveredEPSExhibit`, its original exhibit link and its newer-than-filed rule).
- **Analyst estimates:** in their own section below the reported results.
  - The next-period estimate and opinions are as before.
  - Connected mode lists "Reported EPS vs consensus" only for quarters a real provider's estimate matches.
  - With no provider, it says reported results come only from SEC filings, and the example button remains.
- **Sample mode:** keeps its labelled fictional banner and fictional EPS/estimate list. The reported scorecard is not shown in sample mode.

## Checks

- **New scorecard check: passed.** Build it with the 25 Foundation-only `App/*.swift` sources, excluding `CompanyCashGeneration.swift`, plus `App/EarningsCallViews.swift` and `App/AnalystCoverageViews.swift`, with `-swift-version 5 -parse-as-library -D DEBUG`. It covers:
  - pairing by filing, basis and currency, including the same accession with a different document URL;
  - split and partial coverage counts;
  - wrong symbol, wrong CIK, unavailable status and nil history;
  - non-SEC, HTTP, query-string, early-filed, annual and 6-month rows;
  - ambiguous duplicates;
  - unique, duration-compatible prior-year matches, including two candidates, a negative base and a two-month stub;
  - the 8-quarter limit, text formatting and the exhibit path.
- **Existing analyst check:** passed after the count correction.
- **iOS typecheck:** Debug `generic/platform=iOS Simulator` build succeeded.
- **Simulator view (temporary, outside the project):**
  - **Setup:** a scratch copy added a launch flag that opens Earnings & estimates on NVDA with fixture history (the SEC-shaped rows used in the check). It also added a UI-test target that taps the quarter chips. Neither is in this commit.
  - **Result:** on the Claude-owned simulator "Claude38 Kea Combined", the test passed at Large and accessibility-large text. It asserted the paired quarter (+62.5% revenue, +1.53 USD per share), the split quarter's note and its separate accession, the revenue-only disclosure, the coverage line and the analyst section.
  - **Visual check:** screenshots showed the values wrapping rather than truncating, and every SEC link reachable.
  - **Cleanup:** the scratch app was uninstalled afterwards, and the simulator is at Large text.

## Not verified

- **Real connected history:** the private connection was not used. Real issuers whose Financials history uses other units, bases or forms (e.g. TSM IFRS/TWD, 20-F or 6-K filers) were not walked through. Such data should fall back to separate or unavailable presentation, as the check exercises, but this is unconfirmed.
- **Opening the SEC links:** they use the existing `CompactSECFilingLink`, but no taps through to Safari were made.
- **Also not checked:** VoiceOver speech, the physical iPhone and an unsigned Release build.

# CLAUDE-96 result: declared income in the linked-portfolio calendar

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-income-calendar-96`, from `608c555`.

Not changed or used: `PortfolioPositions.swift`, `InvestorDigestViews.swift`, backend or API, paid calls or account actions.

## Changes (`App/EarningsCalendarViews.swift`)

- **`EarningsCalendarDividend`** (Foundation): an upcoming declared cash distribution for a held issuer, per share or per ADS only. It never computes portfolio cash or entitlement.
  - **Supported issuers:** `supported` and `uncovered` use exact held identity: TSM (NYSE ADS, CIK 0001046179) and NVDA (CIK 0001045810), by ticker and issuer. Every other held company, including both GOOG and GOOGL, is listed as having no dividend source.
  - **TSM (`tsmRows`):** reads a validated `IssuerDividendSchedule`. Each row has the estimated USD amount per ADS, the issuer's record, payment and ex-dividend dates, and the original TSMC announcement. A stale source labels its rows; an unavailable source has none.
  - **NVIDIA (`nvidiaRows`):** reads `earningsReleases` from Financials through `verifiedCashDistribution(now:)`. Each row has USD per common share, the published date and the exhibit, and no ex-dividend date. The source state uses the Financials read time. Financials without releases counts as unavailable.
  - **Upcoming only:** rows keep payment days from today onward by exact UTC calendar day, ordered by payment day, then company.
- **`EarningsCalendarView`** (linked scope only):
  - **Selector:** a compact **Reports / Dividends** selector under "Holdings in …". Reports is the default, and the choice is view state only.
  - **Dividends:**
    - **Hidden:** the month and Upcoming/Reported controls.
    - **Reads:** one source request per exact held dividend issuer, sending only the company (`readIssuerDividends` or `readFinancialHistory`). No account name, ID, shares, positions or balances.
    - **Coverage:** each issuer's state (checked, stale, unavailable, couldn’t be read), "No dividend source in Kea: …", and a note that amounts are as declared per share or ADS, not what the accounts receive.
    - **Rows:** grouped by payment day, each with **Open original source** through the calendar's existing source viewer.
    - **Other states:** sample, disconnected, empty or unreadable scope, no supported holdings, no upcoming dividends, and Try again after a failure.
  - **Clearing results:** results are keyed to the session, issuers and retry, so a scope or session change discards them. A session change also closes an open source.
  - **Unchanged:** Reports, the broad and manual portfolio calendars, and their routes.
- **New:** `tests/native/linked_dividends_check.swift` and `tests/native/check_linked_dividends.py`.

## What ran

- **`python3 tests/native/check_linked_dividends.py`: passed.** It covers:
  - **Coverage:** supported and uncovered issuers (a wrong CIK, GOOG and GOOGL, AAPL).
  - **TSM only:** the past October payment is excluded, and the January row has an estimated USD 0.85 per ADS, its dates and the announcement.
  - **NVIDIA only:** USD 0.25 per share, the published date and exhibit, and no ex-dividend date.
  - **Order:** by payment day.
  - **Source states:** unavailable, stale (rows labeled), failed, another issuer's schedule refused, and Financials without releases.
  - **Past payments:** an unverifiable or past payment is excluded, and so is a later read day after the payment.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero errors or warnings.
- **`python3 tests/native/check_earnings_calendar.py`:** passed (existing calendar).
- **Not run:**
  - **Long combined suites:** not run, as instructed.
  - **App flows:** left for root to verify: Portfolio → Upcoming reports → Dividends for All accounts and one account, opening and returning from a source, and switching session.

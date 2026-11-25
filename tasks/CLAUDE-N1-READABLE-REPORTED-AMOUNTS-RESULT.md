# CLAUDE-N1 result: Readable amounts when a release doesn't state its currency

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-reported-amounts-n1`, from `79f237c` (CLAUDE-118). Not pushed. Presentation only: no figure, receipt or validation changed, and no currency was added.

## Changed

- **`App/CompanyLatestReport.swift`:** a new `ReportedAmountText.compact(_:currency:locale:)`, the one rule. It gives "USD 115.84B" with a proven currency and "115.84B reported" without one. `WatchlistRevenue.displayAmount` uses it.
- **`App/InvestorDigestViews.swift`:**
  - `InvestorDigest.revenueText` uses the same rule;
  - `DigestBriefingScript.spoken` reads "57.01B reported" as "57.01 billion, as reported".
- **`App/AutomatedFilingUpdates.swift`:** the connected release figure ("94,930 million USD" / "94,930 reported millions") uses the same rule.
- **`App/UpdatesViews.swift`:** the "What changed" lead card shows the number large and "reported" small beside it.
- **Tests:** `company_latest_report_check.swift` and `investor_digest_check.swift` were updated to the new wording, and one spoken case was added.

## Before and after (simulator, own "Fable13 iPhone 17", signed out, included SEC data)

| Place | Before | After |
|---|---|---|
| Updates › Now lead card (38 pt) | "115,844 million (reported)" | "115.84B" with small "reported" |
| Today › Followed companies › NVIDIA | "115,844 million (as reported)" | "115.84B reported" |
| Updates rows (AAPL, GOOG releases) | "114,477 million (reported)" | "114.48B reported" |

Screenshots: `tasks/CLAUDE-N1-screens/` (`00-before-*`, `01-updates`, `02-today`).

## What ran

- **iPhone source typecheck:** zero errors.
- **Passed:**
  - `check_company_latest_report.py`;
  - the investor digest check (with its sources, including the spoken briefing);
  - `check_reported_revenue_watch.py` (60);
  - `check_today_filing.py` (37), `check_followed_rows.py`, `check_filing_hero.py`, `check_updates_upcoming.py` and `check_updates_reconnect.py` (9).
- **Simulator UI test:** passed for the Today NVIDIA row label and the Updates figures.

## For root (Codex)

- **Earnings views still use their own wording.** `EarningsCalendarResult.revenueText` and the earnings-call views say "115,844M reported" and "Reported millions". Switching them to `ReportedAmountText.compact` would make every currency-less amount read the same way. They are your files, so they are untouched here.

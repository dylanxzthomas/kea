# CLAUDE-95 result: upcoming source-backed reporting dates in the portfolio audio and transcript

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-audio-calendar-95`, from the CLAUDE-94 commit `9ffce8d`.

Not changed or used: `PortfolioPositions.swift`, `EarningsCalendarViews.swift`, backend, contracts, dividend research, paid calls, credentials or signing.

## Changes (`App/InvestorDigestViews.swift`)

- **`DigestBriefingScript.UpcomingReport`:**
  - **Scope:** the scope's companies map to supported issuer-calendar tickers by exact issuer CIK (`IssuerCalendarReceipt.issuersBySymbol`), so two listings of one issuer yield one calendar.
  - **`block(_:scope:briefingDay:now:)`:** uses only an already validated `issuer-calendar-v1` receipt and only sources with `status: checked`. It keeps in-scope events from now through the 14 days starting at the briefing day, at most 3, sorted by start, one per event ID.
  - **Not spoken:** stale, unavailable or missing sources are reported as incomplete, and their events aren't spoken. A failed read gives no events and marks the whole scope incomplete.
  - **`sentence`:** the company name, the event type (earnings call, or monthly revenue report) and the local date, plus the fiscal period or month as published. It never includes a time.
- **`make(…, upcoming:)`:**
  - **Segments:** one segment per event, with transcript text identical to the speech, each linking its issuer source through the existing transcript source action.
  - **Empty and incomplete:** "Upcoming reports: no verified upcoming dates in the next two weeks." when none are found, and "The issuer calendar for … couldn’t be confirmed for this briefing." when a source wasn't checked.
  - **Sample:** a sample briefing ignores the block, so no real events are mixed in.
- **`InvestorDigestView`:**
  - **Toggle:** opt-in **Include upcoming reports**, saved under `kea.digest.upcomingReports.v1` as a Boolean only.
  - **What it reads:** only for today's live briefing, connected and not a sample. It calls `OwnerResearchStore.readReportingCalendar` with only the scope's supported exact tickers: no quantities, labels, account IDs or balances.
  - **Scope changes:** the read is keyed to the session, scoped companies and day. Changing accounts, the watched scope, the day or the toggle cancels the earlier read or keeps it from being shown, and the existing speech key stops playback.
  - **Status lines:** reading, the number of dates added, no verified dates, no issuer calendar for these companies, and today's briefing only. Pull to refresh rereads it.
- **New:** `tests/native/digest_upcoming_reports_check.swift` and `tests/native/check_digest_upcoming_reports.py`.

## What ran

- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero errors or warnings.
- **`python3 tests/native/check_digest_upcoming_reports.py`: passed.** It covers:
  - **Selection:** the next three of four in-window events.
  - **Sources:** a stale TSM source reported and its event not spoken; a failed read.
  - **Window:** an event beyond 14 days excluded; a later briefing day moves the window.
  - **Scope:** only in-scope issuers; no calendar for AAPL; two listings of one issuer counted once.
  - **Script:** transcript equal to speech, with no times and with source links; the status line; the empty line; the monthly-sales sentence.
  - **Sample:** no real events.
  - **Opt-out:** nothing added when the toggle is off.

## Not run

- **Not run:**
  - **Full native suite:** not run, because of the pre-existing `investor_digest` test compile issue that Codex is fixing.
  - **Mutation testing:** not run.
  - **Simulator or device:** not run.
- **Simulator walkthrough for root:** in Portfolio updates for today, turn on **Include upcoming reports**. The transcript and audio should add up to three dated issuer events with their sources. Then switch accounts or the day mid-playback and confirm the briefing stops and the earlier scope's dates aren't shown.

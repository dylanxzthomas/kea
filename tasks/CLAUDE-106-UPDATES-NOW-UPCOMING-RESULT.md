# CLAUDE-106 result: Updates · Now and Upcoming

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-updates-now-upcoming-106`, from `90084a1`. Not pushed. Only `App/UpdatesViews.swift` changed, plus new checks, screenshots and this note.

Not changed: Portfolio, backend, contract, `OwnerResearchStore`, the earnings calendar, reminders, `AutomatedFilingUpdates`, the filing-check store, or any connection flow.

## What it does

Updates now has pinned **Now** and **Upcoming** text tabs. The choice is kept per window in `@SceneStorage`, so leaving Updates and coming back reopens the same tab.

**Now** leads with the latest verified company changes:
- "What changed" (automatic filing updates when connected, or the connection prompt);
- the manual SEC check;
- the Watchlist digest, News & alerts, Price alerts and Followed stock filings rows;
- Private briefs and the research feed, all unchanged.

The Earnings calendar row moved to Upcoming.

**Upcoming**, for the companies the reader follows (the same `PrivateWatchlistSelection` scope that Today and the calendar use):
- **Next report card.** Following the Cosmos hierarchy, a large, light, anchored countdown numeral sits beside the company, event, exact local time, period and confirmation time. The number is whole local days to the confirmed date; on the day itself it shows the event time. It is computed only from the confirmed date: no count-up or invented activity. The card has Remind me (the existing `ReportingReminderControl`) and the issuer's own calendar announcement. Tapping the company opens its Research.
- **Also this week.** Calendar-style rows with a date tile (weekday plus a light day numeral), grouped within a seven-day local window.
- **Quiet week.** The card becomes "Next confirmed · after this week", and the page says "Nothing is confirmed for your companies this week." With nothing confirmed at all, it shows "No confirmed reports ahead" and points to Last reported.
- **Last reported.** Each followed company's latest verified SEC earnings release from the filing monitor's retained receipt (`EarningsCalendarEvent.releases`). It shows reported figures when verified and links the original SEC document.
- **Honest coverage line.** For example: "For the 5 companies you follow. Kea confirms future dates from AMD, Broadcom and TSMC calendars. For NVDA, ANT, AAPL, GOOG, see each company's last report below or in Research." Only those three issuers have a checked schedule source (`IssuerCalendarReceipt.issuersBySymbol`).
- **States:**
  - schedule read failed: a caution notice plus "Check again";
  - disconnected: the existing connection prompt;
  - sample mode: an explanation pointing to the calendar's fictional dates;
  - no followed companies: a route to Today.
- **The Earnings calendar** stays one tap away on every state.

**Data:** a single `readReportingCalendar` for the followed covered issuers, then `readFilingWatch` once. Both are keyed by session and followed scope, so a session switch or follow change discards older replies. No model, paid or new source call was added.

## Files

- `App/UpdatesViews.swift`
- `tests/native/updates_upcoming_check.swift`, `tests/native/check_updates_upcoming.py`. These extract the `// BEGIN FOUNDATION UPDATES UPCOMING` block, the same pattern as the reconnect check.
- `tasks/CLAUDE-106-screenshots/`

## What ran

- **`check_updates_upcoming.py`: passed.** It covers:
  - the followed-only scope, including other issuers and future filings left out;
  - local-day grouping across a UTC midnight;
  - the 8th-day boundary;
  - stable ordering for events at the same time;
  - next confirmed shown only for a quiet week;
  - one latest release per company, newest first, with its limit;
  - the coverage list in followed order;
  - day labels;
  - countdown values (today shows the local time, tomorrow, a cross-midnight case in Chicago, 16 days);
  - scope and coverage text.
- **Mutation check:** dropping one-release-per-company failed the check (line 109); restored and confirmed with `cmp`.
- **`check_updates_reconnect.py`: 9 passed.**
- **iPhone source typecheck:** zero errors or warnings.
- **Simulator UI-test taps: passed.** These ran from a scratch copy outside the repository with a temporary `KeaUITests` target, on my own simulator "Fable13 iPhone 17", in dark mode. The authored issuer-calendar replies had invented TSMC dates relative to launch time, under the default followed scope. Three scenarios:
  - **Week:** Now shows What changed and the tool rows, and no calendar row. Upcoming shows the "2 days" card, one "Also this week" tile, two reminder controls, the scope and coverage line, and the calendar link. Today then Updates returned to Upcoming. The calendar opened, and Back returned to Upcoming.
  - **Quiet week:** the "10 days · Next confirmed · after this week" card and the quiet-week line.
  - **Calendar unavailable:** the caution notice with "Check again", plus the coverage line and calendar link.
- **Not exercised in the UI:** Last reported, because there was no authored filing-watch receipt; its selection rule is covered by the check above and reuses `releases`. Also not run: a live desk, a real reminder permission prompt, VoiceOver, larger Dynamic Type, a physical iPhone and a Release build.

## Follow-up worth considering

Now is still a stack of rows and text sections (see `now.png`). Giving it the same treatment would mean a featured latest-change card with its key reported figure in the anchored numeral style. That touches `AutomatedFilingUpdates` and the shared filing rows, so it needs root's agreement on ownership first.

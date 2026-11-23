# CLAUDE-72 result: reporting dates for a named portfolio

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-earnings-calendar-72` from `a67ee3c`; CLAUDE-71 is preserved as `4066460`.

Not done or used: extra network requests, paid models, backend, signing, or a Release build.

## Files

- **`App/EarningsCalendarViews.swift`:**
  - `EarningsCalendarPage.portfolioPrefix`, `portfolioFilter(_:)` and `portfolioID`;
  - `CalendarPortfolio` and `EarningsCalendarPortfolioScope` (Foundation);
  - the view reads `PositionBook` once;
  - a Portfolios section in the existing Company menu;
  - the coverage note and explicit empty states.
- **`tests/native/earnings_calendar_check.swift`:** a new `portfolioChecks()` section. All earlier assertions are unchanged.

## Behavior (Updates → Earnings calendar)

### Picker and storage

- **Picker:** the existing **Company** menu gains a **Portfolios** section listing each locally saved book by name (outside sample mode).
- **Stored filter:** `portfolio:<book id>`. No ticker can start with that prefix, so saved ticker, "all" and "following" selections keep their meaning. A bare `portfolio:` isn't treated as a portfolio scope.

### Scope

- **Which holdings count:** only tickers held in the selected book.
- **Directory binding:** each holding binds to the validated company directory by exact ticker, and must be exactly one listing. This uses the connected registry, or the public directory when disconnected.
- **Coverage:** the calendar's covered companies are matched by SEC issuer (CIK). A GOOGL holding therefore finds the covered Alphabet issuer's events.
- **One row per event:** events are deduplicated by event identity, so two share classes in scope show one row per filing.
- **Unchanged event data:** confirmed upcoming issuer dates, reported events, event IDs, original sources, results, reminders (`ReportingReminderCleanup` still sees every event) and month navigation are exactly as in the All scope, just filtered.
- **Data:** the scope only filters what covered calendar loading already read. The only extra read is the local portfolio file.

### Coverage note

- "Without calendar coverage: COST, VOO, …" lists held tickers whose issuer isn't in calendar coverage, plus tickers that aren't exactly one directory listing (unknown, lowercase, ambiguous).

### Explicit states (never widened, always "Show all covered companies")

- **Removed or not on this device:** "This portfolio is no longer saved on this device." The menu shows "Unavailable portfolio".
- **Renamed:** the scope is bound by book ID, so it keeps working and shows the new name.
- **Empty:** "<name> has no holdings yet."
- **No covered holdings:** "None of <name>'s holdings have calendar coverage."
- **Unreadable portfolio file:** "Saved portfolios couldn't be read on this device, so this scope can't be applied."
- **Reading:** "Reading portfolios" while the local file is read.
- **Sample calendar:** "Portfolio scopes use your own holdings, so they aren't used in the sample calendar." Portfolios aren't listed in the sample picker, and the live and sample pages keep their own saved filter.

## Checks

- **`python3 tests/native/check_earnings_calendar.py`: passed.** The new cases cover:
  - **Stored filter:** the prefix round-trips through the saved page; "all", "following", "TSM", "BRK.B" and a bare `portfolio:` keep their meaning; a portfolio filter is never read as a ticker.
  - **Holding binding:**
    - GOOGL reaches the covered Alphabet issuer, and TSM binds;
    - COST is uncovered if outside coverage;
    - VOO and lowercase `tsm` are unknown, and duplicate holdings collapse;
    - a ticker listed twice in the directory is ambiguous and excluded.
  - **Events:**
    - with both share classes in scope, one row per filing, and an unheld issuer excluded;
    - upcoming TSMC dates have the same IDs and sources as the All scope and fall in the right month.
  - **States:** empty, no covered holdings, removed, unreadable, loading, renamed (bound by ID), and sample never using holdings.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - widening a missing book to all;
  - matching coverage by ticker instead of issuer;
  - no per-event deduplication;
  - sample mode using holdings.
- **Other checks:**
  - `python3 tests/native/check_calendar_results.py` passed.
  - `python3 scripts/check_owner_native.py` passed, including the 83 reporting reminder assertions.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.

## Limits

- **Not run:** simulator or device, and no Release build. Root handles the consolidated build and the service cutover.
- **Real data:** not exercised. The checks use authored books and the built-in directory; real holdings, coverage and dates depend on the device.
- **Same book changed in Portfolio:** if a book is renamed or edited while the calendar stays open, the calendar picks up the change when it's next opened; the local file is read once per appearance.
- **Suggested walk:**
  1. Create a book with GOOGL, TSM and VOO.
  2. Updates → Earnings calendar → Company → Portfolios → the book.
  3. Upcoming shows the TSMC sales dates with reminders, and "Without calendar coverage: VOO." appears.
  4. Reported shows Alphabet and TSMC rows once each.
  5. Rename the book: the scope persists.
  6. Delete the book's holdings: "<name> has no holdings yet." appears, with Show all.
  7. The sample calendar lists no portfolios.

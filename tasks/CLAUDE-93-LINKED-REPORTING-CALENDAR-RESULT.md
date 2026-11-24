# CLAUDE-93 result: upcoming reports for the selected brokerage accounts

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-linked-reporting-calendar-93`, from `55090b6` (CLAUDE-92) in the same worktree.

Not changed or used: backend, issuer financial sources, network setup, providers, signing, installation, paid calls or integration merges.

## Changes

- **`App/EarningsCalendarViews.swift`:**
  - **`EarningsCalendarLinkedScope`** (Foundation): the selected linked accounts' holdings, passed in memory only. It holds the title shown on screen, bound directory companies, unbound tickers, and account, unreadable and empty counts. It never holds account IDs, amounts or positions.
    - **Matching:** events bind by SEC issuer, so GOOG or GOOGL reaches Alphabet's dated sources.
    - **Coverage notes:** "Without calendar coverage: …" and "N accounts couldn’t be read…".
    - **Empty states:** the scope distinguishes an unreadable account, an empty account, holdings without calendar coverage, and the sample.
  - **`EarningsCalendarView(linked:)`:**
    - **Scope:** when set, it replaces the company picker with "Holdings in <scope>" and those notes, and scopes events with the existing `EarningsCalendarPortfolioScope.scoped`.
    - **Reused as is:** the same source reads, date filter, Upcoming/Reported control, original dated sources, freshness and reminder routes.
    - **Not saved:** the linked scope is never written to the saved calendar filter. Only the existing month and Upcoming preference persist.
    - **No dates:** a covered holding with no dates reads "No confirmed reporting dates for these holdings this month."
    - **Unchanged:** the broad calendar, Following, ticker filters and manual portfolio scopes.
- **`App/PortfolioPositions.swift`:**
  - **Builder** (`FOUNDATION LINKED CALENDAR SCOPE` block): `EarningsCalendarLinkedScope.linked(_:title:directory:)` binds holdings with the Positions by stock exact-identity rules and counts unreadable and empty accounts.
  - **Action:** **Upcoming reports** (`brokerage.calendar`) beside **Portfolio updates**, for All accounts or the selected account. The account selection is the existing view state, so it's kept when you return. The action isn't shown in the fictional sample, so the sample never gets real dates or live reads.
  - **Ambiguity fix to Positions by stock:** a ticker that lands under two identities, for example AAPL as the directory stock and as an ADR, is now ambiguous too, and those lots stay in their own accounts. This also tightens CLAUDE-92.
- **Tests:**
  - **New:** `tests/native/linked_calendar_scope_check.swift` and `tests/native/check_linked_calendar_scope.py`.
  - **Extended:** `tests/native/positions_by_stock_check.swift`, with the cross-identity case.

## Checks

- **`python3 tests/native/check_linked_calendar_scope.py`: passed.** It covers:
  - **Positive:**
    - AAPL, GOOGL and GOOG are bound across accounts, and only Apple and Alphabet are in scope;
    - a CAD NVDA lot, wider PLTR and a VOO fund are unbound and listed as without coverage;
    - holding only GOOGL reaches Alphabet's sources;
    - scoped events contain only in-scope issuers, one row per event;
    - the unreadable-account note is shown.
  - **Negative:**
    - an unreadable account, an empty account, and only uncovered holdings each give their own message and no companies;
    - the sample is refused;
    - AAPL reported as both stock and ADR isn't bound.
  - **No account data stored:** the scope carries no account fields, and an encoded calendar page has no account data.
- **Mutation sanity:** each of these made the check fail at runtime, and the files were restored and compared with `cmp`:
  - matching by symbol instead of issuer;
  - ignoring unreadable accounts;
  - merging a ticker across identities.

  My first run caught the stock-versus-ADR gap, which led to the ambiguity fix above.
- **Also passed:**
  - `check_positions_by_stock.py` (with the new case) and `check_earnings_calendar.py` (existing calendar, unchanged);
  - `check_brokerage_sample.py`, `check_portfolio_positions.py` and `check_portfolio_changes.py`.
- **Full native typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.
- **Full suite:** not run, because of the pre-existing `investor_digest` compile failure that Codex is fixing.

## Remaining simulator checks (root)

1. With linked accounts, under All accounts and then one account, tap **Upcoming reports**.
   - The calendar shows "Holdings in …" and only those issuers' dated events, with their original sources and reminder routes.
   - Back returns to the same account selection.
2. Account states:
   - with an unreadable account, the note is shown;
   - with an empty account, or only funds or wider listings, the matching message is shown.
3. The broad calendar and a manual portfolio scope still behave as before, and the sample doesn't offer the action.

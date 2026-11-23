# CLAUDE-87 result: total account value over time without mixing currencies

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-combined-brokerage-history-87`, at its prepared base `7559a37`. I read `AGENTS.md`, `docs/BROKERAGE-CONNECTION.md` (including Account value over time), and the `brokerage-value-history-v1` validator and reader first.

Not changed or used: backend, provider calls, credentials, signing, installation, spending, SEC management context, the final simulator integration, or the foreground quote refresh code.

## Changes

- **`App/BrokerageValueHistory.swift`:**
  - **Model:** new Foundation `CombinedBrokerageHistory`.
    - `combine(_:outcomes:now:)` validates each account's receipt against its own opaque ID first, then groups available histories by reported ISO currency.
    - Within a currency, a point exists only on a date every account in that group reported. Its value is the sum of those accounts' own provider values, negatives included.
    - There's no conversion, no filled days, no return percentage and no transfer adjustment.
  - **Omitted accounts:** listed with the reason: failed, unavailable, no history, account unavailable, not configured, unrecognized currency, or no history route.
  - **Labels:** `title` is "Total value" only when a group covers every requested account; otherwise it's "Covered accounts". `excluded(from:)` names each account outside the shown group. One shown in another currency reads "shown separately in CAD".
  - **Checked text:** `checkedRange` gives the single check time, or "Checked X to Y" when accounts were read at different times.
  - **Reading:** `read(_:with:)` reads each distinct account ID once, with at most 3 in flight. A cancellation, or a session change raised by the store, ends all reads and throws, so nothing partial is shown.
  - **Shared chart:** `ValueHistorySample`, `ValueHistoryRange` and `ValueHistoryChart` were extracted unchanged from the individual account view, which now uses them. Its layout, copy, 1M/3M/1Y control, selection and Back behavior are unchanged.
  - **New view:** `CombinedBrokerageHistoryView` (described below).
- **`App/PortfolioPositions.swift`** (linked accounts only): with **All accounts** selected and more than one confirmed account, a **Total value over time** link (`brokerage.history.all`) appears under the market summary. It passes the receipt's confirmed accounts. The per-account **Account value over time** links are unchanged.
- **New:** `tests/native/brokerage_combined_history_check.swift` and `tests/native/check_brokerage_combined_history.py`.

## Behavior (Portfolio → All accounts → Total value over time)

- **When it reads:** only on open, **Retry** or pull to refresh, never on a timer. Results are keyed to the session, connection, exact account IDs and retry, so a reply for an earlier session or selection is never shown.
- **Several currencies:** a **USD / CAD** segmented control appears, one series per currency.
- **Header:** "Covered accounts · USD", or "Total value · USD" at full coverage.
- **Chart:** the selected date's value, the compact chart with touch selection, "Change in estimated value" as a difference only, and the 1M/3M/1Y control.
- **Checked line:** the check time, or a range when accounts were read at different times.
- **Coverage list** (`brokerage.total.coverage`): "N accounts included" with their names, and "N accounts not included" with each reason.
- **Copy:** "Estimated balances. Includes cash and transfers. Combined only within one reported currency, on dates every included account reported."
- **Other states:**
  - **No shared dates:** "These accounts reported no dates in common, so no combined value can be shown."
  - **No usable history:** a Retry button and the coverage list.
  - **No provider:** "Connect a brokerage to see account value history."
  - **Older server:** "Account value history isn’t available on this private desk."

## Checks

- **`python3 tests/native/check_brokerage_combined_history.py`: passed**, against authored histories. The accounts are:
  - **A and B (USD):** overlap on 11-02 and 11-03 only. B is negative on 11-03 and was checked later.
  - **C (CAD), D (unavailable), E (failed read), F (unrecognized `ZZZ`).**

  It covers:
  - **Combined series:** USD has exactly two points, 1,510.50 and 964.75. CAD is its own unconverted series. D, E and F are omitted with their reasons.
  - **Labels:** both series are "Covered accounts", and the USD view names C as "shown separately in CAD". The checked range is shown.
  - **One valid group:** "Total value".
  - **Repeat identity:** counts once.
  - **Edge cases:** no shared day gives an empty series; a receipt for another account, or a future check, counts as failed; no provider is handled; an older server gives no history route.
  - **Reads:** at most 3 in flight; each distinct ID is read exactly once even when repeated; a failed read and an older server are distinguished; a cancellation ends further reads.
  - **Stale response:** through the real store, a read crossing a disconnect throws a cancellation and shows nothing.
- **Mutation sanity:** each of these made the check fail, and the file was restored and compared with `cmp`:
  - always calling it a total;
  - pooling currencies;
  - accepting an unrecognized currency;
  - skipping receipt validation;
  - unbounded reads;
  - no dedupe;
  - swallowing cancellation.

  Two single mutations survived because each is blocked by the other guard: a union instead of the date intersection, and dropping the every-account-has-an-amount check. Removing both together is caught, since 11-01 and 11-04 appear in the USD series.
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **Also passed:** `check_portfolio_positions.py`, and `check_owner_http.py` (with `PYTHONPATH=.`).
- **Live iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Unverified

- **No on-screen check:** I didn't run the simulator or a device. The picker, chart, coverage list layout and pull to refresh haven't been seen.
- **No live data:** I didn't use SnapTrade. The provider's history endpoint is experimental and off by default, so real accounts may show "SnapTrade couldn’t supply history" until it's enabled.
- **Recognized currencies:** only ISO codes in Foundation's `Locale.commonISOCurrencyCodes` count as recognized. Any other code is listed as omitted.

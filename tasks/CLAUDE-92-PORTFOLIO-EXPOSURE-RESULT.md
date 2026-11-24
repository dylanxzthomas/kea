# CLAUDE-92 result: holdings by stock across multiple brokerage accounts

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-exposure-92`, created from the CLAUDE-91 commit `b1fce22` in the same worktree. I read `AGENTS.md` first.

Not changed or used: backend, the attributed company outlook, credentials, account consent, selection routing, refresh cadence, quote polling, manual positions, live brokerage reads, signing or publishing.

## Changes (`App/PortfolioPositions.swift`)

- **`PositionsByStock`** (Foundation): one row per exact security across the selected accounts.
  - **Identity:**
    - **Directory companies:** keyed by ticker and issuer (`researchCompany`), which keeps valid USD stock or ADR rules. GOOG and GOOGL stay distinct.
    - **Wider listings:** keyed by the verified held identity (`heldSECListing`), so BRK.B and BRK-B are one class, and BRK-A is separate.
  - **Lots kept only in their own accounts and counted for the coverage note:**
    - non-USD lots (never added across currencies);
    - funds;
    - unparseable quantities;
    - unrecognized instruments;
    - one ticker reported with conflicting instrument type or currency.
  - **Each row:**
    - signed net shares, so long and short lots net out;
    - the number of accounts;
    - priced lots;
    - USD market value, only when every lot has a valid existing mark (`LinkedPositionMark`), never a partial or guessed total.
  - **Ordering:** valued rows first, largest first.
- **`LinkedBrokerageAccounts`:**
  - **Placement:** with All accounts selected and more than one account, **Positions by stock** appears directly under the market summary (`brokerage.byStock`).
  - **Each row:**
    - "TICKER · name", with one tap into the company's research, or the SEC listing research for a wider listing;
    - "N shares net · K accounts";
    - the market value, or "Priced in M of N accounts, so no total is shown" or "No price for this stock yet";
    - an **Accounts** disclosure listing each account's quantity, value, and price feed and time from the existing marks.
  - **Coverage:** "N positions appear only in their own accounts below."
  - **Single account:** the existing holdings view is unchanged. Prices come from the already loaded quotes, with no new polling or requests.
  - **Sample:** the CLAUDE-91 fictional sample uses the same display, with the header "Fictional sample · across all accounts". Its rows never open research, and its marks keep the "Kea fictional sample" feed.
- **New:** `tests/native/positions_by_stock_check.swift` and `tests/native/check_positions_by_stock.py`.

## Checks

- **`python3 tests/native/check_positions_by_stock.py`: passed.** It covers:
  - **Same class:** AAPL across two accounts, with a short −5 lot: net 7, value 1,400 USD.
  - **Distinct classes:** GOOG and GOOGL; BRK-A separate from BRK-B, with BRK.B and BRK-B as one row.
  - **No guessed price:** an unpriced NVDA row has no value.
  - **Partial prices:** priced in 1 of 2 accounts, so no total.
  - **Mixed currencies:** a CAD AAPL lot is kept out of the USD row.
  - **Kept separate:** a fund, and PLTR reported as both stock and ADR (ambiguous). The coverage count is 4.
  - **Sample:** the shared AAPL across both fictional accounts is net 17 with value 3,230 USD, and the fictional feed is kept.
- **Mutation sanity:** each of these made the check fail at runtime, and the file was restored and compared with `cmp`:
  - merging ambiguous instruments;
  - partial totals;
  - merging share classes by issuer;
  - ignoring short lots.
- **Also passed:** `check_brokerage_sample.py`, `check_portfolio_positions.py`, `check_portfolio_changes.py` and `check_brokerage_combined_history.py`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.
- **Full suite:** not run, because of the pre-existing `investor_digest` compile failure that Codex is fixing.

## Remaining simulator checks (root)

1. Portfolio → **Try sample accounts** → All accounts: **Positions by stock** shows MSFT, AAPL (17 shares net · 2 accounts · USD 3,230.00) and NVDA. Expand **Accounts** under AAPL: both fictional accounts with quantity, value and the fictional feed and time. Rows don't open research.
2. Switch to one account: Positions by stock disappears, and the existing holdings view is unchanged.
3. With real linked accounts: a row opens company research, or the SEC listing research for a wider listing, within Portfolio. Large text wraps without clipping.

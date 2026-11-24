# CLAUDE-91 result: explore a multi-account portfolio before linking a brokerage

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-sample-brokerage-91`, created from the CLAUDE-90 commit `d4c7e24` in the same worktree. I read `AGENTS.md` and the existing brokerage portfolio and history code first.

Not changed or used: backend, project files, owner store and networking, price benchmark views, manual portfolio storage, real quotes or filings, provider calls, signing or installation.

## Changes

- **`App/PortfolioPositions.swift`:**
  - **`BrokerageSample`** (Foundation, in the existing file because a new file would need a project edit): a fixed, dated fictional sample. It decodes through the real `brokerage-portfolio-v1`, `MarketWire` and `brokerage-value-history-v1` types and validation.
  - **Accounts:**
    - **Sample Individual (fictional):** AAPL 12 shares at a cost of 150, NVDA 20 at 90, USD 1,250 cash.
    - **Sample Retirement (fictional):** AAPL 5 at 170, MSFT 8 at 310, USD 400 cash.
  - **Prices and histories:** fictional quotes as of 2026-11-20, with feed "Kea fictional sample". Each account has six dated USD balance points, Nov 13–20, 2026.
  - **Self-check:** `make` refuses fewer than two accounts and any missing, extra, duplicate or other-account history. `BrokerageSample.demo` is nil only if its own values stop validating.
  - **`LinkedBrokerageAccounts` gains an explicit `sample:` input.** With it set:
    - the existing account picker (All accounts or each account), holdings, net market value, unrealized change, price-change summary and per-account and total value charts render from the sample;
    - totals go through the same `LinkedAccountPricing` and `LinkedPositionMark` code as real accounts;
    - a "Fictional sample accounts, positions, prices and balances. Not a linked brokerage." banner, the title "Sample accounts" and "Fictional sample as of …" are shown;
    - **Exit sample** returns to Portfolio.
  - **Hidden in the sample:** reads, quote polling, portal and Connect, Portfolio updates, the What changed preview, research and SEC links on holdings, and Refresh.
  - **Entry:** **Try sample accounts** (`brokerage.sample`) appears in the unlinked states: disconnected (no private connection needed), no brokerage set up, and no accounts linked. It opens a separate full-screen presentation. Its account selection is local `@State`, so nothing is saved, no user data moves, and no linked brokerage is reported.
  - **Unchanged:** the existing Connect Kea, consent, Connect a brokerage, setup help, watchlist route and manual or CSV paths.
- **`App/BrokerageValueHistory.swift`** (a minimal additive input so the existing charts are reused rather than duplicated):
  - **`BrokerageValueHistoryView(isSample:)`:** no connection is required, and the copy reads "Fictional sample balances, dated as shown. Not a linked account or its performance."
  - **`CombinedBrokerageHistoryView(sampleRead:)`:** reads the sample locally and shows a fictional-sample banner. Real behavior is unchanged when either input is absent.
- **New:** `tests/native/brokerage_sample_check.swift` and `tests/native/check_brokerage_sample.py`.

## Checks

- **`python3 tests/native/check_brokerage_sample.py`: passed.** It covers:
  - **Accounts:** two labeled fictional accounts, sharing exactly AAPL, with NVDA only in the first and MSFT only in the second; all quotes from the fictional feed.
  - **Totals through the linked pricing code:**

    | Scope | Value (USD) | Unrealized change (USD) |
    |---|---|---|
    | Individual | 5,080 | 1,480 |
    | Retirement | 4,310 | 980 |
    | All accounts | 9,390 | 2,460 |

  - **Histories:** each account has at least two dated USD points. The combined history is "Total value" with 10,570 on Nov 13.
  - **6 wrong or missing account fixtures refused:** a missing history, a history for another account, a duplicate history, a malformed account ID, a duplicate account, and a single account. A minimal valid fixture passes.

  The first run caught that my sample position IDs weren't the receipt's required lowercase UUIDs; they're now fixed UUIDs.
- **Also passed:** `check_portfolio_positions.py`, `check_brokerage_combined_history.py`, `check_portfolio_changes.py` and `check_brokerage_connect.py`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.
- **Not run:**
  - **Full suite:** not run, because the pre-existing `investor_digest` compile failure recorded in CLAUDE-90 is being fixed by Codex.
  - **Mutation testing:** not run for this task.

## Needs a simulator check (root)

1. Portfolio → Linked accounts, disconnected, then with no brokerage set up, then with zero accounts: **Try sample accounts** opens Sample accounts with the banner.
2. Switch All accounts, Individual and Retirement: only those holdings, and totals of 9,390, 5,080 and 4,310 USD.
3. **Account value over time** for each account, and **Total value over time**: dated points with fictional labels at the chart and scope.
4. Holdings don't open research. There's no Connect, Refresh, Portfolio updates or What changed.
5. **Exit sample** returns to the live view, with consent, Connect and the manual or CSV paths intact and no selection kept.

## Notes

- **Device clock:** the history charts validate against the device clock. A device clock set before 2026-11-20 would show the sample chart as unavailable.
- **Price-change summary:** the existing summary (owned by Codex) renders unchanged from the sample's fictional quotes. Its views weren't edited.

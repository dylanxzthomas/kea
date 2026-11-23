# CLAUDE-90 result: see what changed directly from Portfolio

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-changes-90`, at its prepared base `306b866`. I read `AGENTS.md`, `docs/PRODUCT.md`, and the linked and manual Portfolio and Updates routes in `docs/WORKFLOWS.md` first.

Not changed or used: backend, the SEC history and stock screener (root), real provider access, signing, installation, the physical iPhone, or paid calls. The full Portfolio digest and its playback are unchanged.

## Changes

- **`App/PortfolioPositions.swift`:**
  - **`FOUNDATION PORTFOLIO CHANGES` block** (Foundation only, inside the iOS section, because it uses `TodayFiling`):
    - **`PortfolioChangesScope`:** the directory companies, exact wider listings and expected issuer CIKs for exactly the selected accounts or the open manual portfolio. It holds tickers, exchanges and CIKs only: never an account ID, quantity, cost or balance.
    - **`PortfolioChange`:** either a verified filing-watch `TodayFiling`, or a wider listing's original filing.
    - **`PortfolioChanges.select`:** at most 3 disclosures, at most one per issuer CIK, so GOOG and GOOGL, or BRK-A and BRK-B, count once.
  - **Selection order:** verified reported changes and ready briefs first, chosen by the existing `TodayFiling.highlights` priority. Then come original notices from either source, newest first.
  - **Wider listing rules:** a listing counts only when its exact held identity is in scope, its receipt is `available`, a manual holding's saved issuer CIK matches, the latest filing is within 30 days, and its document is bound to that issuer and accession.
  - **`PortfolioChangesSection`:**
    - **When it reads:** `OwnerResearchStore.readFilingWatch` and optional exact held-listing filings (batches of 10), only while the Portfolio root is visible and connected. A new session or scope reads once; otherwise it waits at least two minutes (`TodayFilingReadPolicy`). It's a separate task from price polling, and results are kept only for the exact session and scope.
    - **Display:** "What changed" with the existing `TodayFilingCard` (labelled "Holding filing"), which opens the exact `filingUpdate(symbol:eventID:)` route pushed onto the Portfolio stack, so Back returns to Portfolio. A wider listing shows its name, filing label, ticker, venue, form and date, and **Original <form>** opens the SEC source.
    - **Quiet:** one line, "No recent filings from these holdings."
    - **Coverage:** notes when accounts couldn't be read or a filing check failed. Nothing extra is shown at full coverage.
  - **Linked accounts:** the section sits under the market summary for the selected scope, above the existing **Portfolio updates** link to the full timeline. With no brokerage set up or no linked accounts, **See what changed in your watchlist** opens Today (`portfolio.watchlistRoute`). Consent, setup help and the manual portfolio are unchanged.
  - **Manual portfolio:** the section sits above **Portfolio updates**, for directory tickers and saved exact listings with their expected issuers. It isn't shown for the sample portfolio or while disconnected, so there's no fictional fallback.
- **`App/TodayViews.swift`:** `TodayFilingCard` is now internal with an `eyebrow` label (default "Watchlist filing"), so Portfolio reuses it. Nothing else changed.
- **New:** `tests/native/portfolio_changes_check.swift` and `tests/native/check_portfolio_changes.py`. The runner extracts the `TODAY FILING` and `PORTFOLIO CHANGES` blocks.

## Checks

- **`python3 tests/native/check_portfolio_changes.py`: 22 checks passed**, against authored filing-watch, brokerage and held-filing receipts. It covers:
  - **Filtered accounts:** the selected account's holdings only. The scope carries no account fields.
  - **Order:** the second account shows NVDA's ready brief, then GOOG's notice, and no Apple. All accounts give AAPL (verified), NVDA (ready), then GOOG (notice).
  - **Another class of the same issuer:** holding GOOGL surfaces the issuer's GOOG filing once; GOOG plus GOOGL, and BRK-A plus BRK-B, each count once.
  - **Exact wider listing:** AAPL, GOOG, then PLTR, newest notice first, with an exact identity and a bound source. An old filing, a listing outside the scope, an unconfirmed listing, and a manual holding with a mismatched saved issuer are all excluded.
  - **Limit:** never more than three.
  - **Quiet:** a filing only for a company not held shows nothing.
  - **Disconnected or older server** (no receipts): nothing invented. No holdings: no preview.
  - **Navigation target:** the exact retained filing for its own ticker and event, keeping its date and session.
- **Mutation sanity:** each of these made the check fail at runtime, and the file was restored and compared with `cmp`:
  - no issuer dedupe;
  - date order only, so verified changes no longer lead;
  - no recency window;
  - a listing outside the scope;
  - ignoring the saved issuer;
  - a limit of four.

  The limit mutation first survived, because the test compared against `PortfolioChanges.limit` itself. The test now expects exactly 3 from four candidate issuers, and the mutation is caught.
- **`python3 tests/native/check_today_filing.py`: passed (37)**, after the card visibility change.
- **Also passed:** `check_portfolio_positions.py` and `check_brokerage_connect.py`.
- **Full suite not completed:** I stopped `python3 scripts/check_owner_native.py` because it includes `investor_digest`, which has a pre-existing compile failure. Per root, CLAUDE-90 is finished with the focused checks above.
- **The pre-existing failure:** `tests/native/check_investor_digest.py`, and the suite's `investor_digest` entry, don't compile: `tests/native/investor_digest_check.swift:255:25: error: missing arguments for parameters 'operatingCashFlow', 'capitalExpenditure', 'freeCashFlow' in call`.
  - **Not caused by this task:** the identical error occurs on the untouched base `306b866`, which I checked in a temporary worktree and then removed.
  - **Likely cause:** the stock-screen cash-flow change (`41d9f2e`) altered an initializer the digest test still calls.
  - **Owner:** Codex is fixing the shared test wiring. This task doesn't touch that test or the screen code.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Screen test for root

1. **Linked accounts** with two accounts, connected. "What changed" appears under the market summary with up to three cards, one per company. Switching the account picker to one account rereads only that account's companies. Open a card: the exact Filing update opens inside Portfolio, and Back returns to Portfolio. **Portfolio updates** still opens the full digest.
2. **No brokerage linked:** the existing setup or Connect actions remain, plus **See what changed in your watchlist**, which opens Today.
3. **Manual portfolio** with directory and exact listed holdings: the section appears above **Portfolio updates**. It's hidden for the sample portfolio and while disconnected.

## Unverified

- **On screen:** nothing was run in the simulator or on a device. The card layout, the account-scope switch and Back continuity haven't been seen.
- **Live data:** I didn't use live private filing-watch or held-listing receipts.
- **Brief titles:** the Portfolio cards don't look up a brief title (`briefTitle: nil`). They show the filing kind, as Today's compact cards do.
- **Reading cadence:** the two-minute spacing applies per section instance. Recreating Linked accounts (for example after a session change) reads again, which is intended.

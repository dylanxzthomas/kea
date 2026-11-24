# CLAUDE-98 result: choose Robinhood, Schwab or Fidelity from Portfolio

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-priority-brokerage-98`, from `683c6a4`.

Not changed or used: brokers, real accounts, consent, provider calls, credentials, signing or installation.

## Changes (`App/PortfolioPositions.swift`)

- **`BrokerageChooser`** (Foundation, the `BROKERAGE CHOOSER` block inside the iOS section):
  - **Rows:** Robinhood, Charles Schwab and Fidelity in that order. A row is available only when `status == .available` and the broker is in `allowed`. A documented integration alone doesn't make it available.
  - **Row notes:** "Not available for this account configuration." on unavailable rows, and "Fidelity holdings can be up to one day behind." (SnapTrade's Fidelity guidance).
  - **Status line:** a failed read, an older desk with no options, no allowed broker, an unconfigured desk or provider, or the provider unable to report.
  - **Actions:** retry for a failed read or an unavailable provider. **See all supported brokerages** is hidden only on an unconfigured desk.
- **`BrokerageChooserSheet`:**
  - **Rows:** native list rows (no badges) under "Your brokerages", plus **See all supported brokerages**, which opens SnapTrade's own picker with `broker: nil`.
  - **Copy:** "Read-only. You sign in to your brokerage in SnapTrade and approve read-only access there. Kea can read holdings and balances but can’t place trades or move money."
  - **Read:** it calls `owner.readBrokerageOptions()`, keyed to the session, connection and retry. No account names or holdings are sent during selection.
- **`LinkedBrokerageAccounts`:**
  - **Opening the chooser:** **Connect a brokerage** and **Link another brokerage** now open the chooser.
  - **Starting the connection:** after the sheet closes, the chosen broker (or nil) starts `owner.startBrokerageConnection(broker:)` through the existing attempt guard, safe in-app browser, return note, refresh and session isolation.
  - **Session change:** closes the chooser and drops any pending choice.
  - **Unchanged:** the aggregate account dashboard, sample accounts, CSV import and the independent quote times.
- **New:** `tests/native/brokerage_chooser_check.swift` and `tests/native/check_brokerage_chooser.py`.

## Contract dependency (root)

- **Not in the repository yet:** root's `BrokerageConnectionOptions` (`Broker`: `.robinhood`, `.schwab`, `.fidelity`; `Status`: `.available`, `.notConfigured`, `.unavailable`; `allowed: [Broker]`), `readBrokerageOptions()` and `startBrokerageConnection(broker:)` aren't in the repository yet. **This branch compiles only once root's model and store land.**
- **Assumption about the return type:** I assumed `startBrokerageConnection(broker:)` returns the existing `BrokerageConnectOutcome`, like `openBrokerageConnection()`. If root's return type differs, the single call site in `openPortal()` needs adjusting.
- **Broker equality:** `Broker` is compared with `==`. The three-case contract is matched by `title(_:)`.

## What ran

- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift <stub>` passed, with zero errors or warnings. It used a temporary compile-only stub of the exact announced contract in the session scratchpad, which is **not committed**.
- **`python3 tests/native/check_brokerage_chooser.py --contract <stub>`: passed.** It covers:
  - the priority order;
  - availability from `allowed` only;
  - the account-configuration and Fidelity notes;
  - no allowed brokers, an unconfigured desk (no See all), an unavailable provider (retry, See all), an older desk and a failed read.

  With root's contract in the app sources, the runner needs no `--contract`.
- **`python3 tests/native/check_portfolio_positions.py`: passed.** The chooser lives in the iOS section, so the macOS Foundation check is unaffected.
- **Not run:** the simulator, long suites and any real provider flow. After integration, root should re-run the typecheck and this check against the real contract.

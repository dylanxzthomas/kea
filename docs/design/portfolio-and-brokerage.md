# Portfolio and brokerage

**Status:** current as of December 10, 2026.
**Source:**
- App: `App/PortfolioPositions.swift`, `BrokerageValueHistory.swift`, `BrokerageActivity.swift`, `BrokerageActivityViews.swift`, `ImportedBrokerageActivity.swift`, `OwnerResearchStore.swift` (brokerage section)
- Backend: `backend/owner_brokerage.py`
**Detailed behaviour and recovery cases:** [BROKERAGE-CONNECTION.md](../BROKERAGE-CONNECTION.md)
**UI:** [portfolio spec](../ui/portfolio.md)

## Product intent

Kea has two modes (decided Dec 3): **link your brokerage** and Kea centres on what you own, or **just use Kea, the analyst**. Manual portfolio entry was removed as a user-facing option.

The portfolio view should show:
- one account value, never a second "estimated" value competing with the chart;
- uniform holding rows, each with one green/red change chip that taps through %/$ and day/month/year;
- no estimated gain or loss lines.

## How it works

```
iPhone Portfolio tab ── owner token ──► owner API /owner/v1/brokerage* ──► SnapTrade API (HMAC-signed)
                                                                              │
                                                       Robinhood / Schwab / Fidelity (read-only)
```

- **Provider:** SnapTrade only, read-only. Personal-key mode (`snaptrade_personal`) is live for the owner's Robinhood account. Commercial mode (`snaptrade_commercial`, one registered user) is coded.
- **Server reads:** accounts, positions, balances, balance history and transactions. The connection portal link (5-minute expiry) comes from `POST /owner/v1/brokerage-connect`.
- **Server caching:** healthy snapshot 600 s, empty 15 s, failure 30 s; read deadline 10 s.
- **App cadence:** reads at most every 120 s while a linked screen is visible; recorded balances refresh every 30 minutes in the foreground.
- **Partial replies:** an account missing from a reply keeps its last verified holdings with the original sync time and a **Retry** control. Combined "All accounts" figures are withheld until every selected account has reported.
- **Access lost:** a 401/403 bumps `brokerageAccessEpoch`, clears the retained portfolio and offers reconnect. A SnapTrade-disabled connection keeps the last data visible and offers **Reconnect through SnapTrade**.
- **Value history:** from SnapTrade balance history where the broker provides it. The chart snaps to reported dates only; values are never interpolated.
- **Privacy:** account IDs and quantities stay between the app, the owner server and SnapTrade. Kea never sees brokerage passwords. Recorded balances are stored on the device under `PrivateResearch/LinkedStatementBalances/`, hashed per origin and account, and removable in Settings › Privacy.

## Who can use it today

Only the **owner**, through the private connection. Members see the `PortfolioModeChooser`. "Link your brokerage" needs the owner server, so for members it isn't functional at launch; "Just use Kea, the analyst" opens the Kea tab.

## Code that remains from earlier designs

| Code | Status |
|---|---|
| Manual named portfolios, `PositionsCSV` / `HoldingsCSVMapping` import (UTF-8, ≤ 128 KB) | Reachable only in sample mode; the source selector is shown only in demo |
| `ImportedBrokerageActivity` (CSV activity import) | Same |
| `savedSource` scene storage | Written but no longer decides the source |

Removing these, or deciding to keep CSV import for users who won't link a brokerage, is an open product decision.

## Not built

- A brokerage link for members. This needs SnapTrade's commercial tier, per-user SnapTrade users and a serving path that doesn't go through the Mac.
- Portfolio analytics: concentration, exposure, overlap, what-if. See [Analyst v2 §9.2](../future/analyst-v2.md#92-portfolio-awareness-linked-brokerage-mode).
- Feeding holdings to the analyst. Today only the self-reported holdings from onboarding reach chat.

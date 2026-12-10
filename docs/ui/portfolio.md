# Portfolio

**Status:** current as of December 10, 2026.

**Code:**
- `App/PortfolioPositions.swift` (`PortfolioHomeView` and `PortfolioModeChooser`)
- `App/BrokerageValueHistory.swift`
- `App/BrokerageActivityViews.swift`

**Data:** [portfolio and brokerage design](../design/portfolio-and-brokerage.md)

## Not linked: choose a mode

The title "Portfolio" sits over the overview backdrop. Two large cards follow.

1. **Link your brokerage** (fluid field)
   - Explains, in one line, that access is read-only through SnapTrade.
   - Tapping opens the **connection side panel**:
     - Robinhood, Schwab and Fidelity are listed first;
     - the data scope is explained before anything opens;
     - choosing a broker opens the SnapTrade portal in Safari, and the card shows "Opening SnapTrade…".
   - Closing the panel cancels.
   - On return, the app reads the accounts.
2. **Just use Kea, the analyst**
   - Switches to the Kea tab.

## Linked

1. **Value readout**
   - The account value in `FinancialNumberText`, largeTitle Light.
   - A `KeaChangePill` beside it. Tapping the pill cycles % ↔ $ and day / month / year.
   - **One value only:** no second "estimated" value competes with the chart.
2. **History chart**
   - Ranges: 1W, 1M, 3M, YTD, 1Y.
   - Tap or scrub snaps to the nearest **reported** date, with a selection haptic. Points are never interpolated.
   - The header shows the value and date at the selected point.
   - VoiceOver treats the chart as an adjustable element.
3. **Accounts**
   - Switch between one account and **All accounts**.
   - Each account row keeps its own value and sync time.
4. **Holdings**
   - Uniform rows: ticker, name, value, and one change chip in green or red. Tapping the chip switches %/$ and period.
   - Tapping a row opens **holding details** in a side panel: shares, cost where reported, weight, the company link and Kea's call.
5. **Activity**
   - A list filtered by an **Activity type** picker.

**Freshness and failure:**
- **Pull to refresh** re-reads the accounts.
- While the screen is visible, a read happens about every two minutes.
- **Partial or failed read:**
  - The last verified data stays visible with its original date.
  - The screen shows "Showing your last account read" and **Retry accounts**.
  - Combined All-accounts figures are hidden until every account reports.
- **Access rejected:**
  - Balances, chart and holdings are cleared.
  - Recovery controls are offered: **Reconnect linked accounts**, **Check access again**, or **Reconnect through SnapTrade** for a disabled connection.

## Sample mode

A banner reads "Sample mode · Open linked accounts". Manual sample portfolios and CSV import appear only here.

## Intended versus actual

| Decided Dec 3 | Status |
|---|---|
| Two modes: linked or analyst only; no manual entry | Done for real data. Manual code remains, reachable only in samples |
| No duplicate account value versus chart value | Done |
| Uniform rows with one tappable change chip | Done |
| No estimated brokerage value or gain/loss lines | Done on the home view |
| Members can link a brokerage | Not yet. Linking needs the owner server; see the design doc |

# CLAUDE-120 result: Make the first Portfolio action useful

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-portfolio-first-use-120`, from `2db28b5`. Not pushed. No live credentials, provider calls or device delivery. The simulator data was authored (two manual holdings and a small CSV in the simulator's local Files storage), and nothing authored is in the app.

Changed: `App/PortfolioPositions.swift` only: the empty and first-add presentation in `PortfolioPositionsView`, plus `PortfolioHomeView` passing a route to Linked accounts. Also this note and `tasks/CLAUDE-120-screens/`. Untouched: the dated chart (`BrokerageValueHistory.swift`), validation, quotes, CSV review and mapping, brokerage reads, per-portfolio selection and the populated headline.

## Observed first (clean own simulator, normal mode, signed out)

- **Empty manual Portfolio** (`00-before-empty`):
  - the heading "Track the shares you own" with one line of text, an "Add position" button and an "Import positions from CSV" button;
  - "Portfolio updates" and "Imported activity" shown although there was nothing to report;
  - "Try sample portfolio" as a small link at the bottom.
- **First manual add:** saved with no confirmation on screen. Only the company-page quick add said what it did, and that message sat at the page end.
- **Populated** (`00-before-populated`): "Total cost basis USD 2,150.00", with "Market value needs checked prices…", then the holdings. It worked well.
- **Sample** (`00-before-sample`): labeled, but money shows three decimals ("USD 474.625"); see "For root".

## What changed

- **Empty first view** (dark field, Robinhood-style: the value area becomes the place to start). The card "Manual portfolio · My portfolio" / "Start with what you own" / "Kept on this iPhone…" sits on Kea's fluid field and gives two immediate choices:
  - **Add a stock:** "Search a ticker, then enter shares and average cost." It opens the existing position editor.
  - **Import a holdings report:** "A CSV from your broker. You review every row before anything is saved." It opens the existing CSV import, mapping and review.
- **Under the card:**
  - **"Link a brokerage account (read-only)"** switches Portfolio home to Linked accounts. It is hidden in sample mode, as Linked accounts is.
  - **"Try the sample portfolio · Fictional holdings and prices, labeled as samples"** opens the existing labeled sample.
- **Routes that need holdings wait for them.** "Portfolio updates" appears once the portfolio has a holding. "Imported activity" stays reachable for history-only imports.
- **The first add is confirmed where it happened.** The ordinary editor now says what it did, the same sentence as the quick add ("Added NVDA in My portfolio: 10 shares at USD 120.00 average cost, USD 1,200.00 cost basis."). The message sits beside the holdings instead of at the page end.
- **Unchanged:** an empty portfolio, an imported dated snapshot (`portfolio.importedValue`) and checked quotes still read differently ("Total cost basis… needs checked prices", "Imported value as of…", "Market value"), and a failed quote or brokerage read keeps its existing result.

## What ran

- **Checks:**
  - iPhone source typecheck: zero errors; the one existing warning is not from this branch;
  - `check_portfolio_positions.py`, `check_positions_by_stock.py`, `check_portfolio_changes.py` (46) and `check_portfolio_filing_follow.py`: passed.
- **Simulator UI tests (own "Fable13 iPhone 17", dark):**
  - **Empty (`01-empty`): passed.** The card has both choices, the linked route and the sample, and no "Portfolio updates" yet. The linked route selected Linked accounts (`02-linked`).
  - **Sample regression: passed.** The sample shows its banner and fictional holdings (`03-sample`), and "My positions" returns to the empty card.
  - **CSV review without saving: passed.**
    - "Import a holdings report" opened the system picker (`10-picker`);
    - searching found the authored "Authored holdings test" CSV (`11-picker-search`);
    - opening it showed Kea's "Map columns" review (`12-review`), and Cancel returned to the empty card with no holdings saved (`13-after-review`).
    - The picker is a separate process, so it was driven by screen position, with a screenshot at each step.
  - **First manual add and exact stock: passed.**
    - adding NVDA (10 at USD 120) showed the confirmation and "Portfolio updates" (`20-first-add`);
    - a second add (ANT, 5 at USD 190) gave the populated view (`21-populated`);
    - "Open NVDA research" opened the NVDA company page (`22-company`), and Back returned to "My portfolio" with its holdings (`23-back`).
- **Not run:** Linked accounts with a real brokerage, a dated-snapshot import confirmed through to the chart, VoiceOver and a physical iPhone.

## For root

- **Sample amounts show three decimals:** "USD 474.625" and "USD -225.375" in the sample. They come from the sample's fractional shares going through the shared money formatter, which is outside this presentation lane.

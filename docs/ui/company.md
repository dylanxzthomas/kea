# Companies and the company page

**Status:** current as of December 10, 2026.

**Code:**
- Companies list and company page: `App/CompanyViews.swift`
- Market chart: `App/CompanyMarketViews.swift`
- About: `App/CompanyAbout.swift`
- Valuation: `App/CompanyValuationViews.swift`
- Financial history: `App/OwnerFinancialHistoryView.swift`
- Earnings calls: `App/EarningsCallViews.swift`
- Filing browser: `App/CompanyFilingBrowser.swift`
- Notebook: `App/CompanyNotebookViews.swift`
- Chart selection gestures: `App/KeaComponents.swift`

**Data:** [company research design](../design/company-research.md)

## Companies tab

1. Title "Companies".
2. **`KeaSearchField`**, with the placeholder "Search ticker or company name".
3. **When the search is empty:**
   - a glance rail: **Stock screener**, **Compare stocks**, **Kea's calls**;
   - a rail of screen presets.
4. **When typing:**
   - an exact ticker match adds shortcuts ("NVDA Financials", "NVDA Research", one per statement);
   - results are grouped into **Following** and **Supported companies** cards;
   - for unknown queries, SEC listing search results appear below.
5. **No match:** "No supported match for “q”" with **Clear search**.

## Company page

**Navigation bar:**
- Inline title: the ticker.
- Toolbar: **switch company** (`arrow.left.arrow.right`). It opens a menu with Following and Other sections; at accessibility sizes it opens a sheet instead. Switching replaces the page in place without pushing a new screen.

**Identity block:**
- The company name in display 34 Light, with the **Follow** button. Following logs `follow`/`unfollow`.
- On Overview, a one-sentence description and **Revenue model ↓**, which scrolls smoothly to About.

**Pinned tabs:** `TextTabs` with **Overview, Research, Financials, Sources**. Changing the tab scrolls to the top. On Overview the pinned bar uses the glass bar background over the spectral backdrop.

### Overview

Order: charts and Kea first, reference material after.

1. **Market**
   - Price header with `FinancialNumberText` and the change since the previous close.
   - Area chart:
     - The line and a fill that fades from 22% to 0 use the gain or loss colour.
     - 2 pt line with a 9 pt soft halo.
     - Dashed focus-coloured rules mark filing dates.
   - **Scrub:** a horizontal pan or a tap selects a point, while vertical swipes still scroll the page.
     - The line after the selection dims to 30%.
     - The header shows the selected price, the date and the change from the first point.
     - Each index change gives a selection haptic.
     - **Latest** resets the selection.
   - **Ranges:** 1D, 1W, 1M, 3M, 1Y capsules; the selected one is tinted. 1D is hidden when prices come from daily closes.
   - **Compare performance** menu: a benchmark fund, or price only.
   - Source line, for example "Alpaca IEX · delayed".
   - States: **Refresh prices** and **Try again**.
   - VoiceOver: the chart is one adjustable element. Swipe up or down to step through points.
2. **Kea**
   - A fluid card with the rating, the implied return, **Read the memo** and **Ask Kea**.
   - If there is no memo: **Analyze with Kea**.
3. **Kea's news**
   - **Scan the news** (later **Rescan**) logs `scan_news`.
   - Expandable event rows with single- or multi-source badges.
   - **Show all N events**.
4. **Latest report**: the most recent results, with the change from the prior period.
5. **Your positions and transactions** (linked owner only).
6. **Glance rail:** Financials, Price alerts, Compare.
7. **About:**
   - what the company does;
   - how it makes money, worded professionally and specific to the company's current position;
   - segments.
8. **Issuer headlines** and activity previews.
9. **Kea research** path row, the latest items with **See all**, and a coverage line.

### Research

- Owner desk entry.
- **Earnings call:** releases, management's outlook and call links.
- **Earnings & estimates.**
- **Insider transactions.**
- **Company notes:** the notebook.
- Brief list.

### Financials

- **Compare / Fundamentals / Valuation** buttons.
- **Financial history:**
  - a statement control: Income, Balance sheet, Cash flow, All financials;
  - a history range control;
  - a metric menu;
  - a fiscal period control: annual or quarterly;
  - bar charts. Drag to select a bar; the value and period show above.
  - Each figure links to its filing.
- **Valuation** opens a sheet:
  - a scenario picker;
  - a DCF with visible assumptions;
  - the Treasury reference rate;
  - editable, saveable scenarios.
  - Numbers animate when an input changes.

### Sources

- Recent filings.
- **Browse all filings:**
  - a searchable list ("Accession, form or filing date");
  - category and form filter chips;
  - Newest or Oldest order.
- The EDGAR company link.
- Cited sources open the evidence sheet.
- A coverage table: what Kea has for this company, and from when.

## Notebook

- An index searchable by "Ticker, company or words in a note".
- **New note** opens the editor sheet:
  - thesis;
  - evidence links (swipe a row to delete it);
  - questions.
  - **Save** is disabled until the note is valid.
- **Delete note** asks for confirmation.

## Sample mode

A `SampleModeLabel` appears on every page. Metric rows can be tapped to open an explanation sheet. Fictional data never mixes with real data.

## Intended versus actual

| Intended (Dec 3) | Status |
|---|---|
| Charts first, not a stats header | Done |
| An "Analyze" entry on every company page | Done |
| "How it makes money" in professional, current wording | Done for bundled companies. Text is static and needs refreshing as companies change |
| A Kea-specific redesign of Companies | Partly done. The list is still mostly row cards. The next pass should lead with Kea's calls and lenses |

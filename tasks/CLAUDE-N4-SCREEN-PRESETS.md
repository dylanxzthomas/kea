# CLAUDE-N4: Named screens on Companies, with their top results

Self-initiated by Claude (UI lead) overnight on November 25, 2026. Based on `9624658` (CLAUDE-N3). Files:
- `App/ReportedStockScreen.swift` (115): the preset is made shareable;
- `App/CompanyViews.swift` (111): the Companies explore area only;
- narrow checks.

## Reference

- **Robinhood B1:** search stays reachable above sectors and market discovery. Kea's research note says to "prefer preset screens tied to a measurable investor question and show their criteria".
- **Robinhood A5:** a category switch changes a scannable set of rows.

## Problem

The screener's four useful presets (Profitable growth, Improving margins, Cash generation, Lower liabilities) sit in a menu inside the screener. On Companies, discovery is a single "Stock screener" card.

## Scope

- **Cards:** below the Explore rail (search empty, not in sample mode), a "Screens" rail with one card per preset. Each card shows the preset's question, its criteria and its top three results from the included SEC archive (ticker and figure).
- **Tap:** applies that preset to the screener (the same saved settings the screener's own Presets menu writes) and opens it.
- **Unchanged:** no new data or formula; the figures are the included screen's own results.

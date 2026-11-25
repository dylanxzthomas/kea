# CLAUDE-N2: Followed companies as a sortable table

Self-initiated by Claude (UI lead) overnight on November 25, 2026. Based on `a5b80c7` (CLAUDE-N1). Owned file: `App/TodayViews.swift`, plus narrow checks.

## Reference

Robinhood screenshot A9, in the user's set: the same watchlist becomes a sortable table of comparable figures. Kea's research note says to "offer a compact fundamentals table using known data now, with explicit fiscal periods and unavailable values".

## Problem (observed on `79f237c`)

Signed-out Today › Followed companies takes about 90 points per company, so only about four fit on screen and comparing them means scrolling back and forth. There is no sort.

## Scope

- **Toggle:** a Rows / Table switch, remembered on the device.
- **Table columns:**
  - **Company:** ticker, name and filed period;
  - **Revenue:** the existing readable amount;
  - **YoY:** the existing change pill.
- **Sorting:** tap a column header. Company sorts A–Z, Period sorts latest first, YoY sorts highest first. Rows without a figure always sort last.
- **Revenue is not sortable** across companies, because the amounts are in different currencies.
- **Unchanged:**
  - every row opens the same company route;
  - rows without a figure keep their research route;
  - Rows stays the default;
  - accessibility sizes always use Rows;
  - no new data.

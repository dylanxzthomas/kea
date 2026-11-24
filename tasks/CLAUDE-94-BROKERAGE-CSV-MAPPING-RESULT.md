# CLAUDE-94 result: import a holdings export into a manual portfolio

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-import-mapping-94`, from `50f13b8`.

Not changed or used: calendar or linked brokerage sections, providers, real files, paid calls, signing or installation.

## Changes (`App/PortfolioPositions.swift`, import, export and preview only)

- **`HoldingsCSVMapping`** (Foundation), for holdings exports with other header layouts:
  - **Parsing:** standard CSV, including a UTF-8 BOM, CRLF or LF line endings, and quoted fields with commas and doubled quotes. Statement preamble before the header row is skipped.
  - **Suggested columns** (exact recognizable names only):

    | Kea field | Recognized names |
    |---|---|
    | Ticker | Symbol, Ticker |
    | Quantity | Quantity, Shares |
    | Average cost | Average Cost, Cost Basis Per Share |
    | Total cost (separate mode) | Total Cost Basis |
    | Currency | Currency |
    | Source account | Account |

    A price or market value column is never suggested, and is refused if chosen as cost.
  - **Total cost basis:** divided by shares and rounded to 8 decimal places.
  - **Currency:** a file without a currency column needs one chosen for the whole file.
  - **Refused files:** transaction histories (Action, Trade Date, Activity and similar headers).
  - **Refused values:** decimal-comma or other ambiguous numbers (only plain, `$` and comma-thousands shapes are read); non-positive or out-of-range quantities and costs; unsupported currencies; column-count mismatches; a ticker repeated within the chosen account.
  - **Several accounts:** a file with more than one account needs one account chosen, so identical tickers are never combined. Rows from other accounts are counted.
  - **Left out and counted:** total, cash, money-market and blank rows. Tickers outside Kea's company list, or the portfolio's saved SEC listings, are counted and named, never invented.
  - **`isKeaFormat`:** a file with Kea's own `symbol,shares,average_cost,currency` header keeps the existing strict `PositionsCSV` path unchanged.
- **`PositionBook.review(mapped:mapping:directory:)`:** the same review and replace rules as the strict path. It's read-only: opening or rejecting a file changes nothing.
- **`ImportReview`** gains optional `unknown`, `skipped`, `otherAccounts` and `account` fields.
- **UI:**
  - **Map columns sheet:** after choosing a file in Files, a non-Kea file opens **Map columns**. It has an editable column picker for each field, the cost meaning, the file currency when there's no currency column, and the one account to import.
  - **Review:** **Review** leads to the existing preview, which now also shows the chosen account, the holdings not in Kea's list with how to add them, and the left-out rows. **Confirm import** saves nothing when there are no supported rows. **Cancel** commits nothing.

## Verified

- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings, before the disk filled.

## Taken over by root (not run here)

- **Focused authored check of `HoldingsCSVMapping` still to be written and run:**
  - editable column order;
  - total cost conversion;
  - a rejected transaction history and decimal-comma format;
  - duplicate securities and account isolation;
  - preamble and total rows; quoted commas; BOM and CRLF;
  - unknown tickers; detecting Kea's own format;
  - review leaving the saved book unchanged.
- **Existing checks to re-run:** `check_portfolio_positions.py` (strict CSV round trip), plus the other Portfolio checks.
- **Simulator walkthrough:** Files, Map columns, Review, Confirm and Cancel.

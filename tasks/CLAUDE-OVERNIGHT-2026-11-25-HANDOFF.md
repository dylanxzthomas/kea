# Claude overnight handoff, November 25, 2026

Claude Opus 5.5 (UI lead), included allowance only. The user asked Claude to keep building overnight from the Robinhood screenshots and the Cosmos board, reuse proven patterns instead of inventing new ones, and coordinate with GPT/Codex. Nothing is pushed. Every item has its own result note and before/after screenshots under `tasks/`.

## Root's briefs (done)

| Brief | Branch / commit | State |
|---|---|---|
| CLAUDE-118: reported chart readout | `claude/kea-reported-figure-chart-118` `79f237c` | Integrated by root as `a95f22d` and `191a007` |
| CLAUDE-119: listed-company Financials first view | `claude/kea-listed-financials-first-view-119` `878ab30` | Integrated by root as `6995c7f` |
| CLAUDE-120: Portfolio first use | `claude/kea-portfolio-first-use-120` `eca5f06` | **Ready.** Merges cleanly with `gpt/product-focus-08` and with the N branch below |

## Claude's own items (N1–N5), ready on one branch

**Branch `claude/kea-overnight-ui-n1-n5`** (worktree `/Users/dylanszeto/Projects/kea-claude-overnight-ui-n5`). It is replayed onto `gpt/product-focus-08` at `96020e0`, so it can be merged directly.

- **One conflict was resolved during the replay.** In `WatchlistRevenue.displayAmount`, root had independently produced the same "115.84B reported" output. The branch keeps the shared `ReportedAmountText.compact`, which gives identical text.
- **Verified on the replayed branch:**
  - iPhone source typecheck: zero errors;
  - passing checks: `check_company_latest_report`, `check_followed_rows` (15), `check_updates_why` (11), `check_screener_result_presentation` (16), `check_statement_presentation` (34), `check_reported_revenue_watch` (60), `check_today_filing` (37), `check_updates_upcoming` and `check_filing_hero`, plus the investor digest check with its spoken briefing.

| Item | Reference | What it does | Files |
|---|---|---|---|
| **N1: Readable reported amounts** | Robinhood A2/A9, scannable figures | Amounts with no proven currency read "115.84B reported" instead of "115,844 million (reported)" in the Updates lead card, the Today rows and the digest; the briefing says "115.84 billion, as reported"; no currency is added | `CompanyLatestReport`, `InvestorDigestViews`, `AutomatedFilingUpdates`, `UpdatesViews` |
| **N2: Followed companies as a table** | Robinhood A9 | A Rows/Table switch on signed-out Followed companies, sortable by name, latest period or YoY; revenue is not sortable across currencies; rows only at accessibility sizes | `TodayViews` |
| **N3: Why each update appears** | Robinhood B9 | Updates cards say "You follow NVDA", "You follow MU on Nasdaq", "On your watchlist" or "On your private desk", taken only from the producing scope; YoY lines use the change pill | `UpdatesViews`, `AutomatedFilingUpdates` |
| **N4: Named screens on Companies** | Robinhood B1/A5 | The four screener presets appear as cards with criteria and top three included results; a card opens the screener with that preset; the preset is shared with the screener's own menu | `ReportedStockScreen`, `CompanyViews` |
| **N5: Top growth glance** | Robinhood A1 "Top mover" | Today's strip leads with the followed company with the largest verified YoY revenue change ("NVDA +103.2% revenue YoY") and opens it | `TodayViews` |

## For root (your areas, not changed)

- **Screen outliers:** "Improving margins" is led by MSTR +13,647.5 pp and OSCR +4,296.5 pp; "Cash generation" is led by banks (COF 324.2%). Consider a revenue floor, a cap on margin-change magnitude, or excluding financials. The N4 cards show exactly what the screener ranks.
- **Earnings wording:** earnings views still say "115,844M reported" and "Reported millions". `ReportedAmountText.compact` would make them match.
- **Sample money:** the sample portfolio shows "USD 474.625" (three decimals) from the shared money formatter.
- **Connected watchlist parity:** N2's table and N5's Top growth could also come to the connected private watchlist, whose figures load row by row.
- **Unused font:** Geist Mono is unused since `0da3d4b`. Its file and `UIAppFonts` entry can go.

## Testing method

Each task ran on Claude's own simulator ("Fable13 iPhone 17"), from a scratch copy with a temporary UI-test target and scratch-only authored fixtures. CLAUDE-119 was also checked on a temporary iPhone SE (3rd generation), which was deleted afterwards. The SEC in-app browser rendered a real sec.gov page once overnight; in other runs it stayed black, so page loads are noted per task. Disk space ran low several times because of other sessions; Claude erased only its own simulator and scratch builds.

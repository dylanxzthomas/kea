# Company research

**Status:** current as of December 10, 2026.
Covers the company page's data: market chart, financial history, valuation, earnings, filings, the screener, comparisons, notes and briefs.
**UI:** [company spec](../ui/company.md) · [tools spec](../ui/tools.md)

## Where each piece of data comes from

| Feature | App files | Data source | Member access |
|---|---|---|---|
| Market chart and quote | `CompanyMarket.swift`, `CompanyMarketViews.swift` | Owner `market/<SYM>` (Alpaca IEX, else Alpha Vantage daily closes; no 1D range then) | Owner only |
| Kea's call on the company | `AnalystCoverageViews.swift` (`AnalystCompanyEntry`) | Analyst desk ([analyst](analyst.md)) | Yes, via Supabase |
| About, business model, revenue mix | `CompanyAbout.swift`, `CompanyOverviewPreviews.swift` | Bundled text and figures; owner `listing`, `financials` (revenue mix headers) | Bundled companies |
| Financial history (income, balance sheet, cash flow; annual and quarterly) | `OwnerFinancialHistory.swift`, `OwnerFinancialHistoryView.swift`, `IncludedFinancialHistory.swift` | Owner `financials` from SEC Company Facts; bundled `IncludedFinancials/<TICKER>.json` | Bundled companies |
| Trailing figures, cash generation, scorecard | `CashFlowComparisonViews.swift`, `CompanyViews.swift` | Owner `trailing-financials`; bundled | Partly |
| Valuation: DCF with editable scenarios, Treasury reference, dividends | `CompanyValuationViews.swift` | Owner `valuation-reference`, `treasury-reference`, `dividend-schedule` | Owner only |
| Earnings: releases, management outlook, calls | `EarningsCallViews.swift`, `CompanyLatestReportView.swift` | `earnings_headline.py` archives; per-issuer outlook structs for named companies (AMD, CrowdStrike, Microsoft, Workday, Lam Research and others) | Bundled archives |
| Filings | `CompanyFilingBrowser.swift`, `OwnerFilingChecks.swift` | Owner `filings`; SEC links | Owner only (links work for all) |
| Insider transactions | `CompanyViews.swift` | Owner `listing-insider` (Form 4 datasets) | Owner only |
| Screener | `ReportedStockScreen.swift` | Bundled `Stock-screens.json`, `Stock-industries.json`; owner `stock-screen` (versioned up to `sec-reported-screen-v7`) | Yes (bundled) |
| Compare companies | `ScreenerComparison`, compare desk in `CompanyViews.swift` | Same-filing figures only, so a margin is never computed from mismatched periods | Yes (bundled) |
| Peers | `industry-peers` | SEC SIC industry index | Owner only |
| Fund research (QQQ) | `FundResearch.swift` | Bundled fund files | Yes |
| Corporate transactions | `CorporateTransactions.swift` | Bundled export | Yes |
| Notes | `CompanyNotebookViews.swift` | Device only | Yes |
| Private briefs and cited questions | `OwnerDraftReader.swift`, `OwnerQuestionViews.swift` | Owner drafts and `/assistant/v1/*` ([backend](backend-services.md#brief-generation-the-original-research-pipeline)) | Owner only |
| Reader briefs (original v1 feed) | `BriefViews.swift`, `EvidenceViews.swift` | Reader API `v1/feed` or samples | Sample mode |

## Rules carried through every figure

- Each figure keeps its source filing (accession and URL), period, units and accounting basis. Tapping through reaches the filing.
- Annual and quarterly figures are never mixed. Neither are GAAP and non-GAAP figures.
- A missing value is shown as missing, never as zero.
- Comparisons and screens use figures from the same filing, or say they can't.
- Number changes animate only when the value changes within the same context (`FinancialNumberText`); switching company or period snaps.

## Intended versus actual

| Intended (Dec 3 direction) | Actual |
|---|---|
| Company page leads with charts, then Kea's view; descriptions specific to the company's current position | The Overview starts with the market chart and the analyst entry card. Descriptions are bundled per company and dated |
| Every company page has an "Analyze" entry | Yes: "Analyze with Kea" or "Read the memo" |
| Prices for everyone | Members have no price source, because the Mac doesn't serve members. Needs a licensed feed ([Analyst v2 §11](../future/analyst-v2.md#11-data-platform)) |
| Coverage of any US company | Members get rich pages for bundled companies plus Kea's calls; owner gets any SEC filer |

Detail docs: [FINANCIAL-HISTORY-API.md](../FINANCIAL-HISTORY-API.md), [MARKET-HISTORY.md](../MARKET-HISTORY.md), [PRIVATE-MARKET-DATA.md](../PRIVATE-MARKET-DATA.md), [TSM-QUARTERLY-REPORT.md](../TSM-QUARTERLY-REPORT.md), [ANT-PROSPECTUS-REPORT.md](../ANT-PROSPECTUS-REPORT.md), [BRIEF-COMPARISONS.md](../BRIEF-COMPARISONS.md).

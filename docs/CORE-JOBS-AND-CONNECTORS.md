# Kea’s core jobs and data connections

> **Stale (December 10, 2026).** Written before the analyst. Current sources are in [data sources](design/data-sources.md). Status of every doc: [docs index](README.md).

Kea is a personal assistant for stock investors. Open it to see what changed in your holdings, understand why it matters from original sources, and return to the same research when the next result arrives.

## The three jobs

| Job | What the app does | What determines coverage |
| --- | --- | --- |
| **Know what changed in my holdings and watchlist** | Portfolio shows the selected account or manual book, its holdings and a short list of relevant filings. Updates surfaces recent filed developments and upcoming issuer events. Tap a company or open the original exhibit beside a figure. Follow filings and set reporting reminders from the relevant stock or event. | The private service checks supported SEC issuers on a schedule while it is running. A separate watch follows exact exchange listings. Included reports remain available offline. Live account values and price alerts depend on a connected brokerage and quote feed. |
| **Understand and compare companies** | Search by ticker or name, review what the company does and how it earns revenue, and read its financials, earnings history and original filings. Screen by reported metrics, compare like periods, and test valuation assumptions in DCF where inputs qualify. | Financial coverage comes from original SEC statements and the longer Company Facts archive. The reader checks dates, units, issuer and accounting basis. Some listed companies have only annual history. Market multiples, consensus and analyst ratings require their own data sources. |
| **Follow a line of research** | Open a cited brief, read the source excerpt, ask a follow-up about that exact version, and save the research and reading position. Play a dated summary of eligible portfolio or watchlist updates. | Brief generation and cited Ask use the private assistant service. Saved versions and included data are available locally. The audio briefing reads retained updates and includes dated moves when quotes are available. |

The workflows and their underlying routes are in [Kea workflows](WORKFLOWS.md) and [Kea architecture](ARCHITECTURE.md). The native SwiftUI entry point is `App/KeaApp.swift`. The [build record](BUILD-STATUS.md) identifies which changes are installed on the pilot iPhone and which have been verified for the next update.

## Data connections

| Source | Job it supports | Status and requirements |
| --- | --- | --- |
| **SEC EDGAR Submissions, Company Facts and original exhibits** | Company identity, filings, statements, peer metrics, original revenue and EPS, SEC filing alerts | Live in the private service. The retained store preserves dates, accounting basis, units, accession, original URL and source digest. The listed earnings archive can supply company research and the calendar from already verified reports. [Financial history API](FINANCIAL-HISTORY-API.md) · [SEC developer access](https://www.sec.gov/about/developer-resources) |
| **Issuer investor relations** | Earnings dates, releases, call materials and company announcements | Live for supported company feeds and selected issuer calendars. Original event and source links carry their own publication dates. An issuer release and an SEC exhibit containing the same release describe one event. [Issuer sources](ISSUER-NEWS.md) |
| **OpenAI Responses** | Private filing briefs and cited questions | Server-side configuration with a retained budget ledger. Opening a calendar or reading retained data does not start an inference call. The filing monitor may generate new research when an eligible filing arrives. [Private assistant API](PRIVATE-ASSISTANT-API.md) |
| **SnapTrade** | Read-only brokerage accounts, positions, activity and available value history | Kea implements the connection flow for eligible Robinhood, Schwab and Fidelity configurations. It passed with authored receipts. The pilot has no live brokerage credentials configured. Manual holdings and CSV import work independently. [Brokerage connection](BROKERAGE-CONNECTION.md) |
| **Alpaca IEX and configured quote adapters** | Time-stamped stock quotes, chart data, watchlist moves and price checks | Supported by the private market-data adapter. The pilot has no quote credentials configured. Kea shows coverage and the feed timestamp when available. Commercial deployment needs an appropriate display and redistribution agreement. [Private market data](PRIVATE-MARKET-DATA.md) |
| **Financial Modeling Prep** | Annual analyst estimates and dated rating changes | Optional licensed adapter. Forecasts and analyst actions appear separately from filed results. Provider coverage and display rights determine availability. [API contract](API-CONTRACT.md#private-analyst-data-by-listed-stock) |
| **Independent financial news and expanded call coverage** | Between-filing context and transcripts for more issuers | Issuer feeds and original call links are the current sources. Wider third-party coverage depends on access, permitted in-app display, retention and model use. [News sources and options](NEWS-DATA-OPTIONS.md) |

## How to tell if it works

- **First useful result.** Time how long it takes to open Kea and reach a correctly attributed change in a held or followed company. Track quiet days separately so a real absence of new filings does not count as a failed load.
- **Evidence and return.** Measure whether a reader can identify the fiscal period and original source, open it and return to the same portfolio, calendar day or comparison.
- **Repeat use.** Check whether the same investor returns after the next filing, opens a prior save and uses the change in their own research. Paid demand requires observed use and a payment test.

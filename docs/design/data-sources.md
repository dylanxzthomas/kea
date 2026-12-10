# Data sources and ingestion

**Status:** current as of December 10, 2026.
**Related:** [backend services](backend-services.md) · [analyst data sources and vendor options](../ANALYST-DATA-SOURCES.md) · [news licensing options](../NEWS-DATA-OPTIONS.md)

Kea uses free regulatory data wherever it can. Paid sources are either personal-use licences (fine for the owner, **not** for showing to other users) or not yet bought. Rule from `AGENTS.md`: every source needs a documented permitted basis before it is used, and nothing third-party is shown to users until its display and AI-processing terms are confirmed.

## Source inventory

| Source | What | Client | Limits and caching | Licence status |
|---|---|---|---|---|
| **SEC EDGAR submissions** | Filing lists per company | `research_api.SECClient` | One request a second per process (`RequestThrottle`); 5 s timeout; 300 s cache at `sec_cache_dir/{cik}.json` | Public; SEC fair-access rules (identify with `SEC_USER_AGENT`) |
| **SEC Company Facts (XBRL)** | Reported figures | `financial_history.py`, `market_history.py` | 20 MB cap; receipts on disk; bulk `companyfacts.zip` import into `market-history.sqlite3` | Public |
| **SEC Archives documents** | 10-K, 10-Q, 8-K exhibits, proxies, prospectuses | `documents.py` | 16 MB raw, 3M characters normalized, 30 s (75 s automatic) budget | Public |
| **SEC ticker/exchange list** | Listing search | `owner_listings.py` | Daily | Public |
| **SEC Form 3/4/5 datasets** | Insider trades | `insider_history.py` | Quarterly ZIPs into SQLite | Public |
| **Issuer IR pages** | Earnings dates (ADI, ADSK, AMD, AVGO, MDB, MSFT, NVDA, TSM), TSMC dividends | `issuer_calendar.py`, `issuer_dividends.py` | 30 min TTL, 24 h staleness limit | First-party pages, read for private use |
| **Issuer RSS** | Company news for 14 symbols | `issuer_news.py` | 15 min TTL | First-party feeds |
| **FRED DGS10** | 10-year Treasury yield for valuation | `owner_treasury.py` | | Public, citation required |
| **Alpaca IEX** | Quotes and intraday/daily bars | `owner_market.py` | 1 request/s, 3 s; 15 s quote cache, 25/120 s chart cache | Single-exchange (IEX) data; label as such. **Not configured on the Mac as of Dec 3** |
| **Alpha Vantage** | Daily closes (fallback), earnings call transcripts (analyst) | `owner_market.AlphaVantageMarketData`, `backend/analyst/pricing.py`, pipeline `documents.py` | About 24 requests a day, 6 reserved for the analyst; one close per ticker per day cached in `av-closes.json` | **Personal, non-commercial use only.** Replace before others see prices or transcripts |
| **SnapTrade** | Read-only brokerage accounts, positions, balances, history, activity | `owner_brokerage.py` | 600 s snapshot TTL; 10 s deadline | Personal tier for the owner; commercial tier code exists |
| **Financial Modeling Prep** | Estimates and analyst grades (12 symbols) | `owner_analyst.py` | 4 s, 256 KB | Personal/internal; display needs an agreement. Owner-only route; **not fed to the AI analyst** |
| **Web search** | News for the analyst | `backend/analyst/pipeline/fanout.py` | 19 queries, 60 pages per company per day, cached | Anthropic web search today; Exa or Parallel if keys are set. Store URLs, dates and short quotes only |
| **Anthropic** (Sonnet, Haiku) | Analyst reasoning and reading | `backend/analyst/claude.py` | Budget ledger, $7 per-run estimate gate | API terms |
| **OpenAI** (Responses API) | Briefs, cited questions, chat | `model_provider.py`, `kea-chat` | Per-call cost bounds; daily caps | API terms; `store: false` |

## Ingestion paths

**On request (most data).** The app asks the owner server for a company's financials or filings. The server reads its cache and fetches from the SEC if the cache is stale, inside the throttle and deadline. Results are typed receipts with a `schemaVersion`, a source URL, the period and the retrieval time.

**On a schedule.**
- The filing watch checks seven issuers every 30 minutes and can trigger brief generation.
- The listing watch checks companies users follow.
- Financial history is prewarmed every 4 hours.
- The analyst re-prices published calls once per trading day at the latest close.

**Bundled with the app.** Export scripts (`backend/export_*.py`, `scripts/generate_listing_directory.*`, `scripts/export_analyst_published.py`) write JSON into `App/IncludedFinancials/` and `backend/analyst/published/`. The app verifies the bundled files' hashes. This is how members get financials and screens without a server.

**Bulk.** `backend/market_history_bulk.py` loads the SEC's nightly `companyfacts.zip` into the SQLite archive for screens and comparisons ([MARKET-HISTORY.md](../MARKET-HISTORY.md)).

## Extractors for specific layouts

Some figures can't be read from XBRL. Small, tested extractors handle each one:

| Extractor | Reads | Doc |
|---|---|---|
| `earnings_headline.py` | Quarterly figures straight from 8-K earnings exhibits for 14+ issuers | — (see module docstring) |
| `annual_revenue_mix.py` | Segment revenue from inline XBRL | — |
| `tsm_quarter.py`, `owner_quarter_report.py` | TSMC's consolidated interim report (6-K) | [TSM-QUARTERLY-REPORT.md](../TSM-QUARTERLY-REPORT.md), [OWNER-QUARTER-REPORT.md](../OWNER-QUARTER-REPORT.md) |
| `ant_prospectus.py`, `owner_annual_report.py` | Anthropic's audited prospectus figures (424B4) | [ANT-PROSPECTUS-REPORT.md](../ANT-PROSPECTUS-REPORT.md), [OWNER-ANNUAL-REPORT.md](../OWNER-ANNUAL-REPORT.md) |
| `disclosure_check.py` | Whether a filing has a supported layout | [SEC-DISCLOSURE-CHECK-CONTRACT.md](../SEC-DISCLOSURE-CHECK-CONTRACT.md) |

Layout cases are gated by `scripts/check_sec_filing_layouts.py` ([SEC-FILING-LAYOUT-VERIFICATION.md](../SEC-FILING-LAYOUT-VERIFICATION.md)).

## Rules every source follows

- Keep the source URL, the publication or filing time, the retrieval time, the period, the units and the accounting basis.
- A missing value is missing, never zero. Annual and quarterly figures, or GAAP and non-GAAP figures, are never mixed silently.
- Every fetch has a size cap, a deadline, no redirects (SEC) and no proxies.
- Failures are typed and visible (`check_failed`, `not_configured`, `stale`). Samples never stand in for a failed live read.

## Gaps

What the analyst lacks, and the plan to close it, is in [ANALYST-DATA-SOURCES.md](../ANALYST-DATA-SOURCES.md) and [Analyst v2 §11](../future/analyst-v2.md#11-data-platform):

- display-licensed prices
- estimates and revisions
- licensed transcripts
- 13F, short interest and macro data
- a point-in-time store

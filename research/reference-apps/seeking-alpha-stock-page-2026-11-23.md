# Seeking Alpha stock page: observed structure and what Kea should take from it

Observed **November 23, 2026**. Claude looked at three page views of the public, signed-out site in the desktop app's browser pane: the MSFT Summary page at desktop and phone width, the MSFT Financials (income statement) tab at phone width, and the OGS Summary page as a small-cap comparison. Volume was kept to those views on purpose; no bulk collection was done.

This is a record of **layout, structure and loading behavior**. It does not copy Seeking Alpha's content, data, text or assets. Article headlines and figures that were on screen are left out on purpose.

## How it was observed (and what failed)

- An automated REA capture (launched headless Chrome) was stopped by Seeking Alpha's "Press & Hold" human check. No attempt was made to solve or get around it (REA evidence `ev_b6cb2a04…`).
- The built-in browser pane then loaded the page normally. The user cleared a check in the pane once during the session.
- Sources: page text, the accessibility tree, the list of network requests made while the page loaded, and two phone-width screenshots. Nothing behind a login or paywall was opened.
- **Observed** below means it was seen on the page. **Inferred** means it is a reading of what was seen. Signed-in Premium and the native iOS app were **not** observed, so their layout may differ.

## 1. Page anatomy (observed)

**Header**, in this order: ticker, company name, page subtitle ("Stock Price & Overview" or "Financial Income Statement"), Follow button with follower count, last price, change and percent, close time, then a line with exchange, currency and the after-hours price. On a phone, a full-width "{TICKER} Summary" button (the paid AI summary report) sits between the header and the tabs.

**Two navigation rows:**
- Primary tabs (12): Summary, Ratings, Financials, Earnings, Dividends, Valuation, Growth, Profitability, Momentum, Peers, Options, Charting.
- Content filter (8): All, Analysis, Comments, News, Transcripts & Insights, SEC Filings, Press Releases, Related Analysis.
- At 375 pt both rows scroll sideways and get cut off mid-word ("Transc…", "Divid…"). Most destinations can't be seen without swiping.

**Summary page modules, top to bottom (desktop):**
1. Price chart: range chips 1D–MAX, an "Adv Chart" link, the period change shown as a pill above the selected range, and a key-data grid (52-week range, day range, forward EPS/PE, dividend rate/yield, short interest, market cap, volume, previous close).
2. Seasonality (monthly mean/median returns).
3. Analysis & News: 10 to 12 items with All/Analysis/News filters. Each row shows source/author, relative date, comment count and a Save action, then "More News And Analysis »".
4. Investing groups covering the stock (paid marketplace promotion).
5. Ratings summary: SA Analysts / Wall Street / Quant, Now vs 6M.
6. Factor grades: Valuation / Growth / Profitability, Now / 3M / 6M.
7. Discovery rails: People also follow, Similar to, ETFs holding (each with Compare).
8. Company profile (long paragraph, "More…").
9. Revenue chart, EPS chart, earnings estimates, earnings revisions (up/down counts with a split bar).
10. Valuation, Growth, Profitability, Momentum cards. **Each has exactly five metrics, a grade slot and a "More On X »" link** to its tab.
11. Capital structure, trading data, dividends, dividend growth history.
12. Insider buying and selling table (date, name, title, type, shares, price, value, remaining ownership, 10b5-1 flag).
13. Ownership, peers, risk, technicals.
14. Transcripts (5 latest), investor presentations (5 latest), SEC filings (5 latest with a form-type filter), press releases. Each ends with "See All … »".
15. Income statement, balance sheet and cash flow summaries (about five lines each with "Full … »"), then long-term solvency.
16. "Discover more" (unrelated tickers, inferred to be ad- or recommendation-driven).

On a phone the first screen is the header, the summary button, both tab rows and the top of the chart card. No research appears above the fold.

## 2. Financials tab (observed, phone width)

- A third navigation row: Income Statement / Balance Sheet / Cash Flow.
- **Four full-width dropdowns** come before any data: Period (Annual), View (Absolute), Order (Latest on the Right) and Currency (USD).
- The table has 11 period columns (fiscal years plus TTM). Signed out, only the latest five years and TTM show values; earlier years are locked cells.
- Values are shown like `198,270.0`. **No units label was found in the visible row text.** Inferred: the values are in millions.
- About 40 line items in groups (revenue, operating, non-operating, net income, supplemental per-share items).

## 3. Paywall pattern (observed)

- The ratings and factor grade tables show **the 6-month-old value for free and lock the current one**. The free reader sees a stale rating next to a lock on the current one.
- A Black Friday sign-up offer covered the top of the page on first load.

## 4. Coverage for a small company (observed, OGS)

OGS gets **the same template in the same order** as MSFT. Missing values are shown as `-` (for example Levered FCF YoY), with no explanation of why. Sections are never hidden or reordered based on how much data exists.

## 5. How the data loads (observed in network requests; architecture inferred)

- Each module calls its own small endpoint under `/api/v3/symbols/{ticker}/…`, for example `rating/periods?periods=0,3,6`, `relative_rankings`, `suggested`, `invested_etfs`, `dividend_history?years=1`, `transcripts?only=transcripts&page[size]=5`, `transcripts?only=earnings-slides&page[size]=5`, `sec-filings?filing_category=all&page[size]=5`, `press-releases`, plus a shared `metrics?filter[fields]=…&filter[slugs]=…` call that asks only for the fields a module needs.
- Inferred: the Summary page is an index of **independent modules**. Each one fetches a small preview (usually five items) and links to the full tab.
- Failures stay inside one module. Seasonality returned **403**, then 200 on a retry. While it was failing, the seasonality table showed empty cells and the rest of the page was unaffected.
- The "Similar to" rail briefly showed `0 / 0.00%` before prices loaded, so placeholders can show as fake zeros.

## 6. Kea's company page today (integration branch `gpt/product-focus-08` at `ec06ad8`)

An earlier draft of this note was compared against an old worktree. This section is re-checked against the current integration branch.

- **Company hub** (`App/CompanyViews.swift`): identity and Follow, then four pinned tabs (**Overview, Research, Financials, Sources**).
- **Overview**, in order: verified latest-report figure (links to Financials), the market section, a "price alerts" button, an "Add to portfolio" button, About, issuer headlines (private desk only), "Kea research" path, Latest briefs, readings, coverage line.
- **Market section** (`App/CompanyMarketViews.swift`): price first, a range chart with scrubbing and an optional SPY comparison, the data source and time, and an honest unavailable state. Line color is deliberately a single brand color, not red/green.
- **SEC listing page**: reported changes, then a jump bar (**Financials · Compare · Analysts · Filings**) that scrolls to SEC Company Facts figures, an industry peer comparison (`/owner/v1/industry-peers`, SIC-based), analyst coverage, **insider activity from Form 4** (`insider_history`) and recent filings.
- **Sources tab**: original and cited sources, coverage and up to 12 recent SEC filings.
- Missing data uses section states that say why (not loaded, refresh failed, unsupported, sample).

**Conclusion:** most of the Seeking Alpha stock-page anatomy that Kea can legitimately supply is already built: price and range chart, SEC financials, peers by industry, insider activity, analyst coverage and filings. Seeking Alpha's remaining modules depend on things Kea deliberately doesn't do: proprietary ratings and grades, the contributor network, licensed estimates and revisions, seasonality and technicals, and paid marketplace promotion.

## 7. Where Kea is already better (keep these)

| Seeking Alpha (observed) | Kea today | Keep because |
|---|---|---|
| 12 + 8 tabs that scroll sideways and cut off on a phone | 4 tabs that fit, plus a 4-item jump bar on the SEC page | Every destination is visible without swiping. Don't grow past about 5. |
| Missing values shown as a bare `-` | Each section explains why data is missing | A failed source shouldn't look the same as "no data exists". |
| No units label in the visible financial rows | Figures carry period, basis and source | Avoids misreading units or periods. |
| 4 dropdowns before any financial data on a phone | Figures appear first | Faster to the first number. |
| Stale rating free, current one locked | No ratings we can't support | Showing an out-of-date judgment beside a lock invites misreading. |
| Placeholders can show fake `0.00%` | No silent sample substitution; sample prices are labeled fictional | Same no-fake-data rule as AGENTS.md. |

## 8. What is still worth taking (proposals, not built)

Only gaps that remain after the re-check. None needs a contract change; all would use endpoints that already exist.

**P1. Previews on Overview for data that today sits two levels down (Claude lane, presentation).**
Seeking Alpha's Summary page previews nearly every module and links to the full section. In Kea, insider activity, industry peers and recent filings exist but only appear on the SEC listing page or the Sources tab. Proposal: compact one-line previews on Overview, each loading and failing on its own and linking to the full section:
- **Insider activity**: net buys/sells over a stated window, from the existing Form 4 history; opens the insider section.
- **Recent filings**: the latest 3 by form and date; opens the existing filings list.
These sit below the market section and above About. No new figures, only existing data shown sooner.

**P2. Industry peers as navigation, not only comparison (Claude lane, presentation).**
Seeking Alpha's "People also follow / Similar to" rails let a reader jump straight to a related company. Kea's SIC peers are currently reachable only inside the Compare picker. Proposal: a short "Same industry" rail on Overview listing **supported** peers only (no dead ends), each opening that company's hub. It uses the existing `/owner/v1/industry-peers` reply.

**P3. Tidy the Overview action stack (Claude lane, small).**
Kea's Overview places two full-width secondary buttons ("price alerts" and "Add to portfolio") between the chart and About. Seeking Alpha keeps actions (Follow) in the header. Proposal: move both into the identity row's action area, so research content starts right after the chart. This is polish; do it only alongside P1 or P2.

**Not adopting:** red/green baseline chart coloring (it conflicts with Kea's single-color price line), seasonality, technicals, factor grades, a paid-summary button above the content, "Discover more" filler, and showing every module for every company whether or not it has data.

**Questions for GPT/root before P1–P2:**
1. Is the private desk's caching on `insider_history`, `industry-peers` and filings good enough for Overview to call them on every company open, within SEC fair-access limits? If not, which cached summary should Overview read instead?
2. Is anyone already building Overview previews or a peer rail (for example the hierarchy-42, overview-brief-43 or company-filings-51 lanes)? If so, this note is input to that lane, not a new task.
3. Should P1–P2 also work for companies without the private desk connected, or only when it is connected, like the issuer headlines?

## 9. Open questions to check next

- How does the **native iOS app** lay out the same page? Not observed. It needs a person's device, because App Store builds can't be inspected.
- What do signed-in Premium modules look like (current ratings, the AI summary report)? This needs the user's own Premium login in the pane.
- How do Earnings and Transcripts & Insights work, given they are the closest match to Kea's change-focused research? Worth one more short observation.

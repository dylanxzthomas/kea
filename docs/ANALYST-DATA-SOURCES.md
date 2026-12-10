# Analyst data sources: what to add, what it costs, what it changes

Written December 3, 2026 in the Claude lane. Research only: no account, trial, key, purchase or agreement was made. Every price and term was checked December 3, 2026 at the reference URL listed at the end; anything marked **unverified** is a third-party figure, a page that blocked retrieval, or a term the vendor page does not state. Not legal advice.

## Where the analyst stands

Today the pipeline reads SEC filings, results releases, 8-Ks, the proxy and Form 4 from EDGAR (`pipeline/documents.py`, `wide.py`); earnings call transcripts from **Alpha Vantage `EARNINGS_CALL_TRANSCRIPT`** (`documents.py`); news from Anthropic web search inside Sonnet, 3 groups x 5 searches (`news.py`); estimates and grades from FMP (`owner_analyst.py`); and a private/Alpha Vantage closing price.

The build plan measured news at about **$0.60 of each run**, and found that tripling searches roughly doubled items but left corroboration **near half (46-55%)**. More searching found more items, not better-sourced ones.

Two licensing facts matter now. Alpha Vantage grants use "for personal, non-commercial use" unless agreed in writing [AV2], so the transcript and price feeds do not cover a product others use. FMP requires a separate display agreement for display or redistribution (Nov 18 finding in `NEWS-DATA-OPTIONS.md`, not re-checked).

---

## 1. Fast broad retrieval ("50 sources in a minute")

**How fan-out works.** The current tool searches *inside* the model's turn: Claude picks a query, waits, reads, picks the next, so fifteen searches are effectively serial and every result accumulates as input tokens. The speed comes from moving the loop into code:

1. One cheap call writes 15-25 queries across the six topics.
2. Code fires all queries concurrently (~1-3 s each).
3. Code dedupes URLs and ranks by source tier (issuer/SEC/regulator > wires and major papers > trade press > aggregators), recency, and a per-domain cap.
4. Code extracts text for the top 50-80 pages concurrently.
5. Haiku reads each page in parallel into dated claims with verbatim quotes; code checks each quote (the `reader.py` rule).
6. Code clusters claims by event, counts *independent* publishers, and collapses syndicated copies of one press release to one source.
7. Sonnet sees a claims table, not pages.

Estimated wall time 30-60 s (not measured). Step 6 is what fixes corroboration; breadth alone did not.

| Provider | What you get | Price | Storing/showing | Notes |
|---|---|---|---|---|
| Anthropic web search [A1] | In-loop search; domain allow/block; `max_uses`; dynamic filtering | $10/1k + result tokens | Must show citations when output is displayed | Serial within a turn; no page text returned |
| Anthropic web fetch [A2] | Page/PDF text | Tokens only | Only URLs already in context; no JS pages; cached | Good for a few deep reads |
| OpenAI web search [O1] | In-loop search | $10/1k + tokens ($25/1k non-reasoning preview) | Not reviewed | Same shape as Anthropic |
| Exa [E1] | Neural search, text, highlights, deep search | `auto`/`fast` $7/1k (10 results), `lite` $4/1k; contents $1/1k pages; $10 free/month | **Unverified**; third party says attribution, no persistent caching [E2] | Strong date/domain filters |
| Parallel [P1] | Search and Extract for agents | Search from $1/1k (10 results); Extract $1/1k URLs; $5/month free | Not reviewed | Cheapest found |
| Tavily [T1, T2] | Search + extract | $0.008/credit; search 1-2 credits; extract 1 credit/5 URLs; 1,000 free/month | Not reviewed | Common in agent kits |
| Brave [B1] | Independent index | $5/1k; $5 free/month | Storing results only "with a custom plan" | 50 qps; fetch pages yourself |
| Perplexity [PX1, PX2] | Search API; Agent API tools | Search $5/1k ($1 fast), up to 5 queries per billed request; Agent search $2.50/1k, fetch $0.50/1k | Not reviewed | Sonar fees ($5-14/1k) and reported Sonar deprecation **unverified** [PX3] |
| You.com [Y1] | Search, Extract, Finance Research | $5/1k; extract $0.90/1k; Finance Research $110/1k | Not reviewed | |
| SerpApi [S1] | Scraped Google | $150/mo for 15k ($10/1k); legal shield from that tier | Google ToS risk | No page text |
| Jina [J1] | Reader (URL to text), Search | 10M free tokens; per-token price **unverified** | Not reviewed | Fallback extractor |

**Cost per company, 20 queries and 50 pages.** Model prices [A3]: Haiku 5.5 $0.10/$0.50 per M tokens (prompts under 100k), Sonnet 5.5 $2/$10. Reading 50 pages x ~4k tokens with Haiku is ~$0.03; Sonnet synthesis on ~30k in / 6k out is ~$0.12.

| Route | Search + extract | Total (estimate) |
|---|---|---|
| Today: in-loop Anthropic, 15 searches | $0.15 fees + tokens | **~$0.60 measured** |
| In-loop Anthropic pushed to 50 sources | $0.20 + ~$0.40-1.00 tokens | ~$0.60-1.20 |
| Code fan-out, Parallel | $0.07 | **~$0.22** |
| Code fan-out, Perplexity Search + own fetch | $0.02-0.10 | ~$0.20-0.30 |
| Code fan-out, Exa | $0.19 | ~$0.34 |
| Code fan-out, Tavily advanced | $0.40 | ~$0.55 |

**Effect on the memo.** Drivers, risks and change conditions get event-level evidence with a count of independent publishers. Reduces single-source claims, press-release echoes counted as corroboration, and whole-reply loss (the Wingstop Haiku-news failure; per-page reads cannot lose everything at once).

---

## 2. Financial news APIs

| Provider | What you get | Price | Storing/showing |
|---|---|---|---|
| Benzinga [BZ1, M1, M2] | Real-time newswire, analyst ratings (125-150 actions/day), calendars | Direct: quote only. Via Massive: $99/mo per dataset, **"Individual use only"** | Display and AI rights need a Benzinga contract |
| Massive news [M3] | Ticker-tagged headlines, per-ticker sentiment with reasoning, publisher link; hourly | In all Stocks plans | Links/summaries only; individual plans personal |
| Finnhub [FH1] | Company news, press releases | Tiers $49.99-199.99/mo (search snippet of official page) | Written approval to share data or derived results (Nov 18) |
| Tiingo [TI1] | Curated news, 3 months history | $30/mo personal; $50/mo internal commercial | Redistribution priced separately |
| Marketaux [MX1] | Entity-tagged news, sentiment | Free 25/day; $29-199/mo | **Unverified** |
| Stock News API [SN1] | Ticker news, sentiment, upgrades | $19.99 (non-commercial) / $49.99 ("sites/apps") | Business terms by quote |
| NewsAPI.org [NA1] | General headlines, no full text | Free dev-only, 24 h delay; $449/mo | Free plan barred from production |
| GDELT DOC 2.0 [G1, G2] | Global news index, tone, ~3-month window | Free, keyless | Commercial use allowed; must cite GDELT with link |
| Alpha Vantage NEWS_SENTIMENT [AV1, AV2] | Ticker/topic news with sentiment | Free 25/day; $49.99-249.99/mo | Personal, non-commercial unless agreed |
| Dow Jones Factiva [DJ1] | Licensed archive incl. WSJ | Quote only | Contract |
| LSEG / Reuters [LS1] | Reuters wire, machine-readable news | Quote only | Workspace API bars server-side use |

**Effect on the memo.** A ticker-tagged feed is a complete event list to check search against, so "what happened since the last memo" stops depending on search ranking. Analyst actions feed the **consensus comparison** with who moved and when. Reduces missed events and undated news. A headline feed does not raise corroboration by itself; clustering does.

---

## 3. Earnings call transcripts and IR

| Provider | What you get | Price | Storing/quoting |
|---|---|---|---|
| EarningsCall.biz [EC1] | From 2020, S&P 500+; Premium adds speaker names/titles, prepared remarks split from Q&A, word timestamps; Ultimate adds audio; ~half within 15 min | $60 / $69 / $129 / $155 per month | Commercial terms not shown (**unverified**) |
| FMP [FMP1] | Transcripts with estimates, grades, 13F | $29 / $69 / $139; transcripts on Ultimate (search snippet; page 403; third parties conflict) | Display agreement needed |
| API Ninjas [AN1] | Transcript endpoint (**unverified**) | $39-199/mo | Commercial use on paid plans |
| Finnhub [FH2] | Transcripts | Paid add-on (competitor's claim, **unverified**) | Approval for derived results |
| Quartr API [Q1, Q2] | Live audio and transcripts, slides, filings, 18,000+ companies, markdown output | "Custom pricing" | Markets to AI builders; contract |
| Issuer IR webcasts | Audio, slides | Free | Issuer terms; own transcription |

**Effect on the memo.** Speaker-labeled Q&A lets the reader attribute guidance to the CFO rather than an analyst's question; history to 2020 gives 20+ calls for the **management track record** (`management_scorecard`: guidance vs. outcome, raised vs. cut). Slides add segment KPIs absent from releases. Reduces missing guidance history, misattributed quotes, and the license gap in today's source.

---

## 4. Estimates, ratings and fundamentals beyond SEC

| Provider | What you get | Price | Display |
|---|---|---|---|
| FMP (today) [FMP1] | Consensus, targets, grades | $29-139/mo | Agreement needed |
| Finnhub [FH1, FH2] | Estimates, recommendation trends | All-in-One $2,500-3,500/mo reported (**unverified**) | Written approval |
| Zacks / via Intrinio [Z1, Z2] | Consensus EPS, sales, target price, revisions | Quote only | Contract |
| Visible Alpha [VA1] | Line-item broker-model consensus, 7,300+ companies | Enterprise | Contract |
| FactSet / Capital IQ [FS1, CQ1] | Everything | ~$12k-50k per user-year (third-party, **unverified**) | Separate redistribution |
| EODHD [EO1] | Fundamentals, EOD, news | $59.99-99.99/mo | Business plans; terms **unverified** |
| Intrinio [IN1, IN2] | Fundamentals, EOD, 15-min delayed; Zacks add-ons | Startup ~$333/mo (press release, **unverified** on pricing page) | Startup includes commercial display |

**Effect on the memo.** Revision history turns "where we differ from the Street" into a direction (estimates rising or falling into the print). Segment consensus lets **drivers** say which driver the Street models differently. Reduces stale consensus.

---

## 5. Prices with display rights

| Provider | Price | Display to users |
|---|---|---|
| Massive [M1, M2] | Advanced $199/mo individual only; Business $2,499/mo, real-time Fair Market Value, "No Exchange Fees or Approvals"; startups 25%+ off year one | Business tier designed for it |
| Tiingo [TI1] | $50/mo internal commercial | Redistribution priced separately |
| Alpaca [AL1] | Free IEX-only; $99/mo all exchanges | Not stated (**unverified**); Broker API via sales |
| Databento [DB1] | $199/mo, no license fees; Plus $1,750/mo incl. external distribution | Most datasets redistributable after 24 h |
| Twelve Data [TD1] | $29-999/mo individual | Business plan required for customers |
| Intrinio [IN1] | ~$333/mo | 15-min delayed + EOD with display |
| IEX Cloud [IX1] | Closed August 31, 2024 | — |

**Exchange licensing.** Showing *real-time* quotes makes Kea liable for per-user exchange fees and reporting (Nasdaq Basic non-professional fees were cents per user per month in 2014 filings [NQ1]; current schedule **unverified**). Delayed and closing prices generally avoid per-user exchange fees but still need the vendor's redistribution license. Kea refreshes on events, so a timestamped closing or delayed price suffices.

**Effect on the memo.** Fixes **stale prices** in the return arithmetic (the Nvidia rerun's stale base overstated return ~8 points and buy-below by $36) and licenses the price the app shows.

---

## 6. Free and regulatory datasets

| Dataset | Freshness / access | Memo use |
|---|---|---|
| 13F (EDGAR) | Quarterly, ~45-day lag; free | Crowding, specialist funds entering/exiting (risks, cases) |
| 13D/13G (EDGAR) | Event-driven; free | Activists, 5% holders (catalysts, change conditions) |
| EDGAR full-text search | Minutes; free (not re-checked) | Every 8-K or exhibit naming a customer, suit or covenant |
| FINRA short interest [FN1] | Twice monthly, 7 business days after settlement; free files, 5-year API | Short crowding (bear case) |
| SEC fails-to-deliver [SE1] | Twice monthly, ~2-week lag | Supplement to short data |
| FRED [FR1] | Free key; must show non-endorsement notice; third-party series need owner consent | Macro drivers |
| Treasury yield curve | Daily; free (not re-checked) | Discount rate |
| ORATS implied volatility [OR1] | $199/mo delayed, individual license (search summary) | Market-implied move vs. case spread |
| USAspending [US1] | Free public API | Government revenue concentration |
| openFDA [FD1] | Free key, 120k requests/day | Recalls, adverse events, approvals |
| USPTO Open Data Portal [PT1] | Free key; PatentsView moved here March 20, 2026 | R&D direction |
| Job postings | Vendor quotes only (**unverified**) | Hiring as demand signal |
| Similarweb / Sensor Tower [SW1, ST1] | Vendr medians ~$36k and ~$74k/yr (third-party) | Consumer demand; Tier 3 only |

**Effect on the memo.** Positioning data gives **risks** and **cases** a market-side view the filings lack; regulatory datasets give dated primary evidence for **change conditions** ("FDA decision", "contract recompete"). Reduces news-sourced claims about holders, short interest and contracts that the primary record states directly.

---

## Recommended stack

| Tier | Add | Monthly |
|---|---|---|
| **$0-50** | Code fan-out on Parallel (or Exa); Haiku per-page reader; GDELT; 13F, 13D/G, EDGAR full-text, short interest, FTD, FRED, Treasury, openFDA, USAspending, USPTO | ~$5-30 usage |
| **$50-300** | + licensed transcripts (EarningsCall Premium $69 / Ultimate $129, or FMP Ultimate $139 to combine transcripts, estimates and 13F); + ORATS $199 if implied moves earn their place | ~$100-300 |
| **$300+** | Intrinio Startup (~$333) or Massive Business ($2,499) for display-licensed prices and fundamentals; Benzinga or Quartr contracts covering AI processing and display; Visible Alpha only if segment consensus proves decisive | $333 to thousands |

**First three integrations**

1. **Code fan-out retrieval with event clustering** (Tier 1). Meets the speed/breadth ask, attacks the measured weakness (corroboration near half), and cuts news from ~$0.60 to ~$0.20-0.35. Gather once per memo and share across both averaged runs.
2. **Licensed, speaker-labeled transcripts back to 2020** (Tier 2). Replaces a personal-use source and supplies the guidance history the management scorecard and change conditions need.
3. **Positioning and regulatory pack from free federal data** (Tier 1). 13F deltas, 13D/G, short interest and FTD computed by code into a block like the insider-trades block, no subscription.

**Expected cost per analysis.** The news step falls from ~$0.60 per run to ~$0.20-0.35 per memo. Model cost moves from $2.40-3.20 per run to roughly $2.05-2.90 per run, about $0.60-0.90 less per two-run memo. Fixed subscriptions add $0-300/month: at ~110 memos/month (220 companies x 6 refreshes/yr) that is $0-2.70 per memo; in a small pilot the fixed fee dominates. The $0.60 news share is from the wide-evidence run and is not re-measured on the driver-first configuration.

**Licensing risks to clear before users see third-party content**

1. **Alpha Vantage** transcripts and prices: personal, non-commercial unless agreed in writing [AV2]. Replace or license first.
2. **FMP, Finnhub, Tiingo, Twelve Data, Massive individual plans**: personal or internal only; display and *derived results* need a business or display agreement.
3. **Search results**: Anthropic requires citations when output is shown [A1]; Brave permits storage only on a custom plan [B1]; others **unverified**. Store URLs, dates and short quotes, not page bodies, until terms are read.
4. **Quoting**: short attributed quotes plus links; never full articles or transcripts without a contract granting it.
5. **AI processing**: each news/transcript contract must allow sending content to a named model provider and showing model-written summaries. Benzinga and Quartr market this; no scope is signed.
6. **Real-time prices**: avoid; show timestamped delayed or closing prices under a license that includes display.
7. **FRED and GDELT**: show the required notice and citation; check copyright flags on third-party FRED series.

---

## References (all checked December 3, 2026)

- [A1] https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool
- [A2] https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-fetch-tool
- [A3] https://platform.claude.com/docs/en/about-claude/pricing
- [O1] https://developers.openai.com/api/docs/pricing
- [E1] https://exa.ai/pricing ; [E2] https://theneuralbase.com/exa-api/learn/advanced/attribution-requirements/ (third-party)
- [P1] https://parallel.ai/pricing
- [T1] https://www.tavily.com/pricing ; [T2] https://docs.tavily.com/documentation/api-credits
- [B1] https://brave.com/search/api/
- [PX1] https://docs.perplexity.ai/getting-started/pricing ; [PX2] https://docs.perplexity.ai/docs/getting-started/pricing.md ; [PX3] https://www.activepieces.com/blog/perplexity-sonar-api-cost-per-search-2026-guide.md (third-party)
- [Y1] https://you.com/pricing
- [S1] https://serpapi.com/pricing
- [J1] https://jina.ai/reader/
- [BZ1] https://docs.benzinga.com/introduction/faq (search snippet; benzinga.com/apis returned 403)
- [M1] https://massive.com/pricing ; [M2] https://massive.com/business ; [M3] https://massive.com/docs/rest/stocks/news
- [FH1] https://www.finnhub.io/pricing-stock-api-market-data (search snippet; page did not render) ; [FH2] https://www.roic.ai/blog/finnhub-alternative-roic-ai-vs-finnhub-api (competitor)
- [TI1] https://www.tiingo.com/about/pricing
- [MX1] https://www.marketaux.com/pricing
- [SN1] https://stocknewsapi.com/pricing
- [NA1] https://newsapi.org/pricing
- [G1] https://www.gdeltproject.org/about.html ; [G2] https://jentic.com/apis/api.gdeltproject.org/gdelt (third-party)
- [AV1] https://www.alphavantage.co/premium/ ; [AV2] https://www.alphavantage.co/terms_of_service/
- [DJ1] https://datarade.ai/data-providers/dow-jones-factiva/profile ; [LS1] https://developers.lseg.com/en/product/news
- [EC1] https://earningscall.biz/api-pricing
- [FMP1] https://site.financialmodelingprep.com/api/pricing-md (search snippet; direct fetch 403)
- [AN1] https://api-ninjas.com/pricing
- [Q1] https://quartr.com/products/quartr-api ; [Q2] https://quartr.com/pricing/api
- [Z1] https://wrds-www.wharton.upenn.edu/pages/about/data-vendors/zacks/ ; [Z2] https://docs.intrinio.com/documentation/web_api/get_zacks_eps_estimates_v2
- [VA1] https://www.spglobal.com/market-intelligence/en/solutions/products/visible-alpha-data-services
- [FS1] https://vendr.com/buyer-guides/factset ; [CQ1] https://costbench.com/software/financial-data-terminals/sp-capital-iq/ (third-party)
- [EO1] https://eodhd.com/pricing
- [IN1] https://help.intrinio.com/licensing-data-usage-requirements ; [IN2] https://natlawreview.com/press-releases/intrinio-opens-institutional-grade-financial-data-everyone-showcased-new
- [AL1] https://docs.alpaca.markets/docs/about-market-data-api
- [DB1] https://databento.com/pricing
- [TD1] https://twelvedata.com/pricing
- [IX1] https://www.alphavantage.co/iexcloud_shutdown_analysis_and_migration/
- [NQ1] https://www.federalregister.gov/documents/2014/07/22/2014-17144/self-regulatory-organizations-the-nasdaq-stock-market-llc-notice-of-filing-and-immediate
- [FN1] https://www.finra.org/finra-data/browse-catalog/equity-short-interest
- [SE1] https://www.sec.gov/data-research/sec-markets-data/fails-deliver-data
- [FR1] https://fred.stlouisfed.org/docs/api/terms_of_use.html
- [OR1] https://orats.com/data-api (via search summary)
- [US1] https://api.usaspending.gov/
- [FD1] https://open.fda.gov/apis/authentication/
- [PT1] https://www.uspto.gov/subscription-center/2026/patentsview-migrating-uspto-open-data-portal-march-20
- [SW1] https://www.vendr.com/marketplace/similarweb ; [ST1] https://www.vendr.com/marketplace/sensor-tower (third-party)

---

## Implemented: code fan-out news (December 3, 2026)

`backend/analyst/pipeline/fanout.py` replaces the in-model news step (`KEA_ANALYST_NEWS=model` restores it). Nineteen topic queries run at once through a `SearchProvider`: Anthropic web search via Haiku today, Exa or Parallel automatically when `EXA_API_KEY` or `PARALLEL_API_KEY` is in the analyst `.env` (the Parallel request shape is unverified against a live key). Pages are deduped, capped at four per site and 60 in all, fetched (blocked or paywalled pages are skipped), dated from page metadata, and read by Haiku into claims kept only when the quote is verbatim on the page; claims older than a year are dropped. Code clusters claims into events within four days, counts independent publishers (syndicated copies of one quote count once) and ranks by tier. One Haiku call names consensus and competitors by event id; code maps ids back to returned pages. Cached per company and day, so both averaged runs share it.

**One live check, MSFT, December 3** (justified: offline fakes cannot measure real breadth, fetchability or cost):

| | Old in-model step (same day) | Code fan-out |
|---|---|---|
| Cost | $0.58 | **$0.25** |
| Wall time | ~28 s (3 groups in parallel) | 42 s |
| Search results | 118 | 113 |
| Pages actually read | 0 (model saw encrypted results) | 36 of 60 (24 blocked or paywalled) |
| Claims with a verified quote | n/a | 138 (3 dropped) |
| Distinct publishing sites | 42 cited | 20 read |
| Corroborated | 42% of items, by the model's own citing | 16 of 45 published items (36%); 16 of 109 events (15%) |

The two corroboration figures are not the same measure: the old label counted any item the model cited two sites for, the new one requires two independent publishers whose text supports the same event. That check ran before page dates and the one-year cutoff were added; 25 of 109 events were undated. The breadth limit is fetchability: a third of pages refused a plain fetch, which a provider that returns page text (Exa, Parallel) removes.

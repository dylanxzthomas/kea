# Seeking Alpha as a starting architecture

## Decision

Build a **research-first investing app whose main differentiation is its brand and user experience**. Follow companies, understand developments, explore the financial evidence and opposing arguments, then return when something relevant changes. The app should feel coherent and desirable before it asks people to learn a research terminal.

The user's branding/UX insight changes the priority: we do not need to invent a feature no competitor has. We need to make a valuable research workflow meaningfully easier and more enjoyable to use, while preserving enough depth to earn trust. Novel AI is not a requirement. Attractive screens alone are not evidence of product usefulness either; the research underneath must hold up.

**Product promise:** “Understand the companies you follow, and what changed.” This is a working positioning statement, not a final name or a claim of superior investment returns.

**First audience hypothesis:** adult self-directed investors who follow a manageable set of US companies, want substantive research on their phones, and currently stitch together news, company materials and other people's opinions. Do not limit the product to sophisticated users willing to write formal investment theses. An optional “What are you watching?” question can improve relevance without becoming an onboarding assignment.

Research date: November 18, 2026. The accompanying reports examine official product/help/editorial material and a small public-review convenience sample. This is a substantial documented product teardown, **not full authenticated testing of every paid or native feature**. Current public website company/ratings navigation was also inspected. Paid account flows, current native iPhone usability and proprietary internal systems were not directly audited. Financials navigation in the browser encountered an automated-access block; that is an observation limitation, not a consumer UX defect.

### Public workflow checks, November 23, 2026

The [Robinhood and Seeking Alpha workflow audit](../research/reference-apps/robinhood-seeking-alpha-kea-2026-11-23.md) combines 20 Robinhood iPhone screenshots with direct public REA observations and a ranked implementation sequence for Kea.

Claude’s desktop browser pass observed the public Microsoft and ONE Gas company pages at desktop and phone widths, including Microsoft’s income statement. The note records visible behavior and the scope of the signed-out session. [Stock-page observations](../research/reference-apps/seeking-alpha-stock-page-2026-11-23.md)

| Question | Evidence | Kea decision |
|---|---|---|
| Can someone reach a company's data straight from ticker search? | REA opened Seeking Alpha's public search guide. The guide documents ticker results that open a specific symbol tab such as Income Statement, and an optional direct comparison. The separate Apple stock-page capture reached a human-verification prompt, so this session did not exercise the live dropdown. [Search guide](https://help.seekingalpha.com/basic/how-to-use-the-basic-search-bar-for-effortless-navigation) · [Public Apple page](https://seekingalpha.com/symbol/AAPL) | An exact covered ticker in Companies offers **Financials** and **Research** shortcuts using the existing native routes. Back returns to the search. |
| What makes stock screening repeatable? | Seeking Alpha documents predefined screens, criteria grouped by category, and named saved filters in its public support material. [Stock screener guide](https://help.seekingalpha.com/premium/what-are-screeners-and-how-can-i-discover-stocks-using-them) | Give people meaningful starting filters and a direct route into the result's financial evidence. Keep the reported criteria and source visible. |
| What should a chart gesture reveal? | REA read Robinhood's documentation of a long press to scrub a particular observation, with pinch and pan as separate actions. REA also opened TradingView's public Apple overview and observed range buttons that show the return alongside each period, plus a separate full chart. The attempted one-month button click timed out. TradingView documents distinct intervals for chart bars. [Robinhood advanced charts](https://robinhood.com/us/en/support/articles/using-advanced-charts/) · [TradingView Apple overview](https://www.tradingview.com/symbols/NASDAQ-AAPL/) · [TradingView interval guide](https://www.tradingview.com/support/solutions/43000747934-time-intervals-how-much-market-activity-each-candle-shows/) | Verify that Kea's existing scrubber shows the observation date and price, and that range changes identify the underlying interval. |
| How can a reader check sources without losing the summary? | REA clicked the source count on the public Perplexity Finance summary. A dismissible source list exposed publisher, headline and time without navigating away. This check did not exercise streamed answers. [Perplexity Finance](https://www.perplexity.ai/finance) | Keep original documents a tap from the claim or summary, with issuer and reporting period visible. |
| How does someone find an event category? | REA saw topical navigation and event cards on Polymarket's public home page. The Finance link click did not establish a changed category in the capture. [Polymarket public markets](https://polymarket.com/) | Use the event type, issuer and date to organize Kea's stock updates and preserve the filter when a reader returns. |
| What makes search feel predictable? | REA read Linear's public changelog about ranking exact commands first and preserving a member search when returning from a profile. This documents the behavior of its signed-in app. [Linear changelog](https://linear.app/changelog) | Prefer exact ticker actions over similar names. Restore the search after a reader visits a destination. |

REA capture receipts were `ev_9a86628088130a77b839d914a8bcaa54feaeed210ef9ffa5cb1306aa57f62564` (Seeking Alpha help), `ev_9036f628b5261736d024022e9fde089b26a01f58cef161638212d9b99cbfb9f1` (verification prompt), `ev_895fb48e228de52ee1ec9cbeaae677ebb7c76943a8be27350a823521cfc5c0ac` (Robinhood help), `ev_719a24fdf6a7839f40c266c8a0941a14eb775cbce49f1ee29c0d041ff71fb783` (TradingView range), `ev_1817c514e0fb4682f0e2f38fe17d6bdf3b0a1351ed2b913d392901d30b469ed9` (Perplexity source list), `ev_7467123db848316cc2080bfa47c38cbe3dfd9787063d951aaf8e97da48dec002` (Polymarket market categories) and `ev_b122700c35af7ba28d588db0e03ad86a0bf8a84b3ff16c3fc64aea968c637cf8` (Linear changelog).

On November 24 a signed-out REA capture opened TradingView's Apple Earnings page and let it render. It exposed separate annual and quarterly choices for EPS and revenue, a last-quarter result with an explicitly attributed estimate, and a separately gated forecast. This capture did not unlock the forecast or exercise its charts. Seeking Alpha's public guide describes a separate path from earnings figures to transcripts and audio. Kea pairs its own verified period, reported figures and exact SEC exhibit with issuer materials for the same release date. Licensed estimates and call content keep their own coverage. [TradingView Apple earnings](https://www.tradingview.com/symbols/NASDAQ-AAPL/financials-earnings/) · [Seeking Alpha earnings guide](https://help.seekingalpha.com/basic/what-is-the-earnings-tab-and-how-do-i-use-it)

TradingView earnings REA receipt `ev_e753e6bef11d8c8cb783060751f623e700e59d74176d76b20fce1e1057bc8939`.

On November 24 REA selected Monday, November 23 in Seeking Alpha’s public calendar. The URL kept the selected date and the list put CrowdStrike on that date, with a separate link to company earnings. REA read TradingView’s public earnings calendar and Robinhood’s Earnings Hub guide during the same pass. TradingView separates reported and estimated figures. Robinhood documents access from a holding, Search and the stock page. The Robinhood observation was limited to the public guide and the supplied mobile screenshots. The Seeking Alpha and TradingView observations were signed out. Kea puts the latest original SEC filing in the dated calendar and the followed-company Updates feed. Keep the fiscal period and verified accounting basis beside the figure. [Seeking Alpha November 23 calendar](https://seekingalpha.com/earnings/earnings-calendar/2026-11-23) · [TradingView calendar](https://www.tradingview.com/earnings-calendar/) · [Robinhood Earnings Hub](https://robinhood.com/us/en/support/articles/earnings-hub/)

REA receipts for the date selection and the two public references were `ev_ac521d99ed50817c7ebdb0a4a4fb29967cff38e321ebdcf3547cd8171a7c2930`, `ev_4254b0a29b08f84eed196a819f4b7d3dcf452935f256792f1adbb43f9426f41f` and `ev_80a53ee138d8ce364eceb97e647b19245467fa51e42375c1f9230a8688e0ea42`.

The public CrowdStrike stock page on Robinhood showed price ranges, a short business description, market statistics, news attribution and a separate analyst section. Public overlays blocked the REA range click. TradingView’s CrowdStrike earnings page showed its adjusted result beside an estimate and separate materials and call controls. The materials click timed out. Seeking Alpha’s brokerage guide describes daily holding synchronization and portfolio-level research. The signed-in brokerage flow was outside this observation. In Kea, portfolio selection scopes independent issuer filings and the company overview can lead with a newer SEC earnings release when it has a later fiscal end. The report names the accounting basis. [Robinhood CrowdStrike](https://robinhood.com/us/en/stocks/CRWD/) · [TradingView CrowdStrike earnings](https://www.tradingview.com/symbols/NASDAQ-CRWD/financials-earnings/) · [Seeking Alpha brokerage guide](https://help.seekingalpha.com/premium/how-can-i-link-my-seeking-alpha-portfolio-with-my-broker)

On November 24, REA opened and let the public TradingView Analog Devices earnings page render. It exposed a dated latest-report card, an Earnings materials button, and separate annual and quarterly controls for EPS and revenue. The prose summary described the previous quarter while the card was already dated November 24. The latest card displayed USD 4.06 per share, which matches the adjusted EPS in the issuer’s original exhibit. The same exhibit reports USD 3.40 GAAP diluted EPS. Kea binds its figure, accounting basis and issuer links to the same report and keeps the conference call as a separate scheduled event. This pass observed the public page. [TradingView Analog Devices earnings](https://www.tradingview.com/symbols/NASDAQ-ADI/financials-earnings/) · [SEC earnings exhibit](https://www.sec.gov/Archives/edgar/data/6281/000000628126000087/adiq426exhibit991.htm) · [Issuer webcast](https://investor.analog.com/events/event-details/q4-2026-analog-devices-inc-earnings-conference-call)

REA receipt `ev_79af38686bfbeb7d15742af5bca8b4c7d3320503ea6ed1546eca58e61c8b1034`. The subsequent Earnings materials click timed out in `ev_4b77c466a34084873df6cd0c608b36f1a59d08d21f93deab468c6e0ff6bfb7a6`. The issuer’s public webcast and earlier transcript supplied the corresponding Kea routes.

On November 24, REA opened Seeking Alpha’s public Key Stats Comparison guide. The guide places the comparison under Peers and lets the reader change symbols. Opening the Apple peers page reached a human verification prompt. The guide establishes the navigation pattern. Kea’s screener opens the two chosen issuers in the period already selected. A connected screen compares its own dated results even for listings outside the included archive. Each column keeps its original fiscal period, reporting basis, currency and source links. Included historical comparison remains available when both listings have the selected period. TradingView’s public support separately describes rebasing a chart for price performance comparisons. That workflow informs Kea’s market chart and uses a distinct comparison from reported financial amounts. [Seeking Alpha Key Stats Comparison](https://help.seekingalpha.com/premium/how-to-compare-stock-performance-with-premiums-key-stats-comparison) · [Apple peers page](https://seekingalpha.com/symbol/AAPL/peers/comparison) · [TradingView comparison scale](https://www.tradingview.com/support/solutions/43000477709-when-comparing-symbols-i-only-see-detached-lines-on-the-chart/)

REA receipts `ev_51dc240a568f288c2463751d6cb8b20d0fa24e96d1896df99adcdb8336bfd530` for the guide and `ev_1b5dca3e02b8a8c71dcc15ee74c85ee6f66ca4192f2db74f8af46caed31032a9` for the public page.

On November 24, REA opened TradingView’s public Lam Research financials (`ev_ad169a63d26adf6efc0415061c48985c309eedfd3d896be2550a5367c81527e7`). Its Segments view calls out the largest source of sales and the comparable prior year. Kea adds the company’s own explanation of who pays, compares that source against both the rest of sales and the same fiscal period, and opens the exact underlying statements. Lam labels these two lines as a revenue breakdown. [TradingView Segments](https://www.tradingview.com/symbols/NASDAQ-LRCX/financials-segments/) · [Lam Research 10-Q](https://www.sec.gov/Archives/edgar/data/707549/000070754926000054/lrcx-20260927.htm)

The supplied Robinhood screenshots show shares directly under each symbol in the positions list and a separate account area. Seeking Alpha’s public guides document consolidated linked portfolios and manual shares and purchase price. The Robinhood stock-page observation was signed out. Kea makes the exact holding available from the company itself. It shows an account’s share count and available average cost alongside the account name. A brokerage read starts when the reader opens Your positions. [Seeking Alpha brokerage linking](https://help.seekingalpha.com/premium/how-can-i-link-my-seeking-alpha-portfolio-with-my-broker) · [Seeking Alpha manual holdings](https://help.seekingalpha.com/how-can-i-input-the-amount-of-shares-i-have-bought-and-the-share-price-into-my-portfolio)

On November 25, Seeking Alpha’s public alert guides showed a portfolio selector, stock-level alert preferences and digests that summarize a portfolio’s updates. The signed-in controls were outside this documentation check. Kea takes the same need for relevance into its readers. The issuer selector scopes the written updates, dates and spoken briefing without editing watchlists, holdings or alert preferences. [Seeking Alpha portfolio digests](https://help.seekingalpha.com/how-do-i-set-up-real-time-alerts-for-my-seeking-alpha-portfolio) · [Stock-level alert preferences](https://help.seekingalpha.com/basic/how-do-i-manage-my-email-alerts)

On November 24, the public TradingView Fundamental Graphs page showed Apple and Alphabet in one chart configuration with one metric and selectable one-, three-, five- and ten-year ranges. Its official guide describes percentage and indexed scales. REA’s browser startup timed out on this page, so the observation used the public page and guide. Kea keeps the reported amounts and adds a chart of revenue growth from the first matched fiscal period. Selecting a period keeps the reported amounts and both original filings available. [TradingView Fundamental Graphs](https://www.tradingview.com/fundamental-graphs/) · [TradingView comparison and scale guide](https://www.tradingview.com/blog/en/smarter-insights-with-fundamental-graphs-53091/)

The three public page receipts were `ev_b27b2521464e6df90ff898c3c3fcc292aa19cb19b025aa835c4a4602e400639c`, `ev_a0bbbcc6c7f705139f9397f9c3e5a518c59f509aaa91760328d3355f0b7a0b6a` and `ev_24c43ab53536a7cb5b00f2b807fefda48ebb2a0c3b0a60acc48b629df0606c02`.

On November 24, REA opened Robinhood’s public corporate-actions guide and saw an explicit Mergers section, separate from splits and spin-offs. The guide distinguishes stock consideration, cash and the treatment of fractional shares. Seeking Alpha’s public M&A page grouped updates by deal and separately showed reported developments in the CrowdStrike and Zscaler coverage. The REA browser reached human verification there, so the Seeking Alpha observation used the indexed public page. In Kea, either issuer leads to the same dated transaction. The reader separates the announced exchange terms, the share-price date used to value them and the conditions required before closing. [Robinhood corporate actions](https://robinhood.com/us/en/support/articles/mergers-stock-splits-and-more/) · [Seeking Alpha M&A](https://seekingalpha.com/market-news/m-a)

REA receipts `ev_999597d0d728292c285ad4c6db4e8a8743be05d231e1e4104ea5bfda2d8c54b5` for Robinhood and `ev_eda198e11d2329967056d89bf5fc99604563b1af412a288e222d7633c00560da` for the Seeking Alpha access prompt.

Fidelity’s public Trader+ guide documents selecting an account in Positions, choosing which columns are shown and exporting a CSV. REA’s browser navigation ended before capture on that page, so the documented controls are the basis for this comparison. Kea maps the report’s columns, keeps accounts distinct and retains market values with the explicitly confirmed report date. [Fidelity Positions guide](https://www.fidelity.com/trading/trader-desktop-user-guide/positions)

On November 24, REA opened TradingView’s public QQQ Holdings page (`ev_5ae29fc43c8646693c74d2b3ccd2a9465db39fd138e9dd5ec13bacbdbe5bc8e1`), Seeking Alpha’s public search guide (`ev_eb416895d8dc0932c7ab52cf6f71adfbe2bbc2dc7d0822cbaeaa54c833164cff`) and Invesco’s QQQ page (`ev_d46746ef55b411221ef908d9c101569ed658501f0bb67b693c01c020fadfc267`). TradingView has a Holdings tab and describes weight, shares and value. Seeking Alpha points to Holdings and Expenses in its ETF search. Invesco’s rendered table exposed ten weights, their total and the source date. The pass used public pages. Kea opens the actual fund from search, shows dated weights with their sources and gives covered holdings a route to stock research. [TradingView QQQ Holdings](https://www.tradingview.com/symbols/NASDAQ-QQQ/holdings/) · [Seeking Alpha search guide](https://help.seekingalpha.com/basic/how-to-use-the-basic-search-bar-for-effortless-navigation) · [Invesco holdings](https://www.invesco.com/qqq-etf/en/about.html#top-10-holdings)

On November 24, REA opened TradingView’s public Portfolio guide (`ev_4ed281da5281f8a927332a8f84b55c522f194e51ebc7ea1498b013a6ed267b0a`), Robinhood’s stock detail guide (`ev_a4138df9553be9c4e0edc2771bbcbe3d8cf7e2225afcc7f15dce7b21ae3ac355`), and Seeking Alpha’s Holdings help page (`ev_f5ab7881d4252ef61181e845b1a96c872816d845f082af0c3786d1cdd47c062c`). The captures exposed holdings, transaction history and the distinction between balance and performance on TradingView. Robinhood’s guide links an owned position to its trade history. Seeking Alpha describes dated share, price and transaction-type entries. These were signed-out help pages. Two heading checks failed while the article text was available in the same captures. Kea uses dated holdings reports for the valuation chart and opens actual imported activity in the date interval for that same portfolio and currency. The Kea chart uses its own Geist typography and the ultramarine field drawn from the Cosmos board, whose public page opened in `ev_53ff5699b8ac3482bc59af37c5d57bdf5522292f4c7ea106eaa89cda8af211c2`. [TradingView Portfolio guide](https://www.tradingview.com/support/solutions/43000760937-tradingview-portfolios-track-your-assets-know-your-trades/) · [Robinhood stock details](https://robinhood.com/us/en/support/articles/viewing-stock-detail-pages/) · [Seeking Alpha Holdings guide](https://help.seekingalpha.com/how-can-i-input-the-amount-of-shares-i-have-bought-and-the-share-price-into-my-portfolio) · [Cosmos board](https://www.cosmos.so/dylanszeto/finance-app)

## 1. The useful starting architecture

Seeking Alpha connects several systems which are easy to mistake for one giant analyst:

| Layer | The job it performs | What our implementation should retain |
|---|---|---|
| Company graph | Organizes research by stocks, peers and themes | A company remains the stable home for its evidence, events and saved research. |
| Discovery | News, articles, screens and ratings help identify what to inspect | Explain why a company/event is being shown; begin with supported companies rather than pretend global coverage. |
| Research | Human arguments, company reports, financials and earnings material | A substantive brief with an understandable path into the evidence and disagreement. |
| Judgment context | Quant, author and sell-side views have different origins | Preserve who or what made a judgment. A generated paragraph is not analyst consensus. |
| Personalization | Followed companies, portfolios and authors organize relevance | Manual following works before account aggregation. Owned and merely followed are different states. |
| Memory | Notes, saved reading and research history retain work | A reader can resume, recover an earlier view and see its subsequent changes. |
| Delivery | Feed, push, email and digest create return paths | Alerts open the precise relevant research; user controls determine interruption. |
| Business | Several paid services address distinct needs | A focused initial research offering with understandable entitlements. No need to replicate the full commerce catalog. |

These are observable product responsibilities, not a reverse-engineered diagram of Seeking Alpha's backend. The detailed discovery and retention reports document entry points and tier boundaries with source links.

## 2. The incumbent already has AI and research shortcuts

Seeking Alpha offers company summaries, opposing views, natural-language research, financial comparisons, saved notes, reading/research history and portfolio digests. Its Quant ratings are a separate quantitative product; its author and sell-side ratings are distinct again. Its generated Summary Report compiles an existing corpus; that specific product's published scope does not perform independent analysis. This does not mean the platform's human contributors or quantitative research lack original analysis.

Quartr also advertises free mobile AI across first-party company materials and comparison over time. Products already market saved-thesis monitoring as well. These findings change the competitive claim: **our first reason to switch can be the experience of doing research**, backed by accurate information and research continuity. We should not claim that AI, bull/bear headings, citations, notes or thesis alerts are inventions.

No comparative accuracy, retention, willingness to pay, acquisition cost or investment performance has been established by this teardown.

## 3. What the experience should feel like

The product should offer three reading depths without making people choose an expert mode:

| Depth | User's question | Interface behavior |
|---|---|---|
| Glance | “Is there anything worth my attention?” | A small set of clearly prioritized company/event cards; readable headline, one concrete change, visible age and relevance. |
| Understand | “What happened, and why does it matter?” | A concise research page with reported facts, competing interpretations, financial context and open questions. |
| Verify | “What supports that?” | Tap a statement to inspect its source passage/table, definition, period and original document. Returning preserves the reading position. |

This is progressive disclosure of the same research, not three separate products. A sparse screen which hides important qualifications is a failed design. A shorter report which loses the strongest contrary argument is worse research.

The initial brand should communicate composure, curiosity and competence. Avoid imitation of Seeking Alpha's name/assets, fabricated human analysts, chat-first generic AI branding and decorative trading activity. Final naming and visual direction remain open; original brand directions and screen behavior are specified in BRAND-AND-UX.md.

## 4. Component-by-component elevation

The middle column is a **proposed implementation**, not a claim that the incumbent lacks every element. Improvement is something the last column must demonstrate.

| Component | Our proposed elevation | How to assess it |
|---|---|---|
| Entry and following | Choose a few companies; see useful research before brokerage linking, a long questionnaire or a subscription decision. | Unaided first-session completion, time to a correct useful finding, and whether users voluntarily follow another company. |
| Home/feed | Consistent editorial cards grouped by underlying event; separate new evidence from repeat coverage and show a last-reviewed baseline. | Compare relevant comprehension, repeated reading and duplicates against the user's current feed/digest. |
| Company home | A cohesive portrait layout: overview, current research, relevant metrics, opposing arguments, evidence and events. | Ask users to explain the business and identify its main open question without a guided tour. Preserve an expert's route to detail. |
| Reading | Strong typographic hierarchy, predictable navigation, resumable position and explicit fact/interpretation labels. | Read the same permitted material in both workflows; test comprehension, completion and return-to-source effort. |
| Opposing views | Compare the assumption actually in dispute—growth, margins, time horizon or valuation—with supporting evidence. | Can the reader identify why the views differ? Do not reward a forced two-column layout when no supported opposing case was found. |
| Financial information | A bounded comparable metric set with visible definitions and tappable calculations, instead of unexplained badges. | Unit/period/accounting correctness and users' ability to explain what changed. Broad coverage comes later. |
| Evidence access | The exact relevant passage, not just a long document opened at its beginning; visible source age and scope. | Time to reach and correctly interpret the deciding evidence, including qualifiers. Some formats may initially require a linked document plus locator. |
| Research memory | Save the whole finding and its evidence snapshot; optional question/condition; retain previous versions. | Can someone reconstruct their previous understanding and its revision on a later visit? |
| Ask a question | Contextual follow-up from an existing research page; answer from its displayed source set with stated limitations. | Accuracy and citation usefulness against the same question/evidence in existing tools. An empty chat box is not the home screen. |
| Alerts | Clear event/topic subscriptions, coherent cadence and deep links to the changed research. | Important-event recall, irrelevant/duplicate alerts, mute rate and ability to understand why it fired. Notification volume is not success. |
| Sharing | Original, legible research card with date, source trail and the unresolved question. | Recipient understanding and qualified follows; avoid assuming any viral growth rate. |
| Prediction context | An optional economic/policy-event panel attached to relevant research, after permissions and quality tests. | Does it improve understanding without confusing market expectations with company facts or implying a stock-price forecast? |

Brand desirability should also be tested directly: first-impression trust, distinctiveness and preference among the target audience. Those are different from usability, factual accuracy and paid retention; measure each rather than let a beautiful mockup stand in for all four.

## 5. A concrete proposed session

**All figures and company statements in this example are fictional.** They demonstrate behavior; no current investment information is represented.

A reader follows ExampleCo and is interested in margin sustainability. Their last reviewed company release guided FY2027 adjusted operating margin to 18–20%. A new release revises the same measure, for the same fiscal year and accounting basis, to 15–17%.

The home card shows the changed guidance and the source's publication date. Opening it shows the old and new ranges side by side. A deterministic calculation shows the midpoint changing from 19% to 16%, a decline of **3 percentage points**, not a 3% decline. The reader can inspect both original passages.

The interpretation explains that the lower range weakens the margin-sustainability argument, while leaving the actual business cause unresolved unless the source supports it. It does not manufacture an optimistic counterargument. The open question might be whether the pressure is temporary or structural; the user can save that question without writing a formal thesis.

When another source later addresses the cause, the existing research record gains a new version. The reader sees what was added, what remained unchanged and which earlier interpretation needs revision. If they elected notifications about guidance or margins, one relevant alert opens this record. Five articles repeating the same release do not automatically become five new research developments.

The branding and interaction should make this experience feel effortless. The underlying evidence/calculation layer makes it defensible.

## 6. Our system architecture

This is the proposed target design, not a description of the present scaffold or Seeking Alpha's proprietary implementation.

```mermaid
flowchart TD
    A["Permitted filings, releases and licensed sources"] --> B["Source documents and versions"]
    B --> C["Company events and comparable facts"]
    C --> D["Evidence checks and bounded synthesis"]
    D --> E["Versioned company research"]
    E --> F["Feed and company page"]
    E --> G["Passage-level evidence view"]
    F --> H["Saved questions and review state"]
    H --> I["Relevance and alert rules"]
    C --> I
    I --> J["Opt-in notification or digest"]
    J --> E
    K["Authorized prediction-market context"] -.-> C
```

| Record | Minimum information and purpose |
|---|---|
| Company | Stable entity, ticker history, source identifiers, related entities and supported coverage. |
| SourceDocument | Original URL/provider, rights policy, publication/retrieval/effective times, content hash/version and extraction state. |
| ResearchEvent | The underlying development, linked source documents, new versus repeated evidence and amendment/correction relationships. |
| FinancialFact | Value/range, entity/segment, concept, unit/currency, accounting basis, fiscal period, actual/guidance/consensus distinction and source locator. |
| ResearchClaim | Proposition, fact/inference/attributed-opinion type, support and contrary evidence, unresolved qualifications and revision history. |
| ResearchBrief | A versioned synthesis over a known evidence snapshot, review/coverage state and generation provenance. |
| UserResearchState | Followed companies, optional questions, saved findings, last reviewed version and notification preferences. |
| Alert | Exact trigger, matching preference, evidence version, coverage status, delivery receipt and user relevance feedback. |
| MarketObservation | Optional venue/contract identifier, exact event and resolution horizon, observed prices/time, liquidity caveats and permitted use. |

### Computation and AI have different jobs

Code computes comparable numerical changes and enforces entity/period/unit identity. Retrieval acquires the permitted evidence. AI helps summarize and explain relationships within that evidence. A cited source is necessary but does not establish semantic accuracy; numeric, period and sampled interpretation checks remain required.

Publication time, retrieval time and last successful check are different clocks. “No change found” and “source unavailable” are different states. A primary filing's cover page is not its missing earnings exhibit. A price movement beside a headline is not proof the headline caused it.

Serving a company brief should not require a full DCF or a complete autonomous multi-agent research run. Shared company/event research can be computed once per source version, cached, and routed to different readers. Personalization need not regenerate the same report separately for every person. Exact commercial costs remain unestimated until providers, usage and hosting are selected.

## 7. What to salvage from the existing analyst

Read-only inspection supports extracting these patterns behind narrow interfaces. None is claimed production-ready merely because it exists.

| Existing path relative to `finance/investing/ai-investment-analyst` | Useful contribution | Boundary |
|---|---|---|
| `src/analyst/tools/edgar.py` | Company-to-CIK resolution, filings access, cache and source timestamps; awareness of earnings exhibits. | Review production caching, rate coordination and access policy. Do not import the full app or its run store. |
| `src/analyst/tools/evidence.py` | Stable evidence objects and explicit provider failures. | A source tier does not guarantee truth or redistribution rights. Source facts and opinions retain their origin. |
| `src/analyst/tools/normalize.py` and its contracts | Metric identity: concept, segment, accounting basis, period and units before comparing numbers. | Substantial dependent logic; extract and test one supported metric path rather than treat it as a drop-in service. |
| `src/analyst/tools/timestamps.py` / `envelope.py` | Separate information availability and document provenance/version. | Equity-specific cutoff assumptions and `public` license defaults need review. |
| `src/analyst/llm/contract.py` / `budget.py` | Typed bounded requests, usage receipts and budget controls. | Port the small concepts; avoid the entire routing/gateway control plane for the first release. |

This product is a smaller surface over related research capabilities. It is not honestly described by a percentage of the old codebase. The reusable intellectual work is meaningful, while the product interaction and delivery architecture are new. The old repository remains unchanged.

## 8. Build sequence after this teardown

| Stage | Deliverable | Exit condition |
|---|---|---|
| Design proof | Original brand direction and realistic feed/company/brief/evidence screens using identical source material. | Target users prefer the experience and can complete the research task accurately; expert depth is still accessible. |
| Complete research slice | One supported company/event type: acquire original content, find comparable evidence, compute changes, synthesize a bounded brief and open the sources. | No invented key fact/period/unit; unsupported sections explicitly unavailable. Metadata notifications alone do not pass. |
| Continuity | Save/reopen, previous-version comparison and preserved reading state. | Research remains reconstructable across app restarts and later source revisions. |
| Alerts | One reliable source/event family, explicit opt-in and an honest coverage log. | Replay tests and real operation establish useful alerting without hiding outages. |
| Broader source coverage | More company types, licensed estimates/news/transcripts and later prediction context. | Each adapter has rights, accuracy, cost and reliability checks; avoid breadth ahead of quality. |

The existing new-code scaffold supplies native navigation, following/saving, demo labeling and a limited SEC-metadata adapter. It does **not** implement the full research architecture, background monitoring, completed AI synthesis or prediction-market alerts. The next meaningful engineering milestone is the complete research slice above, informed by a stronger visual/interaction design.

An approved App Store launch also requires account enrollment, signing, actual device QA, functioning service endpoints and final support/privacy/metadata. The earlier November 19 target remains conditional; a documented architecture is not a completed consumer product.

## 9. Evidence that would justify “better”

Use the same permitted company information and tasks in the incumbent and our prototype. Compare against each participant's actual access tier and current routine. Do not compare our polished brief against an artificially unfiltered incumbent workflow.

- **Brand:** trust, distinctiveness and preference before explanation. Do not equate aesthetic preference with retention.
- **Usability:** time to the first correct relevant finding; reading completion; resuming after a source visit; portrait accessibility and Dynamic Type.
- **Research:** correct new-versus-old identification, strongest contrary evidence, comparable units/periods and accurate source interpretation.
- **Verification:** time and steps to find the deciding passage, including qualifications; a provisional target is 25% lower median correct-verification time, with no comprehension loss.
- **Alerts:** source coverage, important-event recall, duplicate/irrelevant interruptions and muting. A provisional corpus gate of 90% recall and no more than 20% irrelevant alerts is a sprint rule, not an established industry threshold.
- **Repeat value:** a second unprompted useful research session when another relevant event occurs; later a transparent paid pilot. Interview compliments and App Store ratings are not conversion data.

The review anecdotes in SEEKING-ALPHA-GAPS.md are interview leads, not a representative need-finding study. No superiority test has yet been completed.

## 10. Research package and limitations

The appendices document discovery/company research, retention/business systems, research/ratings/editorial architecture and competitive overlap. Source registries point to official pages; user-review material is clearly separated. Labels, coverage figures and help instructions can lag releases. Product access varied across documents; conflicts are recorded rather than guessed away.

This research establishes a detailed reference architecture and practical design brief. It does not establish Seeking Alpha's private prompts, model weights, retrieval graph, current acquisition attribution, contract prices, conversion rates or user retention. It does not authorize copying its content, licensed data, UI assets or branding.

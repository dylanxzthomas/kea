# Seeking Alpha research engine: verified workflow and architecture implications

Research retrieved November 18, 2026. US product documentation and official Seeking Alpha editorial/product pages. This is a public-documentation teardown, not an authenticated paid-account test. A page being accessible today does not establish that all examples, coverage figures or UI labels were recently updated. The published model weights, internal retrieval/ranking system, vendor contracts, costs and operational service levels were not obtained.

## The central finding

Seeking Alpha is already substantially closer to an AI research assistant than a list of investing articles. It has quantitative ratings, multiple analyst views, company financials, author histories, AI company reports, AI earnings comparisons, and natural-language research search. Therefore “add AI,” “provide bull and bear cases,” “cite research,” or “compare earnings with last quarter” are not sufficient improvements on their own.

The most defensible direction to test is **a continuous primary-source research record for the companies a person follows**: what claim changed, what evidence changed it, what remains unresolved, and which part of the person's saved thesis it affects. This is a design hypothesis; the documents reviewed do not establish that Seeking Alpha lacks every part of this workflow or that users will pay for ours.

## 1. The research systems are separate, even when they appear together

| System | Published operation | What it is not |
|---|---|---|
| Quant Ratings | Financial/market/estimate data feed sector-relative factors and an overall rating. | A generative AI opinion or a simple average of five grades. |
| SA Analyst Rating | Aggregation of contributor-issued ratings attached to research. | Seeking Alpha editors' single house view. |
| Wall Street Rating | Third-party sell-side analyst data aggregated for display. | The same population as SA's contributors. |
| Human analysis | Submitted investment arguments selected/edited under published policies. | AI-authored articles: the submission rules expressly prohibit AI writing and rewriting. |
| Summary / Virtual Analyst Report | An LLM compilation of material already available in SA's content ecosystem. | A claim that each generated report conducts independent original analysis. |
| Earnings Calls Insights | AI takeaways using recent/prior transcripts and estimate context. | Merely an unstructured transcript excerpt. |
| Ask SA | Natural-language access to SA's data, ratings and research corpus. | A promise of human review or personal portfolio-management advice. |

Sources for these distinctions are S1–S10 and S14 below. The current help center uses **Summary Report** in titles whose URL still says **Virtual Analyst Report**; other current marketing/help pages retain the older name. Treat these as overlapping product naming rather than silently assume two independent engines.

## 2. Quant: the actual published user workflow

The user searches a ticker, opens its symbol page, examines the Quant rating and factor grades, and drills into underlying metrics and sector comparators. SA's FAQ describes more than 100 inputs, five A+–F factors (Value, Growth, Profitability, Momentum, EPS Revisions), and a 1–5 overall score spanning Strong Sell through Strong Buy. Updates occur before market open once daily. The composite is weighted and includes size/risk; it is not a factor-grade average. The FAQ describes about 5,600 covered stocks, including ADRs, excluding foreign-exchange listings and names without necessary sell-side estimates. Coverage is a published approximate figure, not independently counted here. [S1]

**Our consequence:** do not launch a green/yellow/red “AI score” and imply equivalence. A new score would need its own data rights, methodology, point-in-time history, defined evaluation horizon and prospective validation. Initially show attributable measurements and changes, including period, units and comparison basis. Label unavailable inputs. Reuse deterministic calculation patterns from the existing analyst; do not import its full valuation-completion dependency chain.

SA documents backtest/simulation assumptions: equal weighting, daily rebalancing and no transaction costs in the illustrated Sell-rating strategy. It distinguishes historical backtesting from later simulated trading and describes efforts against survivorship, restatement, split and look-ahead biases. These are company disclosures, not our independent validation of performance. Their backtesting source/tool disclosures name S&P CapIQ/Compustat and ClariFi. [S2]

**Our improvement hypothesis:** make a metric's provenance and interpretation inspectable before offering a recommendation. If we later publish predictive results, separate historical, paper and actual outcomes, include realistic costs/turnover and report failures. This is a product-quality standard, not evidence our returns will exceed SA's.

## 3. Human arguments and the credibility workflow

On a research article the user sees the analyst's stated rating and can inspect its history. The official mobile guide locates article performance/rating history under “About this article”; symbol pages expose rating history as well. Author-profile charts link earlier articles and price changes. These features already help users challenge a persuasive article against its record. They do not independently prove that author skill caused returns. [S3]

The aggregate rating documentation describes a simple mean of ratings and a 90-day validity window when fewer than ten ratings exist, shortened to 30 days with ten or more. A separate credibility help page simplifies this to 30 days; the documentation is not perfectly consistent. Avoid claiming an exact current live aggregation beyond the stated rule without testing it. [S4]

The Top Analysts help page adds a separate ranking system: qualifying analysts need at least five unique actionable recommendations over the trailing year; active holding periods and conviction-weighted returns enter a ranking incorporating success frequency and breadth. This is not the same as sorting authors by one article's subsequent return. A ranking also depends on its measurement rules; it is not a guarantee of future skill. [S22]

**Our consequence:** an AI-written bullish/bearish paragraph cannot replace an experienced author network on day one. The first app can compare **arguments supported by primary evidence**, not pretend it has independent experts. Each argument should retain origin, date, supporting facts, assumptions, and the strongest counterevidence. “No supported bearish interpretation found in the reviewed sources” is more honest than manufacturing symmetry.

**Proposed measured elevation:** a contradiction view groups incompatible statements about the same metric/period and shows both source passages. Test whether users correctly identify the disagreement faster than in the baseline article workflow. A source-linked bull/bear summary itself is already available at SA.

## 4. Company reports: substantial overlap with our original idea

The official report definition lists five sections: company description, competitors/unique value, rating explanation, positives raised by analysts, and concerns raised by analysts. The public walkthrough opens the report from a button at the top of a symbol page; it shows a generation timestamp and links arguments back to contributor articles. Peer symbols can open other company pages. [S5, S6]

The report-content help page says the input includes SA-hosted third-party analysis/data, Quant ratings and official company reports. Research is selected using relevant dates and overall analyst ratings. It says the report does not perform independent analysis outside that content. SA separately states that these AI reports use commercial LLMs and are not editorially reviewed; accuracy, completeness and timeliness are not guaranteed. [S7, S8, S9]

**Actual opportunity to test:** independent primary-source checking at the claim/metric level, with a persistent before/after record and explicit source sufficiency. This is a distinction from the documented **summary-report operation**, not a statement that SA's entire platform lacks original analysis.

An effective proposed company brief would show:

- The new source and the specific changed fact, with a comparable previous fact when available.
- The affected investment question (for example, margin sustainability), with interpretations labeled as interpretations.
- Supporting and conflicting passages, original publication time, our retrieval time and the last review time.
- Missing context, such as “8-K cover page only; earnings exhibit not yet reviewed.”
- The next observable event or measurement that could strengthen or weaken the argument.

Those are proposed fields. They are not implemented by merely renaming a filing-notification card a “research brief.”

## 5. Earnings workflow: summaries and comparisons are already baseline

Earnings Calls Insights appear in stock news/market-news lists and can trigger alerts for followed tickers. Official input documentation names the latest and previous quarters' transcripts plus analyst EPS/revenue estimates. [S10, S11]

A public product walkthrough demonstrates Management View, outlook, financial results, Q&A/sentiment, quarter-over-quarter comparison, and risks/concerns. It illustrates changes in guidance language. The transcript includes claims about voice tone, but this documentation does not reveal the underlying audio/model methodology; do not assume a reliable management-emotion detector or reproduce that claim. [S12]

**Proposed elevation:** structured *claim changes* rather than only a generated quarter recap. For each tracked question, preserve the old and new quotations; distinguish fiscal period, reported/non-GAAP, units, magnitude and management guidance versus analyst expectations. Rank changes by the user's chosen thesis questions. Test whether the user spots the material change and avoids conflating management guidance with consensus. This is adjacent to an existing feature and needs head-to-head usability proof.

SA's transcript information page advertises thousands of calls per earnings season and a publication target after calls; it also acknowledges transcription errors. That marketing page describes free availability, while current Premium help says unlimited transcripts are included in paid access. Therefore exact free access and timing need account-level verification; do not promise a copied free transcript library or treat public visibility as redistribution rights. [S13, S14]

## 6. Ask SA: chat is a retrieval interface over a substantial corpus

Ask SA's official source list includes Quant/analyst ratings, research articles, news, SEC filings, earnings transcripts, ETF and mutual-fund data. It is not confined to generated earnings summaries. [S15]

Published tasks include retrieving financial metrics, stock/ETF screening, rating divergence, company/sector research and bullish/bearish ideas. The feature's help page explicitly says responses are not human reviewed. [S16] The exact LLM vendor, prompts, retrieval topology, evaluation set and ranking weights are not published in these sources. It is reasonable to infer retrieval-grounded behavior from the product description, but not to claim knowledge of SA's private backend design.

**Proposed elevation:** task-aware answers grounded in a visible evidence set, scoped to “since my last review,” “compare this claim to the prior filing,” or “which of my thesis questions does this change affect?” Default output should remain the brief; chat is a route into its evidence, not the only way to discover what matters. Source coverage and dates travel with every answer. We should test this against Ask SA with equivalent accessible evidence rather than compare it to an imagined generic chatbot.

Two documented limits sharpen the test. Ask SA's getting-started page says its responses are not personalized, it does not support analyzing a portfolio to recommend a next-best action, and it is available to Premium/PRO rather than Alpha Picks alone. A dedicated historical-data help page answers that historic-data questions are not currently supported. These statements describe **Ask SA**, not the platform as a whole: SA separately offers historical financials and author/rating histories. [S23, S24]

Our proposed saved-thesis context should personalize **research relevance**, not recommend a suitable trade or claim to manage the user's money. Historical questions need frozen source snapshots and publication-time controls; a present-day summary of a prior quarter is not an honest reconstruction of what was knowable then.

## 7. Source and editorial controls we need to respect

SA already requires sourced factual support; its editorial-policy summary asks for links to SEC filings/news/transcripts and rejects black-box valuation targets readers cannot inspect. [S17] Editorial principles distinguish quality/integrity review from an editor imposing the author's rating and require position disclosure. [S18] Submission guidelines review all articles, distinguish paid exclusive from unpaid nonexclusive work, and explicitly prohibit AI-generated/revised article text. [S19]

Its dispute workflow handles material factual inaccuracies through quotations and supporting evidence, can require corrections/support, and may withdraw an article when an error impairs the thesis. Disagreements over interpretation are distinct from factual corrections. [S20]

**Our elevation hypothesis:** expose a claim-level correction/version log directly in the research record, invalidate dependent summaries when a source is corrected, and notify people who saved the affected claim. This builds on an existing correction function; the benefit to test is speed and traceability, not “SA has no corrections.” Maintain a report-issue route before public distribution.

SA's market-data help names Quodd/Cboe/Nasdaq for quote data and S&P Global for fundamentals, estimates and Wall Street ratings. It also expressly restricts copying/redistribution of SA-provided information. [S21] Our reference is its **workflow**, not its licensed data, articles, transcripts, ratings or branding. We must acquire permitted sources independently.

## 8. Our proposed architecture, with enforceable boundaries

This is our design, not a reverse-engineering claim about SA's systems.

| Stage | Object / operation | Required behavior | Analyst reuse |
|---|---|---|---|
| Input | Source adapters: filings, official releases, licensed news/transcripts | Rights/access policy, source URL and publication/retrieval clocks; provider failures visible. | EDGAR ingestion ideas; independently review production usage. |
| Normalize | Document envelope and financial fact | Content hash, source version, entity/period/unit/GAAP status; dedup amendments without deleting original. | Evidence/envelope/timestamp patterns; avoid assuming a `public` label proves licensing. |
| Evidence | Exact passages and deterministic calculations | Stable evidence IDs and offsets; preserve tables/units; no missing exhibit disguised as full earnings coverage. | Source receipts and calculation modules, extracted behind a small interface. |
| Versioned claims | Dated statement + support + prior version | Mark strengthened/weakened/unchanged/unknown; do not infer causation from co-occurring events. | New thin layer; no existing full-DCF gate dependency. |
| Analysis | Bounded research synthesis | Facts separate from inference, competing evidence, explicit uncertainty, limited source scope and cost. | Typed LLM requests, citation validation and budget reservation concepts. |
| Review | Mechanical + sampled semantic checks | Check period/unit/math/citation validity; matching quotation is necessary but not semantic proof. Block unsupported release claims. | Existing evaluation patterns, with focused smaller corpus. |
| Delivery | Brief, company page, saved thesis and alert | Source freshness, seen-state, grouping/deduplication and deep link to the precise changed claim. | Watchlist ideas only; new mobile delivery path. |

Prediction-market context would become another independently licensed source adapter and event object, not a shortcut to an investment recommendation. A contract's probability/price and a company thesis have different resolution rules, time horizons and causal relationships. Keep event wording, source, venue, deadline and quote time visible. The user should choose which economic/policy events matter to which company questions. Alert material changes only after both relevance and data-permission dependencies are solved.

## 9. What “better” must mean in tests

1. **Faster relevant comprehension:** users correctly identify what changed, its importance and the strongest counterargument in less time than their current SA routine. Use the same companies/events and counterbalance test order.
2. **Verifiable evidence:** users can reach the exact supporting passage and identify its period/source. Measure wrong answers and unsupported inferences, not only click speed.
3. **Honest coverage:** a missing call transcript or earnings exhibit visibly limits the conclusion. A metadata-only source must not produce a company-performance explanation.
4. **Fewer repeated updates:** cluster reports about the same underlying event; distinguish truly new evidence from a new summary of old evidence. Ask users whether alerts were worth interruption.
5. **Continuity:** a returning user can explain which saved thesis assumption changed since the last review. Measure actual repeat use, not interview enthusiasm.

No user study, model-performance comparison, paid-account hands-on audit or acquisition experiment is claimed complete. The next-day build can establish a narrow source-to-brief workflow. It cannot honestly claim to replicate SA's contributor network, licensed estimates universe, historical performance record or full product breadth.

## Primary-source registry

All accessed November 18, 2026. Source reference IDs are included for the research audit; links are the user-facing references.

- **S1:** [Quant Ratings and Factor Grades FAQ](https://help.seekingalpha.com/premium/quant-ratings-and-factor-grades-faq) — `turn984599413view0`.
- **S2:** [Quant Sell Ratings methodology and limitations](https://about.seekingalpha.com/quant-sell-ratings) — `turn471129564view0`, `turn529526873view7`, `turn984372017view6`.
- **S3:** [Evaluate an analyst on mobile](https://help.seekingalpha.com/premium/how-do-i-evaluate-an-analyst-using-premium-features-on-a-mobile-device) — `turn790023285view1`; [credibility help](https://help.seekingalpha.com/premium/how-do-i-know-that-the-analysts-on-the-seeking-alpha-sites-articles-are-credible) — `turn244601777view7`.
- **S4:** [Aggregate Analyst Ratings methodology](https://about.seekingalpha.com/analyst-ratings) — `turn597227906view1`.
- **S5:** [Summary Report definition](https://help.seekingalpha.com/what-is-the-virtual-analyst-report) — `turn244601777view0`.
- **S6:** [Virtual Analyst Report official walkthrough](https://seekingalpha.com/article/4732820-virtual-analyst-report) — `turn597227906view0`, `turn984372017view3`.
- **S7:** [Summary Report source selection and scope](https://help.seekingalpha.com/what-content-is-the-virtual-analyst-report-based-on) — `turn244601777view1`.
- **S8:** [AI generation and no-editorial-review disclosure](https://help.seekingalpha.com/does-seeking-alpha-use-ai-to-generate-these-reports) — `turn244601777view2`.
- **S9:** [AI technology disclosure](https://help.seekingalpha.com/what-ai-technology-is-used-in-creating-the-virtual-analyst-report) — `turn244601777view3`.
- **S10:** [Earnings Calls Insights input](https://help.seekingalpha.com/what-content-are-the-earnings-calls-insights-articles-based-on) — `turn244601777view5`.
- **S11:** [Earnings Calls Insights placement and alerts](https://help.seekingalpha.com/where-can-i-find-the-earnings-calls-insights-articles) — `turn244601777view6`.
- **S12:** [Official Premium walkthrough, earnings comparison](https://seekingalpha.com/article/4774507-navigating-premium-key-features-plus-new-ai-powered-tools) — `turn984372017view4`.
- **S13:** [Transcript service description](https://about.seekingalpha.com/transcripts) — `turn597227906view2`.
- **S14:** [Premium feature list](https://help.seekingalpha.com/premium/seeking-alpha-premium-feature-list) — `turn790023285view0`; report's assertion is limited to transcript inclusion, not exact free-access limits.
- **S15:** [Ask SA data sources](https://help.seekingalpha.com/what-data-sources-does-ask-sa-use) — `turn984372017view0`.
- **S16:** [Ask SA supported tasks and review disclaimer](https://help.seekingalpha.com/what-can-ask-sa-do-for-me) — `turn984599413view2`.
- **S17:** [Editorial policy summary](https://about.seekingalpha.com/summary-editorial-policies) — `turn984372017view2`, `turn597227906search7`.
- **S18:** [Editorial principles](https://about.seekingalpha.com/editorial-principles) — `turn984599413view4`.
- **S19:** [Article submission guidelines](https://about.seekingalpha.com/article-submission-guidelines) — `turn984599413view5`.
- **S20:** [Dispute and correction process](https://about.seekingalpha.com/dispute-an-article) — `turn529526873view5`.
- **S21:** [Market-data providers and redistribution restrictions](https://help.seekingalpha.com/basic/where-do-you-source-your-market-data-from) — `turn984372017view1`.
- **S22:** [Top Analysts ranking methodology](https://help.seekingalpha.com/how-are-top-analysts-picked) — `turn790023285view2`.
- **S23:** [Ask SA getting started, limits and access](https://help.seekingalpha.com/ask-sa-getting-started) — `turn790023285view3`.
- **S24:** [Ask SA historical-data limitation](https://help.seekingalpha.com/can-i-ask-about-historic-data) — `turn790023285view5`.

# Kea: product definition

> **Stale (December 10, 2026).** Pre-analyst product definition. The current shape (two modes, Kea Analyst as the centre tab, analysis first) is in the [system overview](design/system-overview.md) and the [UI specs](ui/README.md). Status of every doc: [docs index](README.md).

**Kea** is the name of the investing assistant, its iPhone app and its support site. The name comes from the kea parrot.

The [final November20 product/connector review](../tasks/CLAUDE-26-KEA-CORE-PRODUCTS.md#root-integration-decision) keeps the next usefulness test on those five user-selected companies. Improve supported understanding, evidence access and return before expanding symbols/providers. Saved answers and structured XBRL context are candidates to validate against an observed need; no new feature, source purchase or API call is authorized merely by that review.

The private pilot can display retained briefs for NVDA, ANT, AAPL, TSM and GOOG with evidence, interpretation and a follow-up question. Company Overview and Financials offer verified reported figures and exact filing links. Updates checks those five issuers plus AMD and Broadcom and can prepare briefs from qualifying layouts. Measure whether a reader can explain a real disclosure and verify its source in about a minute. Preserve the exact version when they save it. [Current build](BUILD-STATUS.md) · [Filing watch](FILING-WATCH.md)

Direction confirmed **November 23, 2026**. Kea is a portfolio-first personal investing assistant for stocks. Open it to see what you own, what moved, what changed in the underlying businesses and what deserves a closer look. Every holding leads to the same company research structure. Readers can start with a plain-language summary and go deeper into figures, alternative views and the original sources.

| Order | Core product | What makes it useful |
|---|---|---|
| 1 | Portfolio and market view | Switch between one brokerage account, a manual portfolio and All accounts. See positions, cash, cost basis, current prices, market value, moves and allocation, with sync times per account and quote timestamps. Kea has named local portfolios, CSV import, and a read-only [brokerage connection](BROKERAGE-CONNECTION.md) verified with one Robinhood account. Brokerage history and live prices depend on the configured provider coverage. |
| 2 | Company and earnings research | Each page answers what the company does, how it makes money, who pays, where it came from and what it is doing now. Follow with the latest change, reported earnings, income statement, cash flow and balance sheet. Support interactive charts, period selection, prior results, segment mix, and direct comparison with credible peers. |
| 3 | Monitoring and discovery | Explain meaningful portfolio developments using reported evidence, issuer releases and, when licensed, independent coverage. Include a digest, exact alerts, earnings dates, watchlists and explainable stock screens. Show why an emerging candidate appears and let the reader inspect the underlying metrics. |
| 4 | Investment judgment and valuation | Distinguish original filings, management guidance, licensed sell-side consensus, independent analyst views and Kea’s synthesis. Build an editable DCF for supported operating companies with visible assumptions, base and alternative cases, and sensitivity to growth and discount rates. Historical and peer data share the [historical data foundation](MARKET-HISTORY.md). |
| 5 | Assistant and listening | Save conclusions, resume cited research and ask follow-ups using the same evidence. Generate a dated personal audio briefing about the chosen portfolios, material developments and separately identified stock ideas. Pair audio with a readable transcript and sources. |

First test the multi-account workflow from Today into a holding, its business model and an exact earnings comparison. Measure time to a correct finding, coverage and freshness, and whether users return for the next material event. AI should help retrieve, compare and explain the evidence at each step.

### Brokerage and live market data

Evaluate SnapTrade first for read-only positions and balances across the user’s brokerages, subject to the exact institutions, account types, plan and region. Daily versus on-request position freshness depends on the brokerage and plan. Evaluate Plaid Investments where coverage is stronger and its update cadence is acceptable. Keep account identifiers and position quantities private within the authorized portfolio service. Use the broker’s consent flow and store credentials on the backend. Separate broker/account identity from security identity and preserve partial account outages in the combined view. [Seeking Alpha broker linking](https://help.seekingalpha.com/premium/how-can-i-link-my-seeking-alpha-portfolio-with-my-broker) · [SnapTrade freshness](https://docs.snaptrade.com/docs/realtime-data) · [Plaid Investments](https://plaid.com/docs/investments/)

Use a separate licensed price feed for current quotes, intraday graphs, adjusted historical bars and corporate actions. The existing optional Alpaca IEX connector is suitable for clearly labeled single-exchange coverage when configured. In a broader rollout, verify consolidated-feed rights and label venue, market session and delay. A fresh quote can revalue the last known position; its timestamp does not update the broker’s quantity or cash balance. [Alpaca streaming feeds](https://docs.alpaca.markets/us/docs/real-time-stock-pricing-data)

## Current evidence and first feature priorities

The [November 19 cross-platform evidence](DEMAND-EVIDENCE-2026-11-19.md) adds a separately indexed public convenience sample from Reddit, Google Play and Trustpilot, with subscriber status and contrary cases retained. Three recurring jobs drive implementation order: understand the business and an important disclosure; inspect the reasoning and valid comparisons; preserve understanding for a relevant return. Screening and delegated picks have paying-user advocates too, but they are different jobs. This ranking is a product judgment, not a measured preference distribution or proof of payment for our app.

Deliver the first correct useful finding before setup or payment. Measure time and correctness together. A missing source, empty filter or quiet company should lead to a relevant existing brief, saved reading, original source or clear recovery action. A fictional tutorial does not count as real research activation; a refresh is not monitoring. Seeking Alpha's existing Ask SA and Quartr's free mobile AI mean that cheaper generation alone is not the differentiation test.

The November 18 review expansion is in [SEEKING-ALPHA-VALUE-RESEARCH.md](SEEKING-ALPHA-VALUE-RESEARCH.md): 150 coded written US App Store reviews, public product/offer inspection and targeted paid-subscriber discussions. The displayed 127K is ratings, not written reviews. These are convenience samples, not proven demand for our app.

The first research loop covers a supported company change, a testable interpretation and a return to the source. The private desk supports cited questions, automatic SEC checks and first-party headlines from Apple, NVIDIA, AMD, Broadcom and Google. Confirmed reporting dates support local iPhone reminders. Live prices, independent news and remote alerts need their own connections.

The first useful research activation must involve a real supported company finding; a fast fictional tutorial does not count. Start with one complete evidence-to-reader package, then expand the actual supported universe. The core publication/configuration/hosting gates remain in BUILD-STATUS.md.

## Product promise

**Know what changed in your companies, understand why it may matter, and inspect the evidence without restarting your research each time.**

| Product surface | Value to the investor | Usability test | Current boundary |
|---|---|---|---|
| **Watchlist and updates** | Decide which company deserves attention and see when Kea checked. | Open Today, identify one followed-company development and reach its exact source. | The private monitor checks seven companies and links original SEC filings. It depends on the Mac being awake. |
| **Company research brief and cited questions** | Understand a disclosure, inspect its financial context and ask a focused follow-up without rereading the whole source. | Explain the change, distinguish an issuer statement from AI synthesis, and reach supporting evidence in one action. | Verified reported figures, cited briefs and contextual questions are available. Answers use the exact brief’s acquired evidence. Coverage depends on source availability and the supported layout. |
| **Financials, comparison and screening** | Compare performance across reporting periods and companies, then narrow the list with saved financial screens. | Find two comparable periods or companies and open the original filings behind one metric. | Reported history depends on the issuer and period. The screener requires exact same-filing inputs for free cash flow margin. |
| **Portfolio** | Review your positions, aggregate the same stock across accounts and focus filing research on your holdings. | Switch accounts, see an exact holding and open its update, then return to the same account. | Named portfolios accept manual entries and reviewed CSV imports. The private service reads actual Robinhood positions, balances and activity. The included sample can exercise history offline. Real history and independent quotes depend on provider coverage. |
| **Saved research / return** | Recover the exact finding, evidence and reading position, then identify newly available research. | Save, quit and reopen the same version offline. Then reconnect and identify an unseen version. | Private saves and Continue preserve the original version and work offline, subject to the saved evidence's access policy. |

The first reason to pay would be **repeatedly saving research time while improving understanding of companies the investor actually follows**. App opens, animation preference and model throughput do not establish that value. Measure a correct useful finding, evidence inspection, voluntary save/return when relevant evidence exists, and eventually an actual authorized paid conversion. There is no demonstrated paid demand or retention for this app yet.

The user prioritized physical iPhone access, fresh in-app research, cited questions and useful return updates. The **$20 total API cap** still applies across prior costs and unresolved holds. Prioritize a dependable real brief, explicit freshness, usable recovery and return continuity. Settings enters from the right in the app's visual language. Number motion must preserve values and respect Reduce Motion. The client is SwiftUI and the support site is static HTML/CSS/JavaScript. The user confirmed the research, cited Ask and Save/Continue loop over private HTTPS on their iPhone. The next on-device validation is the newer build's offline return and reconnect behavior when the user installs it. [Phone-loop evidence](../tasks/GPT-59-PHONE-PRIVATE-LOOP.md).

The private data path uses SEC submissions for discovery, EDGAR documents and bound exhibits for evidence, and server-side OpenAI Responses calls for cited briefs and questions. The linked Robinhood account supplies read-only holdings, reported account values and activity through SnapTrade. Selected company pages link issuer-published news, call materials and replays where available. Independent real-time quotes and broad licensed news and transcript coverage still need provider access. [Brokerage connection](BROKERAGE-CONNECTION.md) · [Source routing](ARCHITECTURE.md#native-app-routes-and-data-sources)

**Original branding, fluid mobile UX and useful AI-assisted research form the differentiation strategy.** A novel model capability is not required; the assistant must reduce actual research work. The product still needs substantial research functionality: a relevant feed, company research hubs, financial and earnings context, attributed analysis, primary evidence, useful discovery, saved research and appropriate alerts. Design should make that depth approachable through hierarchy, continuity and progressive disclosure. It must not remove the depth to produce sparse screenshots.

The personal feed is an entry point into company research, not the entire product. A source-backed update is the first bounded implementation slice; the product also needs to help someone research a company for the first time. A brief should move the user from a verifiable development to an inspectable argument in roughly a minute, with deeper evidence one action away. The app does not need to forecast tomorrow's stock price to do that well.

“Better than Seeking Alpha” is the ambition, not a demonstrated property. Test whether users comprehend research more easily, preserve context across tasks and choose to return. Event/claim versioning supports those interactions; it does not turn the product into a niche thesis journal. See [BRAND-AND-UX.md](BRAND-AND-UX.md) for the core design strategy and [SEEKING-ALPHA-DISCOVERY.md](SEEKING-ALPHA-DISCOVERY.md) for the incumbent's complete documented workflow.

## First audience

Self-directed **adult student and early-career investors who follow roughly 5–20 US public companies**, check their investments several times per week, and already read some earnings releases or articles but struggle to decide what new information deserves attention. They want to understand businesses and build their own view. They are comfortable with basic terms such as revenue and margin but do not want a terminal or a multi-page report for every update.

The first distribution cohort can come from existing investing-club and peer networks, with adults used for prediction-market-specific research. The initial product is not designed for day traders requiring live prices, professional analysts needing global coverage, or people seeking automatic trades. These boundaries keep the workflow coherent; they do not establish market size.

## Why AI alone does not distinguish this

As verified from official sources on November 18, 2026:

- Seeking Alpha Premium already lists **Virtual Analyst Reports** and **Earnings Call Insights** as AI research tools. Its help center describes the latter as AI-generated summaries of call transcripts. Its existing offer also includes ratings, screening and a large analysis library. [Premium overview](https://help.seekingalpha.com/what-is-seeking-alpha-premium), [Earnings Call Insights](https://help.seekingalpha.com/what-are-the-seeking-alpha-earnings-calls-insights-articles), [feature list](https://help.seekingalpha.com/premium/seeking-alpha-premium-feature-list).
- Quartr's official mobile product page offers **free** calls, transcripts and AI chat across first-party IR material, with traceability to original sources. A generic company chatbot or earnings summary already faces this free alternative. [Mobile product](https://quartr.com/products/mobile-app), [AI mobile launch](https://quartr.com/newsroom/press-release/quartr-launches-its-ai-chat-for-finance-on-mobile-drawing-exclusively-from-first-party-ir-material).

These are verified feature claims by the vendors, not an independent hands-on quality comparison. We have not established that our implementation is superior, that their users are dissatisfied with this exact task, or that users will pay for another subscription.

Our product hypothesis is a **coherent, enjoyable company-research experience**: discovery or relevant update → company context → investment arguments → financial/source evidence → saved understanding → return when relevant information changes. Familiar features can succeed through better execution and branding. The interface and its continuity have to earn the install; AI, evidence links and bull/bear paragraphs are not sufficient differentiation by themselves.

## Daily user workflow

1. **Follow companies.** Search and add a few supported companies. Show coverage and data freshness honestly before asking the user to rely on the feed. No brokerage connection is required.
2. **See relevant updates.** Show a short feed of new supported source items for those companies, grouped to avoid duplicate coverage of the same announcement. Every item states its source, publication/filing time and retrieval time. If it is only filing metadata, label it as a filing notice.
3. **Open a brief.** Lead with the important new fact. Show any actual baseline being compared, the original evidence, useful interpretations and a specific unresolved question. Label constructive/cautious readings when justified; neutral analysis need not invent two opposing stances. Distinguish a source fact from management's claim and from our interpretation.
4. **Inspect the source.** Tap through to the cited original. A future exact-passage view can reduce search effort, but must only display material we have permission to use. A general document link is not represented as exact-passage grounding.
5. **Keep the research available.** Save the brief and resume its reading/evidence context. Saved questions such as “what would change my view?” remain a later state feature, not an implemented capability or a prerequisite for testing the first brief. Saved versions do not silently rewrite the original reasoning.
6. **Return when something relevant changes.** In the next stage, explicitly chosen material-event alerts open the relevant brief and explain why the user received them. This is an opt-in workflow, not indiscriminate market notifications.

## Research brief contract

| Field | Required behavior |
|---|---|
| Company and event | Identify the company and source event without implying every filing is material. |
| What changed | A concise supported change. Comparison requires an identified prior period or prior document. If no baseline is available, describe the new disclosure rather than invent a change. |
| Source evidence | Link the primary source and retain source date, retrieval date, filing accession/document ID where available, and supporting passage references if extracted and permitted. |
| Key numbers | Preserve units, currency, period, accounting basis and qualifiers. Deterministic calculations include the formula and inputs. Never mix annual/quarterly or GAAP/non-GAAP values silently. |
| Constructive reading | A plausible positive interpretation, explicitly attributed to the app's synthesis unless it comes from an identified external author. |
| Cautious reading | A substantive competing interpretation or limitation. Do not invent a bearish analyst or force symmetry when evidence supports only one reading. |
| What to watch | A concrete future disclosure or question. No fabricated release date; use “date not verified” when necessary. |
| Unknowns | Explain missing context and unsupported comparisons. Missing data is not a zero value. |
| Save/share | Retain provenance and timestamps. Shared text carries the distinction between fact and interpretation. |

We should not call two AI paragraphs an expert debate. At launch, externally authored views require an identifiable author/source and appropriate content rights. Otherwise the product says “possible interpretations,” not “analyst consensus.”

## Example brief — entirely fictional

**Illustrative NVDA-format brief. This example uses invented facts and invented figures for product design. It is not NVIDIA news, a current filing, actual guidance or investment research. No live price or real source citation is implied.**

> **NVDA — fictional design example**
> **What changed:** In an invented update, a fictional company raises next-quarter revenue guidance from $10 billion to $11 billion. That is a 10% increase: `(11 − 10) / 10`. It also says a new product transition may temporarily reduce gross margin.
> **What the source says:** A placeholder would open the permitted original disclosure and its prior baseline. These documents do not exist in this example.
> **Constructive reading:** Higher guidance could indicate stronger demand than the fictional company previously expected. This is an interpretation, not a forecast.
> **Cautious reading:** Revenue growth would not by itself establish profit growth; product-transition costs and margins still matter.
> **What to watch:** The next verified update on gross margin and product-transition costs. No date has been supplied.
> **Your question:** “Would a lower margin offset the additional revenue?”

Production never substitutes example facts when live retrieval fails. Demonstrations remain conspicuously labeled and separate from current research.

## Priorities and delivery stages

| Priority / stage | Deliverable | Acceptance boundary |
|---|---|---|
| **First working slice** | Company watchlist, SEC-backed filing metadata feed, filing type/date/accession and direct original links; local read/save state where implemented | Verify real identifiers, correct company matching, duplicate handling and load/error/empty states. A new 10-Q notice is not an AI report. Metadata availability does not mean full filing text was parsed. |
| **v0 research product** | Small supported company universe; permitted primary-document ingestion; brief schema above; source-backed fact extraction; explicit baseline comparisons; saved research | At least one complete current brief workflow is reliable end to end. Evidence opens correctly. Values and periods match. All AI interpretations are labeled. Unsupported data has an honest unavailable state. Saved-question capture is deferred. |
| **Next** | User-selected material-event alerts, digest cadence, topic filters and update deduplication | Permission controls and relevance reasons exist; events are verified; no alert storm; no claim that “new filing” automatically means “important.” |
| **Later, optional** | User-selected economic-event or prediction-market watchlist as research context | Coverage only with permitted data access and validated contract identity. Separate international/US products and precise resolution rules where relevant. No trading or automatically inferred stock-price impact. |
| **Later, evidence permitting** | Broader filings/IR sources, additional companies, user-authorized document analysis, richer comparison tools, then paid plan | Add breadth only when usefulness, rights, quality and operating costs justify it. |

The first slice and the v0 research product are deliberately distinct milestones. Do not describe a metadata feed, static fixture, or front end as a completed AI investment-research app. No Apple account setup is included in this implementation work. Internal-build readiness, submission readiness and public approval are separate outcomes.

## Optional prediction-market context

Research remains the main product. The optional feature would let the user choose an economic event or a permitted prediction-market contract and follow it beside a company question. For example, a user could associate a rate-decision event with a question about financing costs. This is user-selected context, not a demonstrated causal connection.

- A contract's traded price is not a 100%-certain forecast, an independent truth, or proof of its impact on a stock. Do not translate a probability move into an expected stock return without an independently validated model.
- Do not assume similar headlines mean two contracts have identical settlement conditions, timing or sources.
- Do not infer that a market move caused a stock move from temporal proximity. If a brief discusses a possible connection, identify it as an hypothesis and cite the actual business exposure separately.
- An optional watchlist is not permission to scrape a platform, bypass access restrictions or redistribute its data. If a supported permission path is absent, keep this out of the release. Manual following of a public link is not a live data integration.
- No AI probability forecast or stake optimizer is required to make the research product useful.

## Source access and operating rules

Start with verifiable source availability, not a promise of universal coverage. SEC metadata and filings have different acquisition/parsing steps. SEC's [EDGAR APIs](https://www.sec.gov/search-filings/edgar-application-programming-interfaces), [developer resources](https://www.sec.gov/about/developer-resources) and [access guidance](https://www.sec.gov/os/accessing-edgar-data) are the primary references for an SEC integration. Respect fair-access requirements, identification, rate controls and server-side access constraints. Provider availability must be tested; a URL in the specification is not a successful ingestion test.

| Source class | Initial policy |
|---|---|
| SEC metadata / supported filings | Use supported documented access. Retain identifiers and retrieval time. Validate extraction before presenting a financial comparison. Public availability does not make every embedded third-party item unrestricted. |
| Company IR releases / presentations | Link to the issuer initially. Ingestion, storage, excerpts and derivative distribution require a reviewed permitted basis for each source. Do not promise universal access. |
| Earnings transcripts | Use a licensed feed or separately permitted issuer material. Do not scrape Seeking Alpha or Quartr, bypass paywalls or copy their transcripts. |
| News and external opinions | Original source links and properly attributed short summaries only where permitted. No copied contributor library or impersonated expert viewpoint. |
| Prices, estimates and corporate events | A licensed/authorized provider and appropriate display rights are required before claiming current coverage. Clearly label delay and timestamp. Missing prices must not become synthetic quotes. |
| User-supplied documents | User authorization does not automatically grant redistribution rights. Keep private, disclose any model/provider processing and retain only what the selected feature needs. |
| Prediction markets | Verify permission, venue/product identity and display rights first. No scrape or license bypass. |

Maintain a source register with URL, owner, access mechanism, allowed use, review date, rate limits and retention restrictions. No external content permission is inferred from a competitor's feature list.

## Reuse from the existing analyst

Reuse modular components only after inspecting and testing the actual code and its provider dependencies. This table is a selection policy, not a claim that reuse has already happened.

| Candidate module | Reuse condition | Product role |
|---|---|---|
| Source/evidence records | Stable document IDs, URLs, timestamps and provenance survive extraction and synthesis | Every research claim can be inspected. |
| Supported financial metric calculations | Inputs, units, periods and deterministic tests are explicit | Arithmetic and comparisons are calculated, not generated. |
| Document retrieval/parsing | Permitted access, bounded runtime and graceful failure verified | Small supported document universe first. |
| Model orchestration / schemas | A bounded task with structured outputs and validated evidence references | Produce a compact brief; do not run an open-ended agent loop. |
| Logging / evaluation helpers | No secrets or private documents leak; failures are observable | Debug wrong source/value outputs and measure reliability. |

Do not make publishing a research brief depend on a DCF gate, speculative price target, multi-agent consensus or a full company valuation pipeline. A DCF can be a later separate tool if users need it; it is not the minimum research-feed dependency. Keep the original analyst project intact and isolate any reusable package or copied module with provenance and tests.

## What “solid” means for this product

Before calling the result a usable research product:

- Every factual headline and numeric claim in the launch evaluation sample has a supporting accessible source. A source link alone is insufficient if the claim is absent from the source.
- Company identity, event date and document/period comparisons are correct. A generated percentage cannot bypass deterministic validation.
- No fabricated quote, expert, consensus, price or current event appears in the evaluation set. A critical failure blocks the affected generation path until corrected and retested.
- Feed state survives an ordinary app restart and background/return cycle, and source-opening does not discard the research draft.
- Source outages and model failures produce a usable notice/link state. Stale material is labeled; demo material never masquerades as fresh research.
- Readers can distinguish a disclosed fact, management's assertion, our interpretation and an unresolved question in an observed task test.

These are release criteria to test, not completed validation results. The number of supported companies should shrink if that is what makes these checks achievable.

## User validation and success criteria

Use [MVP-EVALUATION.md](MVP-EVALUATION.md) for the real-company answer key, counterbalanced baseline tasks, first-correct-finding timing, eligible-event return denominators and actual payment evidence. None of that pilot has run yet.

Recruit ten adults matching the first audience through existing relationships or authorized community posts. No recruitment or user testing is claimed completed. Ask participants to show how they handled their last actual company update before demonstrating the app.

| Experiment | Evidence to collect | Initial decision rule |
|---|---|---|
| Understand a new update | Compare the prototype with each participant's usual workflow; counterbalance order. Can they identify what changed and cite the source? | At least 8/10 complete the source-and-change task correctly without help. A critical unsupported claim blocks release regardless of preference. |
| Useful enough to install | Give them a current permitted brief on a company they actually follow; ask what they would do next | At least 6/10 identify a concrete useful fact/question and choose to save/follow rather than merely compliment the design. |
| Repeated use | Optional 7-day pilot; log de-identified brief opens, original-source opens, saved questions and explicit useful/not-useful feedback | At least 4/10 return on three separate days when fresh relevant items exist. Report item availability alongside return rate. |
| Alert value | Add only after brief usefulness; user chooses event type and cadence | Users understand the trigger; low relevance or repeated mute behavior means narrow the alerts, not increase volume. |
| Willingness to pay | Show a transparent prospective plan only after demonstrated repeated use; later test a real authorized purchase flow | Requests, clicks and stated prices are not revenue. No paid-demand claim until actual paid conversion exists. |

These are small-pilot editorial thresholds, not statistical proof of a market. If users repeatedly prefer Seeking Alpha, Quartr or their current workflow, improve this research workflow's relevance, clarity and evidence handling. Do not restart generic app ideation or add a large unrelated feature set to avoid the result.

## Acquisition mechanism

This is a proposed distribution workflow. Public previews, universal links and independent detail lookup are not implemented; current local reader/saving behavior does not make this a launch-ready acquisition asset.

The first concrete acquisition asset is a **useful shareable research brief**, not a generic waitlist. A person shares a company-specific change card in a discussion they already participate in. The card includes the source date/link, fact-versus-interpretation labeling and a deep link to the full brief or a lightweight public view. The recipient can inspect the source before installing; the install promise is to follow that company and receive the next relevant update.

Start with a small number of manually reviewed briefs for supported companies. Use authorized posts and existing contacts; do not automate unsolicited outreach or claim a following we do not have. Track qualified brief readers → source opens → company follows → repeat users. If people share cards but never follow companies or return, that is content interest rather than proof of an app habit.

No organic growth, retention, validated research advantage or revenue is claimed yet. The immediate task is to build and verify one credible research workflow that can earn those results.

# What Seeking Alpha users value — and what we should build

Decision research, checked November 18, 2026, America/Los_Angeles. Collection files use November 19 UTC. This extends the earlier workflow teardown with current public product inspection and a bounded review sample. It is not a paid-account audit, representative survey, demonstrated willingness to buy our app, or proof of investment performance.

## Product decision

Build a specialized stock-research assistant whose recurring job is: **help me understand a company, identify what changed, test the reasoning, and keep up without starting over.** AI should do the retrieval, comparison and explanation work behind that experience. The screen should open with useful company research rather than an empty conversation.

This is a narrower first release than copying Seeking Alpha's entire business. The reference product combines research, discovery, monitoring, model portfolios and paid expert communities. Those are different customer jobs, with different costs and evidence requirements. Our ambition can be broad while the first supported workflow stays small.

The strongest case for AI is reduced research effort with inspectable evidence. Running more models is not itself evidence of better decisions. We need to measure whether the resulting work is accurate, useful, faster to verify and valuable enough to revisit or buy. Lower model labor does not eliminate source licensing, data normalization, quality review or operating costs.

## What we inspected

- Public Alpha Picks and Premium pages, including FAQ interactions and the navigation/product structure; official help, methodology and commercial pages for the other services. No subscription or account was purchased. Signed-in entitlements and every paid screen were not exercised.
- **150 unique written US App Store reviews**, from three official most-recent RSS pages. Their updated dates run June 6, 2025–November 10, 2026. The collection stopped at 150; it did not scrape 127,000 reviews. Apple displays approximately **127K ratings**, a different quantity. No download count was available. [A1–A4]
- Forty nonduplicated Trustpilot review cards across two pages, public Reddit discussions, a small number of first-party community posts and two professional reviews. A targeted follow-up isolated ten comments with clearer self-described subscription status. These sources have selection, promotion and unverifiable-self-report limitations. [R1–R8]

One researcher manually coded the Apple reviews with nonexclusive labels. Root independently checked 150 unique IDs and recalculated the label/star totals. There was no intercoder reliability study. Generic praise remained in the denominator without being converted into an invented feature preference. The coded index and definitions are in `research/reviews/`; full review bodies are not committed.

## Seeking Alpha sells several outcomes

Prices below are observed US web offers, not guaranteed universal terms. Trials, renewal cohorts, promotions and in-app purchases can differ. No offer was bought.

| Service | What the customer is buying | Recurring workflow | Observed price context |
|---|---|---|---|
| Free | Tracking and an entry into the content/community | Follow companies, read limited material, receive updates | Free account; current main listing says one Premium article monthly. Older documentation conflicts. [A1] |
| Premium | Tools and information to make one's own decisions | Screen/rate → inspect company, financials and arguments → monitor holdings | Public Black Friday page: $239 first year, then $299/year. Another official landing page offers $4.95 first month, then $299/year. [P1–P3] |
| Alpha Picks | Delegated stock selection and a continuing model process | Two selections monthly → rationale/model portfolio → hold/sell updates and webinars | Public acquisition page: $399 first year, then $499/year. It is separate from Premium. [P4–P5] |
| PRO | Advanced idea selection plus a more active model portfolio | Top analysts/short ideas/rating changes; approximately 30 PQP positions, weights/history and weekly trade updates | Readable Black Friday offer: $1,920 first year against $2,400 displayed price; that page did not establish a specific renewal amount. [P6] |
| Quant Growth & Income | A dividend-oriented model portfolio process | Up to 30 positions, dividend information, trade history, fortnightly research and alerts | Public web offer: $399 first year, then $499/year. Separate app requires subscription for full access. [P7–P9] |
| Investing Groups | A particular expert, strategy and community | Specialized research/ideas, portfolios, leader access, discussion and alerts | Group-specific price, cadence and terms. [P10] |

The Premium FAQ explicitly says it does **not** supply the Alpha Picks stock recommendations. Ratings and screening tools are not the same product as a managed model selection process. Likewise, following stocks does not establish ownership or execute trades.

Alpha Picks' documented performance is a hypothetical model, not audited customer money; its execution methodology changed in July 2024. QG&I also describes notional performance. Headline return charts must not become evidence of actual subscriber returns or our ability to reproduce a strategy. Some brief help descriptions conflict with detailed eligibility/sell-rule descriptions; do not copy a simplified rule into code. [P5, P8]

Seeking Alpha also has separate Alpha Picks and QG&I iOS apps. At retrieval, Alpha Picks showed eight US ratings and one written review, too little to identify its most-valued feature. The QG&I listing lacked a ratings overview. Do not transfer the main app's 127K ratings to either product. [A5, P9]

## Review evidence

These are mentions within a deliberately bounded sample, **not percentages of customers who need each feature**. Apple sorting, who leaves a review, review prompts, older versions and missing context all affect the sample. A bug complaint may coexist with strong product value.

| Explicit Apple review theme | Recent 50, Jun–Nov 2026 | Remaining 100, 2025–earlier 2026 | Total 150 |
|---|---:|---:|---:|
| Research/articles/perspectives appreciated | 13 | 20 | 33 |
| Quant/ratings/ranking appreciated | 3 | 6 | 9 |
| Fresh information/alerts appreciated | 5 | 2 | 7 |
| Positive paid-value rationale | 1 | 8 | 9 |
| Function/performance failures reported | 8 | 32 | 40 |
| Price/paywall value complaints | 6 | 10 | 16 |
| Content/data quality complaints | 5 | 8 | 13 |
| Upsell/advertising interruptions | 3 | 8 | 11 |

Four reviews explicitly criticized Seeking Alpha AI; none explicitly praised it under this coding. That is sparse evidence, not proof that useful AI is unwanted. It argues against treating an AI label as the paid benefit. Reviewers described quick assessment, substantive perspectives, relevance and dependable access more directly.

Star ratings alone would misclassify the text: one one-star review contains enthusiastic subscriber praise; one five-star review lists substantial bugs. None of the 150 identifies the latest 11.0.1 version, so historic complaints cannot establish defects in that release. Six main-app reviews mention the Alpha Picks service; those remain separate from the dedicated app's tiny written-review sample. [A2–A5]

Trustpilot showed 4.0/5 from 917 reviews, but the inspected pages were dominated by support, renewal and access experiences. That score cannot rank research features or establish Quant accuracy. The professional hands-on review praised overall usability and screening-to-portfolio flow while reporting excessive alerts. This contradicts the blanket hypothesis that everyone dislikes the incumbent's UX. Our opportunity is a more focused mobile workflow, not a proven universal design preference. [R1–R3]

## What paying users say they retain or drop

The examples below are self-reports, not verified receipts or observed renewals. Displayed Reddit ages are retained rather than converted into invented exact dates. Promotional replies and subscription-sharing offers were excluded.

| Account / source | Subscription statement | Useful distinction |
|---|---|---|
| 760dad, ValueInvesting, displayed nine months ago | Several-year subscriber; says they do not intend to cancel | Consolidated transcripts, historical financials and opposing views matter even though this user dismisses Quant. [R4] |
| IDreamtIwokeUp, same thread | Current subscriber intending to cancel | Sees generic AI and broker research as substitutes; this is intent, not confirmed cancellation. [R4] |
| Working_Tourist_4964, same thread | Reports cancelling after one year | Information volume and perceived promotional noise can overwhelm usefulness. [R4] |
| triggerx, options thread, displayed one year ago | Discusses what they would miss if they stopped paying | Rates tools, portfolios and screening above articles. [R5] |
| OppositePsychology43, dividend thread | Says they formerly paid and now use free | Tracking can retain activity without retaining a subscription. The thread contains affiliate-looking links, reducing confidence in its recruitment context. [R6] |
| Left-Cod-1281 / MatchKey1984, tier-selection thread | Describe different combinations of Premium and Alpha Picks | Research and delegated selection can substitute or complement. Their reported returns remain unverified. [R7] |

The common economic job is reducing work around an investment decision. Some want more independent thinking; others want the selection delegated. We should choose one first audience rather than combine both promises before either works.

## Feature-by-feature build priority

The ranking below is our product judgment informed by the sample and implementation dependencies. It is not a statistically measured popularity ranking.

| Priority | Feature / user job | Minimum useful result | Boundary |
|---|---|---|---|
| P0 | Understand a followed company | Original, dated business orientation with supported drivers, risks and sources | A fictional profile or filing notice is not complete company research. |
| P0 | Understand an important change | Acquired current/prior evidence, comparable figures and a short explanation | Preserve company, period, unit and accounting basis; no unsupported beat/miss, forecast or price-cause claim. |
| P0 | Test the interpretation | Clearly separated source statements, app reasoning, contrary evidence and unresolved questions | Do not force bull/bear symmetry or invent expert consensus. |
| P0 | Verify and retain understanding | Claim-to-source access, saved exact version and resumable reading | Outages and later edits cannot silently rewrite a saved conclusion. |
| Next | Ask a focused follow-up | Answer over the displayed source packet; citations and an honest unsupported-answer state | No blank chat as the first screen or universal-coverage promise. |
| Next | Know what deserves attention | Manual follows, deduplicated dated developments; later a useful opt-in digest | No fake continuous monitoring. Alert delivery requires operational evidence. |
| Later | Discover other candidates | Understandable factual filters over a supported universe | Quant praise does not give us a proprietary score or validated picks strategy. |
| Defer | Brokerage linking, prediction context, expert marketplace, model portfolios | Separate features once core value and permissions are demonstrated | Following, ownership, research, recommendations and execution remain distinct. |

This deliberately keeps an AI assistant as the engine while giving the user familiar investing tasks. The old analyst's evidence identity, metric comparison and bounded orchestration patterns are relevant; its entire DCF/backtest workflow is not a release prerequisite. The old repository remains untouched.

## First win and return loop

**Target to test:** choose a supported company and obtain one correct, personally useful finding within a minute. This is a prospective usability target, not a measured result. A fast fictional tutorial does not count as real research activation.

Show one complete useful brief before requiring account setup, brokerage access, notifications or payment. After that first win, ask the user to follow the company or save a question. A later relevant development should reopen the exact company/research context and explain what is new.

“No zero moments” means useful, truthful recovery. If there is no new item, offer the last dated research, saved work or a supported company to explore. If the source is unavailable, show that failure and an original-source route. If coverage is absent, say so. Never manufacture freshness, substitute fiction for live work or hide a failure behind an endless redirect.

Before adding paid scope, run the existing ten-person pilot with actual permitted briefs. Measure a correct finding and source verification, voluntary save/follow, a second meaningful research session and seven-day returns when fresh relevant material exists. Separate notification-driven opens from deliberate use. Compare against ordinary AI and free broker tools, not just a deliberately awkward incumbent workflow.

Willingness to pay requires a concrete recurring benefit and eventually a real authorized purchase. Review praise, a pricing-page click and daily free tracking are not revenue. Keep one understandable prospective paid tier; test whether deeper cross-document research, comparisons and retained context save enough work. Do not sell unfinished coverage, predictions or a roadmap.

## How credible AI research should operate

Acquire permitted company releases, SEC documents and licensed reporting; retain original artifacts and clocks. Group repeated reporting by underlying event rather than count five rewrites of one press release as independent corroboration. Normalize financial identities and calculate comparisons deterministically. Give the model that bounded evidence set, then verify numeric/citation consistency and review meaning/context before initial publication. Cache shared company/event work once rather than regenerate it for every reader.

Separate what the issuer states, what a publisher independently reports, what code calculates, and what the app infers. A citation is a path to verification, not proof of semantic correctness. Missing context must remain visible.

One contracted news feed can add coverage between filings. Benzinga advertises embeddable news and separate AI datasets; Seeking Alpha offers direct licensing; FMP requires commercial display permission. A retail subscription does not establish our storage, model-processing or redistribution rights. Exact applicable commercial prices remain unverified; no license was purchased. See NEWS-DATA-OPTIONS.md. [D1–D3]

## Free mobile benchmark: Quartr

Rechecked directly on November 18. Quartr's [mobile page](https://quartr.com/products/mobile-app) and [pricing page](https://quartr.com/pricing/overview) advertise free mobile calls, transcripts and AI chat over first-party IR material. Treat this as a mandatory pilot alternative, not evidence that our narrower assistant cannot work.

The [US App Store page](https://apps.apple.com/us/app/quartr-financial-research/id1552412128) displayed 4.7 from 501 ratings. Four unique featured written reviews praised consolidated access, design, Q&A navigation or improved reliability/support. One also raised privacy concerns; that is an allegation, not evidence of data sales. Featured reviews are selected examples, not a representative sample, and are not added to the 150 Seeking Alpha reviews. No installed-app hands-on comparison or current AI accuracy assessment was performed. Our guided research/continuity advantage remains a hypothesis to test against this free option.

## Current implementation and next engineering gate

The separate native app now supports follow/company/brief/evidence/saved workflows, explicit samples, reliable local state, source-linked neutral AI analysis projection, export/reset and refined motion. Actual Claude runtime work covered onboarding, reading continuity, Undo and missing-route recovery. Claude subsequently verified the analysis body, evidence backlinks, return context and AX5 reading in its synthetic Debug preview; company analysis with actual published content and physical-device checks remain open. Generic Release and GitHub offline checks passed for main commit `46188d4`.

The product is **not ready for public release**. The first real content loop still needs acquired evidence, suitable passage/exhibit selection, a configured bounded model, semantic evaluation and review. The generator accepts an explicitly selected primary-document window with retained range/hashes; a separate model-free source-preview command now supports operator inspection before generation. Automatic useful-section selection, earnings exhibits and acquired prior-period evidence remain gaps. It cannot yet establish a complete earnings comparison. Real financial overviews, the hosted HTTPS service, final support/privacy identity, physical-device QA and Apple signing/submission remain open.

The next substantive gate is one useful real company research package through that loop. More cosmetic features, extra sources without usable rights, or an invented rating will not close it.

## Source registry

All links below were inspected directly by root or a delegated researcher; root reopened the main product/review sources used for conclusions. Public browser workflows and paid entitlements are distinguished above. Marketing testimonials are not counted as independent user evidence.

- A1: [Main US App Store listing](https://apps.apple.com/us/app/seeking-alpha-news-analysis/id552799694).
- A2: [Public written reviews](https://apps.apple.com/us/app/seeking-alpha-news-analysis/id552799694?platform=iphone&see-all=reviews).
- A3: [Official RSS page 1](https://itunes.apple.com/us/rss/customerreviews/page=1/id=552799694/sortBy=mostRecent/json), [page 2](https://itunes.apple.com/us/rss/customerreviews/page=2/id=552799694/sortBy=mostRecent/json), [page 3](https://itunes.apple.com/us/rss/customerreviews/page=3/id=552799694/sortBy=mostRecent/json). Direct HTTP retrieval by the delegated researcher; browser retrieval was unavailable. Coding index preserves IDs and updated timestamps.
- A4: [Official Apple metadata](https://itunes.apple.com/lookup?id=552799694&country=us), same retrieval qualification as RSS.
- A5: [Separate Alpha Picks app](https://apps.apple.com/us/app/alpha-picks-stock-ideas/id6758436545).
- P1: [Premium public workflow/offer](https://seekingalpha.com/subscriptions/premium), directly inspected with its FAQs.
- P2: [Premium feature list](https://help.seekingalpha.com/premium/seeking-alpha-premium-feature-list).
- P3: [Alternate Premium introduction](https://subscriptions.seekingalpha.com/lp_premium_14/).
- P4: [User-supplied Alpha Picks landing page](https://seekingalpha.com/alpha-picks/subscribe), directly inspected with all five FAQ tabs; tracking parameters omitted.
- P5: [Alpha Picks methodology](https://seekingalpha.com/alpha-picks/about), official indexed text; direct body retrieval varied.
- P6: [PRO current promotional page](https://subscriptions.seekingalpha.com/lp_pro_black_friday_sale_2026/).
- P7: [QG&I product page](https://seekingalpha.com/subscriptions/quant-growth-income).
- P8: [QG&I definition](https://help.seekingalpha.com/what-is-the-quant-growth-income-portfolio-qgi) and [subscriber workflow](https://help.seekingalpha.com/how-can-new-subscribers-invest-with-the-quant-growth-income-portfolio).
- P9: [QG&I app](https://apps.apple.com/us/app/qg-i-dividend-growth-stocks/id6824550922).
- P10: [Investing Groups differences](https://help.seekingalpha.com/what-are-the-main-differences-between-the-various-seeking-alpha-investing-groups).
- R1: [Trustpilot page 1](https://www.trustpilot.com/review/www.seekingalpha.com), [page 2](https://www.trustpilot.com/review/www.seekingalpha.com?page=2); original cards counted rather than the site's AI summary.
- R2: [StockBrokers hands-on review, August 26](https://www.stockbrokers.com/review/tools/seeking-alpha). Commercial publisher; used for reported workflow experience, not current pricing/methodology.
- R3: [College Investor review](https://thecollegeinvestor.com/38909/seeking-alpha-premium-review/). Disclosed partner compensation; supporting editorial context only.
- R4: [ValueInvesting subscription discussion](https://www.reddit.com/r/ValueInvesting/comments/1reebga/is_seeking_alpha_subscription_worth_subscribing/).
- R5: [Options paid-service discussion](https://www.reddit.com/r/options/comments/1ok292g/is_a_paid_news_service_like_barrons_wsj/).
- R6: [Dividend-investing discussion](https://www.reddit.com/r/dividendinvesting/comments/1ovgo7t/thinking_of_trying_seeking_alpha/). Affiliate-looking thread context explicitly limits evidentiary weight.
- R7: [Tier-choice discussion](https://www.reddit.com/r/SeekingAlpha/comments/1rbqw15/premium_vs_alpha_picks_vs_pro_what_did_you_pick/).
- R8: Additional bounded discussions: [Premium workflow](https://www.reddit.com/r/SeekingAlpha/comments/1t9thf4/how_i_use_seeking_alpha_premium_is_this_dumb/), [ETF perspective](https://www.reddit.com/r/ETFs/comments/1tcgcpp/seeking_alpha_premium/); first-party [alert preference request](https://seekingalpha.com/community/conversations/976) and [group selection request](https://seekingalpha.com/community/conversations/830). Individual anecdotes, not demand estimates.
- D1: [Benzinga news](https://www.benzinga.com/apis/cloud-product/stock-market-newswire) and [AI dataset guidebook](https://www.benzinga.com/apis/guidebook).
- D2: [Seeking Alpha licensing](https://seekingalpha.com/partnership/form).
- D3: [FMP terms](https://site.financialmodelingprep.com/terms-of-service).

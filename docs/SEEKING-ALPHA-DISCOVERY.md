# Seeking Alpha: end-to-end workflow and product architecture

Researched **November 18, 2026** from official Seeking Alpha help/product pages. This is a documented-workflow teardown, **not a hands-on paid account audit**. No subscription was bought, paywall bypassed, or private content retrieved. Documented labels can lag the app. Web and iOS paths are distinguished; return paths below are product-navigation reconstructions, not observed back-button tests. No claims about tap latency, visual clutter or user frustration are verified by these pages.

## What we should actually borrow

Seeking Alpha is an interconnected research system: **follow companies → discover an idea/update → evaluate the company → read opposing views → inspect financial/earnings evidence → assess the author → save a view → receive the next update**. Reproduce that continuity with original implementation and permitted sources. A news feed alone does not reproduce its research experience. A generated report alone does not reproduce its research ecosystem.

Its existing capabilities include portfolio-personalized headlines, ratings, bull/bear summaries, financial statements, earnings estimates, transcripts, AI summaries, natural-language research and saved notes. None can honestly be marketed as absent from Seeking Alpha. Our elevation hypothesis is a more explicit **source-to-source change record tied to the user's saved research question**. Superiority remains to be tested.

## Documented journey: entry, action, output, return

### 1. Join, establish the free boundary and follow companies

A free account can create portfolios and alerts, view basic research/prices and read one Premium article monthly [S1]. Premium's official overview lists $299/year plus applicable taxes [S2]; promotional and purchase-channel prices may differ. Fresh mobile billing help says **no free trial for purchases made through Apple/Google apps** [S3]. Do not infer trial terms from an older campaign.

On iOS: **More or hamburger menu → Create Portfolio → enter name → Create Portfolio** [S4]. To populate a portfolio, documented web flow is **portfolio → +Add Symbol → company/ticker search → choose result → Next**; shares may be entered or skipped [S5]. The output can therefore be a watchlist without disclosed holdings. Return destination is that portfolio. Do not require brokerage access for our first useful session.

### 2. Return to personalized research

Mobile: **Portfolio → newspaper-shaped View Headlines icon** jumps to portfolio-related articles, news, transcripts and press releases below the holdings [S6]. Web: **News** opens a separate dashboard with Top/Trending/Market Pulse and subject filters such as guidance, buybacks and issuance [S7]. These are two entry points—company relevance and general discovery—not the same feed.

Output: a relevant content list. Open an item, then return to the same portfolio/news context. Our app should preserve that context and read position, but we have not established that Seeking Alpha fails to do so.

### 3. Find a new investment candidate

Web: **Stock Screener → Create New Screen → ratings/company filters → Advanced Filters → save and name**. Saved screens live in **My Screens**, with delete controls; predefined screens offer a starting point [S8]. Premium is required for the ratings screener. Output is a candidate set, not a validated recommendation. Selecting a ticker leads into the company research hub; the saved screen is the logical return route.

Do not begin by cloning an entire market-wide screener. It depends on broad licensed data, consistent metrics and meaningful filters. A compact supported-company universe should be explicit.

### 4. Orient on the company page

**Search ticker or click a ticker → Summary**. Seeking Alpha shows three distinct viewpoints: Quant, its authors and sell-side ratings. Factor grades drill into underlying metrics. **Bulls Say / Bears Say** condenses opposing cases. Analysis can be filtered by rating, while related-stock/peer tools support comparison [S9]. Output is a research map, not merely a chart.

Use company identity, overview, dated sources, a current research brief and financial evidence as our initial hub. Preserve a clear route back to the originating feed/screen. Do not invent replacement ratings just to fill an equivalent UI slot.

### 5. Read an argument and assess who made it

**Company → Analysis → optionally select ratings → article** exposes a thesis in the context of disagreement [S9]. Seeking Alpha requires authors to declare Strong Buy through Strong Sell. **Author profile → rating history → hover a point** reveals an article and subsequent price change; article-level **About this article** also exposes rating history/performance [S10]. Output combines argument and author context. Return paths connect article → company or article → author → other coverage.

An AI-generated constructive/cautious reading is not an equivalent human analyst network. Our briefs must label generated interpretation and externally attributed opinion separately. A simple since-publication return is useful context, but is not by itself proof of author skill or risk-adjusted alpha.

### 6. Inspect financial and earnings evidence

**Company → Financials → income statement/balance sheet/cash flow**; documented controls include annual, quarterly or TTM views, currency, common-size views, charts and PDF/print [S11]. Output is comparable numeric history. Preserve period, accounting basis, units and currency when computing our own changes.

**Company → Earnings** exposes upcoming date, EPS/revenue estimates, revisions and actual-versus-consensus surprises. **Transcripts & Insights** opens investor-call material and AI summaries [S12]. Another older help path places Transcripts under Summary; this documentation mismatch means exact current layout requires an in-app follow-up, not a confident invented tap path. Return destination is the company, with the previous research question intact.

### 7. Use existing AI assistance

Summary Reports already contain company context, competitors, rating rationale, positives and concerns [S13]. Their source policy includes Seeking Alpha content, quant ratings and company reports; the help page explicitly says the reports do not perform independent analysis [S14]. Earnings Call Insights also appears in News and ticker-follow alerts [S15].

**Ask SA → type a natural-language question → response → feedback or original articles** supports screening, comparisons and research retrieval. Fresh opened documentation says **Premium and PRO** access; an indexed snippet incorrectly said PRO-only. It states a typical 10–60-second response, no personalized financial advice and no portfolio next-action recommendation [S16]. AI chat is not an unfilled gap.

### 8. Save, monitor and return

**Article → Save → profile → Saved Articles** preserves reading. Sharing/gifting and PDF options also exist [S17]. Mobile **Portfolio → Summary → scroll left → stock note → Save** creates a note; **My Notes** collects them [S18]. Seeking Alpha already has research memory.

iOS **Portfolio → bell → stock/content/delivery settings** controls alerts. **More → My Analysts → three dots → Manage Alerts** configures author notifications [S19]. Web profile **Manage Emails & Alerts → Portfolio Digests** adds a daily summary route [S20]. A notification can return the user to the next relevant item, closing the loop.

## Component decisions: verified capability, proposed elevation and test

Every “gap” below is a hypothesis unless explicitly described as documented. We have not verified that Seeking Alpha lacks an equivalent elsewhere.

| Component | What Seeking Alpha already does | Proposed elevation; test | Dependency / priority |
|---|---|---|---|
| Onboarding | Free watchlists; optional shares; paid research tiers | Follow a few companies and see one source-backed brief before a long questionnaire. Measure unaided first-brief completion. Hypothesis: faster value, not proven. | Correct ticker mapping and real coverage. **First slice.** |
| Personal feed | Portfolio headlines and filtered news | Group duplicate coverage by underlying event; show what changed since the user's last reviewed source. Test relevance and duplicate detection against baseline. | Event identity, timestamps and durable read state. **Core.** |
| Company hub | Ratings, factors, opponents and peer navigation | Make a user's open question and latest supporting/contradicting evidence persistent across tabs. Test whether readers can recover why they followed a company. | Company/source/question models. **Core.** |
| Opposing views | Bulls/Bears, author ratings and filters | Compare assumptions directly: growth, margins, valuation, timing. Link each factual premise; label generated alternatives honestly. Test identification of the actual disagreement. | Permitted opinion access or clearly generated interpretation. **Core bounded version.** |
| Change explanation | AI summaries and broad research tools | A verified baseline → new disclosure → deterministic delta → interpretation, with missing comparisons explicit. Test period accuracy and usefulness. | Two acquired sources, extraction and calculation checks. **Core.** |
| Evidence | Statements, transcripts and company material | Claim-level passage links where permitted, provenance and corrections; do not pretend general document links are passage citations. Test source-finding accuracy. | Rights, stable anchors and claim-evidence validation. **Core.** |
| Financials | Multi-period statements, grades and estimates | Smaller supported set with visible units/definitions and a reproducible calculation. Test user comprehension and numerical correctness, not breadth. | Data rights, normalization/restatements. **Core limited coverage.** |
| Author credibility | Rating history and publication returns | Preserve actual author context when licensed; generated briefs get source/quality history rather than fake analyst identities. Test attribution comprehension. | No contributor network at launch. **Do not fake parity.** |
| Notes | Stock notes and saved reading | Save a research question, evidence snapshot and explicit review condition; later show what new evidence bears on it. Test 7-day return use. | Versioned notes/source events. **Core save, later linking.** |
| Discovery | Ratings screens and prebuilt lists | Initially explain why an event entered a user's feed; only add screening when coverage supports it. Test candidate usefulness. | Broad screener deferred; no invented quant ranks. |
| Alerts | Price/rating, content, author, digest controls | User selects material-event topics and cadence; notification states trigger and opens supporting brief. Test useful-versus-muted rate. | Reliable event classification and delivery. **After research works.** |
| Prediction context | No claim of absence established here | Optional user-selected economic contract beside a research question. No causal stock-return inference. Test incremental usefulness separately. | Explicit data permission and precise venue/contract identity. **Later.** |

## Architecture implied by the journey

Use **Company → SourceDocument → Event → Claim/Evidence → ResearchBrief → UserQuestion → WatchCondition** as the core records. A brief is a versioned synthesis over acquired evidence, not the source itself. Store publication and retrieval times separately. Missing current data yields an unavailable state; it does not activate plausible sample content.

The first implemented metadata feed can connect company, filing event and original URL. It cannot honestly fill financial comparisons, opposing analysts or completed AI research. Next, implement one supported original-document brief end to end. Reuse the prior analyst's provenance and deterministic metric modules only after inspection. Avoid making every update wait for a DCF, target price or agent consensus.

No acquisition plan depends on copying Seeking Alpha's articles, transcripts, ratings or screenshots into the product. Its help images are references documenting its own workflow, not assets to redistribute. Our initial sources need their own permitted access. Quartr already offers free source-traceable mobile AI, so evidence links alone are not a sufficient commercial distinction [S21].

## Primary-source register

All retrieved November 18, 2026. Reference IDs are retrieval records for the parent agent; URLs are the durable audit trail. Source-specific summaries above are intentionally limited; no article is reproduced.

| ID | Official source and retrieval ref |
|---|---|
| S1 | [Free access](https://help.seekingalpha.com/can-i-access-seeking-alphas-content-without-a-subscription) — `turn109225237search0` |
| S2 | [Premium overview](https://help.seekingalpha.com/what-is-seeking-alpha-premium) — `turn708592507search4` |
| S3 | [Mobile trial policy](https://help.seekingalpha.com/mobile/how-do-i-sign-up-for-a-free-trial-via-google-play-app-store) — `turn851791545view6` |
| S4 | [iOS portfolio creation](https://help.seekingalpha.com/iphone-app/how-do-i-create-a-new-portfolio-on-my-iphone-or-ipad) — `turn851791545view5` |
| S5 | [Add/delete tickers](https://help.seekingalpha.com/basic/how-to-edit-a-portfolio-add-or-delete-tickers) — `turn210441498search1` |
| S6 | [Mobile portfolio headlines](https://help.seekingalpha.com/how-to-view-portfolio-related-headlines-articles-on-mobile) — `turn520800354search3` |
| S7 | [Premium news feed](https://help.seekingalpha.com/premium/what-is-the-premium-news-feed-and-how-can-i-use-it) — `turn210441498search3` |
| S8 | [Screener journey](https://help.seekingalpha.com/premium/what-are-screeners-and-how-can-i-discover-stocks-using-them) — `turn851791545view1` |
| S9 | [Company summary workflow](https://help.seekingalpha.com/premium/how-to-assess-any-stock-using-premium-features-on-symbol-summary-pages) — `turn851791545view0` |
| S10 | [Author credibility/history](https://help.seekingalpha.com/premium/how-do-i-know-that-the-analysts-on-the-seeking-alpha-sites-articles-are-credible) — `turn851791545view2` |
| S11 | [Financial statements](https://help.seekingalpha.com/premium/where-can-i-find-the-financial-data-of-a-company) — `turn708592507search0` |
| S12 | [Earnings tabs](https://help.seekingalpha.com/basic/what-is-the-earnings-tab-and-how-do-i-use-it) — `turn851791545view3`; [older transcript path](https://help.seekingalpha.com/premium/where-can-i-find-transcripts-for-a-particular-stock) — `turn708592507search1` |
| S13 | [Summary Report composition](https://help.seekingalpha.com/what-is-the-virtual-analyst-report) — `turn708592507search3` |
| S14 | [Summary Report sources](https://help.seekingalpha.com/what-content-is-the-virtual-analyst-report-based-on) — `turn708592507search2` |
| S15 | [Insights entry points](https://help.seekingalpha.com/where-can-i-find-the-earnings-calls-insights-articles) — `turn469475917search0` |
| S16 | [Ask SA current access/workflow](https://help.seekingalpha.com/ask-sa-getting-started) — `turn851791545view4` |
| S17 | [Save/share/print](https://help.seekingalpha.com/basic/how-can-i-save-download-or-share-an-article) — `turn469475917search2` |
| S18 | [Mobile stock notes](https://help.seekingalpha.com/basic/how-do-i-add-notes-to-my-portfolio-on-the-app) — `turn851791545view7` |
| S19 | [iOS alert controls](https://help.seekingalpha.com/iphone-app/how-do-i-enable-notifications-on-my-iphone-or-ipad) — `turn109225237search9` |
| S20 | [Portfolio alerts/digests](https://help.seekingalpha.com/how-do-i-set-up-real-time-alerts-for-my-seeking-alpha-portfolio) — `turn109225237search1` |
| S21 | [Quartr mobile](https://quartr.com/products/mobile-app) — `turn108581133search6` |

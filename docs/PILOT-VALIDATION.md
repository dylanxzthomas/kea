# First reader pilot and paid-value experiment

Plan dated November 18, 2026. No user sessions, installs, retention results, paid conversions or recruitment have been completed by this task. PRODUCT.md is the audience and workflow source of truth. Pilot measurements below are proposed decision rules for a small cohort, not estimates of market demand.

## What this pilot must resolve

Does this original company-research experience make a relevant disclosure easier to understand, verify and revisit than a participant's current workflow? The visual reference collection and competitor teardown guide design; preference for screenshots does not answer that question. Test breadth through one first-company journey and depth through one actual event brief, with evidence available in both.

Recruit ten adults who follow roughly 5–20 US public companies and already consume some investment research. Dylan can invite people through existing investing-club and peer relationships or authorized community posts. Recruitment wording should ask about an existing research habit, not promise returns or imply this app has proven accuracy. Do not send outreach automatically. If participants receive any compensation for research interviews, keep that separate from TestFlight distribution; Apple's [Review Guidelines, 2.2](https://developer.apple.com/app-store/review/guidelines/#beta-testing) disallow distributing TestFlight access in exchange for compensation.

## First session: about 25 minutes

| Step | Participant task | Record |
|---|---|---|
| Baseline | Show the last actual update they researched for a followed company. Explain where they got stuck. | Existing tools, sequence, question and information needed; no fabricated pain point. |
| Company orientation | Find a supported company, understand what it does and identify the coverage limits. | Completion/help, factual errors and whether unavailable sections are understood. |
| New disclosure | Read the same supported event using the app and their normal accessible sources; counterbalance order across participants. | Time to correctly explain the disclosure, comparison baseline and qualification. Avoid a timing claim if content/access differs materially. |
| Evidence | Point to the original passage behind one number/claim; distinguish disclosure, management assertion and possible interpretation. | Correct source/period/unit plus fact-versus-interpretation comprehension. |
| Continuity | Save an item/question supported by the actual build, open the source, return, leave/relaunch and reopen it. | Help needed, lost context and preservation of the exact source/version. Do not instruct a question-saving feature if it has not shipped. |
| Choice | Ask what they would do next and what existing tool this replaces, if any. | Concrete follow/save/use decision; compliments separately. |

Use a brief that the research owner has reviewed against permitted original evidence. No participant should need to detect an unsupported model claim in order for us to learn that the pipeline is not ready. A critical unsupported claim blocks the affected publication path and triggers correction/retest. A successful offline fixture does not establish real-source research quality.

## Seven-day use

Offer a consented TestFlight pilot after enrollment, signing, backend and external-beta requirements are satisfied. Give each participant a small supported watchlist and make the coverage limitation visible. Provide fresh reviewed material when relevant source events actually exist; do not invent events or send irrelevant reminders to inflate return rate.

Measure separate days of return, brief opens, source inspection and saved/reopened research. Initially use participant diaries or consented observation; event instrumentation is optional and must follow PRIVACY-DATA-MAP.md before collection. Track whether fresh relevant content existed on each day. A quiet watchlist is not evidence that onboarding failed, and a forced daily task is not organic retention.

| Proposed decision | Initial rule from PRODUCT.md | Interpretation |
|---|---|---|
| Comprehension | At least 8/10 correctly complete source-and-change task without help | Lower result: improve hierarchy/evidence/wording before expanding coverage. |
| Useful enough to install | At least 6/10 identify a useful fact/question and choose follow/save | Compliments and speculative intent do not count as that action. |
| Return habit | At least 4/10 return on three separate days when fresh relevant items exist | Report availability and prompted/unprompted visits; ten people do not establish market-level retention. |
| Quality | No critical unsupported source/number/identity claim in published pilot material | A critical failure overrides attractive engagement metrics. |

## Acquisition asset

Start with one genuinely useful shareable company brief, with source date, original link and interpretation label. Share only through Dylan's authorized channels. A recipient should inspect a lightweight preview before being asked to install, then follow that company for the next relevant update. The web preview/share/deep-link path is proposed until implemented; do not advertise a working public destination before it exists.

Record a simple funnel: qualified preview reader → source inspection → install → company follow → return with a relevant new item. Keep a count of introductions separately from installs. Downloads are not paying users, and broad social impressions are not a research audience. Never reward positive reviews or imply competitor download counts are verified if the App Store does not disclose them.

## First paid-value experiment

Do not gate this pilot behind a paywall. First learn which repeated task participants actually rely on: keeping up with followed companies, deeper comparable financial evidence, or reviewing earnings context. The paid offer should match demonstrated use rather than add unlimited AI chat because a subscription needs more bullets.

After repeat use, show one transparent prospective monthly plan with specific coverage and refresh scope. A suggested initial hypothesis is broader/deeper reviewed company research with version history; exact scope and price remain a product decision after interviews and measured operating costs. State clearly that the plan is not yet sold; offer a voluntary interest action without checkout or automatic renewal. Do not count interest clicks or stated willingness as revenue.

Before charging, compare expected net proceeds with source/license, model, hosting and review costs. Use observed generation frequency and caching, not an assumption of one expensive model call per screen view. A subscription requires a continuing service that the team can maintain. Apple's [subscription guidance](https://developer.apple.com/app-store/subscriptions/) describes ongoing value and clear purchase terms; APP-STORE-READINESS.md defines the later StoreKit gate.

Only a later authorized paid launch can measure real conversion, renewals, cancellation and refunds. Report denominator and observation window: eligible repeat users shown an offer, completed paid purchases and retained paid subscribers. Do not call a free trial, sandbox transaction, waitlist signup or promised future purchase paid traction.

## Pilot output

Produce a one-page decision record after sessions: actual build/corpus tested, participant eligibility, task outcomes, source errors, recurring friction, content availability, unprompted returns and what to build next. Keep raw private participant notes out of the source repository. If the same people cannot find enough relevant depth to return, improve the supported company workflow before broadening into prediction markets or adding a subscription.

# Kea: core products and the next useful connector

November 20, 2026, about 11:45 AM PT. Decision support by Claude (Opus 5.5, included allowance), from documents already in this repository and Root's phone-loop report.

**Integration status:** the proposed extra-company expansion and outside-company acceptance task were not adopted. The next value test uses Dylan's existing five priority companies; see [Root's decision](#root-integration-decision). The wider catalog already contains eleven symbols; supported deep-research coverage is a separate boundary.

- **Not done:** no new reviews, vendor contact, account, paid call, source acquisition, code change, or cache, user-data or Keychain read.
- **Prices:** I made no vendor-price comparison.
- **Official pages:** I made no new fetches. Every official link below is one the cited repository document already recorded.

## Value proposition

**Kea helps a self-directed investor understand what a filing says about a company they follow, check that understanding against the exact source, and pick up where they left off.**

## Three products (customer jobs)

| Product | Job | Works now (personal pilot) | Limits now |
|---|---|---|---|
| **Personal company desk** | See which of my companies has something to read, and how fresh it is. | The private desk for NVDA, ANT, AAPL, TSM and GOOG; Research ready / since-last-read markers; an explicit Check SEC filings (metadata only). | Five fixed priority companies. Checks and research are manual taps. Filing-scoped only, with no news, quotes or brokerage. |
| **Evidence-backed research + contextual questions** | Understand a disclosure, see source vs. AI interpretation, ask a follow-up about this exact version. | Briefs from selected SEC excerpts with E-source chips and an exact-passage evidence sheet. Explicit Create research. Cited questions with insufficient-evidence recovery. One real phone answer passed source QA ([GPT-59](GPT-59-PHONE-PRIVATE-LOOP.md), [GPT-58 QA](GPT-58-NOON-ACTUAL-SOURCE-QA.md)). | Selected excerpts, not whole filings. Each Ask/Create is a paid attempt under the existing $20 total ceiling. Citation validity is not semantic review. |
| **Saved understanding / return** | Keep the exact version and reading place; return without starting over. | Save, Continue offline at the same section, Privately saved versions, read markers per server. | Questions and answers live in memory for the connection only; saving keeps the brief, not the conversation. No push alerts or monitoring. |

**Phone access is an engineering deliverable, not a fourth product.** It is the signed app on Dylan's iPhone plus Tailscale private HTTPS to the Mac. It depends on the Mac being awake with the service and Tailscale running, and it is not a hosted service ([GPT-59 limits](GPT-59-PHONE-PRIVATE-LOOP.md)).

## Evidence, kept separate

- **Observed, internal (one user):** Dylan's phone loop worked: companies → newest GOOG brief → cited Explain answer → Save → Continue. It was user-reported. The one observed friction was not finding Ask several screens down; it is fixed with the top-bar Ask, which is verified on the simulator and not yet on the phone. This shows usability for one internal user. **It is not retention or willingness to pay.**
- **External convenience evidence:** 150 coded Apple reviews and a 30-observation cross-platform index ([SEEKING-ALPHA-VALUE-RESEARCH](../docs/SEEKING-ALPHA-VALUE-RESEARCH.md), [DEMAND-EVIDENCE](../docs/DEMAND-EVIDENCE-2026-11-19.md)). Seeking Alpha's **127K is ratings**, not written reviews. These samples support the three jobs above, plus reliable mobile access as a churn risk. They do not size demand.
- **Product inference:** everything in the ranking below. There is **no proof of payment** for Kea.

## Next three improvements (ranked)

| Rank | Improvement | Why (evidence type) | Smallest data/API/connector |
|---|---|---|---|
| 1 | **Run Kea on Dylan's own companies, not only the five fixed ones.** Add up to three of his actually followed companies to the private desk and give each one prepared source plan. | The desk's job is "companies I follow" (demand doc job 3). The fixed five were chosen for the pilot. Whether Kea is useful for *his* holdings is untested (internal friction plus inference). | **Already connected:** SEC EDGAR submissions/documents and server-side OpenAI. No new provider. Cost is one bounded Create per company under the existing cap. |
| 2 | **Keep a cited answer with the saved brief.** When a brief is saved, also keep the answers already received for that exact version, read-only and labeled AI/unreviewed, so Continue shows them after a restart. | The phone loop's natural sequence was Ask → Save → Continue, but the answer is lost on restart (observed limit, in GPT-59 and the Help text). It serves the return job without new spending. | **None.** Local persistence of an already-validated answer bound to the same version id and source versions. No new request on reopen. |
| 3 | **Multi-period financial context from SEC XBRL.** Show the same reported metric across recent periods beside the brief, with period, unit and basis. | Job 2 is challenging an idea with comparable figures (D02, D08, D09 in the demand doc). Today's comparisons are hand-prepared per brief (inference). | **SEC XBRL APIs** (company facts/concept): official, free, keyless, same SEC host and throttle, already documented in [NEWS-DATA-OPTIONS S1](../docs/NEWS-DATA-OPTIONS.md) via [SEC developer resources](https://www.sec.gov/about/developer-resources). Not yet used by the backend. Respect the ≤10 requests/s guidance. |

**Not next:**
- **A licensed news feed** (Benzinga, Seeking Alpha partnership, FMP, Finnhub). No public price for app-plus-AI rights has been established, and a filing-only desk hasn't yet shown that "nothing between filings" is Dylan's real gap ([NEWS-DATA-OPTIONS](../docs/NEWS-DATA-OPTIONS.md), [CORE-JOBS](../docs/CORE-JOBS-AND-CONNECTORS.md)).
- **Calls/transcripts** (Quartr API): sales-only pricing, and its free app is a competitor.
- **Live quotes, brokerage, hosting beyond the Mac, push alerts, ratings or picks.**

## Next acceptance task (tests value, not screens)

**Dylan's three companies, on his phone, one session each.**

1. Dylan names three companies he actually follows; at least one is outside NVDA, ANT, AAPL, TSM and GOOG.
2. Root prepares one source plan per company. Each company gets at most one Create and one Ask, under the existing ceiling.
3. For each company, Dylan opens the brief and says in one or two sentences what changed and why it might matter. He opens the cited source to check it, asks one question, then saves.
4. Record:
   - Time to a stated finding.
   - Whether the finding is correct against the source (Root source QA).
   - Whether it told him anything his usual tool did not.
   - Whether he reopened it unprompted when that company next filed.

**Stop/defer rule:**
- **Brief quality gate:** if, in two of three companies, Dylan cannot state a correct, useful finding within about two minutes, or says it adds nothing over his usual source, stop adding connectors and fix brief quality first.
- **News trigger:** only if he names "what happened between filings" as the missing piece for at least two companies do we request a single scoped news quote.
- **Spending:** any further spend beyond the existing ceiling needs his explicit approval.

**Do not build yet:** a screener, more companies than he follows, a news adapter, calls/IR ingestion, push alerts, cloud hosting or sync, ratings/picks, a brokerage link, or chat history beyond the saved-answer slice in rank 2.

## Limits of this review

- **Single user:** the phone evidence comes from one internal user, as reported to Root. I did not observe it.
- **Evidence and estimates:** no external user test, retention or payment evidence exists. XBRL coverage for Dylan's specific companies was not checked, and rank 3's effort is an estimate.
- **Scope:** this is a prioritization, not a feature mandate or a publication.

## Root integration decision

The products and bounded value test above are useful. **The proposed expansion to three additional companies is not adopted:** Dylan already selected NVDA, ANT, AAPL, TSM and GOOG for the personal pilot. Test usefulness and deepen missing context for those companies first. No additional ticker request, generation, purchase or code change follows from this review. The next acceptance task should use the existing priority companies rather than require one outside the set.

Saved answers are a candidate to validate after real returning use, not a silent change to Save. Any implementation must preserve exact version/source binding, current access/expiry checks, private-data controls and the existing no-inference-on-return rule. The current UI correctly states that saving does not retain a conversation.

Root rechecked the [official SEC API documentation](https://www.sec.gov/search-filings/edgar-application-programming-interfaces) on November20: submissions/XBRL access is keyless; the aggregated XBRL data covers standard taxonomies and the entire filing entity. It cannot be assumed to supply custom segment metrics or explain business drivers. Exact period/unit/basis, amendments and evidence-contract compatibility still require design and issuer-level validation before implementation. No company-facts data was acquired for this review.

Root also checked Quartr's [current API product page](https://quartr.com/products/quartr-api) and [pricing page](https://quartr.com/pricing): they describe first-party IR datasets and direct API prospects to sales. This is a potential scoped source addition if an existing-company question needs it; coverage, permitted app/AI use and actual cost are not established by a free mobile app or a public product page. No vendor was contacted.

Hosted operation is an operational dependency to evaluate if the Mac's availability blocks personal use; it is not ruled out permanently. First measure current-company understanding, source inspection and useful unprompted return. Fix the repeatedly observed gap, then add the smallest necessary connector or persistence feature.

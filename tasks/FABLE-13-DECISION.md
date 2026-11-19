# Fable 13 — decision

Written November 19, 2026, about 12:10 PM Pacific, by the Claude lane (Fable 5.2) on `claude/core-workflow-13`. A product judgment from the existing evidence; not a measured preference distribution, and not proof anyone will pay for or return to our app.

## The three strongest recurring paid-value jobs

Evidence base: 150 coded Apple written reviews (`research/reviews/`), 30 cross-platform observations (`research/demand-2026-11-19/evidence.csv`), and the public offer inspection in `docs/SEEKING-ALPHA-VALUE-RESEARCH.md`. The 127K figure is ratings, not written reviews.

| # | Job people describe paying for | What supports it | What weakens it |
|---|---|---|---|
| 1 | **Understand my company and its latest important development without assembling it myself.** | Research/articles/perspectives is the largest positive Apple theme (33 of 150). D12 justifies the fee through faster research; D11 still values timely developments and valuation reasoning after cancelling; D01 separates "a useful first filter" from understanding the business. | One self-described fee rationale cannot set a price. Free AI summaries already exist (Ask SA, Quartr), so a summary alone is not the paid benefit. |
| 2 | **Check the reasoning: comparable figures and the argument's weak point, with the source one step away.** | Quant/ratings appreciated in 9 of 150; D08, D09 and D29 value multiple approaches and personal criteria; D02 names the gap between a rating and explicit business expectations. Content/data-quality complaints (13 of 150) and four AI criticisms show that unverifiable output is punished. | Sparse counts. D02 promotes an alternative product. Structural checks do not prove an interpretation is right. |
| 3 | **Keep up with the names I hold and pick up where I left off, reliably.** | Function/performance failures are the single largest Apple theme of any kind (40 of 150); D22 ties a cancellation to access failure; fresh information/alerts appreciated in 7 of 150; D18 shows billing retention without use. | Reliability complaints describe old versions of another app. We have no alerts or monitoring, and must not imply them. |

Delegated picks (Alpha Picks, PRO) have enthusiastic payers too, but that is a different product with return claims we cannot support. Not built here.

## The one workflow to implement first

**My companies → private research desk → evidence → keep and resume.**

For each of Dylan's own names (NVDA, ANT, AAPL, TSM, GOOG as the server registry supplies them):

1. **Open a company and land on something real within one screen.** The newest *stored* private AI draft leads with its one anchored figure (exact decimal string, period, unit, basis) or, without a comparison, its first quoted source fact.
2. **Read in a fixed order:** what the source says (exact quotes) → possible interpretation (qualifier kept attached) → what is not known → open questions. Calculations, source text and AI text stay visually distinct.
3. **Reach the evidence in one tap:** the exact quote highlighted in the acquired excerpt, the SEC original, source and retrieval dates, and what else cites it. Return lands on the same line.
4. **Keep that exact version on this device and resume it** after relaunch, with its original source/model/inspection clocks. Reopening is not a refresh; a newer stored draft is a different version shown beside it, never a silent replacement.
5. **Never a zero moment.** No stored draft, an expired source, a failed read or no connection each resolve to the best real thing available: a kept version, a reviewed brief for that company, or the issuer's SEC filing index — plus one plain sentence on what is missing. Never samples, zeroes or "up to date".

Every private draft screen carries a persistent **Private draft · AI-generated · Not reviewed · Unpublished** status. These drafts never enter Today's reviewed feed, the reviewed v1 cache, the Saved tab's reviewed snapshots or the reviewed share/export path.

Why this one: it is the shortest path from Dylan's actual positions to jobs 1–3 using capabilities that exist today (acquired SEC excerpts, typed year-over-year comparisons, exact-quote citations, local saves). It needs no human reviewer to be useful to its single owner, and it does not weaken the public reviewed-reader gate.

## Backend and model seam

**No new wire fields are required for the first usable version.** The native workflow consumes exactly the closed `owner-companies-v1`, `owner-drafts-v1` and `owner-draft-v1` shapes in `docs/PRIVATE-OWNER-API.md` (core-08 `4fed02f`) through GPT's `OwnerResearchAPIClient` and `OwnerDraft` wrapper.

What the UI needs from the native store that root is writing is listed exactly in `tasks/FABLE-13-STATUS.md` (connection state, per-symbol list phase, per-version draft phase, kept private versions with their kept-at time, reading anchor).

Requests for GPT to consider, in priority order — proposals, not assumed fields:

1. **A first real stored draft for one priority ticker.** The whole workflow is blocked on content, not on interface. Attempt 02 was rejected by quote validation, so the native side shows honest no-coverage recovery until one exists.
2. **`404` action is already enough** (`open_company_sources`). Native maps it to the SEC filing index and any kept version. No change requested.
3. **Later, additive, only if listing proves too thin:** an optional per-item `source_published_at` on `owner-drafts-v1` items, so a company row can say which disclosure a draft covers without loading the full detail. Until reviewed, native shows only `title` and `generated_at` and loads detail on open.
4. **Later:** a single `owner-overview-v1` read returning the newest stored draft identity per registry company, to replace one list request per followed company. Native currently requests lists only for followed companies, one at a time.

Out of scope for this lane: model calls, source acquisition, credentials, review/approval, publication, alerts.

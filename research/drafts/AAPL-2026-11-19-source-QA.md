# Apple: second acquired-source comparison evaluation

**UNPUBLISHED, source-only internal evaluation, November 19, 2026.** Actual bounded public SEC acquisitions and manual source inspection; no model-provider request, research version, human approval, publication or real-user activation. All model/excerpt/derivative permission flags in the temporary typed evaluation remain false.

## Source receipts

Existing operator listing resolved [Apple's Form 10-K](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm), canonical ID `sec:0000320193:0000320193-26-000026`, issuer `0000320193`, filed November 3 for the fiscal year ended September 26, 2026. This was the latest 10-K/10-Q in the received bounded recent list, not a historical-archive search. Listing retrieval: `2026-11-19T18:07:00Z`; source acceptance/publication: `2026-11-03T13:05:15.000Z`.

| Actual source-only acquisition | Retrieval time, UTC | Chosen normalized range |
|---|---|---|
| Prefix preview | 2026-11-19T18:07:26Z | [0,6000) |
| Bounded position/unit inspection | 2026-11-19T18:08:52Z | Prefix [0,6000); small position/unit/context receipt from accepted raw body |
| Statement preview | 2026-11-19T18:09:28Z | [149920,155920) |
| Accounting-opinion preview | 2026-11-19T18:10:06Z | [205800,207800) |
| Explicit compact statement preview | 2026-11-19T18:12:38Z | [149920,151920) |

All receipts agree on raw SHA-256 `459b63b059e4036714e3be84db04d343bef03c42d95659004f2e2e743717115c` and normalized SHA-256 `dbc49d2897dfc7306d98c2844aba71c7415290e86a2194116ffa8a43b39bc6d2`. The existing `sec-visible-html/1.0.0` normalizer reports 236,898 code points. Accepted raw size was **1,650,108 bytes**, within the unchanged 8 MB acquisition limit; no source/model cap was relaxed. The compact chosen text matches the first 2,000 code points of the earlier explicit statement window exactly. No raw filing body or operator contact is committed.

## Selected comparison and checks

The consolidated operations table has **three annual columns**, ending September 26, 2026; September 27, 2025; and September 28, 2024. Its unit header is millions, with separate exceptions for share counts/per-share amounts. The selected row begins at normalized offset 150678. Use its first two columns, not product-only sales, a segment total or the third year:

| Actual consolidated operating income | Period | USD millions |
|---|---|---:|
| Prior FY2025 | 2024-09-29 through 2025-09-27 | 133,050 |
| Current FY2026 | 2025-09-28 through 2026-09-26 | 158,063 |

Same-snapshot inline markup identifies `us-gaap:OperatingIncomeLoss`, `unitref=usd`, `usd=iso4217:USD`, scale 6 and no negative sign for these values. Selected context fields `c-17`/`c-1` bind the prior/current dates and issuer CIK. Both are 52-week fiscal periods: 364 days inclusive, with period-end dates 364 days apart. They are **annual periods, not September quarters or calendar years**. Visible consolidated-table identity supplies the scope; the small inline inspection is not a full XBRL/dimensional/completeness audit.

Independent Decimal arithmetic at precision 50 gives `(158063 − 133050) / 133050 × 100 = 18.7996993611…%`, or **18.80% YoY** after half-even two-place rounding; increase **25,013 USD million**. The existing typed normalization/comparison checks reproduce that result with year/FY identities and exact acquired row citations.

One useful finding is that annual operating income increased 18.80%. A useful next research question is how much of that increase reflects sales mix versus operating-cost changes, and whether it is durable. The selected calculation does not answer that causal question or establish valuation, a consensus surprise, stock-price causation, future returns or a recommendation.

## Accounting-context gap and input feasibility

The separate accounting-opinion window explicitly states U.S. GAAP conformity for the consolidated financial statements covering the relevant three years. That supports the reviewer's GAAP classification, but **the sentence is outside both statement windows**. Two source-preview acquisitions do not automatically become one supported generation configuration; the current operator path does not join discontiguous windows from the same filing. No automatic joining, extra source feature or cap expansion was added. MSFT remains the first candidate with its inspected accounting sentence inside the selected source window.

Temporary source-only packets preserve the exact chosen source, original clocks/full hashes/range, manual figure identities and explicit provenance/limitations, including the separated accounting context. Two facts and one calculation with the 6,000-character statement window serialize to **11,903 characters / 11,917 UTF-8 bytes**. The explicitly reacquired 2,000-character compact window yields **7,317 / 7,317**, leaving **4,683** under the unchanged 12,000-character cap. Its packet fingerprint is `a841ab9615d0c75ad08f0a51dbc017420c1b74c33cde1983f44b4c35720168e3`.

These are complete model-payload size checks, not model requests or proof of generation readiness. Local receipts/configurations are under `/tmp/investment-aapl-source11/`; no output entered a research database/feed. Matching acquisition hashes are consistency evidence, not independent source authentication. The source permissions, broader semantic/context review, actual configured synthesis and human publication gate remain separate and unresolved.

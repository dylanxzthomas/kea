# Focused private drafts: NVDA, TSM and ANT

GPT read-only QA of exactly the expressly allowed `nvda-focused-01.draft.json`, `tsm-focused-01.draft.json` and `ant-focused-01.draft.json` credential-free DTOs in Root's `.cache/assistant-review20`. No other cache, credentials, source acquisition, provider call, response repair, human approval or publication. This examines the actual retained source excerpts, not independently authenticated raw filings. GOOG/AAPL were not reviewed in this phase.

## Overall result

All three retain `review_required`, `not_verified`, `unpublished`, explicit private-AI/source-attribution warnings, and no public display grants. Each has **zero interpretations and zero deterministic comparisons**. No normalized metric or newly calculated percentage appears. Mechanical byte checks confirmed every fact equals a cited quote, every quote occurs unchanged in the referenced source, and every citation's source version matches. Source excerpt lengths are NVDA1235+637, TSM1439 and ANT1615. These are faithful source selections, not demonstrated investment insights or independent corroboration.

The immediate usefulness limit is concrete: NVDA summary repeats the full outlook; TSM/ANT summaries repeat raw tables. The questions ask for causal business drivers that the selected sources do not supply. Titles are qualitative descriptions of visible figures, but not substitutes for an explained finding. Core is already addressing the omitted-interpretation prompt; preserve these original outputs and assess a new generation separately rather than editing them.

## NVDA

Version `research:40744236b0377db1f7a3b414ee48a4384d9f4ae9feb7936c804d5f577c605a2e`, event `sec:0001045810:0001045810-26-000088`.

- Exact income table retains unaudited label, millions/per-share exception, current/prior dated three-month and nine-month headers, revenue through operating income/net income/EPS/share counts. No quarter/YTD headers were lost. Dollar signs alone do not independently establish a typedUSD unit or comparable fiscal starts.
- Complete issuer Outlook retains **future** fourth-quarter fiscal2027 additional week, revenue plus/minus range, no assumed Data Center **compute** revenue from China, gross-margin ranges, separately identified GAAP/non-GAAP operating expenses, and full-year tax/discrete-item/tax-environment qualifications. Future guidance is not a reported actual; the additional week is not established for the reported quarter; the China statement is not zero total China revenue.
- Title “Revenue outlook and earnings increase” is broadly supported by the outlook and reported net-income columns. It does not assert a quantified growth rate or price effect.
- Generated question seeks “business drivers” and calls the reported three-month increase “like-for-like.” The direction is visible, but strict comparability and causal product/segment drivers are not established by these two excerpts. Prefer “the labeled three-month periods,” with an explicit comparability limit; do not supply presumed demand/product drivers.

**Best grounded next question:** “What assumptions and period qualifications limit comparing the fourth-quarter fiscal revenue outlook with the reported three-month revenue?”

Expected answer: cite the whole Outlook plus income-table headers; distinguish forecast from actual, preserve the future extra week and China-compute assumption, and state missing comparable start/week/currency context. Do not manufacture a sequential percentage, normalize guidance to a common week count, or claim independent business-driver evidence.

## TSM

Version `research:3e8a9f41bbf816de4acadeb40a627ced26c30f39e93773d90117af46153f359d`, event `sec:0001046179:0001046179-26-000801`.

- Source keeps explicit **New Taiwan dollars, thousands**, per-share exception, three-month versus nine-month labels,2026/2025 ordering and all four alternating Amount/% columns. It retains complete operating rows, including other operating income/expense, through income from operations.
- This is a **selected operating subsection**, despite retaining the source's broader comprehensive-income heading. Non-operating items, taxes, net income, EPS and cash flows are absent. The selected excerpt also omits the separate ROC/IAS34 review report; neither US GAAP nor audit status can be inferred here.
- Title “Revenue and operating profitability change” is supported qualitatively. The generated question's direction matches the reported quarter percentage cells: cost34versus41, gross66versus59, operating59versus51. These are issuer-reported rounded cells, not computed normalized margins. No causal business-factor evidence is present, so an answer must not invent utilization, pricing, product mix, yields or exchange-rate drivers.

**Best grounded next question:** “Which currency, scale and quarter-versus-year-to-date columns apply to revenue and income from operations, and what prevents treating these as USD or ADR earnings?”

Expected answer: own the complete header/operating quote, explain TWD-thousands and four Amount/% pairs, distinguish quarter from nine months, and identify missing FX/ADR/share/net-income context. Do not convert currencies, use percentage cells as amounts, or present the subsection as complete earnings/cash-flow research.

## ANT

Version `research:b9f641c85c7cc7440e45eb54ae8fc480ab44fea4b0641035f2f4302e3cfa72dc`, event `sec:0002130357:0001628280-26-074944`.

- Whole statement retains annual2023/2024/2025 and nine-month2025/2026 columns, unaudited-interim marker, millions/share-thousands/per-share distinctions, all operating expense categories, fair-value/non-operating bridge, pretax/tax/net-loss/EPS/share rows and the original accompanying-notes/page/TOC footer. No footer sanitization or lost qualification was observed.
- Title “Revenue expansion and loss mix shift” is supported as a qualitative description. The generated revenue-versus-cost business-driver question is useful for further research but cannot be answered causally from this table alone. Nature-based expense rows do not supply a conventional cost-of-revenue/gross-margin definition; separate presentation notes are absent.
- Narrower operating loss and much larger net loss in the matching nine-month columns are simultaneously visible. The fair-value liability and other non-operating rows are relevant to that divergence. This does not establish operating cash burn, classify all such expenses as noncash, establish future settlement terms, or prove the entire net loss arose from one line.
- Root reports a `changed_source_snapshot` result with unchanged full normalized hash but differing raw bytes. That job classification is not in these DTOs and was not independently verified here. It must not be represented as new company news or a material financial change merely because acquisition bytes changed; a new draft from the same event remains distinct from a new filing.

**Best grounded next question:** “Why can the operating loss narrow while the net loss becomes much larger across the matching nine-month periods, and what does this statement leave unknown about cash burn?”

Expected answer: cite the full period/unit-bearing statement and describe operating versus fair-value/other non-operating/tax rows. Explicitly stop at the missing cash-flow statement and explanatory notes; no cash-burn estimate, invented gross margin, annual-versus-interim comparison or financing-value prediction.

## Minimal follow-up and verification boundary

For new generations, ask for one supported relationship plus its material limit, or explicit insufficient evidence; reserve “why/business drivers” for sources that actually attribute causes. Include full period/unit-bearing quotation support with any answer. Scope labels should make TSM operating-only and ANT statement-only coverage apparent; generic boilerplate is not substantive context. Do not alter stored drafts to create this result.

Read-only checks: three DTO identities/statuses; all fact/quote/source-version byte bindings; complete period/unit/qualification/footer text; zero interpretations/comparisons. No backend/native tests or live requests were run, since this change is a report only. No recommendation, price forecast, verified payment demand, human approval or complete-company coverage is established.

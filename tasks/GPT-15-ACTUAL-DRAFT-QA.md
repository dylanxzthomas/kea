# Actual GOOG / TSM draft QA

November 19, 2026. Read-only review of the two explicitly supplied owner DTO copies under `/tmp/investment-owner-pilot13/`; no source fetch, model call, credential/operator-directory access, review receipt or publication. This is an internal model-usefulness audit, **not** human approval of research. Base: `a68ebc0`.

## Finding

Both drafts preserve exact source quotations and a mathematically correct quarterly YoY operating-income comparison. Neither contains any interpretation. They are useful **comparison/evidence seeds**, but weak company-research briefs: raw table rows dominate, and questions repeat acquisition warnings instead of helping the owner understand the result. Structural acceptance is not an activation/usefulness pass.

| Actual draft | Identity / retained copy |
|---|---|
| GOOG | Version `research:ee00edb825639d93e3e20c57874e0839b3db215df84d0a018e5ab98b05a8ae8b`; copy SHA-256 `f378a26fa97d50b207f41a46b4ad574a5f566b750a67c7c3ee5ff1e76ec8be5c` |
| TSM | Version `research:84ad361df267a8039e64bcd511689bafff1e4d95b1d80b8503bb7556397f2aa6`; copy SHA-256 `bffda884f4a25d913f587ea8504f505ec2cf454f53e7c3a273ce4fbd9653fd5a` |

Both identify policy `research-core-v3` / model `gpt-5.4-mini-2026-03-17`, private access, unverified human review, unpublished status and false public display grants. Exact claim quotes/source versions and extractive summaries match their enclosed source excerpts byte-for-byte. The existing pure comparison validator passed both transmitted comparisons. These checks cannot independently recompute the omitted full original generation packet/version fingerprint.

## Source / financial grounding

| Check | GOOG | TSM |
|---|---|---|
| Acquired document | [Alphabet September-quarter filing](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm) | [TSMC consolidated report exhibit](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm) |
| Table order | Three months: **2025, 2026**; then nine months: 2025, 2026 | Three months: **2026, 2025**, amount/% interleaved; then nine months: 2026, 2025 |
| Correct quarterly operating inputs | 31,228 → 40,576 | 500,684,818 → 876,445,164; the displayed 51 / 59 are percentages, not amounts |
| Independent Decimal result | `(40576−31228)/31228×100 = 29.93%` | `(876445164−500684818)/500684818×100 = 75.05%` |
| Period | July–September 2025 versus July–September 2026; September-quarter label avoids an invented fiscal label | July–September 2025 versus July–September 2026; Q3 |
| Unit evidence | “in millions” and dollar signs are explicit. **USD itself is not spelled out in either enclosed excerpt**. A separately inspected matching-snapshot inline-unit receipt supports the operator's USD normalization (below); this support is absent from the model-visible quote/native source excerpt. | Explicit thousands of New Taiwan Dollars; TWD × 1,000 is supported. Not USD, billions, percentages or an ADR price. |
| Accounting evidence | Explicit U.S. GAAP / unaudited interim consolidated statements, attributed management statement | Explicit ROC-endorsed IAS 34 interim-reporting basis. Typed `IFRS` is qualified in the full figure definition as Taiwan/ROC-endorsed reporting, not U.S. GAAP or an unqualified IASB-equivalence claim. Review scope is less than an audit. |

Decimal recomputation used precision 60 and half-even rounding to two decimals, independently of the transmitted result. All comparison citation passages occur in the cited acquired excerpts. Figures are not silently taken from nine-month columns or from the percentage columns. Each issuer's two evidence objects are **two passages from the same document/snapshot**, not independent corroboration; the retained unknowns state this correctly.

After root supplied its exact safe source-only receipt, I inspected `/tmp/investment-priority15/goog-windows-inspection.json` and `research/drafts/NVDA-GOOG-2026-11-19-source-QA.md` read-only. GOOG `us-gaap:OperatingIncomeLoss` entries 31,228 / 40,576 use `iso4217:USD`, scale 6, contexts `c-40` / `c-41`, issuer 0001652044 and the correct quarterly dates. Receipt raw hash `bf3aa8db0b622f998e0354c2877204ec88e6545c529e5a9ebc8ea6dbc5568b86` and normalized hash `4f02158f78f98e204cc911233c15eaebb5d90e776dc139248745993719f08921` match the DTO's retained acquisition hashes. This resolves upstream currency provenance; it does not put that inline-unit evidence into the model-visible excerpt or turn selected markup inspection/operator normalization into semantic certification. It is not a reason to block explicitly unreviewed private inspection or fabricate a human receipt.

## GOOG usefulness: important visible contradiction missed

The selected facts are the operating-income row and a GAAP preparation sentence. The summary is an unlabelled four-number table row, so the first-screen prose does not tell the owner which pair is quarterly. The deterministic card supplies useful 29.93% growth, but the model adds no explanation.

The **same supplied table** shows quarterly net income **34,979 → 26,468**, while operating income rises. Other income/expense changes **+12,759 → −8,221**. That is the material reconciliation question, already visible without another acquisition. The nine-month net-income columns move differently; specifying the quarter is essential. No cause of the other-income swing is provided, so attributing it to investments, AI spending, taxes or a one-off would be unsupported.

Audit-only diagnostics, not added to the saved draft: revenue growth is **24.65%**, net-income growth **−24.33%**, and income available to common stockholders **−25.18%**. Do not conflate total net income with common-shareholder net income. These were recomputed from the enclosed quarterly rows; additional displayed percentage comparisons would require the existing explicit typed normalization path, not model-generated arithmetic.

Its questions about confirming a complete quarterly filing/partial range and obtaining linked materials mostly recycle ingestion uncertainty. Asking what explains the operating-to-net-income divergence would reduce the owner's actual research work. A business-driver question is warranted; a prediction or buy/sell conclusion is not established.

## TSM usefulness: relevant rows, little synthesis

The three facts select operating income, net revenue and net income, which is better material coverage than GAAP boilerplate. However, their exact quotations mix quarter/YTD and amount/% columns without headers in the claim text. The source sheet has the headers and the typed card has periods/units; the raw summary alone is difficult to read and must not be treated as eight independent financial values.

The supplied quarter shows stronger operating-income growth than revenue growth. Audit-only recomputation gives revenue **50.95%**, operating income **75.05%**, net income **68.97%**. This supports a bounded operating-leverage/margin observation, **not a causal claim** about advanced nodes, AI demand, pricing or utilization. Source notes/management commentary are missing from the selected packet. Current whole-percent table margins are rounded; do not treat them as exact newly calculated margins.

The question asking whether the statements are “from the consolidated interim report and not a separate exhibit” sets up a false choice: an exhibit can contain that report. The retained provenance explicitly binds EX-99.1/sequence 2 to its 6-K, and the source headings/accounting passage already identify consolidated interim statements. Asking this again creates work without new investor understanding. The final “period-over-period” question should specify the supplied **quarterly year-over-year** basis; it must not imply sequential-quarter evidence.

## Freshness / missing context

GOOG's source was published October 29 and retrieved/generated November 19: approximately **21.82 days** old at retrieval. TSM's November 13 source was approximately **6.38 days** old. Recent generation does not make either disclosure new today, prove these are the latest available company developments, or establish monitoring. Their quarter ended September 30. Keep source/publication/generation clocks distinct.

No enclosed packet establishes valuation, current stock/ADR price, estimates versus results, cash-flow conversion, segment/product drivers, recurrence, or complete management commentary. The source limitations remain valuable provenance, but they should not displace the central company-result question. These are not complete investment theses or recommendations.

## Exact next prompt direction / paired-case acceptance

Use the same bounded selection contract and controls. Ask for **one to three material company-result quotations**, an evidence-supported qualified interpretation when useful, and one or two business/reconciliation questions. Select accounting boilerplate only when the accounting treatment is itself material. Keep source-role/completeness warnings in existing unknowns, rather than turning them into the default research questions. Empty interpretations remain correct when the excerpt cannot support one; do not force a bull/bear pair or invented cause.

For the paired GOOG case, a useful outcome is a title/interpretation that plainly distinguishes stronger quarterly operating profit from weaker reported net income, with exact citations to both rows and their quarterly headers; the open question is the unexplained below-operating-line swing. Leave derived growth/margin numbers on the existing deterministic card: the current prose guard requires numbers to appear in cited source quotes, even when a computed result exists elsewhere in the packet. A nonnumeric directional interpretation avoids both invented arithmetic and an unnecessary validation failure. The extractive summary can remain an exact quote; an informative title and qualified interpretation can supply the aha moment without changing the schema or creating a paraphrase exemption.

For TSM, prioritize the difference between operating-income and revenue growth, explicitly quarterly YoY/TWD-thousands and Taiwan/ROC-endorsed interim basis. Ask which disclosed business drivers/notes explain whether the stronger operating performance is durable. Do not imply those notes were acquired, or invent a driver.

Assess the next paired result on **correct period/metric selection, a supported nontrivial insight, honest missing causes and a specific useful next question**. Preserve permissions/budget/publication gates and replay provenance. Add no regex/policy gate solely to force this editorial outcome; the demonstrated failure is usefulness, not arithmetic acceptance.

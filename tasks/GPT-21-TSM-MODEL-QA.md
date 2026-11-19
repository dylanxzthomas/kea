# TSM02 private draft: source and usefulness audit

AI audit on 2026-11-19; no human approval, response repair, publication, or additional model/network call. The saved draft remains `review_required`, `not_verified`, and unpublished. Both sources permit private model use and retain false excerpt/derivative display flags.

**Finding:** source binding and the quarterly +75.05% calculation are sound within the acquired passages. Investor usefulness remains limited: there is no interpretation, and the summary/sole fact is the entire 1,421-character vertical income table. Accepted indexed extraction is not substantive analysis.

## Exact audit inputs and replay

- Safe owner DTO: `/tmp/investment-owner-pilot13/tsm-private-02-owner-draft.json`.
- Explicitly authorized root artifacts: `.cache/source-evaluation/tsm-private-02-{packet,provider,model-payload,attempt}.json`; no configuration, credential, token, or unrelated cache read.
- Version: `research:5b0f2d38101174265427eb9111419c3875837ba089098706e1de71a615a69097`.
- Packet SHA-256: `a600c76881eaf98e2f0340e8d617b554cb72e1f1c3e35ef5b5723f40941fa57c`.
- Reconstructed the typed packet from its stored primitives and replayed the actual `extractive-draft-v3` response through `validate_draft(..., policy_version="research-core-v4")`: passed. Packet fingerprint, exact model payload, DTO packet hash, summary and fact agreed. The model selected current-source segments 1–5, which resolve exactly to the entire current excerpt; no quote rewriting was needed.
- Actual saved provenance: `gpt-5.4-mini-2026-03-17`, 2026-11-19T22:04:15Z–22:04:22Z, 5,221 input / 746 output tokens, $0.00727275. Provider usage and owner provenance agree. This reports the parent's existing attempt, not a new call or complete session spend audit.

## Source, period, and arithmetic

The [SEC EX-99.1 consolidated interim report](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm) belongs to accession `0001046179-26-000801`, exhibit sequence 2. Publication is 2026-11-13T11:02:30.000Z; acquired-document retrieval is 2026-11-19T22:04:15Z. Both passages are from one acquired snapshot, not independent corroboration.

| Item | Audit result |
| --- | --- |
| Currency / scale | Header explicitly says thousands of New Taiwan dollars, except EPS. Wire `TWD`, scale `1000` are correct; neither USD nor millions. |
| Column identity | First pair of amount/% columns is three months ended September 30, 2026; second pair is the matching 2025 quarter. The remaining pairs are nine months, 2026/2025. |
| Quarterly income from operations | 876,445,164 versus 500,684,818, in TWD thousands. Amounts imply TWD 876,445,164,000 versus 500,684,818,000. |
| Quarterly YoY | Independent 50-digit Decimal arithmetic gives 75.0492790056997494…%; half-even two-decimal rounding gives **+75.05%**. |
| Wrong alternatives excluded | YTD 2,302,013,957 versus 1,371,189,264 gives +67.88%; row percentages 59/51 are reported income margins, not the calculation inputs. +75.05% is income growth, not a margin percentage-point change. |
| Period | Three calendar months ended September 30 supports July 1–September 30; current/prior Q3 periods match the typed facts. |
| Citation completeness | Each typed fact cites the exact currency/period/column header, operating-income row, and accounting-basis paragraph. The model's whole-table quotation includes the header and row, although its presentation is unwieldy. |

The accounting passage explicitly names ROC-endorsed IAS 34 and Taiwan reporting regulations. The generic wire `IFRS` enum is qualified by the exact typed definition, “ROC-endorsed IAS 34 / Taiwan-IFRS; not U.S. GAAP.” Do not present this as unqualified IASB IFRS or U.S. GAAP.

The same passage says the accountant performed a ROC 2410 **review**, substantially less extensive than an audit, and expresses **no audit opinion**. The selected window does not include the complete review conclusion. The model makes no false audit claim, but it also does not surface these qualifiers. Its private-draft `not_verified` status concerns our approval process, not the external accountant's review.

Receipt consistency: current range `[10307,11728)`; accounting/review range `[1331,2492)`; full normalized length 156,074. Both retain normalized SHA-256 `0e6b002bc8d5e33d1fe52883f07d9d7f50da040bc1417011144975c2c7028d97` and acquired-byte SHA-256 `9a95037c8f1b2fbefdcacd54a6f4dfaa4ca062f0c2a879e0704111c23efcac64`. Index retrieved 22:04:13Z, SHA-256 `fa5552bb19ebb995fb40d5c308c014056d60248244428f2d5e4ed0aece92e27f`. These are retained acquisition receipts; this audit did not independently reacquire/authenticate raw HTML or inspect the complete filing.

## Investor value and smallest next task

The title “Operating Income Strengthens” is supported by the quarterly amount increase. There is no price, forecast, causal, consensus, or recommendation claim. The typed comparison gives a useful first answer to “how much did quarterly operating income change?”

The only question asks management to reconcile revenue, cost of revenue and operating expenses, but the acquired table already supplies all three and gross profit. No interpretation connects those rows; there is no business-driver explanation. Their presence supports a bounded accounting bridge, not an explanation of demand, product mix, utilization, geography, or management causality.

Compared only for presentation, TSM01 had three shorter facts and a 112-character summary; both drafts have zero interpretations. TSM02 improves self-contained header context but turns the summary into a 1,421-character table. TSM01's net-income fact is not an omission from TSM02's available passage: the latter stops at income from operations and contains no net-income row.

Small next generation/QA task: select the operating-income row with a separate exact header citation; use correctly cited gross-profit and operating-expense rows for one explicitly qualified accounting interpretation, if warranted, and say **quarterly** rather than ambiguous “interim period.” Retain the original response unchanged. In the reader, the existing typed +75.05% result with TWD-thousands/Q3 context should remain the immediate answer; the full table belongs in expandable source context. Do not count validation success alone as resolution of this synthesis/usefulness gap.

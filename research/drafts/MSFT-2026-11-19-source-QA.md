# Microsoft: acquired-source QA and candidate finding

**UNPUBLISHED. Independent AI review of local acquired previews, November 19, 2026; not a human approval or publication receipt.** No model-provider execution, research version, licensed display grant or live reader item is represented here.

## Source and acquisition receipts

The acquired source is [Microsoft's Form 10-Q for the quarter ended September 30, 2026](https://www.sec.gov/Archives/edgar/data/789019/000119312526436133/msft-20260930.htm), issuer CIK `0000789019`, accession `0001193125-26-436133`. The preview retains source acceptance/publication time `2026-10-28T20:07:39.000Z`. This is a dated filing, not a claim that it is the latest item of every source/form type.

| Local preview | Original retrieval time, UTC | Chosen normalized range | Surrounding range |
|---|---|---|---|
| `msft-current-preview.json` | 2026-11-19T17:28:44Z | [0,6000) | [0,7000) |
| `msft-income-preview.json` | 2026-11-19T17:49:26Z | [3711,5711) | [3211,6211) |
| `msft-statement-context-preview.json` | 2026-11-19T17:50:33Z | [3711,9711) | [3211,10211) |

All previews report `sec-visible-html/1.0.0`, normalized length 199,356 code points, raw SHA-256 `5af1796d36aa67843d9572e0db0b75d56485037a5125acc7d3b952ebcdf4efa7` and normalized-text SHA-256 `c65b9308ac9a451ea8251a49dbb9d3b274c600a02e925ead8cca42d94dcd4de9`. Chosen lengths and overlapping text agree exactly. These are checks of retained acquisition receipts and local overlap, not independent authentication or recomputation of the full raw/normalized artifact hashes. Only partial normalized previews were inspected; no full source body is committed.

A separate bounded inline-unit inspection receipt, `msft-unit-inspection.json`, records retrieval at `2026-11-19T17:56:08Z`, 5,482,965 accepted raw bytes and the **same source URL/raw hash**. It identifies `U_USD` as `iso4217:USD`; each of the six target concept/context/value groups uses that unit and inline scale 6. Repeated occurrences in the receipt agree on these identities and values. The raw body was held temporarily by the acquisition operator and discarded; this reviewer inspected the retained receipt, not an independently downloaded artifact.

## Figure identity and accounting decision

The income-statement header identifies **three months ended September 30**, ordered **2026, then 2025**, with amounts in millions except per-share amounts and an unaudited label. The wider chosen window contains Note 1's complete first accounting-principles sentence at normalized offset 9431: it explicitly identifies the interim statements as consolidated and prepared under U.S. generally accepted accounting principles. GAAP/consolidated identity is therefore supported by acquired accounting context, not guessed from the table alone.

**USD at scale 1,000,000 is now supported by matching-snapshot inline markup**, as well as the visible table's dollar signs and millions header. The currency abbreviation is not literal visible prose in the normalized window; it is the inline unit measure, and `scale=6` means the displayed amounts are multiplied by 10⁶. The target concepts are `us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax`, `us-gaap:OperatingIncomeLoss` and `us-gaap:NetIncomeLoss`, consistently associated with current context `C_4ca01806-c4cd-49d2-87c6-16fd7f17ad5d` and prior context `C_3e98baf2-1fc5-4f5b-9b8c-c6e2e1dea677`. The receipt does not decode the full XBRL context definitions; visible statement headers supply the period ordering. The periods are July 1–September 30, 2026 and July 1–September 30, 2025; no comparison with the balance sheet's June 30 column is made. A fiscal-year/quarter label is unnecessary to establish this explicit three-month comparison.

| Consolidated GAAP measure | 2026 current | 2025 prior | Difference | Calculated YoY |
|---|---:|---:|---:|---:|
| Total revenue | 92,279 | 77,673 | 14,606 | 18.80% |
| Operating income | 45,915 | 37,961 | 7,954 | 20.95% |
| Net income | 36,629 | 27,747 | 8,882 | 32.01% |

The corresponding normalized row starts are 3891, 4159 and 4310. Both comparative figures come from the same acquired current filing. Calculations use `(current − prior) / prior × 100`, Decimal precision 50 and `ROUND_HALF_EVEN` to two places. The table's gross-margin line is an amount, not an already-computed percentage; no such conversion is implied here.

## Candidate useful finding

**Microsoft's bottom-line growth and operating growth tell different stories.** For the three months ended September 30, net income increased 32.01%, compared with operating-income growth of 20.95% and revenue growth of 18.80%. Those percentages describe different statement lines, not interchangeable measures of business growth.

The acquired table also shows other income/expense moving from a 3,660-million expense to 38-million income: a **3,698-million improvement before tax**. Its arithmetic reconciles operating income to income before taxes in both periods. This supports distinguishing the below-operating-line contribution from operating growth; this window does not identify the underlying cause or establish recurrence. A useful next question is which underlying items explain that swing and how durable they are.

## Limits and comparison with the earlier draft

The three source figures and rounded growth rates agree with the existing unpublished MSFT ledger. That agreement does not supply its separately discussed non-GAAP/OpenAI reconciliation: the relevant reconciliation passages were not acquired in these windows, so their figures/cause are not reused as newly verified evidence. Current-file comparative columns are not a separate acquisition of the prior filing or a restatement-history audit.

This is selected statement/accounting/unit context, not a complete XBRL parser or context/completeness audit, full company research, an audit of issuer truth, a forecast, a consensus beat/miss, a stock-price explanation, a valuation, demonstrated outperformance or a recommendation. Note 1's surrounding context also cautions against treating interim results as necessarily indicative of a full year. Source, semantic/context and permitted-use review remain necessary before publication; this AI QA note cannot replace them.

## Unchanged input-cap feasibility

Independently reconstructed the typed packet in root's local source-only evaluation, preserving its immutable source, six normalized figures and three calculations. Its fingerprint reproduces `9fc7f6218da3fe333d42528529b0526c6c67c76e2fa6f6d666bd725dc659e787`. The exact compact model-payload serialization is **14,005 characters** (14,021 UTF-8 bytes), above the unchanged 12,000-character limit. This is an internal arithmetic/source check, not an eligible model request.

Each candidate below changes **only** the selected facts/calculations and its resulting packet hash. All retain the exact same 6,000-character acquired window, evidence identity, source/permission fields, event, company, scope and all nine provenance/limitation unknowns. No source text, header, Note 1 context or receipt was shortened, dropped or silently truncated.

| Typed calculation selection | Facts | Characters | UTF-8 bytes | Headroom under 12,000 |
|---|---:|---:|---:|---:|
| Revenue only | 2 | 10,957 | 10,973 | 1,043 |
| **Operating income only — recommended first pilot** | **2** | **10,987** | **11,003** | **1,013** |
| Net income only | 2 | 10,963 | 10,979 | 1,037 |
| Revenue + operating income | 4 | 12,493 | 12,509 | −493 |
| Revenue + net income | 4 | 12,469 | 12,485 | −469 |
| Operating income + net income | 4 | 12,499 | 12,515 | −499 |
| All three | 6 | 14,005 | 14,021 | −2,005 |

The smallest useful typed pilot therefore selects **O25, O26 and their one existing year-over-year operating-income calculation**: 37,961 → 45,915 USD millions, **20.95%**. Its reduced packet fingerprint is `c2ff3a89cb21a9b6d7f08c3acde6527e4082ff60419014a58fa35cbf09bd8bd6`. It provides one verifiable operating-growth finding while retaining the acquired unit/period/accounting context. No two-calculation selection fits this exact unchanged snapshot.

The tradeoff is deliberate: the reduced packet contains no typed revenue or net-income comparison. It must not present a narrative comparison between their growth rates as though those deterministic results were included. Original revenue/net-income source statements remain available in the unmodified acquired window; quoting them is separate from producing their calculated growth. The broader candidate discussion above remains an unpublished internal QA finding over the larger evaluation, not output authorized by the smaller typed packet.

Measurements include the complete `model_payload()` envelope, instructions and packet, serialized with sorted keys, compact separators and unescaped Unicode, matching the research core. They apply to this exact snapshot/policy, not every future edit. All model/excerpt/derivative permission flags remain false. Fitting the size limit supplies no model/API authorization, provider execution, human approval, publication or real-user activation.

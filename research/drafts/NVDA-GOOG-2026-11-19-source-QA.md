# NVIDIA and Alphabet source-only preparation

November 19, 2026; implementation baseline `c5d711d`. Actual public SEC metadata, primary HTML and final split source previews were acquired. The selected figures were explicitly normalized and checked through `parse_financial_context`, `bind_financial_context`, `ResearchPacket` and deterministic comparison projection. No model, API-key access, research version, human review receipt, publication or public-display permission exists for these proofs. This is an AI source-QA report, not investment advice or a completed company assessment.

**Freshness decision: hold the NVIDIA July-quarter candidate for paid generation.** It is the newest 10-Q in the inspected recent snapshot, but newer November 17 8-K `0001045810-26-000088` has SEC metadata items **2.02,9.01**, indicating a newer results disclosure requiring cover/index/exhibit inspection. The July proof below remains a valid older source reference; it must not be presented as the latest important financial development. That newer disclosure is not silently replaced with the older 10-Q. Alphabet's September-quarter 10-Q remains the selected periodic statement; its newer November 5 8-K has items 8.01,9.01 and was not analyzed here.

Follow-up: the [actual November 17 results-exhibit QA](NVDA-2026-11-19-latest-results-source-QA.md) now supplies the fresher NVIDIA candidate. It preserves exact issuer statements without forcing inferred typed currency/start dates. The older July proof below remains historical source QA, not the current generation choice.

## Verified bounded figures

All values below are **USD millions**, consolidated, actual and unaudited. GAAP basis comes from the separately acquired accounting passage, not an assumption from the table's appearance. USD normalization is supported by selected inline markup from a matching full-raw-hash snapshot: unit `iso4217:USD`, scale `6`, correct issuer and duration contexts. The visible statement uses a dollar sign and a millions label. This is selected markup inspection, not a full XBRL parser or completeness audit.

| Candidate | Prior period/value | Current period/value | Decimal YoY result | What the source can support |
| --- | --- | --- | --- | --- |
| NVDA revenue, **older July-quarter reference** | 2025-04-28–2025-07-27: **46,743** | 2026-04-27–2026-07-26: **96,221** | **+105.85%** | Revenue more than doubled in these reported comparable July quarters. This does not establish November results, drivers, consensus performance or an investment return. |
| GOOG / Alphabet operating income | 2025-07-01–2025-09-30: **31,228** | 2026-07-01–2026-09-30: **40,576** | **+29.93%** | Reported consolidated operating income increased between the September quarters. This does not establish why it changed or what a share class returned. |

Arithmetic is `(current − previous) / previous × 100`, using Decimal precision 34 and half-even rounding to two decimals. Full results are `105.8511434867252850694221594677278` and `29.93467401050339438965031382092993`. These are deterministic source-only calculations, not model-generated forecasts.

NVIDIA's table orders **2026 first, 2025 second**, followed separately by six-month figures. Its accounting note explicitly identifies both second quarters of fiscal 2027/2026 as **13-week quarters**, despite the full fiscal years being 53/52 weeks. Main inline contexts `c-3`/`c-4`, concept `us-gaap:Revenues`, bind the exact quarter dates above. The finite financial context uses `fiscal_period: Second quarter`; it does not equate the two full fiscal years. The note also says some prior balances were reclassified; the current filing's comparative figures are used as reported without an independent restatement reconciliation.

Alphabet's table orders **2025 first, 2026 second**, followed separately by nine-month figures. Main inline contexts `c-40`/`c-41`, concept `us-gaap:OperatingIncomeLoss`, bind the July 1–September 30 periods above. `fiscal_period: September quarter` avoids guessing a fiscal label from the calendar alone. The accounting passage separately states the full year ends December 31. Other segment facts with the same period are not substituted for the consolidated statement row.

**GOOG remains the requested Class C symbol, CIK 0001652044.** GOOGL is the same issuer's Class A symbol. The acquired filing cover confirms both; consolidated company figures are shared issuer evidence and do not supply class-specific price or performance.

## Actual receipts and final windows

The exact operator resolver selected each filing beyond the public feed's latest-three restriction. Public SEC access used the authorized contact only in the command environment; no contact or credentials are committed. Basis: **Official public EDGAR route for internal source inspection; no model or downstream display rights inferred.** The final `source-preview-windows-v1` path fetched each selected primary once and normalized it once, preserving two independent role/range receipts with shared body hash and retrieval time. Both roles come from one document snapshot; they are not independent corroboration or an earlier baseline.

| Field | NVDA older July reference | GOOG September quarter |
| --- | --- | --- |
| Original source | [NVIDIA 10-Q](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000075/nvda-20260726.htm) | [Alphabet 10-Q](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm) |
| Filing ID | `sec:0001045810:0001045810-26-000075` | `sec:0001652044:0001652044-26-000084` |
| Filing date | 2026-08-26 | 2026-10-29 |
| SEC acceptance / receipt publication, UTC | `2026-08-26T20:36:00.000Z` | `2026-10-29T00:29:06.000Z` |
| Final body retrieval, UTC | `2026-11-19T20:08:25Z` | `2026-11-19T20:08:31Z` |
| Accepted raw bytes | **1,517,152** | **2,530,709** |
| Raw SHA-256 | `ae28c242d8bc734fe821039eba37dd082b7765fe390f817fca91590215d53cbf` | `bf3aa8db0b622f998e0354c2877204ec88e6545c529e5a9ebc8ea6dbc5568b86` |
| Full normalized characters | **151,856** | **226,277** |
| Full normalized UTF-8 SHA-256 | `57b745c36322c75eb310c10175d33a75d629c9109c1254e94489243c9b24749c` | `4f02158f78f98e204cc911233c15eaebb5d90e776dc139248745993719f08921` |
| `current` range | `[5361,6590)` — **1,229** characters, complete target income statement through notes reference | `[12210,13406)` — **1,196** characters, complete target income statement through notes reference |
| `current_context` range | `[14858,16761)` — **1,903** characters; complete GAAP/fiscal paragraphs | `[23365,24020)` — **655** characters; complete interim-financial-information paragraph |
| Combined selected characters | **3,132** | **1,851** |

Parser is `sec-visible-html/1.0.0`; offsets are zero-based Unicode code points. Raw bodies/full normalized text were processed within the existing 16,000,000-byte/3,000,000-character bounds and not persisted. Only bounded local previews and selected unit/context observations were retained. Earlier inspection and final-preview raw/normalized hashes matched exactly. Hashes identify acquired snapshots, not an independent authentication certificate or audit of issuer truth.

Initial actual submissions receipts: [NVDA](https://data.sec.gov/submissions/CIK0001045810.json), retrieved `2026-11-19T20:01:40Z`, 160,103 bytes, SHA `927dd8cbc011d2ff416f0827bf4591b20991564ace772684639cbafeb1a6e928`; [Alphabet](https://data.sec.gov/submissions/CIK0001652044.json), retrieved `2026-11-19T20:01:41Z`, 152,403 bytes, SHA `80bed09eefa002d334e8f7514597312c73317011015d9f35760d9b2345af9284`. Discovery used bounded recent arrays, not older archives or a claim of comprehensive disclosure coverage.

## Finite source-only inputs for root review

All artifacts are under `/tmp/investment-priority15/`; no source-body or excerpt bulk is committed:

- `nvda-final-split-preview.json` / `goog-final-split-preview.json`: actual role-separated final preview receipts and bounded passages.
- `*-final-split-evidence.json`: actual adapted evidence snapshots from the same preview execution; all model/excerpt/derivative flags **false**.
- `*-financial-context.json`: closed `FinancialContext` JSON, exactly two figures and one comparison each. Every value has an exact `current` table quote; `current_context` separately supports GAAP and NVIDIA's explicit fiscal-quarter equivalence.
- `*-operator-source-fields.json`: exact source-selection fields and financial context only, not a complete generation config or spending/rights authorization.
- `*-source-only-typed-proof.json`: validated packet, deterministic comparison projection and size/hash proof; no `ResearchVersion` or provider/human receipt.
- `*-windows-inspection.json`: earlier bounded statement/locator and selected inline-unit/context observations, whose full raw/normalized hashes match the final previews.

The source-only packets retain the generator-equivalent mandatory role, extraction, scope, same-snapshot and operator-normalization limitations at `c5d711d`. Their serialized `model_payload()` sizes are **12,996 characters NVDA** (existing explicit 16,000 allowance required) and **11,667 GOOG** (fits default 12,000 at this baseline). No source or limitation was silently dropped to fit. Packet SHA-256 values with false permission flags are `7740cae42725aa22b6738582a40bb623e5ed45f8d9b68783a4babe656d82d8ff` and `7a5ce7b943bfcf5406669b8f8e6e4864e3e672924ac2e490bbe6fcfe537b8833`. Actual generation changes retrieval clocks/permission assertions and may change prompt text: root must recheck full input and request-byte cost preflights. No rate, model, key, storage right, human reviewer or paid allowance is invented here.

Validation: actual bounded source acquisition and matching snapshot checks; exact role-quote/value binding; typed issuer/period/unit/basis identity; deterministic core arithmetic and comparison projection; local receipt-to-report assertions; staged whitespace check. No code was changed in this report lane, so no additional code-test or native result is claimed. NVIDIA's newer results disclosure remains the next freshness task, separate from this completed older-reference proof.

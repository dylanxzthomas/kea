# Explicit exhibit / accounting-context integration

November 19, 2026. Implemented on `gpt/explicit-source-documents-14`, from `2102a7a`, with the approved source-universe/16 MB change `5fd45d3` cherry-picked as `6557838`. Root already owns that original dependency; do not duplicate it when integrating this lane.

## Reviewable commits

- `5fe19ef`: original precise proposal, pure index binder and window-plan prototype.
- `2452aba`: complete approved transport, preview, generator-config/acquisition and financial-role integration; new offline integration tests and usage documentation.
- `198036d`: real SEC index label regression: whitespace before the CIK colon is accepted while exact issuer matching remains mandatory.

See [implemented interface](../docs/EXPLICIT-SOURCE-DOCUMENTS.md). Only approved backend source seams and scoped tests/docs/research receipts changed. No App, public reader wire, permission semantics, budget/diagnostic/model-payload schema or raw constant changed by this lane. The raw constant comes from the separately approved dependency.

## Implemented boundaries

Explicit `source_document` binds a unique EX-99.1 filename/sequence/type in the canonical SEC filing index to the parent issuer/accession/primary metadata. It retains the acquired index URL/hash/clock and truthful exhibit scope. Index acquisition is bounded at 512,000 bytes, with existing identity/no-redirect/throttle/timeout rules. Missing/ambiguous/hostile selection fails; no primary cover or alternate exhibit substitutes.

`current_context` adds at most one 200–2000-character accounting passage. The main selection plus context has a **requested total ≤6000**, no overlap. `DocumentClient.fetch_windows` acquires the chosen HTML once, normalizes once and uses one original retrieval clock; both passages retain shared full hashes and separate exact ranges/evidence identities. No bounding-span join or second hidden body fetch exists. Context plus an earlier `baseline_source` is explicitly refused. Legacy omitted-field behavior and fingerprints are unchanged (tested against an actual pre-change `2102a7a` golden).

Current/context are separate financial citation roles. The context can establish accounting qualifications beside main financial values; every figure still needs its numeric witness from its main/current or baseline quote. Same-document passages are explicitly not independent corroboration. Permissions are carried unchanged; acquiring a source grants none. New source-only preview schema is operator-only, and generator dry-run remains no-environment/no-network/no-model. Input/output/call/cost/publication gates remain in the existing core.

## Verification before public-source proof

**396 offline Python tests pass**, including 24 pure source-document tests, 18 pipeline tests and the existing suites. **Seven reader contracts pass.** `git diff --check` passes. The full suite uses synthetic sources/providers and temporary stores; the fixture provider calls are not paid or live model calls.

New checks include one body transport/normalization/clock; distinct versions/shared hashes; index hash changes; malformed/missing/duplicate/wrong-index sources; strict config/overlap/combined caps; blank/outside context; Unicode and reverse-position windows; inconsistent injected snapshots; context-only numeric-witness rejection; default input-size rejection without budget reservation; immutable legacy identity; unpublished fixture generation; and both preview/generation dry-run isolation. Logs are `/tmp/source-documents-14-final-tests.log` and `/tmp/source-documents-14-sec-label-tests.log`.

## Actual TSM: index-bound quarterly exhibit

The first two manual TSM index-only attempts failed closed because the real SEC HTML splits its CIK label as `CIK :`. They fetched no exhibit. The exact label shape was inspected, a synthetic regression was added, and all 396 offline tests passed before the explicit successful rerun. No automatic retry/fetch loop was added.

Successful source-only preview fetched the [canonical index](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/0001046179-26-000801-index.htm), **7,700 bytes**, then the selected [EX-99.1](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm), **4,899,111 bytes**. The primary 6-K cover was not fetched or silently substituted. Parent metadata preserves CIK `0001046179`, acceptance `2026-11-13T11:02:30.000Z`, exact filename/sequence 2/type EX-99.1.

| TSM role | Selected normalized range | Body retrieval UTC |
| --- | --- | --- |
| current | [10300,13300), 3000 characters | 2026-11-19T20:05:29Z |
| current_context | [1200,2400), 1200 characters | 2026-11-19T20:05:29Z |

Both share raw SHA-256 `9a95037c8f1b2fbefdcacd54a6f4dfaa4ca062f0c2a879e0704111c23efcac64`, normalized SHA-256 `0e6b002bc8d5e33d1fe52883f07d9d7f50da040bc1417011144975c2c7028d97`, normalized length 156,074 and parser `sec-visible-html/1.0.0`. Index hash `fa5552bb19ebb995fb40d5c308c014056d60248244428f2d5e4ed0aece92e27f`, index retrieval `2026-11-19T20:05:26Z`. Main/context versions differ, as retained in the [safe receipt manifest](../research/drafts/TSM-AAPL-2026-11-19-split-source-receipts.json). No raw HTML or selected text is committed.

The context contains the complete management preparation sentence, including IAS 34 **endorsed and issued into effect by the ROC Financial Supervisory Commission**, at the first occurrence near offset 1548. Offset 3109 in the earlier source QA is a second/conclusion occurrence; it is not the only qualified basis statement. No generic IAS34-only or U.S. GAAP claim is made. The main retains the statement heading, TWD-thousands unit and both quarter/YTD column headings.

## Finite TSM candidate: one operating-income comparison

Prepared a **source-only**, false-permission operator fragment: prior **500,684,818** → current **876,445,164 TWD thousands**, July 1–September 30 in 2025 and 2026, fiscal Q3, consolidated reported income from operations. Both facts carry exact main header/unit/period and operating-row quotes plus the full qualified accounting sentence from `current_context`. The typed `IFRS` enum is explicitly qualified by ROC-endorsed IAS34/Taiwan-IFRS in the definition; it is not an assertion of U.S. GAAP or unqualified cross-jurisdiction equivalence.

Actual pure `parse_financial_context` → binding → comparison projector passes and computes **75.05% YoY**, with the quarter figures kept distinct from adjacent nine-month columns. No model selected these facts. Whole compact `packet.model_payload()` is **15,083 characters / 15,103 UTF-8 bytes** with all 19 unknowns preserved: **does not fit the default 12,000**, **fits the already supported explicit 16,000** with 917-character headroom. No cap was raised or source/limitation silently removed to fit. This is a size/binding feasibility check, not model execution or a full paid configuration.

Candidate packet fingerprint: `515189f6c950e0e0a05208044558c1822977a10077a1a21abe1ee0da6bc95960`. Root-review files:

- `/tmp/investment-tsm-source14/operating-income-operator-fragment.json` — only source selection, false permissions and finite normalized financial context; root must supply any approved model/rates/budget/call ID separately.
- `/tmp/investment-tsm-source14/operating-income-source-evaluation.json` — projector/size result and explicit limits.
- `/tmp/investment-tsm-source14/operating-income-packet.json` — temporary complete false-permission packet.
- `/tmp/investment-tsm-source14/preview.json`, `transport-receipts.json` — original source-only proof.

Root must review financial meaning and source/usage permissions before any paid attempt. Changing permissions or reacquiring sources changes packet/source identities; full hashes, ranges, clocks and index binding must be compared rather than reusing this fingerprint as approval.

## Actual AAPL primary-file accounting gap

The same source-only path also acquired [Apple's annual primary HTML](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm) **once**, 1,650,108 bytes, with no index or exhibit selection. Statement [149920,151920) and accounting context [205800,207800), 2000 characters each, share retrieval `2026-11-19T20:06:37Z`, full raw hash `459b63b059e4036714e3be84db04d343bef03c42d95659004f2e2e743717115c` and normalized hash `dbc49d2897dfc7306d98c2844aba71c7415290e86a2194116ffa8a43b39bc6d2`. The preview retains two distinct versions and false permissions. This verifies split-window acquisition for the previously documented AAPL gap; no AAPL model packet or research publication was produced. Original preview: `/tmp/investment-aapl-source14/preview.json`.

## Remaining limits

Actual source proof and pure financial binding establish these bounded routes, not useful paid synthesis, independent source truth, full issuer coverage, a substantive human review, reader publication or retained user value. Only primary HTML and explicitly index-listed EX-99.1 HTML are supported. Context plus baseline, PDFs/OCR, general exhibit discovery, automatic passage choice and arbitrary URLs remain unsupported. No API key/credential directory, private portfolio record, host/native-app setting or paid provider was accessed. The authorized SEC contact was supplied per command and is absent from committed artifacts.

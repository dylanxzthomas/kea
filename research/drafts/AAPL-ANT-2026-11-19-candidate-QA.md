# AAPL operating-income / ANT first-source candidates

Actual public SEC source inspection and pure local packet evaluation, November 19, 2026. No model calls, paid execution configuration, permission grants, generated research, publication or native-app activation. Both candidates retain `model_use`, `excerpt_display` and `derivative_display` as false. See [receipt index](AAPL-ANT-2026-11-19-candidate-receipts.json), containing hashes/ranges and results without source text.

## Apple: one annual operating-income comparison

Pinned [2026 annual filing](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm), `sec:0000320193:0000320193-26-000026`, published November 3 at 13:05:15Z. The existing one-body acquisition at November 19 20:06:37Z supplies main `[149920,151920)` and accounting context `[205800,207800)`: 4000 selected characters total. The main contains consolidated statement headings, annual dates, millions and operating income; context contains the auditor's U.S. GAAP opinion. These are two passages of one filing, not independent corroboration or a separately acquired prior filing.

The finite typed `FinancialContext` has exactly two actual consolidated operating-income facts and one comparison: FY2025 **133050** and FY2026 **158063**, USD millions. Exact periods are September 29, 2024–September 27, 2025 and September 28, 2025–September 26, 2026. Both span 364 inclusive days/52 weeks. They are fiscal years, not September quarters or calendar years. Matching-snapshot inline markup independently confirms `iso4217:USD`, scale 6, numeric witnesses and the exact fiscal starts. Those markup observations are **not literal prose in the selected visible passages**; the candidate definition and receipt explicitly retain that limitation. This follows the prior [Apple source QA](AAPL-2026-11-19-source-QA.md).

Actual `parse_financial_context` → `bind_financial_context` → `project_comparisons` produces **18.80%**. It checks citations and arithmetic; it does not independently certify the operator's accounting interpretation. All 17 generator-equivalent unknowns remain in the packet. Compact, sorted, Unicode-preserving full `model_payload()` measures **13228 characters / 13262 UTF-8 bytes**: default 12000 fails; explicit existing 16000 fits with 2772 characters spare. No bound was raised. Packet fingerprint: `f5799be4c37dfc6cdc49f45d38f8bcb2cf653c3b4fe14e89bdd857fd8f1b9089`.

Review artifacts:

- `/tmp/investment-aapl-source14/operating-income-operator-fragment.json` — source selection, false permissions, two facts, their exact quote citations and comparison; not a complete paid execution config.
- `/tmp/investment-aapl-source14/operating-income-source-evaluation.json` and `operating-income-packet.json` — pure result and full untrusted source packet.
- `/tmp/investment-aapl-source11/position-unit-inspection.json` — matching-raw-hash inline currency/context receipt.
- `/tmp/investment-aapl-source14-evaluate.py` — repeatable offline evaluation from those retained artifacts, run with repository `PYTHONPATH`.

## Anthropic: first useful prospectus source, no invented quarterly history

Pinned [final IPO prospectus](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm), **424B4**, `sec:0002130357:0001628280-26-074944`, published November 19 at 11:05:50Z. Issuer identity ANT / Anthropic, PBC / CIK0002130357 follows the previously acquired submissions receipt; this pass did not substitute an issuer press release, pricing cover or guessed quarterly filing.

A bounded fresh locator inspection acquired the primary once at 20:16:39Z. A separately explicit final preview acquired the primary **once for both selected windows**, at 20:18:10Z: 14,400,530 raw bytes under the existing 16,000,000 cap; 1,619,254 normalized characters under the existing 3,000,000 cap. The raw and normalized hashes match the earlier prefix acquisition. This final preview's clock is retained rather than presenting the earlier acquisition as fresh. Prior index listed 14,400,425 bytes; the actual accepted-body discrepancy of 105 bytes is preserved and not silently reconciled.

Selected final candidate:

| Role | Exact normalized range | Useful content and boundary |
|---|---|---|
| current | `[26626,30626)` — 4000 characters | Issuer overview: research lab, Claude delivered through models/platform/applications, business adoption and revenue assertion. Advantage/ranking language is issuer promotion, not independently verified competitive superiority. |
| current_context | `[101200,103200)` — 2000 characters | Historical-result warning plus consolidated operations table: annual 2023/2024/2025 versus nine-month September 2025/2026, millions, revenue, operating loss, separate fair-value changes, other income/expense and net loss. The final EPS row is truncated; do not use it. |

The table's nine-month 2026 column presents revenue 33,242, operating loss (1,260) and net loss (104,039), in millions as labeled. Convertible-note/derivative/SAFE fair-value changes are a separate (94,324) line. This makes a useful first accounting limitation: **net loss is not cash burn, and operating loss is a different measure**. Do not infer cash-flow/liquidity or compare a full year with nine months. The selected table's header does not explicitly establish currency; this candidate does not normalize it as USD. The overview's three-month revenue assertion has a different period from the table's nine-month column. No facts or YoY calculations were manufactured.

The source-only packet retains all **16 generator-equivalent unknowns**, including same-document rather than independent corroboration. Complete compact `model_payload()` is **11091 characters / 11119 UTF-8 bytes**, fitting the unchanged default 12000 cap with 909 characters spare. Fingerprint: `8d68b1d4dbc5fa3d233b92d46fd11843dbb73b51084441dc83afaaef01bddb22`. This is a **November 19 IPO-prospectus snapshot**, not ongoing quarterly coverage or an investment conclusion.

Review artifacts:

- `/tmp/investment-ant-source15/preview.json`, `transport-receipts.json` — actual selected windows, shared hashes/clock and one body transport.
- `/tmp/investment-ant-source15/business-financial-operator-fragment.json`, `business-financial-source-evaluation.json`, `business-financial-packet.json` — minimal source selection with false permissions, pure feasibility result, source packet.
- `/tmp/investment-ant-source15/positions.json`, `metadata-brief.json` — separately dated bounded locator observations, not additional text in the final packet.
- `/tmp/investment-ant-source15-inspect.py`, `investment-ant-source15-preview.py`, `investment-ant-source15-evaluate.py` — acquisition and offline evaluation scripts. The two acquisition scripts require the already-authorized SEC contact to be supplied externally per command; it is absent from these committed artifacts.

Locator-only follow-up opportunities are deliberately outside the selected packet: revenue model near 642706; direct customer concentration around 1437222; CSP marketplace share around 1438854. Credit/accounts-receivable concentration near 1436860 is a different measure. Channel/platform concentration is not end-customer concentration. Annualized trailing-period run-rate revenue near 23319 is not reported annual revenue. These observations can guide a later explicit selection, but cannot support claims attributed to the current two-window packet.

## Checks and handoff limits

Both offline evaluation scripts completed with exit 0. Apple checked matching inline raw hash, currency/unit/scale, two exact numeric facts, both 52-week spans, basis/value citations and exact projector result. ANT checked one shared retrieval/hash, 6000 selected characters, product-delivery wording and complete useful financial labels/rows. Both measured the full generator-equivalent payload rather than a source-only substring. These are source and pure binding/size checks, not an actual generator run, model quality test, rights approval or private-draft publication. Root owns the permission/execution review and every paid call. No backend, model, public wire or App files changed in this follow-up.

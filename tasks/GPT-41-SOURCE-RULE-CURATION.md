# Source-only quarterly results rule audit

GPT review from Root `9427fa6`. Read only the explicitly permitted NVDA/TSM/ANT normalized acquisition records and the later NVDA bound snapshot under `.cache/source-planner-review20`. No operator-pilot/credentials, new acquisition, model, calculation, generation, grant, review receipt or publication was accessed/created. No real source body is committed; the new fixture uses invented2040/2041 periods, figures and issuer text.

## NVDA: actual existing-scope planner proof

The later bound snapshot faithfully reconstructs `FilingIdentity`, `ExhibitSelection`, `IndexedDocument` and `NormalizedSourceSnapshot`. The real parent is `sec:0001045810:0001045810-26-000088`, form8-K, primary `nvda-20261117.htm`; index binds EX-99.1 sequence2 `q3fy27pr.htm`. Index acquisition `2026-11-20T10:45:19Z` precedes the new document acquisition `2026-11-20T10:45:20Z`. The original unbound body's earlier clock was not relabeled with a later index receipt.

- Source: [NVIDIA quarterly release](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm); parent publication `2026-11-17T21:20:51.000Z`.
- Raw acquisition SHA256: `5c7a69fa2db935959d2be49bd4be9132d53a8c6ea507004024a678101b354361`.
- Full normalized SHA256, independently recomputed from the provided26845-character text: `580deea18d1a074c91535b0256a2dfd4f947b9f140a011a29145127f60e50555`.
- Index SHA256 receipt: `94968a98b3fdc1797b9aefded04aad176415c95d935cc5338e18df7e6b101ec6`; listed document size348063bytes. Raw/index bytes were not supplied to this reviewer; these are retained acquisition receipts, not independent raw/index authentication.

Actual `plan_passages` returned **ready** for `nvda-quarterly-results-october-2026-v1`, existing `index_bound_ex99_1` /8-K scope. Selection ID: `source-selection:53602a44e5f5de5ea40bc4a90d6d1ed40f27952f765156c0d8884d4ce3c7c11e`.

| Role | Complete literal boundaries | Original Unicode range | Characters |
|---|---|---|---:|
| current | `CONDENSED CONSOLIDATED STATEMENTS OF INCOME` → `CONDENSED CONSOLIDATED BALANCE SHEETS` | `[17232,18467)` |1235|
| current_context | `Outlook` → `Highlights` | `[2444,3081)` |637|

Total1872, each below2000 and total below6000; nonoverlapping, no truncation/concatenation. Role order is intentionally different from document order. Only one standalone income/balance pair qualifies. `Outlook` also occurs once in an unrelated inline reference; the planner's standalone-heading check excludes it without taking a first/last guess.

The exact rule metadata, literals and every witness offset are available to Root in `/tmp/nvda-rule-review20-result.json` (no full passage text). Its primary period witnesses are the ordered duration header, ordered October25/October26 date row, and ordered2026/2025 year row. This prevents silently reading prior/current or quarter/YTD columns in reverse. Scale witness is the complete millions/per-share exception label; required content includes unaudited, revenue, operating income and net income.

Outlook period witnesses require fiscal2027 fourth-quarter and full-year labels. Unit witnesses are `billion` and the exact percentage punctuation `%.` (a one-character `%` is refused by the existing literal API). Required context retains all four qualifications: additional week; no assumed Data Center **compute** revenue from China; discrete-item exclusion; material changes to the issuer's tax environment. Those words are inside the complete637-character section, not appended from elsewhere.

This is a reusable **heading strategy with a reviewed period-specific revision**, not a hardcoded numeric offset or evergreen date rule. A new filing with different dates/order/format/qualifiers must fail or receive an explicitly reviewed revision. The statements are unaudited; the selected income heading does not independently establish GAAP or literalUSD currency, and calendar period starts are absent. Do not create typed normalized facts or YoY calculations from this proof. Dollar marks are not an independently verified currency unit. Guidance is prospective and issuer-attributed; its additional week applies to the future quarter, China qualification is not zero total China revenue, and full-year tax rates are not quarter actuals. The selection omits segment/business narrative and non-GAAP reconciliations; it is not complete company research.

## TSM: no form enablement in this phase

Source [TSM acquired exhibit](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm), parent6-K `sec:0001046179:0001046179-26-000801`, publication `2026-11-13T11:02:30.000Z`, body acquisition `2026-11-20T10:41:24Z`. Raw receipt `f3c681145f241b4014dfd6b510ae66d76ae73b7007b7c3568e0d013b4335011c`; recomputed normalized hash `0e6b002bc8d5e33d1fe52883f07d9d7f50da040bc1417011144975c2c7028d97`,156074characters. No trusted index descriptor was supplied for this record; no actual indexed planner-ready claim is made.

The complete comprehensive-income section `[10307,15927)` is5620characters. Its first page to the repeated heading is4185 and explicitly continues. The1435-character final page contains attribution/EPS, not revenue/operating income; selecting only it would lose the important operating bridge. Preserve TWD **thousands**, per-share exception, quarter versus nine-month columns and alternating Amount/% cells. Do not interpret percentage columns as amounts or the figures as USD/ADR values.

The separate review report establishes ROC-endorsed IAS34/regulatory context and expressly distinguishes a review from an audit; an English translation remains subordinate to the Chinese original. These qualifications must not become a US-GAAP/full-audit label. A separately labeled coherent **operating subsection** may fit before non-operating rows; Root identified that as the next scoped feasibility task. This phase did not substitute a continuation page or enable6-K planner scope.

## ANT: promising full statement, explicit scope/format gates remain

Source [Anthropic prospectus](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm), parent424B4 `sec:0002130357:0001628280-26-074944`, publication `2026-11-19T11:05:50.000Z`, body acquisition `2026-11-20T10:41:27Z`. Raw receipt `42dee8aee4c0185492d860bc46bb1e4e84e8d2e35db24073f2a80565d3054ff6`; recomputed normalized hash `5217212201015b1d7f90757943087d55477574d2f4f2007b7c5ec892ae34248c`,1619254characters. Primary-document metadata binding still needs Root's trusted descriptor; no form was relabeled to bypass the binder.

The actual `Consolidated Statements of Operations` → `Consolidated Statements of Comprehensive Loss` passage `[1417390,1419005)` is **1615characters**, a complete promising table. It retains annual2023/2024/2025 and nine-month2025/2026 labels, unaudited-interim qualification, financial amounts in millions, share counts in thousands and per-share exception. It contains the revenue/operating-loss/non-operating/net-loss bridge; it is not a quarterly history or public-company10-Q. The similarly named real index entry is only42characters, not an eligible statement. Summary financial-data table6012 and MD&A Results-of-Operations3291-character spans do not fit a2000-character passage.

Two current gates block automatic eligibility:424B4 is outside both binder and planner scope, and the true statement's pagination footer includes `Table of Contents`, triggering the current conservative forbidden-context rule. Do not silently remove it or weaken exclusions under an unsupported form. A future approved rule would need to distinguish real pagination from a short index entry while retaining whole-table bounds and all witnesses. Broad `Results of Operations` literals also exceed the bounded match window because of inline references; no first occurrence can be guessed.

Basis-of-presentation context is separate. It states US GAAP; the following note explains a2025 change to expense presentation by nature with prior periods recast, not a new gross-margin/cost-of-revenue table. A source-only table must not invent a gross margin by treating compute expense as cost of revenue. Coverage of that accounting/business context requires a separate reviewed passage, not a claim that the table alone establishes all definitions. No424B4 or6-K form support/exclusion change was made.

## Authored regressions and next step

Seven new tests plus17 existing pure planner tests passed (**24 focused**). The invented issuer fixture exercises full table+outlook selection, exact Unicode offsets/role order, ordered period rows, all in-section qualifiers, no partial result when a later role fails, repeated-release ambiguity, oversized-table/continuation refusal, pagination conservatism and unchanged form/index/clock guards. It does not depend on real `.cache` content or reproduce actual source bodies.

Root can review the real NVDA metadata-only rule proposal and privately configure it. This phase adds no production rule registry, acquisition, financial normalization, execution permission, API change or model attempt. TSM/ANT source-format work follows only under the next specific Root-approved scope.

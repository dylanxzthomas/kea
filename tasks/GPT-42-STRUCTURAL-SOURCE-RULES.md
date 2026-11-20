# Structural source rules: bounded layout audit

GPT follow-up to GPT-41, on the isolated source-rules worktree. Only the expressly permitted public-source records in `.cache/source-planner-review20` were inspected: NVDA/TSM bound snapshots, ANT snapshot and `primary-metadata20.json`. No source/network/model request, credential/operator record, normalized financial fact, permission grant, generation, approval or publication. Actual bodies remain outside Git. Authored tests contain invented issuer text, dates and figures.

## NVDA: structural rule is ready on one actual snapshot

The exact `nvda-quarterly-results-layout-v1` rule uses existing `index_bound_ex99_1` / `8-K` scope:

| Role | Whole section | Period literals | Unit literals | Required literals |
|---|---|---|---|---|
| current | `CONDENSED CONSOLIDATED STATEMENTS OF INCOME` → `CONDENSED CONSOLIDATED BALANCE SHEETS` | `Three Months Ended`; `Nine Months Ended` | `(In millions, except per share data)` | `(Unaudited)`; `Revenue`; `Operating income`; `Net income` |
| current_context | `Outlook` → `Highlights` | `outlook for the`; `fiscal` | `billion` | `Revenue is expected`; `GAAP and non-GAAP gross margins` |

All other exclusions/bounds retain their defaults. A one-character `%` is invalid under the existing literal API; that minimum was not relaxed. `billion` is only a lexical witness, not verification of currency, percentage semantics, GAAP basis or a common unit for every figure.

Actual `plan_passages` returned **ready**, with exactly the same whole ranges as the pinned rule: current `[17232,18467)` **1235**, context `[2444,3081)` **637**, total **1872**. New selection ID: `source-selection:c0abb423b0bd4c9d51421a53f29cb068234c9d819f5ac27ad9e00dd50d9f07ec`.

The public release URL, raw/normalized hashes and real index-before-body receipts are unchanged from GPT-41. Full normalized hash was recomputed by the snapshot constructor; raw/index bytes were not independently reauthenticated. Full rule metadata, source receipts and original Unicode witness offsets are in `/tmp/structural-rule-review20-result.json`, without passage bodies.

**Tradeoff:** the pinned rule checks exact ordered date/year/duration rows and the existing fiscal-period/qualification wording. It intentionally fails when those change. The structural rule accepts changed periods and assumptions without carrying old-quarter/China/additional-week wording into a new rule. On this actual snapshot the full year/date rows and every current Outlook qualification remain retained, including extra week, China-compute assumption, quarterly guidance and full-year tax exclusions.

The structural rule does **not** require year/date rows, verify their order, prove quarter/YTD alignment, or find a qualification moved outside `Outlook`→`Highlights`. Positive markers can survive a materially different future layout. This is a **curated layout tested on one snapshot**, not universal issuer coverage, semantic review or typed-comparison eligibility. The additional week concerns future guidance; full-year tax guidance is not a quarterly actual. Future selections require their own quality review.

## TSM: coherent operating subsection, not full income statement

Trusted parent metadata identifies primary `tsm-fsx20261113x6k.htm`; it does **not** equal the acquired report. The later TSM bound record correctly retains actual form **6-K**, parent `sec:0001046179:0001046179-26-000801`, and unique EX-99.1 sequence **2**, `a2026q3consolidatedreport-.htm`. Never relabel it as a primary or an 8-K.

Source: [TSM consolidated report](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm). Publication `2026-11-13T11:02:30.000Z`; real index acquisition `2026-11-20T10:59:02Z` precedes new body acquisition `2026-11-20T10:59:03Z`. Index SHA256 receipt `fa5552bb19ebb995fb40d5c308c014056d60248244428f2d5e4ed0aece92e27f`, listed bytes **4899006**. Raw receipt `f3c681145f241b4014dfd6b510ae66d76ae73b7007b7c3568e0d013b4335011c`; recomputed normalized SHA256 `0e6b002bc8d5e33d1fe52883f07d9d7f50da040bc1417011144975c2c7028d97`.

Proposed `current` passage:

- Start `CONSOLIDATED STATEMENTS OF COMPREHENSIVE INCOME`; end exact standalone `NON-OPERATING INCOME AND EXPENSES`.
- Whole range `[10307,11746)`, **1439** characters. No partial row, prefix or continuation substitution.
- Period witnesses `For the Three Months Ended September 30`, `For the Nine Months Ended September 30`.
- Unit witness `(In Thousands of New Taiwan Dollars, Except Earnings Per Share)`.
- Content witnesses `NET REVENUE`, `COST OF REVENUE`, `GROSS PROFIT`, `INCOME FROM OPERATIONS`; default forbidden markers unchanged.

Every proposed witness occurs inside that exact range. All four current/prior quarter/YTD year and Amount/% columns are retained, along with the entire revenue→gross-profit→operating-expenses→other-operating-income→income-from-operations bridge. Percent cells alternate with amount cells; do not treat them as amounts or USD/ADR values.

Label it **selected operating subsection**. It expressly excludes non-operating items, pretax income, taxes, net income, comprehensive income and EPS. It cannot support a net-versus-operating-income argument. Separate review notes establish ROC-endorsed IAS34 context and review-not-audit qualifications; the selected subsection alone does not establish that context. Do not call it a complete statement, US-GAAP table or audit. The full comprehensive-income section remains 5620 characters and is not silently squeezed into a passage.

The frozen 6-K bound snapshot reconstructs successfully. After Root integrated the separately reviewed **6-K index-bound EX-99.1** extension as `349ffc5`, actual pure planning returned **ready** for this exact subsection; no 6-K-primary support is proposed or claimed. See the follow-up receipts below.

## ANT: full statement, narrowly scoped pagination exception

Trusted metadata confirms form **424B4**, parent `sec:0002130357:0001628280-26-074944`, and primary `anthropicpbc-424b4.htm` exactly equal the [acquired prospectus](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm). Metadata retrieval `2026-11-20T10:57:43Z` is kept separately from original body retrieval `2026-11-20T10:41:27Z`; neither is relabeled. Original body/raw/hash/publication receipts remain those in GPT-41; full normalized hash independently recomputes to `5217212201015b1d7f90757943087d55477574d2f4f2007b7c5ec892ae34248c`.

Proposed primary `current` passage:

- Start exact standalone `Consolidated Statements of Operations`; end `Consolidated Statements of Comprehensive Loss`.
- Whole range `[1417390,1419005)`, **1615** characters.
- Period witnesses `Year Ended December 31,`, `Nine Months Ended\nSeptember 30,` (literal newline).
- Unit witness `(In millions, except share amounts which are in thousands, and per share data)`.
- Content witnesses `(unaudited)`, `Revenue`, `Operating loss`, `Net loss`.
- Explicit `forbidden_literals=[]` **only for this financial-statement passage**, retaining the actual `Table of Contents` pagination footer byte-for-byte. No global exclusion change or source sanitization.

The real short TOC entry is only 42 characters and lacks full positive witnesses; it cannot pass minimum200. Standalone-heading checks, no intervening-boundary jumps, match cap5, duplicate ambiguity refusal, complete-section maximum2000 and total6000 all remain. A sufficiently elaborate misleading section can still satisfy lexical markers; this exception is reviewed layout selection, not semantic verification. The start literal already has five bounded occurrences in this snapshot, so additional future occurrences may deliberately fail closed.

The complete table keeps all annual2023/2024/2025 and nine-month2025/2026 columns, interim qualification, mixed financial/share/per-share units and operating-loss→fair-value/non-operating→net-loss bridge. It does not supply a new quarterly history. Separate presentation notes describe nature-based expenses and recast prior periods; do not invent gross margin from compute expense. Accounting-definition context is outside this selected table. After Root integrated separately reviewed **424B4 primary** support as `349ffc5`, actual pure planning returned **ready** for this exact table. This report changes no forms.

## Verification and boundaries

**31 focused tests passed**: 17 existing planner, 7 prior authored quarterly and 7 new authored structural-layout tests. The new cases demonstrate changed-period/assumption reuse; explicitly expose missing-year/outside-qualification limits; retain marker and duplicate refusal; prove rule-local footer allowance preserves full bytes while short TOC/misheading/missing metric/duplicates refuse; keep other roles' exclusions; and preserve a complete operating subsection without claiming its later net-income rows.

No real source text, defaults/registry, financial normalizer, form extension, permissions, source acquisition, model attempt, generation or deployment was added by this audit. These proposals concern source-only coverage, not completed investment research.

## Actual three-rule readiness after integrated form extension

Follow-up uses Root `ca72d99`, including reviewed form code `349ffc5`. The actual planner was run separately for each faithful acquired snapshot, without network or model calls:

| Rule | Exact scope/form | Actual complete ranges | Selection ID suffix |
|---|---|---|---|
| `nvda-quarterly-results-layout-v1` | index-bound EX-99.1 / 8-K | `[17232,18467)` 1235 + `[2444,3081)` 637 | `c0abb423b0bd4c9d51421a53f29cb068234c9d819f5ac27ad9e00dd50d9f07ec` |
| `tsm-operating-subsection-layout-v1` | index-bound EX-99.1 / 6-K | `[10307,11746)` 1439 | `633c3d53e22907bd975f7821df1fbba5b7250a1a857930c287e88317271c72e6` |
| `ant-full-operations-statement-layout-v1` | primary / 424B4 | `[1417390,1419005)` 1615 | `ceb9ea39fc7c85799989b44ecb11036244845429bb0f13a83167bfd5733e793b` |

All returned `ready`; complete source slices and every witness's original Unicode range were checked for exact equality. NVDA/TSM reconstruction preserves original parent, index, URL, hash and index-before-body clocks. ANT's typed filing is derived from the trusted descriptor's exact accession/CIK/form/primary filename/publication and checked against the original body record; metadata retrieval does not replace its earlier body retrieval. Its source receipt has **no** exhibit/index attachment. No form, filename, clock or source hash was relabeled to fit a rule.

`/tmp/five-source-rules20.json` has exactly three top-level keys `NVDA`, `TSM`, `ANT`. Each value has only `rule_id`, `document_scope`, `forms`, `passages`; each passage has the closed rule fields including explicit exclusion/minimum/maximum settings. The artifact is 3198 UTF-8 bytes, SHA256 `b1a874721ce8e626270866a4552db53c89f38a970dde1aa76ebf107d782c3d32`; closed-field checks and typed JSON roundtrip passed. It contains only literal rule metadata, no real passage text, source bodies, permissions, credentials or enabled policy. Despite the filename, it contains these three issuer rules only; Root owns its two other company rules and private runtime assembly. The separate `/tmp/five-source-rules20-readiness.json` contains actual source/index receipts and all original witness offsets, without passage bodies.

After extension, **42 focused tests passed**: existing planner/quarterly/structural tests plus the reviewed form suite. Authored operating regression now exercises real 6-K index-bound scope and checks complete alternating Amount/% headers and TWD-thousands/per-share exception retention. Authored 424B4-primary regression retains the entire statement/footer while refusing short TOC selection and missing annual/interim/unit headers. Additional scope checks refuse 6-K-primary, S-1-primary and 424B4-exhibit configurations. Prior historical unsupported-424B4 assertions were updated to still-unsupported 20-F planner and S-1 binder assertions, rather than contradicting the newly approved extension.

Source selection readiness does not enable a runtime policy, establish reviewer approval, verify units/columns semantically, or authorize a model call. TSM remains operating-only; ANT table-only lacks separate accounting-definition notes; structural NVDA remains a one-snapshot layout qualification. Those limitations remain material after `ready`.

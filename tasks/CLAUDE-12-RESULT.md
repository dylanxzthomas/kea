# CLAUDE-12 result: independent AI source answer key for the MSFT case (model-quality review pending)

**Independent AI review, not human approval.** Executed November 19, 2026 on `claude/research-quality-review-12` from root `9806c66`. This is software research-output QA, not an investment recommendation, valuation or forecast.

**No model version existed when this was written.** Root supplied no draft inspection file, and I didn't search for one. This is therefore a **source-answer-key review only**. The model-output assessment (task step 3) is **pending** until root provides one exact unpublished draft file.

**Boundaries kept:** I read no credentials, environment files or operator credential directory, and made no SEC, model or news request. No permissions or display flags changed, no human receipt was created, and nothing was seeded or published. No app file changed.

## Inputs read (read-only)

| Artifact | Identity checked |
|---|---|
| Root `research/drafts/MSFT-2026-11-19-source-QA.md` | The earlier unpublished AI QA note; compared below |
| Root `docs/BRIEF-COMPARISONS.md` | Comparison contract (read in task 09) |
| Root `.cache/source-evaluation/msft-2026-11-19-source-only.json` | `source-only-financial-evaluation-v1`, status `unpublished_internal_source_inspection`, prepared `2026-11-19T17:59:37Z`. `no_model_called: true`, `human_review: null`, `publication: null`. Packet hash `9fc7f621…9e787`; payload 14,005 chars, so `would_fit_input_cap: false` |
| `/tmp/investment-source08/msft-statement-context-preview.json` | `source-preview-v1`, `source_only_preview`, filing `sec:0000789019:0001193125-26-436133` |
| `/tmp/investment-source08/msft-unit-inspection.json` | `operator-inline-unit-inspection-v1`, retrieved `2026-11-19T17:56:08Z`, 5,482,965 raw bytes |

**Source:** Microsoft Form 10-Q, three months ended September 30, 2026. Accession `0001193125-26-436133`, issuer CIK `0000789019`, published `2026-10-28T20:07:39Z`. Raw SHA-256 `5af1796d…efa7`, normalized SHA-256 `c65b9308…d4de9`, parser `sec-visible-html/1.0.0`, 199,356 normalized characters.

## 1. Receipt consistency checks (not source authentication)

These compare retained receipts with each other. They do **not** independently download or authenticate the filing, recompute the full-document hashes, or audit XBRL.

- **Excerpt identity:**
  - The packet evidence excerpt (6,000 chars) is byte-identical to the preview's chosen window [3711, 9711), within surrounding [3211, 10211).
  - URL, published and retrieved times, and raw and normalized hashes agree across the preview, packet and unit receipt.
  - SHA-256 of the excerpt text (UTF-8) is `5868174240c97754c641fbabc31b268c78aa83c75264e6900001680cf4cc2185`, recorded for later identity checks. It is not the evidence ID's hash input; that derivation was not checked.
- **Row order:** the header reads "INCOME STATEMENTS (In millions, except per share amounts) (Unaudited) / Three Months Ended September 30, / 2026 / 2025". Every typed figure takes the first column as 2026 and the second as 2025.
- **Quotes are exact substrings of the excerpt:**
  - Revenue at offset 180, operating income at 448, net income at 599. Offset plus 3711 gives normalized 3891, 4159 and 4310, matching the earlier note.
  - Revenue and operating income quotes occur once.
  - **The net-income quote `Net income\n$\n36,629\n$\n27,747` occurs three times:** on the income statement, the comprehensive income statement and a later statement in the same window. All three carry the same values, so support is not wrong, but an exact-substring citation does not locate which statement is meant. (Finding R1)
- **Periods:**
  - July 1 – September 30, 2025 and July 1 – September 30, 2026, each 92 days; the period ends are 365 days apart.
  - The current period ends before the filing's publication date.
  - The balance sheet's June 30, 2026 column is not used.
- **Units:**
  - The unit receipt maps `U_USD` to `iso4217:USD`, scale 6, for all six target values (`RevenueFromContractWithCustomerExcludingAssessedTax`, `OperatingIncomeLoss`, `NetIncomeLoss`) under the current context `C_4ca01806…` and prior context `C_3e98baf2…`.
  - Net income is **also** tagged under two further contexts (`C_5159e4fe…` = 36,629 and `C_e5e6712e…` = 27,747), same unit and scale. The earlier note's "consistently associated with" the two contexts is therefore incomplete. (Finding R2)
  - Context definitions were not decoded; visible headers supply the period order.
- **GAAP and consolidated basis:** the packet excerpt itself contains Note 1's complete first sentence: unaudited interim **consolidated** statements prepared under U.S. **GAAP**.
- **Interim caution:** the "Interim results are not necessarily indicative of results for a full year" sentence lies **outside** the 6,000-char excerpt. It is in the preview's surrounding `after` text only, so a model given the packet would not see it. (Finding R3)

## 2. Independent Decimal reconstruction

I parsed the values from the excerpt text itself (not from the packet facts). Precision 50; ROUND_HALF_EVEN to 2 places; formula `(current − prior) / prior × 100`.

| Consolidated GAAP line (USD millions) | Jul–Sep 2026 | Jul–Sep 2025 | Δ | Exact | 2 dp | Packet result |
|---|---:|---:|---:|---|---:|---|
| Total revenue | 92,279 | 77,673 | 14,606 | 18.8044751715525343426930851132311… | **18.80** | matches (`calc:29b39557…`, R25→R26) |
| Operating income | 45,915 | 37,961 | 7,954 | 20.9530834277284581544216432654566… | **20.95** | matches (`calc:13805b5f…`, O25→O26) |
| Net income | 36,629 | 27,747 | 8,882 | 32.0106678199444985043428118355137… | **32.01** | matches (`calc:89938444…`, N25→N26) |

**Bridge arithmetic holds in both years:**
- product + service = total revenue;
- revenue − cost of revenue = gross margin;
- gross margin − R&D − S&M − G&A = operating income;
- operating income + other income (expense) = income before taxes;
- income before taxes − provision = net income.

## 3. Source answer key

### Most useful supported finding

For July–September 2026 versus July–September 2025:
- **net income rose 32.01%**, faster than **operating income (+20.95%)** and **revenue (+18.80%)**;
- the table attributes the extra arithmetic to below-operating-line items: **other income (expense), net, moved from (3,660) to 38, a +3,698 change**.

Decomposition, all USD millions from the same table:
- **Pre-tax:** income before taxes rose 11,652 (+33.97%), which is the operating-income change of 7,954 plus the other-income change of 3,698.
- **After tax:** net income rose 8,882, which is the pre-tax change of 11,652 less a 2,770 higher provision for income taxes.

### What else the bridge supports (reviewer calculations, not typed packet calculations)

- **Gross margin rate fell:** 69.05% → 67.79% of revenue. Cost of revenue rose 23.61%, faster than revenue's 18.80%.
- **Operating margin still rose:** 48.87% → 49.76%. Operating expenses grew slowly: R&D +11.06%, S&M −0.02% (5,717 → 5,716), G&A +4.15%.
- **Mix:** product revenue fell 8.11% (15,922 → 14,631), while service and other rose 25.74% (61,751 → 77,648).
- **Tax:** the provision as a share of pre-tax income was 19.11% → 20.29%. This is a simple ratio of two lines, not the company's defined effective tax rate.

### What this source window cannot establish

- **Why other income swung**, or whether it recurs. The arithmetic contribution is not a business cause. The earlier ledger's non-GAAP/OpenAI explanation has **no acquired supporting passage here** and must not be reused.
- **Why gross margin fell**, which products declined, segment results, guidance, cash flow, consensus beat or miss, price reaction or valuation.
- **Fiscal labels:** the window says "Three Months Ended September 30", not a fiscal quarter number. A label such as "Q1 FY2027" would be an inference. It is suggested only indirectly by a fiscal-year-2026 10-K filed July 29, 2026, which appears in surrounding text outside the packet. (Finding R4)
- Whether the prior-period column was later restated against the original prior filing (only the current filing was acquired), full-year implications (see R3), or issuer truthfulness.

### Answer key for the recommended operating-income-only pilot

The earlier note measured the reduced packet as 10,987 chars, fingerprint `c2ff3a89…8bd6`. I did not recompute either; I accept them only as root's figures.

**A faithful draft may:**
- state the typed 37,961 → 45,915 USD millions, +20.95% year over year, for the same three-month periods;
- quote other lines verbatim from the excerpt as source statements.

**It must not:**
- present revenue or net-income growth percentages as calculated results, because they are not in that packet;
- assign causes to the other-income swing or the margin changes;
- claim fiscal labels;
- imply recurrence or full-year results;
- make price, valuation or recommendation language.

## 4. Comparison with the earlier unpublished AI QA note

These all agree with my independent checks:
- figures, ordering, periods and the three rounded results;
- normalized row offsets;
- the 3,698 swing and its bridge;
- the refusal to reuse the non-GAAP/OpenAI discussion;
- the distinction between receipt checks and authentication.

Corrections and precision additions: R1 (repeated net-income quote), R2 (extra net-income contexts), and R3 (the interim caution lies in surrounding text, not the packet; the note labels it "surrounding context", which is accurate, but the packet consequence was not stated). I found no arithmetic error.

## 5. Model-output review: pending

**Not performed.** No draft inspection file, saved version, packet, model identifier or cost record was supplied, and none was inferred. When root supplies the exact file, I'll check:
- each title, fact, interpretation and question against §3: quotation, calculation or inference;
- unsupported numeric or fiscal language (R4);
- causal or recurrence claims about the other-income swing;
- missing material context (margin compression, mix shift, R3);
- packet, version and cost provenance.

Structural or token validity will not be treated as semantic truth.

## 6. Usefulness judgement (source level only)

The source supports one quick, checkable finding that a reader can verify against a single table and explain the limits of: "bottom-line growth outpaced operating growth, and the difference is below-operating-line arithmetic of unknown cause." It answers "what changed?" but not "why?" or "will it last?".

Remaining orientation gaps (recorded, not requested as features):
- no business or segment context;
- no cause for the other-income swing;
- no fiscal-quarter label.

Whether a model draft delivers this finding faithfully is pending §5.

## Findings for root

| ID | Finding | Severity |
|---|---|---|
| R1 | The net-income citation quote matches three places in the excerpt; exact-substring support cannot locate the income-statement row | Low (values identical); locator precision |
| R2 | Unit receipt shows net income under two additional contexts; the earlier note's "consistently associated" wording is incomplete | Low; documentation precision |
| R3 | The interim-period caution is outside the 6,000-char packet excerpt, so a model would not see it | Medium for model output quality |
| R4 | No fiscal-quarter label exists in the packet; any fiscal label in a draft is unsupported inference | Medium if a draft uses one |

## Limits

- Receipt-to-receipt consistency and Decimal arithmetic only. No independent download, full-hash recomputation, XBRL context decoding, complete-filing review, prior-filing or restatement check, or rights review.
- No model output was assessed.
- No human approval is implied.

# Analyst lab

Test harness for the analyst redesign in `docs/ANALYST-ARCHITECTURE-PROPOSAL.md` (Revision 5). It sits outside `backend/` and reads Kea's private SEC cache read-only. Built November 25, 2026 in the Claude lane.

**Status (November 25):** two pilots have run on five companies. The first had no share prices and every rating came back Hold. The second added prices and a valuation block, and ratings now differ by company. A larger run (one analyst and four roles on all thirty, six seats on five) is in progress. Qwen is not connected: the Alibaba account needs identity verification.

## What the pilots changed

- **Prices added** (`prices.json`, one source, closing prices for November 25). Code now calculates market value, multiples, yields, the growth the price requires and the growth delivered.
- **Richer figures**: debt, share count, stock pay, research spending, receivables, inventory, a derived fourth quarter, trailing twelve months and year-on-year quarterly growth.
- **A rating now has a definition**: expected return against the U.S. market over three years. Hold means "priced about right", not "unsure".
- **Grading is stricter** (0 to 4 with anchors) and there is a blind head-to-head judge (`grade.py --duel A B`), because absolute scores did not separate setups.
- **A checker bug was fixed**: a date that is both a year end and a quarter end was compared with the wrong table.

## What is here

| File | Job |
|---|---|
| `companies.json` | The thirty test companies, the five-company pilot and the ten repeat companies. Fixed before any run. |
| `evidence.py` | Builds one frozen evidence file per company: ten years of figures, ratios calculated by code, amended filings, twelve months of insider trades. |
| `key.py` | Writes the evidence files and the must-find answer key (`answer_key.json`). |
| `roles.py` | The prompts and the three team shapes: one analyst, four roles, six seats. |
| `providers.py` | Model calls for Claude, DeepSeek and Qwen, the cost ledger and the spending cap. |
| `check.py` | Checks every cited figure against the evidence file. |
| `run.py` | Runs a setup over a set of companies. The setups are listed at the top of the file. |
| `grade.py` | Blind rubric grading and the summary table. |

## Running it

```bash
cp .env.example .env
```

Fill in the keys, then:

```bash
.venv/bin/python run.py --setup four-sonnet --set pilot
```

```bash
.venv/bin/python grade.py --setup four-sonnet --grader deepseek-pro
```

Every call is logged to `ledger.jsonl` with its tokens, cost and time. Runs stop when `LAB_BUDGET_USD` is reached.

## Where this differs from the written test plan

- **Prices come from one public web page**, not a licensed feed, and were not cross-checked. Fine for a private test; not for the product.
- **Analysts cannot ask for a calculation.** Graders repeatedly faulted write-ups for not working out normalised earnings or return scenarios. The fix is to let the lead request calculations from code.
- **Stage A (reading) cannot run yet.** The cache holds figures, not filing text. It needs filings fetched from the SEC first.
- **"Small" is relative.** Kea's 244 current companies skew large, so the small group is under about $5B revenue, not small-cap stocks.
- **Red-flag events are a proxy.** The only one detectable today is an amended 10-K or 10-Q, which is not a confirmed restatement.
- **Only cited figures are checked.** Analysts list the figures they rely on and code verifies those. Numbers that appear only in prose are not checked.
- **Evidence is thin.** No estimates, transcripts, news, fund holdings, short interest or footnotes. Every setup sees the same file.
- **Endpoints and model names for DeepSeek and Qwen are untested** until keys exist.

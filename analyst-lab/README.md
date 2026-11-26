# Analyst lab

Test harness for the analyst redesign in `docs/ANALYST-ARCHITECTURE-PROPOSAL.md` (Revision 5). It sits outside `backend/` and reads Kea's private SEC cache read-only. Built November 25, 2026 in the Claude lane.

**Status, November 26:** the design is frozen. It was tuned on thirty companies and then run once on thirty hold-out companies, where it passed all seven conditions fixed in advance. Model spend is $98.61 of a $100 cap, so no further runs are budgeted. Results and reasoning are in `docs/ANALYST-ARCHITECTURE-PROPOSAL.md`.

**Rule from here:** a change to the design needs a failed pass condition, not a hunch. The tuning set is spent and the hold-out set is never tuned on.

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
| `model.py`, `scenarios.py` | The value-driver model and the calculation of returns, ratings and price levels from an analyst's cases. Ported to `backend/analyst/`. |
| `conviction.py` | Labels from rank and conviction by rule. Ported to `backend/analyst/`. |
| `baserates.py` | Base rates from Kea's stored history: how growth and returns carried over between five-year stretches. |
| `companies-holdout.json`, `holdout_score.py` | The hold-out set and its scorer. |
| `track.py`, `track-record/` | Freezes and later scores a set of ratings. |
| `historycheck.py`, `signalcheck.py` and their result files | Figures-only checks of the value model and of plain signals against what stocks did next, on 60 and on 219 companies (`--wide`). No model calls. They did not support a valuation-only ranking; see the proposal. |
| `pullratios.py`, `wider-set.json` | Pulls past valuation ratios for the other stored companies from one public page. |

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

## The researched memo

`documents.py` fetches a company's latest annual report, quarterly report, results release and earnings call once. `reader.py` turns each into notes and keeps only notes whose quote is found word for word. `news.py` runs a capped web search and drops any cited source the search did not return. `memo.py` joins these with the figures into one company file, runs the four roles, and scores the result against the pass conditions in the build plan.

    python documents.py 0001045810 NVDA
    python memo.py          # the three test companies
    python memo.py score

`memos-v1/` holds the first run, which is the configuration that stands. `memos-v2/` holds the rerun after a cost fix that did not help. Stored document text and notes are private and git-ignored. `.env` needs `SEC_USER_AGENT` and `ALPHAVANTAGE_API_KEY`.

## Limits

- **Prices and past multiples come from one public web page**, not a licensed feed, and were not cross-checked. Private test data only.
- **The evidence is thin**: figures, insider trades and prices. No estimates, transcripts, news, filing text, fund holdings or short interest.
- **The lab reads the private SEC cache by absolute path.** Set `KEA_SEC_CACHE` to run it elsewhere.
- **Only cited figures are checked.** Numbers that appear only in prose are not.
- **Qwen was never connected.** DeepSeek V4 Pro was slow and overran its output limit; Haiku used four times Sonnet's output.

# The Kea analyst (v1)

**Status:** current as of December 10, 2026. Source: `backend/analyst/` (served), `analyst-lab/` (test harness), `supabase/functions/kea-chat/` (chat).
**Next version:** [Analyst v2 design](../future/analyst-v2.md).
**History and evidence:** [ANALYST-ARCHITECTURE-PROPOSAL.md](../ANALYST-ARCHITECTURE-PROPOSAL.md) (design and tests), [ANALYST-BUILD-PLAN.md](../ANALYST-BUILD-PLAN.md) (build log and pre-registered tests), [ANALYST-EXTENSIONS.md](../ANALYST-EXTENSIONS.md) (lenses, cross-checks, trace), [ANALYST-DATA-SOURCES.md](../ANALYST-DATA-SOURCES.md).

## In one paragraph

The analyst writes a **memo** and a **call** for a company. Models argue about the business: which three to five variables decide its value, and bear, base and bull cases for growth, return on new investment and how many years its advantage lasts. **Code does every calculation.** It turns the cases into a warranted multiple, an implied annual return and a required return, then a rank label (Strong Buy … Strong Avoid) and a conviction (high, medium or low). Every quote, figure and link is checked, and a memo that fails any check is not published. The published view is the average of two independent runs. Calls are re-priced daily and frozen with a fingerprint so they can be scored later.

## Pipeline

`backend/analyst/pipeline/run.py` (`Pipeline.__call__`, set up by `make_pipeline`):

```mermaid
flowchart TD
  E[1. Evidence file<br/>frozen or built from SEC, repriced] --> D[2. Documents<br/>10-K, 10-Q, results release, call; wider set]
  D --> R[3. Read<br/>Haiku notes, verbatim quotes kept]
  R --> N[4. News fan-out<br/>19 queries, 60 pages, clustered events]
  N --> F[5. Freshness<br/>roll TTM forward from newer release]
  F --> M[6. Driver map<br/>Sonnet: 3-5 drivers]
  M --> H[7. Driver history<br/>Haiku readings, code correlation test]
  H --> DR[8. Research by driver<br/>Sonnet, 5 searches each]
  DR --> B[9. Blind spots<br/>Sonnet as industry specialist]
  B --> RA[10. Roles x2 runs<br/>Lead, Forensic + Skeptic, Chair]
  RA --> C[11. Checks<br/>quotes, figures, sources, structure, drivers]
  C --> P[12. Pool two runs, calculate, label, publish]
```

| Step | Module | What happens |
|---|---|---|
| 1 Evidence | `pipeline/evidence_build.py`, `evidence.py`, `pricing.py` | One file per company: ten years of figures, ratios calculated by code, valuation, base rates, insider trades and the company's risk record. 61 frozen files ship in `pipeline/assets/evidence/`. Any other SEC filer is built on demand from Company Facts and cached 7 days. A company needs three fiscal years of revenue and net income, four consecutive quarters and a price, or the run stops with "Kea needs three years of filed results and a current price". Priced at the latest close |
| 2 Documents | `pipeline/documents.py`, `wide.py` | Core set: 10-K, 10-Q, results release, earnings call (Alpha Vantage). Wider set: prior 10-K, proxy, 8-Ks since the last periodic report, two earlier calls, 180 days of Form 4 totals, two competitors' releases |
| 3 Read | `pipeline/reader.py` | Haiku turns each document into notes `{topic, point, quote}`. A note is kept only if its 8–45-word quote is found word for word. Cached |
| 4 News | `pipeline/fanout.py` (default) or `news.py` (`KEA_ANALYST_NEWS=model`) | 19 templated queries. Pages deduped and capped (4 per site, 60 total), fetched, dated and read by Haiku into claims with verbatim quotes. Claims older than a year dropped. Code clusters claims into events and counts independent publishers; two or more means corroborated. One Haiku call names consensus and competitors by event id. Cached per company per day, so both runs share it |
| 5 Freshness | `latest.py` | If a results release is newer than the stored quarter, Haiku extracts four figures, code verifies them in the quote, and the trailing twelve months roll forward |
| 6–9 Driver steps | `pipeline/driverstep.py`, `drivers.py` | **Driver-first** design: the map names 3–5 value drivers, each with its path to earnings, its reported measure and what the price assumes. Haiku reads each measure from the last 16 releases; code tests whether it moved with revenue growth and margin. A Sonnet call per driver researches its current reading. A blind-spot pass asks what a specialist would check |
| 10 Roles | `pipeline/roles.py`, `memo_prompts.py` | Run twice (a and b) in parallel. **Lead** (Sonnet, high effort) writes three cases, each setting every driver. **Forensic** attacks the numbers; **Skeptic** argues the way the lead is most likely wrong (both Sonnet, medium, in parallel). **Chair** (Sonnet, high) may change the result only by changing a number and saying why |
| 11 Checks | `pipeline/check.py`, `sources.py`, `figures.py`, `drivers.py` | Every declared quote and every quoted passage of six or more words is found in its document. Every cited figure traces to the evidence within 0.5%. Every URL was returned by a search; single-source claims are declared. The structure is complete. Every driver has a sourced reading or is declared unknowable. **Any failure in either run blocks publishing** |
| 12 Publish | `publish.py`, `pooled.py`, `desk.py` | Average the two runs' cases, calculate, rank, set conviction, build the memo, freeze the call |

The shared context prefix (doctrine, rules, company file) is prompt-cached across calls. The doctrine is `pipeline/assets/doctrine.md` (same text as `analyst-lab/doctrine.md`). Its eight rules:

1. Price is expectations.
2. A few drivers decide value.
3. Evidence is worth what it says about a driver.
4. The best indicator differs by business.
5. Use base rates.
6. One quarter is a small sample.
7. Look for what's missing.
8. Avoid the usual traps.

## The calculation

All in code; pure functions with tests (`tests/test_analyst_*.py`).

| Piece | Module | Rule |
|---|---|---|
| Warranted multiple | `value_model.py` | Earnings grow at *g* for *n* advantage years while reinvesting *g / ROI* of earnings (none in the last year), then a steady-state multiple of 1/*r*. Fractional years are interpolated |
| Implied return | `value_model.implied_return` | The discount rate at which the case-weighted warranted multiple equals today's P/E, found by bisection. **This is the basis of the call** |
| Required return | `risk.py` | Market rate (about 6.7%, from a market multiple of 25.4× with 6% growth, 18% ROI and 20 years), plus a premium of up to 4 points for losses, margin volatility, revenue drops, leverage or being a lender. Range roughly 6.2% (AAPL) to 10.3% (RIVN) |
| Holding periods, targets, prices | `ratings.py` | 1/3/5/10-year returns, whether 6–15% targets are cleared, and the prices that offer required ±2 points (buy-below, about-right, avoid-above) |
| Label | `conviction.relative_labels`, `publish.ranking` | Rank of (implied − required) among the published set plus a frozen 60-company baseline: top 10% Strong Buy, next 20% Buy, middle 40% Hold, next 20% Avoid, bottom 10% Strong Avoid |
| Conviction | `conviction.conviction_by_implied_return` + `pooled.with_agreement` | The checks: the gap exceeds the 1.12-point calibration spread; growth is self-funded; the base case alone points the same way; there are no figure problems; the challengers moved the result less than the spread; the two runs agree within the spread. High = all pass; medium = one non-funding check fails; low = otherwise |
| Pooling | `pooled.py` | Average weight, growth, ROI and advantage years by case name across runs, then evaluate. The prose shown is from the run closest to the pooled return |
| Re-pricing | `pricing.reprice_memo` | Once per trading day, re-evaluate published cases at the latest close. The original call stays in `called_*` fields |
| Cross-checks (display only) | `crosscheck.py` | Reverse DCF and owner-earnings yield shown beside the call; they don't change it |

## Published memo

Files: `backend/analyst/published/{AAPL,GOOGL,LRCX,NVDA,RIVN,WING}.json` (packaged, written November 26) plus runs made on the server under `<state>/published/`, which win by ticker. Top-level fields:

- **Identity and price:** `ticker`, `company`, `cik`, `written_on`, `share_price`, `price_date`
- **Call:** `label`, `rank`, `ranked_among`, `conviction`, `conviction_failed_checks`
- **Numbers:** `implied_annual_return`, `required_return`, `buy_below`, `priced_about_right_at`, `avoid_above`, `target_prices[]`, `holding_periods[]`, `earnings_basis`, `earnings_per_share_used`
- **Argument:** `summary`, `thesis`, `business`, `what_the_price_assumes`, `reasons[]`, `risks[]`, `change_conditions[]` (condition, measure, threshold, check-by date, where it will be reported), `cases[]` (bear/base/bull with weight, growth, ROI, advantage years, implied return, revenue/margin/share-count build and arithmetic), `drivers[]` (with history series), `competitors`, `consensus`
- **Provenance:** `sources[]` (document quotes and news claims with corroboration), `documents_read[]`, `single_source_claims`, `checks`
- **Runs:** `runs_averaged`, `runs_agree`, `runs_disagreement`, `single_run_implied_returns`, `implied_gap`
- **Added when served:** `called_*`, `current_price`, `price_source`, `since_call_return`, `label_changed_since_call`, `cross_checks`

Every run also writes a **trace** (`analyst-trace-v1`, `trace.py`) with steps, models, seconds, cost, driver verdicts, each role's output, the calculation and the checks. The app shows it as "How this call was built".

## Strategy lenses

`lenses.py`, route `analyst-lenses`, cached daily. A lens re-ranks the covered set by a fixed rule and never changes a call:

| Lens | Rule | Dec 3 result |
|---|---|---|
| Quality compounders | Computed ROIC > 15% in 5 of 7 years; net debt/EBITDA < 2; revenue up in 4 of 5 years | 10 pass |
| Dividend growers | Unbroken run of dividend raises (≥ 5 years, split-adjusted); payout < 70% of FCF | 10 pass |
| Deep value | Implied − required ≥ 3 points, or price below buy-below | 0 pass |

## Chat

The live chat is the **`kea-chat` Supabase Edge Function** (`index.ts`, `chat.ts`). `backend/analyst/chat.py` is an older copy for the owner server; the two have drifted.

- **Model:** OpenAI Responses API, default `gpt-5.4-2026-03-05`, reasoning effort low. Strict JSON reply `{text, actions[open_memo|run_analysis], suggestions[]}`. No tools, no streaming.
- **Context:** the desk (every call, the user's holdings and watchlist first); a digest of one focused memo (focus taken from the app, or guessed from the message); the user's profile (first name, experience, goals, horizon, risk comfort, up to 25 holdings and 25 watchlist tickers, read server-side); the last 12 messages.
- **Persona and guardrails (prompt):** warm, first person, about 200 words. Only facts from the desk and memo. Explains calls without telling the user what to do with their money. The profile changes tone and order, never the call. Offers `run_analysis` for uncovered companies.
- **Code guardrails:** truncation at 290 words; actions validated against the desk and `CAN_RUN`; per-reply cost bound $0.20; 45 s deadline. Limits in Postgres: 30 a day and 6 a minute per user, $5 a day across all members. Any failure returns an offline, templated desk summary.

## HTTP routes

Defined in `backend/analyst/routes.py` and served by the assistant runtime:

| Route | Method | Purpose |
|---|---|---|
| `/owner/v1/analyst-desk` | GET | All calls, re-priced and re-ranked |
| `/owner/v1/analyst-memo?ticker=` | GET | One memo with cross-checks |
| `/owner/v1/analyst-runs` | GET / POST | Run status; start a run (ticker and CIK) |
| `/owner/v1/analyst-trace?ticker=` | GET | Developer trace |
| `/owner/v1/analyst-news?ticker=` | GET / POST | News scan (reused if under 12 h old) |
| `/owner/v1/analyst-lenses` | GET | Lens results |
| `/owner/v1/analyst-chat` | POST | Owner-server chat |

Members get the same data through Supabase tables written by the [sync job](supabase-and-launch-serving.md#the-sync-job).

## Cost and limits

| Item | Value |
|---|---|
| Cost per published memo (two runs) | $2.75–$4.33 measured (the six packaged memos, and MSFT, JPM, AMZN, META, LLY, COST and TSLA on the server) |
| Time | About 6–10 minutes |
| Concurrency | One run at a time; interrupted runs are marked failed, never retried |
| Gate before a run | Estimated cost (`KEA_ANALYST_ESTIMATE_USD`, $7 default; the server sets $4.50) must fit under `LAB_BUDGET_USD` |
| Budget | $185 cap (Dec 3); the shared ledger `analyst-lab/ledger.jsonl` shows $166.99 spent on Dec 10 |
| Member requests | One analysis a day per user; 25 queued; one active per ticker; skipped if the call is under 7 days old |

The budget check refuses a call only once spending has reached the cap, so parallel calls can overshoot slightly.

## Configuration

| Variable | Meaning |
|---|---|
| `KEA_ANALYST_ENV` | Path to an env file with `ANTHROPIC_API_KEY`, `ALPHAVANTAGE_API_KEY`, optional `EXA_API_KEY` / `PARALLEL_API_KEY`, and `LAB_BUDGET_USD`. On the owner's Mac it points at `analyst-lab/.env` in the `kea-claude` worktree, so don't delete that worktree |
| `KEA_ANALYST_STATE` | Desk state directory (default `<job_db parent>/analyst-desk/`) |
| `KEA_ANALYST_LEDGER` | Cost ledger (default the lab ledger) |
| `KEA_ANALYST_ESTIMATE_USD` | Per-run estimate for the budget gate |
| `KEA_ANALYST_NEWS` | `model` restores the older in-model news search |
| `KEA_ANALYST_DESK`, `KEA_ANALYST_PIPELINE_DATA` | Overrides for packaged data paths |

## The lab

`analyst-lab/` is where designs are tested before they ship ([its README](../../analyst-lab/README.md)). The rules it established, which v2 keeps:

- Every test is written and committed before it runs.
- The hold-out set is never tuned on.
- A design change needs a failed pass condition, not a hunch.
- Every paid run states why it is needed.

The record, in brief:

- Four roles beat one analyst and beat six.
- Models leaned negative when asked to guess multiples, which is why code now derives the multiple.
- Rank labels are stable (rank correlation 0.994 across calibrations) where absolute returns are not.
- The hold-out set passed all seven conditions, with 0 of 801 figures wrong.
- The driver-first memo beat the earlier memo 3 of 3 in blind judging.
- Two-run averaging repeats for companies with earnings but not for Rivian.
- **The history check found no predictive value**: the model's rank against the next three years scored −0.13 on 60 companies and −0.17 on 219. That is no better than a plain cheapness sort.

## Known limitations

1. **No evidence the calls beat the market.** The track record code (`track_record.py`) exists but isn't wired and can't be scored without licensed prices.
2. **Leans cheap.** Rank correlates 0.46–0.64 with a P/E sort, and most calls cluster at Hold/medium.
3. **Loss-makers don't repeat** (Rivian, CrowdStrike). A code-set starting point is specified but not tested.
4. **Thin, personal-use data.** No estimates, licensed transcripts, 13F or short interest. Prices come from IEX or personal-use Alpha Vantage, with no holiday calendar.
5. **Unchecked numbers.** Figures that appear only in prose, and every figure in chat replies, are not checked.
6. **Static ranking baseline.** The 60 baseline companies are figures-only and frozen on November 26.
7. **No event-driven refresh.** `refresh.py` exists but isn't wired. Memos are redone only on request.
8. **Not personal.** The profile changes chat tone only. The linked brokerage never reaches the analyst.
9. **Privacy conflict.** Chat sends the first name and holdings to OpenAI, against the build plan's "nothing personal to a model provider".

[Analyst v2](../future/analyst-v2.md) is the plan to address each of these.

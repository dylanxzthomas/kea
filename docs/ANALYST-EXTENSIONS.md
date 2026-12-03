# Analyst extensions: valuation models, strategy lenses, developer trace

Written December 3, 2026, after the owner asked for (1) development of the primary analysis and its valuations, (2) extensions such as other valuation models and following investment strategies, and (3) a clear view, for the developer, of how each call is reached. Data sources come first and are covered in [ANALYST-DATA-SOURCES.md](ANALYST-DATA-SOURCES.md). Nothing here is built yet unless marked **Built**.

## Where the primary analysis stands

| Piece | State |
|---|---|
| Driver-first memo: doctrine, driver map, driver history test, research by driver, four roles, chair | **Built** in `backend/analyst/pipeline/`; ported from the lab and run live once from the server (MSFT, Dec 3, $3.39, 9 minutes, Hold/medium, runs agree 7.13% vs 6.97%). |
| Value model: warranted multiple from growth, return on new investment and years of advantage; implied return; required return from risk | **Built** in `backend/analyst/value_model.py`, `risk.py`, `ratings.py`. |
| Publishing rule: average of two runs, conviction from fixed checks, rank label among the covered set | **Built** in `pooled.py`, `conviction.py`. Rivian-type companies (no earnings) do not repeat at two runs; a code-set starting margin for loss-makers needs its own test. |
| Checks: every quote in its document, every cited figure in the evidence, every source returned by a search | **Built** in `sources.py`, `figures.py`. |
| Track record: freeze each call with a fingerprint, score against the market later | Code **built** (`track_record.py`); scoring waits on a licensed price feed. |
| Prices | **Gap.** The run uses a privately sourced closing price (MSFT used Nov 25). A licensed daily close is the first data fix (see the sources report). |

## 1. More valuation models, as cross-checks

The multiple model stays the published basis; other models are shown beside it as checks, and a large disagreement lowers conviction rather than changing the call silently.

| Model | What it adds | Inputs we already have | New inputs |
|---|---|---|---|
| Reverse DCF (market-implied growth) | States, in one number, the growth the price needs over 10 years at the required return. Easier to argue with than a multiple. | Free cash flow, share count, required return | None |
| Owner-earnings yield vs required return | Simple floor for mature cash generators (Apple, Costco) | FCF, buybacks, SBC from filings | None |
| Residual income (book value + excess return) | Better fit for banks and insurers, where the multiple model is weak | Book value, ROE history | None |
| Sum of the parts | Conglomerates and segment-mixed companies (Alphabet Cloud vs Search) | Segment revenue and operating income from 10-K | Peer multiples (licensed fundamentals) |
| Scenario Monte Carlo over the three cases | Distribution of implied return instead of a weighted point | Case drivers and weights | None |

**Proposed test (fixed before it runs, owner's rule on paid runs applies):** compute the reverse DCF and owner-earnings yield for the 7 published companies in code (no model calls, $0). Pass if the reverse-DCF growth and the multiple model's base-case growth agree in direction for at least 6 of 7. Report the outliers; they become the "where the models disagree" note on the memo.

### Result, December 3, 2026: pass (6 of 7), with one company not computable

Built in `backend/analyst/crosscheck.py` and served as `cross_checks` on `/owner/v1/analyst-memo`. $0, no model calls. Reproduce with `python3 scripts/crosscheck_published.py <path to MSFT.json>`.

Method: free cash flow is the latest fiscal year's operating cash flow minus capital spending; the reverse DCF finds the constant ten-year growth (then 2.5% forever) that makes its present value equal market value plus net debt, at the memo's required return. Each model is classed cheap, fair or rich (multiple: implied minus required beyond ±0.5 points; cash flow: base-case growth minus needed growth beyond ±2 points). They "agree in direction" unless one says cheap and the other rich.

| Company | Call | Implied − required | Growth the price needs | Base-case growth | Owner-earnings yield | Multiple says | Cash flow says | Agree |
|---|---|---|---|---|---|---|---|---|
| AAPL | Hold | -0.7% | 6.8% | 7.2% | 2.3% | rich | fair | yes |
| GOOGL | Hold | 0.3% | 10.0% | 12.5% | 1.4% | fair | cheap | yes |
| LRCX | Hold | 0.2% | 12.1% | 13.5% | 1.9% | fair | fair | yes |
| NVDA | Strong Buy | 1.9% | 9.4% | 20.0% | 2.5% | cheap | cheap | yes |
| RIVN | Strong Avoid | -4.4% | n/a | 15.5% | -19.1% | rich | n/a | n/a |
| WING | Hold | -0.5% | 11.2% | 10.0% | 2.0% | fair | fair | yes |
| MSFT | Hold | 0.3% | 12.6% | 12.5% | 1.5% | fair | fair | yes |

- **Pass at the threshold:** 6 of 7 agree in direction and none is opposed. Four match exactly (LRCX, NVDA, WING, MSFT); AAPL and GOOGL are one class apart.
- **Rivian is not computable:** free cash flow was negative, so no growth rate fits. That is the same gap the loss-maker test is meant to close.
- **Limits:** one fiscal year of free cash flow; Microsoft's and Nvidia's capital spending swings it a lot (Microsoft's latest year had $116B of capex). Base-case growth is earnings growth over the case's advantage years, not ten years of cash-flow growth, so the comparison is directional only.

## 2. Strategy lenses (following an investment style)

A lens is a fixed, published rule set that re-ranks the covered universe and frames Kea's commentary, without changing the underlying memo. Users pick a lens; Kea says which companies fit it and why, in its own voice.

| Lens | Rule set (code) | Data |
|---|---|---|
| Quality compounder | ROIC above 15% for 5 of 7 years, net debt / EBITDA under 2, revenue growth positive in 4 of 5 | SEC figures (have) |
| Deep value | Implied return at least 3 points above required, price below buy-below | Desk (have) |
| Dividend growth | 10 years of rising dividends, payout under 70% of FCF | Dividends route (have) |
| Momentum + fundamentals | 6-month price strength and improving driver direction | Licensed prices (gap) |
| Following an investor | Positions and changes from that investor's 13F, read through Kea's memos | Free SEC 13F (to add, Tier 1) |

"Tailing" a named investor means showing their disclosed positions (13F is quarterly and 45 days late) next to Kea's own call. It must say so plainly and never imply real-time copying.

## 3. Developer trace: how a call was reached

The app now shows "How I got here" on each memo (thesis, value drivers with their reported history, what the price assumes, how the two runs compared). For the developer, add a Debug-only **Run trace** screen fed by a new route `GET /owner/v1/analyst-trace?ticker=X`:

- Each step's input size, model, tokens, cost and seconds (from the ledger).
- The driver map and the history-test result per driver.
- Each role's output for both runs (lead, forensic checker, opposing analyst, chair), with the chair's changes highlighted.
- The calculation: cases → implied return per case → weighted implied return → rank → conviction checks, each with its numbers.
- Every check: quotes found, figures matched, sources dropped and why.

This is the fastest way to see whether a weak call came from evidence, judgment or arithmetic.

## Order of work

1. Licensed daily close and code fan-out news (sources report, Tier 1). The news fan-out is in progress on `claude/kea-overnight-news`.
2. Run trace route and screen (no model cost).
3. Reverse DCF and owner-earnings cross-checks with the fixed test above ($0).
4. Loss-maker starting point test (three companies, four runs each, about $30 at measured cost).
5. Lenses, starting with the three that need no new data.

## Any-company coverage and prices (built December 3, 2026)

- **Prices.** New analyses and published calls use the latest completed daily close: the server's Alpaca IEX service when it has keys, otherwise Alpha Vantage's `TIME_SERIES_DAILY` with the key in the analyst's env file. Alpha Vantage allows personal, non-commercial use only, and the source text says so ("Alpha Vantage close (personal use)"). One close per ticker per trading day is cached in `analyst-desk/av-closes.json`, at most 20 requests a day; past the cap or on an error the stored close is used. A licensed feed is still needed before anyone else uses Kea (see the sources report).
- **Any SEC filer.** A company outside the 61 frozen evidence files gets its evidence built on demand from the SEC's public companyfacts and submissions APIs (`backend/analyst/pipeline/evidence_build.py`, ported from the lab's builder), cached for 7 days under `analyst-desk/documents/evidence/`. It qualifies with three fiscal years of revenue and net income, four consecutive quarters and a current price; otherwise the run stops with "Kea needs three years of filed results and a current price". The desk now reports `analyze_any_sec_filer: true`; a run needs the ticker and CIK.
- **Checked live, no model calls:** CrowdStrike (CIK 0001535527) and Deere (0000315189) built and passed the evidence check at their Dec 2 Alpha Vantage closes ($239.25 and $645.51). CrowdStrike's trailing EPS is $0.01, so its multiple is meaningless; it is a loss-maker case like Rivian and needs the code-set starting margin still open in the build plan.
- **Costco gap fixed:** a frozen file missing anything the pipeline needs (Costco had no trailing twelve months), or older than the company's latest 10-Q or 10-K, is rebuilt on demand; a complete frozen file is kept if the rebuild fails. The trailing check now accepts 16-week fourth quarters. Costco rebuilt live (free calls): Dec 2 close $1,090.29, trailing twelve months to Aug 30, 2026, P/E 52.5.

## Result: strategy lenses (December 3, 2026)

**Built**, $0 model cost: `backend/analyst/lenses.py`, route `GET /owner/v1/analyst-lenses` (analyst-lenses-v1, cached a day on disk). The lenses read the 61 prepared evidence files plus any evidence built on demand (no new SEC calls), and the desk's published calls at today's re-priced values. Every `figures` value is numeric (fractions for ratios); explanations are in `reason`, in Kea's first person.

Run on the real data (61 companies, desk at stored closes):

| Lens | Pass | Near-miss (failed one rule) | Passing |
|---|---|---|---|
| Quality compounders | 10 | 18 | AAPL, ADSK, CAT, COST, GOOGL, HD, LRCX, META, MSFT, NVDA |
| Deep value | 0 | 1 | none; NVDA is within 5% of its buy-below |
| Dividend growers | 10 | 16 | AAPL, AEP, CAT, HPQ, KLAC, LRCX, MSFT, QCOM, STT, WMT |

Fixes made while checking the output, all kept:
- **Missing debt tags** (Ford, Southern, The Trade Desk file neither standard debt tag) made capital look tiny and returns huge; such years are now unmeasurable, not passes.
- **Stock splits** (Apple 2020, Walmart 2024, Nvidia) read as dividend cuts; per-share dividends are now restated using the year's share-count jump (≥1.8x, rounded).
- **Gaps in dividend history** (Wingstop 2019-2021 untagged) were counted as raises; only the unbroken run of filed years now counts.
- **Dividends paid not tagged** (Microsoft, Walmart, Qualcomm, latest year) is estimated as dividends per share times diluted shares and flagged `payout_estimated: 1`.

Limits: ROIC is computed (after-tax operating income over equity plus debt minus cash), not reported. AEP passes the dividend lens on a capital-spending figure that looks incomplete for a utility ($3.5B), so utility capex tags need checking before that lens is shown to readers. Banks have no meaningful free cash flow and are reported as not checkable on payout.

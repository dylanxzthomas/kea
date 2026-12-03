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

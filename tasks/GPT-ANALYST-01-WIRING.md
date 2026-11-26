# GPT-ANALYST-01: wire the analyst calculation layer into the backend

**Status:** prepared November 26, 2026 by the Claude lane. Not started. A prepared task is not an active run.

## Background

The user put the Claude lane in charge of the analyst redesign and left the choice of who changes `backend/` to it. The Claude lane chose to add only new files and leave every existing backend file to the GPT lane, so two lanes never edit the same file.

Read first: `docs/ANALYST-BUILD-PLAN.md`, then the dated result sections of `docs/ANALYST-ARCHITECTURE-PROPOSAL.md`.

## What exists

On branch `claude/analyst-redesign` ([dylanxzthomas/kea#2](https://github.com/dylanxzthomas/kea/pull/2)):

- `backend/analyst/` — a new package, standard library only, no model calls, network or storage.
  - `value_model.py`: the multiple a set of drivers justifies, the years of advantage a price pays for, and the return over a holding period.
  - `risk.py`: the market's required return and a company's risk premium.
  - `evidence.py`: `annual_ratios`, `valuation` and `multiple_model` turn plain annual rows into everything the analyst argues from.
  - `ratings.py`: `evaluate(scenarios, share_price=..., required_return=..., reported_earnings_per_share=..., revenue_per_share=...)` returns returns for 1, 3, 5 and 10 years, investor-target checks and price levels. Raises `CaseError` with a reason.
  - `conviction.py`: `relative_labels` (the label from rank), `conviction` (high, medium or low from fixed checks), `spearman`, `fragile`.
  - `figures.py`: `check_figures(cited, evidence, tables)`.
- `tests/test_analyst_calculation.py`, `test_analyst_conviction.py`, `test_analyst_evidence.py` — 57 offline tests. The full offline suite (316 tests on `main`) passes with `python3 -m unittest discover -s tests -p 'test_*.py'`.
- `analyst-lab/` — the test harness the design came from. Reference only. `docs/TEAM.md` forbids runtime links to it.

The backend port was checked against the lab on all sixty test companies: required return, earnings multiple, market value and revenue per share match exactly.

**One deliberate difference.** The lab's evidence files still carry two blocks from earlier versions (`growth_the_price_requires` and `scenario_inputs`, which mention a 9% market return). The backend `evidence.py` leaves them out, because the multiple model replaced them. The analysts in the hold-out test saw those blocks, so the first backend run should be scored against the hold-out conditions in the proposal before it is relied on.

## What is needed

1. **Merge** `backend/analyst/` and its tests onto the current backend branch. They touch no existing file.
2. **Evidence rows.** Read annual rows, the latest balance-sheet items, the share count and insider trades from the backend's own stores (`financial_history`, `insider_history`, `market_history`) for any issuer, and pass them to `backend/analyst/evidence.py`. `analyst-lab/evidence.py` shows which SEC concepts feed each field, including the fallbacks for capital spending and share count.
3. **Roles.** Run the four roles in `analyst-lab/roles.py` through the backend's provider layer and budget ledger, as a job that starts when a filing or event arrives. One analysis per company, shared by every user.
4. **Storage.** Store each analysis with its cases, the calculated block, the figure check and a hash of the evidence. Freeze a track-record entry on every run (`analyst-lab/track.py` shows the shape).
5. **Contract.** Add an additive field for the app. A proposed shape is below. The Claude lane will build the views: company analysis, holding-period selector, target-return filter and price levels.
6. **Rank.** The label needs every company rated in the same pass, because it comes from rank. Store the gap (expected minus required return) per company and label the set together.

## Proposed shape of one analysis

From the hold-out record, trimmed. Field names are a proposal, not a contract.

```json
{
 "ticker": "GOOGL",
 "priced_on": "2026-11-25",
 "share_price_usd": 273.1,
 "label": "Buy",
 "rank": 5,
 "ranked_among": 30,
 "conviction": "high",
 "conviction_failed_checks": [],
 "required_return": 0.0678,
 "headline_holding_years": 3,
 "by_holding_years": {
  "1": {
   "expected_annual_return": 0.321,
   "absolute_rating": "Strong Buy"
  },
  "3": {
   "expected_annual_return": 0.1237,
   "absolute_rating": "Buy"
  },
  "5": {
   "expected_annual_return": 0.0986,
   "absolute_rating": "Buy"
  },
  "10": {
   "expected_annual_return": 0.0821,
   "absolute_rating": "Hold"
  }
 },
 "price_levels": {
  "buy_below": 300.46,
  "priced_about_right_at": 317.39,
  "avoid_above": 335.6,
  "share_price_today": 273.1
 },
 "label_under_each_calibration": {
  "10_years": "Buy",
  "15_years": "Buy",
  "20_years": "Buy"
 },
 "earnings_basis": "normal_margin",
 "cases": [
  {
   "name": "bear",
   "weight": 0.3,
   "earnings_growth": 0.06,
   "return_on_new_investment": 0.12,
   "advantage_years": 5.0,
   "years_the_price_pays_for_at_this_growth_and_return": 29.8,
   "annual_return": -0.0691
  },
  {
   "name": "base",
   "weight": 0.55,
   "earnings_growth": 0.13,
   "return_on_new_investment": 0.25,
   "advantage_years": 9.0,
   "years_the_price_pays_for_at_this_growth_and_return": 6.3,
   "annual_return": 0.142
  },
  {
   "name": "bull",
   "weight": 0.15,
   "earnings_growth": 0.18,
   "return_on_new_investment": 0.35,
   "advantage_years": 12.0,
   "years_the_price_pays_for_at_this_growth_and_return": 4.1,
   "annual_return": 0.4423
  }
 ],
 "summary": "Reported trailing earnings per share of 19.16 (14.3 times) are not a fair base. Net income in the last two quarters was far above operating income, which points to large non-operating gains, so I use a normal net margin ...",
 "would_change_view": [
  "Operating margin falls below 28% for two consecutive quarters while capex stays above 20% of revenue, which signals the new spending is not earning its return (move toward Hold or Avoid).",
  "Revenue growth slips back below 15% year on year while capex keeps rising."
 ],
 "evidence_sha256": "ce7dff08c752fc38..."
}
```

## Constraints

- No rating without a price, a required return and stated cases.
- Prices and past multiples in the lab came from one public web page for a private test. The product needs a licensed feed before any of this is shown to a user.
- The words Buy and Avoid, the buy-below prices and the target-return filter need a securities lawyer's view first.
- The label shown to a user is the rank label. The absolute rating moves with the market calibration; store it under 10, 15 and 20 years, as the lab does, and do not show it as the headline.
- The design is frozen. A change needs a failed pass condition from the hold-out test, not a hunch.

## Done means

An analysis for any covered issuer can be produced by a backend job, stored, checked and served through an additive contract field, with the offline suite passing. Record actual execution and tests honestly.

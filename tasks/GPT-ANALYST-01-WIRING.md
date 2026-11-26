# GPT-ANALYST-01: wire the analyst calculation layer into the backend

**Status:** prepared November 26, 2026 by the Claude lane. Not started. A prepared task is not an active run.

## Background

The user put the Claude lane in charge of the analyst redesign and left the choice of who changes `backend/` to it. The Claude lane chose to add only new files and leave every existing backend file to the GPT lane, so two lanes never edit the same file.

Read first: `docs/ANALYST-BUILD-PLAN.md`, then the dated result sections of `docs/ANALYST-ARCHITECTURE-PROPOSAL.md`.

## What exists

On branch `claude/analyst-redesign`:

- `backend/analyst/` — a new package, standard library only, no model calls, network or storage.
  - `value_model.py`: the multiple a set of drivers justifies, the years of advantage a price pays for, and the return over a holding period.
  - `risk.py`: the market's required return and a company's risk premium.
  - `ratings.py`: `evaluate(scenarios, share_price=..., required_return=..., reported_earnings_per_share=..., revenue_per_share=...)` returns the rating, returns for 1, 3, 5 and 10 years, investor-target checks and price levels. Raises `CaseError` with a reason.
  - `figures.py`: `check_figures(cited, evidence, tables)`.
- `tests/test_analyst_calculation.py` — 32 offline tests. The full offline suite (291 tests on `main`) passes with `python3 -m unittest discover -s tests -p 'test_*.py'`.
- `analyst-lab/` — the test harness the design came from. Reference only. `docs/TEAM.md` forbids runtime links to it.

## What is needed

1. **Merge** `backend/analyst/` and its tests onto the current backend branch. They touch no existing file.
2. **Evidence builder.** Port `analyst-lab/evidence.py` and the second pass in `analyst-lab/key.py` to read the backend's own stores (`financial_history`, `insider_history`, `market_history`) for any issuer. The lab reads the private SEC cache directly and covers thirty companies.
3. **Roles.** Run the four roles in `analyst-lab/roles.py` through the backend's provider layer and budget ledger, as a job that starts when a filing or event arrives. One analysis per company, shared by every user.
4. **Storage.** Store each analysis with its cases, the calculated block, the figure check and a hash of the evidence. Freeze a track-record entry on every run (`analyst-lab/track.py` shows the shape).
5. **Contract.** Propose additive fields for the app. The Claude lane will build the views: company analysis, holding-period selector, target-return filter and price levels.

## Constraints

- No rating without a price, a required return and stated cases.
- Prices and past multiples in the lab came from one public web page for a private test. The product needs a licensed feed before any of this is shown to a user.
- The words Buy and Avoid, the buy-below prices and the target-return filter need a securities lawyer's view first.
- The market calibration (20 years of advantage for an average company) decides where the Buy and Avoid lines fall. Store the rating under 10, 15 and 20 years, as the lab does.

## Done means

An analysis for any covered issuer can be produced by a backend job, stored, checked and served through an additive contract field, with the offline suite passing. Record actual execution and tests honestly.

# Overnight work, November 26

Working notes so the work can be resumed mid-way. Delete this file when the work is written up.

**User's instruction:** work until 12 pm. Get the analyst to a point that is effective. Do not let this become the earlier analyst project.

**Limits:** API cap is $100 and about $6 is left. Do not raise it. Do not merge the pull request.

## How the earlier project went wrong, and the guard against each

Read from its own files: `evals/2026-08-05-the-multiple-nobody-chose.md`, `HANDOFF.md` ("Rules this project has learned the hard way"), `evals/portfolio-entries.md`.

| Earlier pitfall | Guard here | Status |
|---|---|---|
| One hidden assumption decided three quarters of the answer | Every deciding input is stated by the analyst and shown. The one remaining convention (market calibration) is shown at 10, 15 and 20 years. | Calibration still moves the labels. Fix tonight: labels from rank. |
| Every control checked internal consistency, none checked whether the answer was right | Forward track record, frozen and scored. Base rates from real history to test the analysts' inputs. A hold-out set. | Record frozen. Base rates and hold-out tonight. |
| Reviewers existed on paper, never ran, and could not change a number | Challengers run on every analysis; the chair changes numbers. Measured: 9 of 30 ratings changed. | Done |
| It mostly declined to make a call (2 in 6) | Always rates. "Cannot rate" only for a named data gap. 30 of 30 rated. | Done |
| Slow and costly, so it could not be tested ($2.24 a run) | $0.34 and three minutes. | Done |
| Growth assumed that reinvestment could not fund | The model charges for it. | Done |
| Stated confidence was uncalibrated | Conviction set by rule, never by prose. No percentages. | Tonight |
| Months spent measuring the measuring tools (judge reliability v3 to v9, 51 conventions, a 2,600-line worklog) while no forecast was scored | No new grading instruments. The design freezes after tonight's listed changes. After that a change needs a failed pass condition, not a hunch. | Rule in force from now |
| Rules amended for one sample; samples overlapping | The thirty tuning companies are now spent. One hold-out set, run once, never tuned on. | Tonight |
| Agreement mistaken for correctness | Two Claude models agreeing is not evidence the rating is right. Say so wherever agreement is reported. | In force |
| Sample not independent (98% one cycle) | Hold-out drawn by a fixed rule across sizes and industries. Report industry concentration. | Tonight |
| Document sprawl (29 docs, 24 improvement files, handovers) | Two documents plus the lab README. No new ones. This file is deleted at the end. | In force |
| "Blocked on Dylan" for technical conventions | The user is asked only about money, licences and legal questions. | In force |

## What "effective" means, fixed before the hold-out run

1. Every rating traces to stated, argued inputs and code-calculated numbers.
2. The label does not depend on a convention nobody can defend: it comes from rank.
3. Conviction is earned by rule and low where the model is fragile.
4. On companies never used for tuning, it still works (pass conditions below).
5. It is recorded so time can show whether it is right.

## Hold-out pass conditions (one run, no tuning afterwards)

One analyst, Claude Sonnet 5.5, thirty new companies, plus a repeat on ten.

| # | Condition | Pass |
|---|---|---|
| 1 | Companies rated | at least 28 of 30 |
| 2 | Wrong figures | none |
| 3 | Untraceable figures | under 2% |
| 4 | Rank order stable across calibration (10 against 20 years, Spearman) | at least 0.90 |
| 5 | Base-case growth above the fastest growth in the company's own record | at most 3 of 30 |
| 6 | Repeat run: rank label within one step | at least 9 of 10 |
| 7 | Fragile cases (growth outrunning returns) given high conviction | none |

A failure is reported as a failure. The hold-out is not rerun after a fix.

## Steps

- [x] 1. Labels from rank, conviction by rule, fragility flag, checker reads calculated figures
- [x] 2. Base rates from Kea's own store (figures only, no AI): how growth and returns persisted
- [x] 3. Hold-out: draw thirty by rule, fetch prices and past multiples, build evidence
- [x] 4. Run the hold-out once and score it against the pass conditions
- [x] 5. Refreeze the track record with rank labels and conviction
- [x] 6. Port conviction and ranking to `backend/analyst/` with tests
- [x] 7. Rewrite the proposal as one clean current-state document (history to an appendix), update the build plan and lab README, commit, push
- [x] 8. Port the evidence shaping (ratios, valuation, multiple-model tables) to `backend/analyst/` as pure functions with tests
- [x] 9. Write a proposed app contract fixture for one analysis into the GPT wiring task
- [x] 9b. Figures-only history check of the value model (no AI, no spend), specified below before it is run
- [ ] 9c. Signal check on the same sixty companies (no AI, no spend), specified below before it is run
- [ ] 10. Final summary for the user; delete this file

When steps 7 to 10 are done, stop. Do not invent further work: more tuning without a failed pass condition is the earlier project's pitfall. API spend is $98.61 of $100, so no more model runs.

## History check, specified before it is run

Question: with mechanical inputs and no AI, does the value model's ranking at a past date relate to what the stocks did next, and does it do better than a plain cheapness sort?

- Companies: all sixty test companies with usable data. Start date T: the fiscal year end three years before the latest one.
- Market value at a date: the price-to-sales ratio from the public ratios page times that year's revenue. Realized result: change in market value from T to the latest fiscal year end. This ignores buybacks, dilution and dividends.
- Mechanical inputs, using only figures up to T: growth = half the trailing three-year revenue growth plus 2 points, limited to 0 to 25%; return on new investment = median return on equity of the three years to T, limited to 8 to 50%, or 12% if unavailable; advantage = 10 years for every company; earnings = net income at T if positive, otherwise revenue times the larger of the three-year median net margin and 5%; required return = 6.72% plus the risk premium from the record up to T.
- Score: rank correlation between the model's ranking at T and the realized change; the same for a plain earnings-yield sort; average realized change of the model's top third against its bottom third.
- Run once. Whatever it shows is reported. It is one three-year window on sixty surviving companies starting near a market low, so it cannot prove the model works; it can show whether the mechanical core is worse than a trivial screen.

## Signal check, specified before it is run

The history check found the value ranking did not relate to outcomes in the last three years. Question: on the same data, which plain, well-known signals did relate to the following year's change in market value? This is to learn what a rating might be missing, not to tune anything.

- Companies: the sixty test companies. Four one-year windows, each from one fiscal year end to the next, using the five fiscal years of price-to-sales ratios on hand. Market value = price-to-sales times revenue.
- Signals, each measured at the start of a window from figures known then: (1) earnings yield, (2) sales yield (1 over price-to-sales), (3) return on equity, (4) operating margin, (5) revenue growth, (6) momentum (the prior year's change in market value; three windows only), (7) change in operating margin, (8) the value model's mechanical gap as in the history check.
- Score: rank correlation between each signal and the next year's change, per window; the average; and how many windows had a positive sign.
- Run once and reported as it comes out. Sixty survivors over four adjacent years is far too little to rely on; a signal that looks good here is a lead to test properly with real price data, nothing more.

## Progress log

(Entries are in order. Clock times were removed because they were estimates; the work to this point took about twenty minutes from 02:00.)

- Plan written. Design freeze rule in force.
- Steps 1 to 3 done. Hold-out drawn by rule (companies-holdout.json), prices and multiples fetched, evidence built. Share-count fallback added before the run because two hold-out companies had no diluted count. Next: step 4, run `single-sonnet` on the hold-out once with `--companies companies-holdout.json`, plus `--repeats 2` on its repeat set, then score against the pass conditions.
- Hold-out run once: all seven pass conditions passed (30 of 30 rated, 0 wrong and 0 untraceable of 801 figures, rank stability 0.994, repeat within one step 10 of 10). Records frozen: `2026-11-25-holdout` and `2026-11-25-r3`. Conviction and labels ported to backend with 13 tests. Two weaknesses seen and NOT tuned: conviction is high for 26 of 30 on the single-analyst hold-out (too lenient to discriminate); rank correlates 0.64 with a plain cheapness sort.
- Step 7 done: proposal restructured (current design first, history in an appendix), build plan and lab README updated.
- Steps 8 and 9 done: `backend/analyst/evidence.py` with 12 tests, parity with the lab checked on all sixty companies (no differences); proposed analysis shape added to the GPT wiring task. Remaining: step 10, final summary and delete this file.
- History check run once after its specification was committed. Result: model rank against outcomes -0.13, cheapness sort -0.12, model against cheapness 0.89; bottom third outperformed top third. Reported as it came out; nothing was tuned in response. Written into the proposal and build plan.

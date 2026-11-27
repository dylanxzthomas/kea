# Kea analyst: build plan

**Status:** rewritten November 26, 2026 in the Claude lane, which the user has put in charge of the analyst redesign. It replaces the earlier plan in this file. The calculation layer is in `backend/analyst/` with tests; no existing backend file has been changed. Test evidence is in `docs/ANALYST-ARCHITECTURE-PROPOSAL.md`. The three-memo test has been run; its result and measured costs are under "Test result". This is not legal advice.

## What changed and why

The analyst tested so far worked from a fixed file of financial figures, with no access to filings text, earnings calls or news. History checks on 219 companies showed that a rating built that way ranks companies much as a plain cheapness sort does (0.87) and did not track what happened next (-0.17 over three years).

A buy-side analyst's product is a recommendation with a thesis, sourced evidence, catalysts and stated conditions for changing the call. The valuation machinery stays. What gets built now is the research that stands behind the call.

A trial memo on Nvidia, written by hand from the web on November 26, found every one of its reasons and risks outside the stored figures. It also showed the gaps this plan closes: primary documents were not read, claims rested on news coverage, and the cases had no build behind them.

## What is being built

One research memo per company, shared by every user, refreshed when something changes.

**The memo, top screen:**

- The call, conviction, holding period and buy-below price.
- What today's price assumes.
- Up to three reasons the analyst disagrees with the price.
- What could make the call wrong.
- At least three dated, checkable conditions that would change the call.

**One tap down:** the three cases, each with a short revenue and margin build; competitors; where the memo differs from consensus, or a statement that it does not; every claim linked to its source.

**The bar a memo must clear:**

1. The latest annual report, quarterly report, results release and earnings call are read in full.
2. Every quoted passage appears word for word in the stored document. Code checks this.
3. Every figure traces to the evidence file. Code checks this, as now.
4. Every claim that is not from a company document has two independent sources, or is labelled single-source. Code checks the citation structure.
5. Each case shows the revenue and margin build its growth number comes from.
6. The rating is calculated by code from the cases, as now.

## The pipeline

| Stage | What happens | Who does it | When |
|---|---|---|---|
| 1. Fetch | New filings, results releases and call transcripts are stored by their filing number | Code | When the SEC feed shows a new document |
| 2. Read | Each document is read once, section by section, into notes with word-for-word quotes and their location | Claude Haiku 5.5 | Once per document, never again |
| 3. Verify | Every quote in the notes is matched against the stored document; unmatched quotes are dropped | Code | Every read |
| 4. News | A capped web search for what is new since the last memo, each item with its source | Claude Sonnet 5.5, at most five searches | Each refresh |
| 5. Company file | Notes, figures, ratios, valuation, estimates, insider trades and news are assembled into one file | Code | Each refresh |
| 6. Memo | Lead analyst, forensic checker, opposing analyst and chair work from the company file | Claude Sonnet 5.5 | Each refresh |
| 7. Calculate and check | Rating, returns, price levels, figure check, citation check, memo structure check | Code | Each refresh |
| 8. Record | The memo is frozen with its price and evidence hash, then scored against the market later | Code | Each refresh |

**What triggers a refresh.** A new annual or quarterly report, a results release, or a share price that has moved more than 10% since the last memo. Nothing runs on a clock, and there is no daily search.

**When only the price moves.** Code recalculates the rating and returns from the stored cases. No model is called.

## How the cost is kept down

| Lever | Effect |
|---|---|
| One memo per company, shared by all users | Cost grows with companies covered, not with users. The per-user target return is arithmetic. |
| Each document is read once and the notes kept | A quarterly report is paid for once, not on every refresh and not by each of the four roles. |
| The cheapest model does the reading | Reading is the largest share of the tokens. Haiku 5.5 is $0.10 per million input tokens against $2.00 for Sonnet 5.5. |
| Documents are split by section | Keeps each read under 100,000 tokens, above which Haiku's price is five times higher. |
| The four roles share one cached company file | The first role pays 1.25 times the input price to store it; the next three read it at 5% of the input price. |
| Scheduled refreshes go through the batch service | Half price on every token, and it stacks with caching. The four roles run as three batch rounds. |
| Refresh on events, not on a schedule | Most companies need four refreshes a year plus the occasional price move. |
| Searches are capped at five per refresh | Search is $10 per 1,000 searches plus the tokens of the results. Daily searching across 220 companies would cost more than all the memos. |
| No top-tier model | Opus 5.5 costs twice Sonnet 5.5. Earlier tests found two Claude models within one rating step on 29 of 30 companies. |
| DeepSeek and Qwen are dropped | Haiku 5.5 is cheaper than DeepSeek's small model, and DeepSeek was slow with peak-hour pricing. Qwen was never connected. |

**Estimated cost of one full refresh, before the test** (the measured figures are under "Test result" and are higher), at list prices as of November 2026. Document sizes are estimates: about 80,000 tokens for a quarterly report, 150,000 for an annual report, 15,000 for a call transcript, 7,000 for a results release.

| Stage | Live | Batched |
|---|---|---|
| Reading a quarter's documents (Haiku) | $0.01 | under $0.01 |
| News (Sonnet, five searches) | $0.15 | $0.15 (runs live) |
| Four-role memo (Sonnet, cached company file) | $0.37 | $0.19 |
| **Total** | **about $0.53** | **about $0.35** |

The same work done naively, with each of four Sonnet roles reading the raw documents and no caching, would be about $1.40.

If Haiku's reading proves too inaccurate, Sonnet reads instead: about $0.26 live or $0.13 batched per quarter's documents, which takes a refresh to about $0.50 batched.

**At scale**, at the measured batched cost of about $0.55 a refresh and six refreshes per company a year:

| Companies covered | A year | A month |
|---|---|---|
| 220 (held today) | about $730 | about $60 |
| 1,000 | about $3,300 | about $275 |
| 6,000 | about $19,800 | about $1,650 |

First-time setup for a new company reads one annual report and four quarters, about $0.07 on Haiku.

## The test: three memos, run once

**Companies, fixed now:** Nvidia (heavily covered), Wingstop (mid-size, little coverage), Rivian (loss-making).

**Pass conditions, fixed now:**

1. Every quote in all three memos is found word for word in its stored document.
2. No figure is wrong or untraceable.
3. Every claim not from a company document has two independent sources or is labelled single-source.
4. Each memo has every part listed under "The memo", including three dated change conditions and a build under each case.
5. Measured cost is $0.75 or less per company, live.
6. The user reads the three memos and says whether they would act on them.

**Stop rule.** If conditions 1 to 5 pass and the user approves, the design is wired into the product. If a condition fails, that one thing is fixed once and the same three companies are rerun. No new kinds of test are added, and the design is not tuned on these three beyond that single fix.

**Test budget:** about $10, covering the three memos, a Haiku-against-Sonnet reading comparison on the same documents, and reruns. $98.61 of the $100 cap is spent.

## Test result, November 26, 2026

The three memos were run once, then rerun once after the single permitted fix. Memos are in `analyst-lab/memos-v1/`.

| Condition | First run | After the cost fix |
|---|---|---|
| 1. Every quote found word for word | Pass, 3 of 3 | Pass, 3 of 3 |
| 2. No figure wrong or untraceable | Pass: 88 figures, none wrong | Pass: 53 figures, none wrong |
| 3. Sources: every id real, single-source claims declared | Pass, 3 of 3 | Pass, 3 of 3 |
| 4. Every part of the memo present | Pass, 3 of 3 | Fail on Wingstop (four reasons given, three allowed) |
| 5. Cost of $0.75 or less, live | **Fail: $0.90, $0.77, $0.99** | **Fail on two: $0.83, $0.67, $0.81** |
| 6. The user would act on them | Yes: approved for wiring on November 26 | |

- **Ratings repeated.** Both runs gave Nvidia Strong Buy with high conviction, Wingstop Avoid with medium, Rivian Strong Avoid with low.
- **The cheapest model reads accurately.** Haiku produced 31 to 115 notes per document and code dropped at most 3 per document for a quote it could not find. Reading cost 3 to 5 cents a company.
- **The cost estimate was wrong.** It assumed a 25,000-token company file and 6,000 tokens of output per role. Measured: a 46,000 to 60,000-token file, and 13,000 to 30,000 tokens written by the lead and the chair each.
- **The cost fix did not work and is not adopted.** Moving news to the cheapest model cut that step from 20 cents to 6, but its reply was cut off on Wingstop and all of that company's news was lost, and it corroborated far fewer items on Nvidia (6 of 22 against 16 of 29). Trimming the chair's reply saved nothing.
- **Wiring has started.** The quote, source and memo checks are in `backend/analyst/sources.py` with tests, and `tasks/GPT-ANALYST-01-WIRING.md` carries the pipeline to the GPT lane. The app views are next in the Claude lane.
- **Under the stop rule nothing further is tuned.** The first-run configuration stands: Haiku reads, Sonnet gathers news and writes.

**Measured cost of the configuration that stands:** $0.77 to $0.99 a refresh live. With batch pricing on reading and the four roles, about $0.48 to $0.60.

## Stale earnings fix, November 26, 2026

In the test, Nvidia's rating started from earnings a quarter old, because its newest results were in a release but not yet in the structured figures. The harness now extracts the new quarter's revenue, net income, diluted earnings per share and diluted shares from the release. Code keeps a figure only if it appears in its quote, the quote appears in the release, and earnings per share times shares matches net income; it then rolls the trailing twelve months forward. If any check fails, the figures stay as they were and the memo says they are behind. The rules are in `backend/analyst/latest.py` with tests.

Conditions fixed before one Nvidia rerun (`analyst-lab/memos-v3/`), same documents and news as the first run:

| Condition | Result |
|---|---|
| Every extracted figure verified | Pass: four of four |
| Rolled-forward trailing earnings per share within 1% of the published $9.31 | Pass: $9.31 |
| The four memo checks still pass | Pass |
| The rating starts from the rolled-forward figures | Pass |

| | First run, stale base | Rerun, current base |
|---|---|---|
| Rating and conviction | Strong Buy, high | Strong Buy, high |
| Earnings the cases start from | $6.61 a share | $7.93 a share |
| Expected return a year, three years | 22.0% | 14.3% |
| Buy below | $206.36 | $170.34 |

The label held, but the stale base had overstated the expected return by about eight points and the buy-below price by $36. Balance sheet items, annual ratios and cash flow still wait for the filed quarterly report. The rerun's roles cost $0.67; its news was reused from the first run.

## Rating sensitivity, November 26, 2026

The rating compared a three-year expected return with the required return. The required return entered twice: as the hurdle, and inside the value the stock was assumed to reach within three years. `analyst-lab/sensitivity.py` measured this on the 63 ratings already stored, with its conditions committed first and no model called.

| | Current method | Implied return |
|---|---|---|
| Ratings that move two or more steps when the required return is one point lower against one point higher | 37 of 63 | 0 of 63 |
| Ratings that move one step | 9 | 27 |

- **Condition A, an implied return found for all 63:** pass.
- **Condition B, the two methods rank companies alike (0.90 or more):** pass, 0.97.

**The implied return** is the yearly return today's price offers if the cases hold: the rate at which the weighted value of the cases equals the price, like a bond's yield. No required return goes into it, so the gap to any reader's required return moves point for point. Per the rule fixed beforehand it is now the basis of the rating. `ratings.evaluate` returns it with the price that would offer each target return.

**Found along the way, not a pre-set condition:** on the old fixed thresholds the implied return labels 52 of 63 companies Hold, because long-run returns sit much closer together than three-year convergence returns do. The median implied return is 7.4%, about the market's required return. So the fixed-threshold word is not shown as the headline. The word comes from rank across all covered companies, as the design already said; rank labels are the same under both methods for 50 of 60 distinct companies and one step apart for the other 10.

| Test memo | Old headline | Implied return | Required | Priced to offer the required return at | Rank label |
|---|---|---|---|---|---|
| Nvidia, $149.30 | Strong Buy, +14% a year | 9.1% | 7.3% | $196 | Strong Buy |
| Wingstop, $148.82 | Avoid, +4% a year | 6.7% | 6.8% | $146 | Hold |
| Rivian, $11.71 | Strong Avoid, -14% a year | 7.5% | 10.3% | $6.74 | Strong Avoid |

The holding-period returns stay as a secondary view, labelled as assuming the price reaches the cases' value within the period. The memo screen and the contract examples in `analyst-lab/memos-v1/contract/` now lead with the rank label and the implied return.

## Conviction on the implied return, November 26, 2026

The old conviction rule asked whether a fixed-threshold label held under three market calibrations. The label a reader sees now comes from rank, which a calibration cannot move, so that check tested something no reader sees. The new rule (`conviction_by_implied_return`) uses the spread between those calibrations, 1.12 points, as its one yardstick:

- the implied return sits further than the spread from the required return;
- the base case alone falls on the same side;
- the challengers moved the implied return by no more than the spread;
- growth is funded by the business's own returns, and every figure traced, as before.

Measured on the stored ratings with no model called. The change was adopted either way; what was fixed beforehand is that a level more than 80% of a set receives would be recorded as a weakness.

| Set | Old rule | New rule |
|---|---|---|
| 30 tuning companies, four roles | 16 high, 6 medium, 8 low | 4 high, 14 medium, 12 low |
| 30 hold-out companies, one analyst | 26 high, 4 medium | 14 high, 13 medium, 3 low |
| Nvidia, Wingstop, Rivian memos | high, medium, low | high, medium, low |

No level takes more than 47% of a set. The old rule's weakness, 26 of 30 hold-out companies on high, is gone. The commonest reason for a lower level is that the implied return sits within the calibration spread of the required return: 19 of the tuning set and 16 of the hold-out set.

## Refresh decisions and the track record, November 26, 2026

Two pieces of plain code that the pipeline needs around every memo. Neither calls a model.

- **When to redo a memo** (`backend/analyst/refresh.py`). A new annual or quarterly report, a results release, or a date the memo itself said to check something by means research. A share price more than 10% from the price the memo was written at means arithmetic only. Otherwise nothing. Tried on the three memos: unchanged today; a 12% fall asks for a recalculation; by March 10, 2027 each asks for research because its first condition has come due (Nvidia and Wingstop March 5, Rivian March 1).
- **What to tell the reader.** Only a change in the word or the conviction is news. A price that moves without changing either is not.
- **Scoring the calls** (`backend/analyst/track_record.py`). Each memo's call is frozen with a fingerprint the day it is written, so it cannot be reworded later. Scoring sets each company's return, with dividends, against the market's, and reports every label and conviction level whether it did well or badly. A group under 20 calls is marked too few to judge.

The scoring code is ready; the result is not. It needs later prices and the passage of time.

## Wider evidence test, November 26, 2026

Written and committed before the run. The user asked whether four documents and five searches are enough to stand behind a published call, and said quality comes before cost.

**What changes.** Nothing in the roles, the calculation or the checks. Only what goes into the company file:

| Added | Why | Source |
|---|---|---|
| Last year's annual report | What management said a year ago, and which risks are new | SEC |
| Proxy statement | Pay, insider ownership, governance, related-party dealings | SEC |
| Other 8-Ks since the last quarterly or annual report | Debt, deals, departures and other events between reports | SEC |
| The two earlier earnings calls | Whether management did what it said it would | Alpha Vantage |
| Insider buying and selling over 180 days, totalled by code | Whether insiders are buying or selling with their own money | SEC Form 4 |
| Latest results release of up to two U.S.-listed competitors | Competitors in their own words, not through news | SEC |
| Fifteen searches in three groups of five, each with its own topics | Coverage that does not depend on luck | Web search |

The three search groups are: results, market reaction and analyst expectations; competitors, customers and demand; and management, legal, regulatory and financing.

**Companies.** The same three: Nvidia, Wingstop, Rivian. Run once into `analyst-lab/memos-v4/` under the setup name `memo-wide`.

**Conditions.**

1. Quotes, figures, sources and structure pass on all three memos, as they did before.
2. News covers every one of the six topics for each company, with at least one item each.
3. Where a competitor filing was fetched, the memo's competitor section cites it.
4. At least two of the three memos cite a newly added document in a reason, a risk or a change condition.

**Reported, not pass or fail:** the share of news items that are corroborated, before and after; the number of single-source claims each memo relies on, before and after; the implied return and rank label before and after, with the evidence behind any move larger than the 1.12-point calibration spread; and the cost per company. There is no cost condition this time.

**Decision.** The wider set is adopted if all four conditions pass. If one fails, one fix and one rerun, then the result stands either way. No new kinds of test.

### Result

Run once on November 26, 2026. All four conditions pass, so the wider set is adopted. Results are in `analyst-lab/wide-result.json` and the memos in `analyst-lab/memos-v4/`.

| | Nvidia | Wingstop | Rivian |
|---|---|---|---|
| Documents read (before: 4) | 11 | 9 | 11 |
| Verified notes in the file | 411 | 349 | 495 |
| News items, before to after | 29 to 58 | 16 to 50 | 20 to 49 |
| Corroborated items, before to after | 16 to 31 | 8 to 23 | 11 to 27 |
| Single-source claims relied on, before to after | 3 to 2 | 1 to 2 | 3 to 2 |
| Implied return, before to after | 9.1% to 9.3% | 6.7% to 6.7% | 7.5% to 5.8% |
| Rank label and conviction | Strong Buy, high (unchanged) | Hold, medium (unchanged) | Strong Avoid, low (unchanged) |
| Cost, before to after | $0.90 to $1.40 | $0.77 to $1.60 | $0.99 to $1.50 |

1. **Checks: pass**, after one fix to the checker. Wingstop's chair quoted two numbers that code had calculated from the lead's cases (a 4.42% return and a $147.31 price). They were right, but the checker only knew the chair's own calculation. It now also traces figures to the lead's calculation. No model was called again.
2. **Topics: pass.** Every company has at least three items on each of the six topics.
3. **Competitors: pass.** Every competitor filing fetched is cited in the competitor section: AMD and Broadcom for Nvidia, Restaurant Brands (Popeyes) for Wingstop, Tesla and Lucid for Rivian.
4. **New documents in the argument: pass, three of three.**

**What the added documents did.** The earlier calls and competitor filings were used most; they let the memos judge management's record and describe competitors from the competitors' own numbers. Nvidia's 8-Ks put its chief executive's resignation on November 11 and reinstatement on November 22 on a primary source, where it had rested on news. All three memos report insider selling with no insider buying. Last year's annual report was not cited by any memo, and the proxy statement by only one. They cost about a cent each to read and stay in, but they are not yet earning their place.

**What did not improve.** The share of news items that are corroborated stayed near half (53%, 46%, 55%). Three times the searching found more items, not better-sourced ones.

**Rivian's move.** Its implied return fell 1.6 points, more than the 1.12-point spread. The bear case went from earnings growing 8% a year to shrinking 5%, citing share count rising toward 2.5 billion, and the base case's return on new investment went from 15% to 12%, citing heavy plant spending. One run cannot separate new evidence from run-to-run variation, so this is recorded, not explained. The label did not change.

**Cost.** About $1.40 to $1.60 a company at list prices, roughly double. News is 60 cents of it, the roles 75 to 95 cents, and all the reading 4 cents.

## The professional bar, November 26, 2026

The user's standard: would this be acceptable work from an analyst at a major fund with significant capital at stake, and then better. Measured against that, the harness is a well-sourced briefing, not yet work a portfolio manager would act on. This section is the target; each item is closed by a test with conditions fixed beforehand.

| Gap against a top analyst | What closes it | Needs buying |
|---|---|---|
| The same evidence can give a different call on a second run | Repeatability measured; if it fails, publish only the average of several runs | No |
| Management's record is judged from two calls | A scorecard of every guidance figure against what was later reported, checked by code, over three years of results releases | No |
| "Differs from consensus" is prose | Code states the gap between the memo's value and analysts' average target, and between the implied and required return | No |
| One valuation method | A second valuation from peers' multiples, with disagreement flagged | No |
| Two years of history | Five years of annual reports and eight calls | No |
| Three cases instead of a model | Segment and quarterly forecasts set against consensus estimates line by line | Estimates feed |
| Public documents only | Paid alternative data: card spending, web traffic, hiring, shipping | Yes |
| No record | The frozen track record, scored monthly | Time and a price feed |

### Test: scorecard, stated difference and repeatability (superseded, never run)

Written and committed before the run. Replaced by the driver-first design below. Setup name `memo-pro`, memos in `analyst-lab/memos-v5/`, each company written twice (`a` and `b`) from the same stored evidence.

**What changes.** The figures gain two blocks calculated by code: `management_scorecard` (guidance against outcome, and guidance raised or cut, from the last twelve results releases) and, after the cases are stated, `stated_difference` (the memo's value a year out against analysts' average price target, and the implied return against the required return). Reading, news and documents are reused from the wider-evidence run.

**Conditions.**

1. The scorecard holds at least eight guidance figures matched to a reported outcome for at least two of the three companies. Every figure in it is found in its quote and every quote in its release.
2. All three companies' memos use the scorecard in their argument.
3. Quotes, figures, sources and structure pass on all six memos.
4. Repeatability: for each company the two runs' implied returns differ by less than the 1.12-point calibration spread, with the same rank label and the same conviction.

**Decision.** Conditions 1 to 3 decide whether the scorecard is adopted. Condition 4 is reported either way: if it fails for any company, the publishing rule becomes the average of several runs, which is then the next piece of work. One fix and one rerun at most.

## The driver-first analyst, November 26, 2026

Written and committed before the build is run. This supersedes the scorecard test above, which was specified but never run; its parts are folded in here.

**Why.** The user's point: evidence is only worth gathering to the extent it helps an investment decision, what helps differs by company, and the analyst must have the judgement to work out which is which. The pipeline so far gives every company the same documents, the same searches and the same template, and judgement enters only at the end. Nearly tripling that fixed evidence changed no call. The gap is in the thinking, not the inputs.

**Where Kea stands.** The most rigorous analyst there is on public information, for every company, with every claim checkable and its record published. It does not claim private information. Paid data is limited to a licensed price, fundamentals and estimates feed, and earnings call transcripts. Alternative data is used only where a company's own drivers call for it and it is public.

### The design

| Step | What happens | Who does it |
|---|---|---|
| 1. Doctrine | A written statement of how the analyst reasons: prices move on changes in expectations; what one quarter can and cannot show; what matters by kind of business; base rates; the usual traps | Written once, in `analyst-lab/doctrine.md`, given to every role |
| 2. Driver map | From the figures and the documents already read, name the three to five variables that determine this company's value, how each reaches earnings, the reported number that measures each, and what today's price assumes about it | Analyst (Sonnet), once per company |
| 3. History test | For each driver's measure, pull its reported value from the last twelve results releases, each with a quote that code verifies. Code then reports whether moves in the driver went with moves in revenue growth and margin in the same and the next quarter | Reader (Haiku) extracts; code verifies and calculates |
| 4. Research by driver | For each driver, find its best current reading and where it is heading, from whatever source fits that business: a filing line, a competitor's number, a public record, public alternative data. Five searches per driver; the source rule applies as before | Analyst (Sonnet) with search |
| 5. Blind spots | One pass asking what a specialist in this industry would check that is missing, and what has killed similar companies. It may add a driver or a risk, with sources | Analyst (Sonnet) with search |
| 6. Cases from drivers | Each of the three cases states a setting for every driver. Each change condition names the driver it watches | Lead, forensic, skeptic, chair, as before |
| 7. Calculation and checks | Unchanged, plus: every driver has a sourced current reading or is declared unknowable; every case sets every driver; every change condition names a driver | Code |

The general news sweep, the wider document set, the calculation, conviction, refresh rules and track record all stay.

**A limit stated now.** Twelve quarters is a small sample. The history test can show that a driver is consistent with the record or that it is not; it cannot prove a driver. Testing drivers against the share price needs years of daily prices, which waits for the licensed feed.

### The test

**Companies.** Six: Nvidia, Wingstop, Rivian, Alphabet, Apple and Lam Research. Lam Research is new to the harness; its figures were built from the same SEC cache and a privately sourced close of $185.01 on November 25, 2026. Setup `memo-drivers`, memos in `analyst-lab/memos-v5/`. Each company's four roles are run twice (`a` and `b`) from the same driver map and evidence.

**Conditions.**

1. Quotes, figures, sources and structure, including the three new driver checks, pass on all twelve memos.
2. For at least four of the six companies, at least two drivers have a verified series of eight or more quarters, and the code's history result is reported for each.
3. Every driver in every memo has a sourced current reading, or is declared unknowable with a reason.
4. Repeatability: for each company the two runs' implied returns differ by less than the 1.12-point calibration spread, with the same conviction.
5. A blind judge on a different model family, shown the earlier memo and the new one for Nvidia, Wingstop and Rivian in random order, prefers the new one as better supporting its call for at least two of the three.

**Reported, not pass or fail:** how many drivers the history test found consistent with the record; how many research sources per company were not in the general sweep; where the blind-spot pass added something; whether any call changed and why; cost per company.

**Decision.** Adopted if conditions 1, 2, 3 and 5 pass. Condition 4 is reported either way: if it fails for any company, the publishing rule becomes the average of several runs. One fix and one rerun at most.

**Budget.** Estimated at $20 to $25 of the $41 left. If spend reaches $145, the run stops and reports what it has.

### Result

Run on November 26, 2026. Scores are in `analyst-lab/pro-result.json`, the judge's verdicts in `analyst-lab/pro-judge.json`, and the memos in `analyst-lab/memos-v5/`.

| Condition | Result |
|---|---|
| 1. Checks on all twelve memos | Pass |
| 2. Two drivers with eight or more verified quarters, for four of six | Pass, six of six |
| 3. Every driver has a sourced reading or is declared unknowable | Pass |
| 4. Repeatability | **Fail on Rivian and Alphabet** |
| 5. Blind judge prefers the new memo | Pass, three of three, in both orders |

Conditions 1, 2, 3 and 5 pass, so the driver-first design is adopted. Condition 4 fails, so the publishing rule becomes the average of several runs, as decided beforehand.

- **One fix was used, on the history test.** The Wingstop pilot showed same-store sales as not moving with results. The test took changes across missing quarters and missed readings labelled by the measure's name. It was corrected and all six were rerun.
- **Rivian.** The two runs imply 4.96% and 6.78%, 1.82 points apart, with conviction low and high. Rivian has never earned a profit, so each run chooses its own normal margin (5% and 8%) and builds cases on it. One run's base case has growth of 18% on a 10% return on new investment, which fails the funding check; the other's has 13% on 15%, which passes.
- **Alphabet.** The implied returns are 7.07% and 7.05% against a required 6.78%. In one run the base case alone implies 6.65%, just under the required return, so the direction check fails and conviction is low instead of medium.
- **Fixed-threshold words also moved** for Nvidia (Strong Buy and Buy) and Apple (Strong Avoid and Avoid), inside the spread. Those words are not the headline; the label comes from rank.
- **No earnings calls for Alphabet, Apple and Lam Research.** The free transcript source reached its 25 requests a day.
- **Cost:** $2.38 to $3.21 a memo. Lab spend after the run and the judge: $130.24.

### The averaging rule and its test

Written and committed before the second pair of runs.

**The rule** (`backend/analyst/pooled.py`). The four roles are run more than once from the same driver map and evidence. The published cases are the average of the runs' case inputs, name by name: weight, earnings growth, return on new investment and advantage years. The starting earnings a share are averaged too. The implied return and the conviction checks are then calculated from those averaged cases exactly as for one run. One conviction check is added: the separate runs' implied returns must sit within the 1.12-point calibration spread of each other. The memo text shown is one of the runs; choosing which is not part of this test.

**The test.** Each of the six companies gets two more runs, `c` and `d`, from the same driver map and evidence as `a` and `b`. The published view from `a` and `b` is compared with the published view from `c` and `d`. Two runs per published view is what the remaining budget allows.

**Condition.** For each of the six companies, the two published implied returns differ by less than the 1.12-point calibration spread, with the same conviction.

**Reported, not pass or fail:** the other two ways of splitting the four runs into pairs; the range of the four single runs; how many of the six single-run pairs per company would have passed condition 4; whether the checks pass on the new runs; cost.

**Decision.** If the condition passes, a published memo is the average of two runs. If it fails, the result stands as measured and is reported with its cause. The rule is not tuned further on these six companies, and no further runs are bought.

**Budget.** About $14. The run stops if spend reaches $145.

**Result, November 27, 2026: fail, on Rivian only.** Scores are in `analyst-lab/pool-result.json`.

| Company | Average of a and b | Average of c and d | Difference | Passes |
|---|---|---|---|---|
| Nvidia | 9.16%, high | 9.39%, high | 0.23 | Yes |
| Wingstop | 6.31%, medium | 6.35%, medium | 0.04 | Yes |
| Rivian | 5.93%, low | 7.24%, low | **1.31** | **No** |
| Alphabet | 7.07%, medium | 7.28%, medium | 0.21 | Yes |
| Apple | 5.55%, medium | 5.71%, medium | 0.16 | Yes |
| Lam Research | 7.48%, medium | 7.47%, medium | 0.01 | Yes |

- **Averaging fixed the conviction flips.** Single runs disagreed on conviction for Rivian, Alphabet and Lam Research; every averaged pair agrees, in the split fixed beforehand. In the other two splits Alphabet and Lam Research still show medium against low, so two runs is thin for conviction.
- **Rivian's implied return is not repeatable at two runs.** Its four single runs span 4.96% to 8.14%, a range of 3.18 points, and none of the six single-run pairs would have passed. Conviction is low in both averages, and the rule's new check reports the disagreement in both. Every run rates it Strong Avoid against a required 10.28%.
- **The cause is the starting point, not the evidence.** Rivian has no profit, so each run picks a normal margin and builds growth on top of it. The other five companies start from reported or near-reported earnings and their four runs sit within 0.3 to 1.0 points.
- **All twelve new memos pass their checks.** Lab spend: $142.29.

The result stands. A published memo is the average of two runs, and for Rivian the published conviction is low with the disagreement stated. What stays open is a fixed, code-set starting point for companies with no earnings, which needs its own test on companies other than these six.

### Next: a starting point set by code for companies with no earnings (specified, not run)

**Why.** Seven of the 61 lab companies have trailing losses: Rivian, Cloudflare, Snowflake, Moderna, Intel, Ford and IREN. For these each run chooses a normal margin and then a growth rate on top of it, two free choices for one judgement. Read from the four Rivian runs without a model call: three of them end the base case at about the same earnings a share in year eight ($0.84, $0.95 and $1.01), yet their base-case implied returns are 4.49%, 5.73% and 5.18%, because the same end point was split differently between margin and growth. The fourth chose the highest margin and the highest growth together and ends at $1.73.

**Proposed rule.** When trailing earnings are zero or negative, the roles do not choose a starting margin. Each case states where the business ends: revenue a share and net margin in the last year of its advantage period. Code sets one starting point for every run, and derives each case's earnings growth from that start to the stated end. The convention for the start is to be fixed before the test and is the same for every such company.

**Test, to be written in full and committed before it runs.** Three loss-making companies that were not used here, of different kinds (proposed: Cloudflare, Snowflake and Ford), four runs each, compared as the averaging test was: the average of two against the average of two, inside the 1.12-point spread with the same conviction. Rivian's four runs are redone under the rule and reported, not counted, since the rule was prompted by them.

**Budget.** About $23: driver steps, news and reading for three new companies, and sixteen runs of the roles. Lab spend is $142.29 against the $145 stop, so this needs the user to raise the stop to about $170.

## Data sources

| Need | Source for the test | Source for the product | Cost |
|---|---|---|---|
| Filing text, results releases | SEC | SEC | Free. Needs the SEC contact header the backend already requires. |
| Earnings call transcripts | Alpha Vantage free key (reported limit 25 requests a day) | A licensed feed with display rights | Free for the test. Paid plans seen from $25 to $140 a month; display rights unconfirmed for any of them. |
| Analyst estimates | Public web page, as now, private test data only | A licensed feed | Bundled with the transcript or price feed decision |
| Share prices and history | Public web page, as now, private test data only | A licensed feed | Vendor contract, still undecided |
| News | Web search through the model provider | Same | $10 per 1,000 searches |

Transcript prices and limits above come from vendor and comparison pages and are not confirmed against the vendors' own terms.

## Build order

| Step | What | Where |
|---|---|---|
| 1 | Document store: fetch by filing number, split by section, measure real sizes | `analyst-lab/` |
| 2 | Reader and quote verifier | `analyst-lab/`; the verifier is pure code and also goes in `backend/analyst/` |
| 3 | News step with the search cap and the two-source rule | `analyst-lab/` |
| 4 | Company file assembler; memo structure; role prompts updated to require the build under each case | `analyst-lab/`; structure and citation checks also in `backend/analyst/` |
| 5 | Run the three memos once, score against the pass conditions, report the memos and measured cost | `analyst-lab/` |
| 6 | Update `tasks/GPT-ANALYST-01-WIRING.md` so the GPT lane wires the pipeline as jobs with batch and caching. Done for the driver-first steps and the two-run rule on November 27, 2026 | Handoff |
| 7 | App views for the memo: one screen first, detail a tap away | Claude lane, native experience |
| 8 | Track record: freeze every memo, score monthly, publish good and bad | Code done in `backend/analyst/track_record.py`; scoring waits on the price feed |

Steps 1 to 4 need no model spend beyond a few cents. Step 5 needs the test budget.

## What carries over unchanged

- The calculation layer in `backend/analyst/`: value model, risk-adjusted required return, ratings, price levels, holding periods, figure checker, conviction checks.
- The four roles and the rule that the chair may change only numbers.
- The frozen track records for the tuning and hold-out sets.

| Decision already settled by tests | Basis |
|---|---|
| Four roles, not one analyst and not a six-seat council | A blind judge preferred the four-role write-up on 26 of 30 companies |
| Code calculates the rating from stated cases | Free-text ratings hid their key assumption |
| The analyst never picks a multiple | Models leaned in opposite directions when they guessed one |
| Risk sits in the required return, set by code | A single required return favoured cyclical companies and lenders |
| One analysis serves every holding period and target return | Code derives them from the same cases at no model cost |
| The design holds on companies it was not tuned on | Hold-out set of thirty, run once: all seven conditions passed |

## What stays open

- **Whether the calls beat the market.** Only the track record can show this, and it takes time. It does not block shipping.
- **Conventions that remain.** The risk scale and the market calibration still set the required return. With the implied return they now move the gap point for point, and the rank label does not depend on them.
- **Risks the risk number cannot see.** Guarantees, customer financing and leadership events are found by research but do not yet feed the required return. They lower conviction instead.
- **Reading quality on the cheapest model.** Measured in the test.
- **News corroboration.** About half of news items still rest on one site, even with fifteen searches.
- **Documents not yet used.** Last year's annual report and the proxy statement are read but rarely cited.

## What the user needs to do

1. Raise `LAB_BUDGET_USD` in `analyst-lab/.env` from 100 to 115.
2. Add an `SEC_USER_AGENT` line to `analyst-lab/.env`, the same value the backend uses.
3. Get a free Alpha Vantage key and add it as `ALPHAVANTAGE_API_KEY` in `analyst-lab/.env`.

4. To test the starting point for companies with no earnings, raise the spend stop from $145 to about $170 (`SPEND_STOP_USD` in `analyst-lab/memo.py`, and `LAB_BUDGET_USD` in `analyst-lab/.env`).

Later, before launch: a licensed feed for prices, estimates and transcripts; a monthly model budget; and a securities lawyer's view on the words Buy and Avoid, published buy-below prices and the target-return filter.

## Rules the build must keep

- No rating without a price, a required return and stated cases.
- No figure the checker cannot trace, and no quote the verifier cannot find.
- "Cannot rate" only for a named data gap.
- Every memo shows its holding period, its required return and what would change it.
- A test's conditions are written and committed before it runs.
- One plan document. Results go into the proposal's evidence section, not into new files.
- Personas in the app are presentation only and are labelled as AI.
- Nothing personal goes to a model provider.

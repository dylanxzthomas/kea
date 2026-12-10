# Kea analyst architecture: what to know and how to judge it

> **Partly stale (December 10, 2026).** The analyst is now served to the app and through Supabase. How v1 runs today is in [design/analyst.md](design/analyst.md); the next version is in [future/analyst-v2.md](future/analyst-v2.md). Status of every doc: [docs index](README.md).

**Status, November 26, 2026:** design tested and frozen in the Claude lane, which the user put in charge of the analyst redesign. The calculation layer is in `backend/analyst/` with tests. Nothing is wired into the product, and whether the ratings beat the market is unknown. This is not legal advice.

**How to read this document:** the first part is the current design and its evidence. Everything after "Appendix: design history" is the record of how the design got here; where it differs from the first part, the first part wins.

**Related:** `docs/ANALYST-BUILD-PLAN.md` (build order and decisions), `analyst-lab/README.md` (the test harness), `tasks/GPT-ANALYST-01-WIRING.md` (what the GPT lane wires in).

## The design in one page

The analyst argues about the business. Code does every calculation.

1. **Evidence file.** Code builds one dated file per company: ten years of figures, calculated ratios, valuation, the company's own past multiples, the market's multiple, insider trades, amended filings, and base rates calculated from Kea's own history.
2. **Lead analyst (AI).** Argues three cases: bear, base and bull. Each states earnings growth, the return on new investment, and how many years the company's advantage lasts, with evidence. It names what would disrupt the business. An advantage beyond about ten years needs specific evidence.
3. **Challengers (AI).** A forensic checker attacks the numbers. An opposing analyst argues whichever way the lead is most likely wrong.
4. **Chair (AI).** Weighs the challenges and sets the final cases. It can move the result only by changing a number and saying why.
5. **Calculation (code).** Turns the cases into the multiple they justify, the return for 1, 3, 5 and 10 year holds, and buy-below and avoid-above prices, against a required return that includes a risk premium set from the company's record.
6. **Label and conviction (code).** The label (Strong Avoid to Strong Buy) comes from the company's rank among all companies rated together. Conviction (high, medium, low) comes from fixed checks.
7. **Record.** Every result is frozen with its price, cases and a hash of the evidence, and scored against the market later.

### Why a multiple is argued, not guessed

A price-earnings multiple is shorthand for three things: how fast earnings grow, what the company earns on reinvested money, and how many years it can keep that up before competition wears the advantage away. After that a company is worth a steady-state multiple, one divided by the required return. This is the standard value-driver model (Miller and Modigliani 1961; Mauboussin and Callahan 2014; Koller's *Valuation*; the justified price-earnings ratio in Damodaran and the CFA curriculum).

When models were asked to guess a future multiple instead, Claude models assumed it would fall in 23 to 27 of 30 companies and DeepSeek assumed the opposite, on the same evidence. Holding the multiple fixed removed the lean entirely. So the analyst no longer chooses a multiple: it argues growth, returns and durability, and code derives the multiple.

### Why the label comes from rank

The model needs one convention: how many years of advantage the market's own multiple normally pays for. Nobody can defend that number to the year, and it moves the absolute scale a lot: the same thirty analyses give 16 Strong Buys if it is 10 years and one if it is 20. The order of companies barely moves (rank correlation 0.994 between the two on the hold-out set). So the label is taken from rank, which is the stable part of the output: top 10% Strong Buy, next 20% Buy, middle 40% Hold, next 20% Avoid, bottom 10% Strong Avoid. The absolute figure is still recorded under 10, 15 and 20 years.

### Conviction

High when every check passes, medium when one fails, low when two fail or when growth outruns what the business earns on new money:

- the label is the same under every market calibration
- growth is funded by the business's own returns
- the base case alone points the same way as the weighted result
- every cited figure traced to the evidence
- with a team: the chair's result is within one step of the lead's

Conviction is never taken from how sure the prose sounds, and there are no percentages.

### Holding periods and the investor's own target

One analysis serves every time frame, because code derives each from the same cases. The headline is three years. One year is shown with a caution. Under a year needs a different method and data Kea does not have. Twenty years is left out. For each period, code also reports whether the stock clears a target return of 6, 8, 10, 12 or 15% a year.

## The evidence

### Hold-out test

The design was tuned on thirty companies. To check it was not merely fitted to them, thirty more were drawn by a fixed rule (ten from each revenue third, in order of a hash of the company identifier) and run once, after pass conditions were written down. One analyst, Claude Sonnet 5.5.

| Condition, fixed before the run | Result | |
|---|---|---|
| At least 28 of 30 rated | 30 of 30 | Pass |
| No wrong figures | 0 of 801 | Pass |
| Under 2% untraceable figures | 0 of 801 | Pass |
| Rank order stable across calibration, at least 0.90 | 0.994 | Pass |
| At most 3 base cases with growth above anything in the company's record | 0 | Pass |
| Repeat run within one label step on at least 9 of 10 | 10 of 10 (9 identical) | Pass |
| No fragile case given high conviction | 0 | Pass |

The hold-out record is `analyst-lab/track-record/2026-11-25-holdout`.

### What testing on the tuning set showed

| Finding | Evidence |
|---|---|
| A four-role team beats one analyst | A blind judge preferred the team's write-up on 26 of 30 companies |
| A six-seat council does not earn its cost | Lost to the four-role team on 4 of 5, at twice the cost |
| The challengers change results | The chair changed the lead's rating on 9 of 30 |
| Figures are reliable | No wrong figure in any run of the final design |
| Cost | $0.34 and about three minutes per company for the team; $0.12 for one analyst |
| A different model family mostly agrees | DeepSeek V4 Pro matched Sonnet's rating on 6 of 10 and its direction on 7 |

Total spent on model calls: $98.61.

### History check: the one test of rightness available, and it did not support the model

This check used no AI and cost nothing. It was specified and committed before it was run, and run once.

It ranked all sixty test companies as of three fiscal years ago, using the value model with mechanical inputs and only the figures known then, and compared that ranking with the change in each company's market value since.

| | Result |
|---|---|
| Model's ranking against what happened next (rank correlation) | -0.13 |
| A plain cheapness sort against what happened next | -0.12 |
| Model's ranking against the plain cheapness sort | 0.89 |
| Median change in market value, model's top third | +47% |
| Median change in market value, model's bottom third | +84% |
| Median change, all sixty | +44% |

What it shows:

- **With mechanical inputs, the value model is close to a cheapness sort.** The two rankings correlate 0.89.
- **Over this window it ranked the biggest winners last.** Its bottom third included Palantir, Micron, Robinhood, IREN, DoorDash and Royal Caribbean. This is the earlier project's failure again: a careful valuation model calling the period's winners too expensive.
- **It was no worse than the trivial screen, and no better.**

What it does not show:

- It is one three-year window on sixty surviving companies, starting near a market low and running through a boom in growth stocks. In a different window a cheapness tilt has often won. It cannot settle whether the model works.
- It tests the mechanical core with ten years of advantage for everyone. The AI analysts differ from a cheapness sort more than this does (0.46 to 0.64 against 0.89), because they argue durability company by company. Whether that judgment helps is untested.
- Market value is rebuilt from a public page's price-to-sales ratios and ignores buybacks, dilution and dividends.

**A second check, year by year.** Also specified before it ran. On the same sixty companies it took four one-year windows and asked which plain signals related to the following year's change in market value.

| Signal at the start of the year | Year 1 | Year 2 | Year 3 | Year 4 | Average |
|---|---|---|---|---|---|
| Earnings yield (cheapness) | +0.39 | -0.46 | +0.17 | +0.20 | +0.08 |
| Return on equity (quality) | +0.33 | -0.31 | +0.17 | +0.14 | +0.08 |
| Revenue growth | -0.26 | +0.20 | +0.43 | +0.07 | +0.11 |
| Momentum (prior year's change) | n/a | -0.37 | +0.34 | +0.10 | +0.02 |
| Change in operating margin | -0.20 | -0.07 | +0.57 | +0.10 | +0.10 |
| Value model, mechanical inputs | +0.38 | -0.38 | +0.07 | +0.28 | +0.09 |

Figures are rank correlations. The median company fell 17% in year 1 and rose 29%, 10% and 16% in the next three.

- **No signal stands out.** Every one changes sign between years, and the averages are within noise for about fifty companies.
- **The value model was positive in three of the four years** and sharply negative in the rebound year, when the stocks that had fallen furthest recovered most. That one year is what made the three-year result negative.
- **This data cannot separate a good signal from a poor one.** It is sixty surviving companies over four adjacent years.

**The same two checks on 219 companies.** With the user's agreement, past valuation ratios for the other stored companies were pulled from the same public page, and both checks were rerun with unchanged rules, committed before the run.

Three years:

| | 60 companies | 219 companies |
|---|---|---|
| Model's ranking against what happened next | -0.13 | -0.17 |
| A plain cheapness sort against what happened next | -0.12 | -0.08 |
| Model's ranking against the plain cheapness sort | 0.89 | 0.87 |
| Median change, model's top third | +47% | +27% |
| Median change, model's bottom third | +84% | +79% |
| Median change, all companies | +44% | +43% |

Year by year, 219 companies (rank correlations; about 0.14 is two standard errors at this size):

| Signal at the start of the year | Year 1 | Year 2 | Year 3 | Year 4 | Average |
|---|---|---|---|---|---|
| Median company's change that year | -12% | +17% | +11% | +11% | |
| Value model, mechanical inputs | +0.34 | -0.13 | -0.14 | -0.02 | +0.01 |
| Earnings yield (cheapness) | +0.41 | -0.28 | -0.08 | -0.02 | +0.01 |
| Return on equity (quality) | +0.17 | -0.13 | -0.12 | -0.06 | -0.04 |
| Revenue growth | -0.17 | +0.17 | +0.23 | +0.10 | +0.09 |
| Momentum (prior year's change) | n/a | -0.31 | +0.25 | +0.13 | +0.02 |
| Change in operating margin | -0.04 | +0.10 | +0.28 | +0.13 | +0.12 |

- **The wider set confirms the first reading.** The value model with mechanical inputs is close to a cheapness sort, and over these three years its top third did worse than its bottom third.
- **It behaves like a defensive tilt.** It related well to outcomes in the one falling year and poorly in the three rising years.
- **Signals about change did better in this period.** Revenue growth and improving margins were positive in three of the four years. These are the kind of signal the earlier project's post-mortem recommended and this design left out of the rating.
- **It is still one four-year stretch of surviving companies.** A period with more falling years could reverse the picture. It is a reason to test properly, not a result to build on.

What follows from the checks: the ranking is stable and transparent, but on the evidence available it is not a reliable guide to which stocks do better, and its lean toward cheap stocks hurt in a rising market. A rating built on valuation alone should not be shown to users as Buy or Avoid. The next version should weigh signals about change alongside valuation, and be tested on a longer price history, with rules fixed in advance, before anything is shipped. The earlier project's own conclusion applies here too: returns over a few years often come from things a value model does not see. Signals about change, such as estimate revisions, price momentum and insider buying, have research support and are not in the rating. Testing those, and the value model itself, properly needs a price history across many companies and many years, which Kea does not have.

### What is not established

- **Whether the ratings beat the market.** Nothing here shows it. Only the frozen records, scored over time, can.
- **Agreement is not correctness.** Two models or two runs agreeing shows stability, not truth.
- **The ranking leans toward cheap stocks.** Its rank correlation with a plain sort by price-earnings ratio is 0.64 on the hold-out set and 0.46 on the tuning set. The analysis moves companies around, but a low multiple still helps a great deal. Whether the analysis adds anything over a cheapness screen is unproven.
- **Conviction is too lenient for one analyst.** On the hold-out set 26 of 30 came out high. With a team it spread to 16 high, 6 medium, 8 low. A check that nearly everything passes tells little. It was not adjusted, because the hold-out set is not to be tuned on.
- **Absolute return figures are not to be trusted.** The hold-out set's expected returns run from 28 points below the required return to 25 above. Use the rank.
- **The evidence is thin.** Figures, insider trades and prices. No estimates, transcripts, news, filing text, fund holdings or short interest.
- **Prices and past multiples came from one public web page** for private testing. The product needs a licensed feed.
- **The hold-out set is sixty companies' worth of one market on one day.** It says nothing about other market conditions.

### The researched memo, three companies (November 26)

The figures-only analyst was given the company's own documents, read once into notes with quotes that code confirms word for word, plus a capped news search whose sources code checks against the search results. Companies, pass conditions and a stop rule were fixed in `docs/ANALYST-BUILD-PLAN.md` before the run: Nvidia, Wingstop and Rivian.

- Quotes, figures, sources and memo structure passed on all three in the first run. No quote was missing and none of 88 cited figures was wrong.
- Cost failed: $0.77 to $0.99 a company against a $0.75 limit. The one permitted fix was tried, rerun once, and did not help; it is not adopted.
- Ratings and conviction were the same in both runs for all three companies.
- Not shown: that the memos are right about the stocks, or that a reader would act on them. The second is the user's judgment and is pending.

### Rating sensitivity (November 26)

On the 63 stored ratings, 37 moved two or more steps when the required return was one point lower against one point higher. The required return was entering twice. The implied return, the rate at which the weighted value of the cases equals the price, takes no required return: none of the 63 moved more than one step, and it ranks the companies as the old method did (0.97). Both conditions were committed before the check ran. The implied return is now the basis of the gap, and the label a reader sees comes from rank. On fixed thresholds it calls 52 of 63 companies Hold, which is why the fixed-threshold word is not the headline.

### Wider evidence, three companies

Reading nine to eleven documents instead of four, with fifteen searches in three topic groups instead of five searches, passed all four conditions set beforehand. Every memo cited a newly added document in its argument and cited its competitors' own filings. Labels and conviction did not change. Corroboration of news stayed near half, and last year's annual report went unused. Cost roughly doubled to about $1.50 a company. Details are in the build plan.

## How this avoids the earlier project's failures

Taken from that project's own post-mortems.

| Earlier failure | What is different here |
|---|---|
| One hidden assumption decided three quarters of the answer | Every deciding input is stated and shown. The one convention left is displayed at three values, and the label does not depend on it. |
| Controls checked internal consistency, never whether the answer was right | A frozen record scored against the market; base rates from real history; a hold-out test with conditions fixed in advance. |
| Reviewers existed on paper, never ran, and could not change a number | Challengers run on every analysis and the chair changes numbers. |
| It mostly declined to make a call | It always rates. "Cannot rate" is only for a named data gap. Sixty of sixty rated. |
| Too slow and costly to test | Minutes and cents per company. |
| Growth assumed that reinvestment could not fund | The model charges for it, and flags the case as fragile. |
| Stated confidence was uncalibrated | Conviction by rule. |
| Months spent measuring the measuring tools while no forecast was scored | The design is frozen. A change now needs a failed pass condition, not a hunch. No new grading instruments. |
| Rules amended for one sample | The tuning set is spent; the hold-out set is never tuned on. |
| Document sprawl | Two documents and one README. |

The same risk remains in a new form: the design went through about a dozen versions in one night on the same thirty companies. The hold-out test is the answer to that, and further tuning without a failed condition would repeat the earlier mistake.

# Appendix: design history

The sections below record how the design changed, in the order it happened. They are kept for the reasoning and the intermediate results. Where they differ from the first part of this document, they are superseded.

## Revision 2: what went wrong before, and what Kea does differently

Added November 25 after reading the earlier project's own post-mortems and backtest log directly (`evals/2026-08-04-where-the-valuation-leaks.md`, `evals/2026-08-05-the-multiple-nobody-chose.md`, `evals/backtest-log.md`). This section supersedes the valuation steps further down where they differ.

### Why the valuations were so far off

The forecasts were good. Microsoft's five-year revenue forecast from 2021 landed within 3% in total; Apple's within 1 to 7% a year. The valuation built on top of them was wrong for six specific reasons.

| # | Cause | Evidence from the earlier project |
|---|---|---|
| 1 | **Three quarters of every answer came from one hidden number.** The model forecast five years, then valued everything after that with a formula. That formula is the same as assuming a sale price as a multiple of cash flow, and nobody chose or saw the multiple. | The part after year five was a median 76% of value. For Costco the market paid 48 times cash flow and the model silently assumed 18.7. That gap is the whole "58% overvalued" result. |
| 2 | **The hidden multiple was set by how jumpy the share price had been**, not by anything about the business. | Across 24 runs it ranged from 9 to 27 times, driven almost entirely by beta, a measure of share-price swings. |
| 3 | **Every company got the same five-year window.** | A 15-year window and the model's own alternative discount rate moved Costco from 58% overvalued to 14% undervalued. |
| 4 | **Investment was counted only as a cost.** | Microsoft's data-centre spending cut its cash flow while the market valued the spending as growth. After a partial fix, Apple was still undervalued because research spending was not counted as investment. |
| 5 | **One method decided everything, and no reviewer could change a number.** | Peer multiples and other methods were calculated but could not outvote the cash-flow model. The valuation and market review roles existed and were never run. |
| 6 | **The stock returns it was trying to predict did not come from cash flow.** | Apple's cash flow fell from $102B to $86B while the stock rose 109%. All of the return came from investors paying a higher multiple. No cash-flow model can see that. |

Two more facts explain the test results:

- **It tested the hardest possible cases.** Microsoft, Apple, Nvidia, Costco and Meta are among the most closely analysed stocks in the world, in a period when multiples were expanding. A cautious cash-flow model says "too expensive" to all of them, which is what happened: both scored calls were "pass" on stocks that then rose.
- **After the fixes, the same Microsoft run valued the stock at $498 where it had said $248.** A model whose answer doubles when defensible settings change cannot give a single "fair value".

### What that means for Kea

A cash-flow model is a poor tool for declaring a stock undervalued. It is a good tool for a different question: **what does today's price require the company to deliver, and is the company delivering it?**

The earlier project's own re-runs support this. In both the Microsoft and Apple cases the "what does the price require" view pointed the right way while the fair-value number did not:

| Company, 2021 | Growth the price required | Growth actually delivered | Fair-value verdict |
|---|---|---|---|
| Microsoft | 4.7 to 8.6% a year | 15.1% | Pass, then Watch |
| Apple | 5.0 to 5.8% a year | 6.2% | Pass (wrong) |

That is two cases, seen in hindsight, from one period. It is a reason to test this approach at volume, not proof that it works.

**So Kea's valuation works like this:**

1. **No single fair-value number as a verdict.** Show a range, and show how it moves with each setting.
2. **Lead with what the price requires** against what the company has delivered and what similar companies typically achieve.
3. **Always show the multiple**: today's, the company's own ten-year range, and its peers'.
4. **Count research and growth spending as investment**, and show returns on that investment.
5. **Add signals about change, not only level**: analyst estimate revisions, insider buying, buybacks and dilution. These have research support and do not depend on a valuation model.
6. **Test on thousands of company-quarters using figures only**, across all sizes of company, before any claim is made.

### The buffet: alternative data alongside the fundamentals

Platforms like Quiver Quantitative collect public records that sit outside company filings and map them to stocks. Most of the underlying records are public and free, so Kea can build the same feeds itself. Each one works as a feature in its own right and as an input to the analyst.

| Signal | Original source | What research says | Role in Kea |
|---|---|---|---|
| Insider buying | SEC Forms 3, 4, 5 (Kea already has these) | Supported, with a catch. One study found only non-routine trades predict returns, about 0.8% a month, and routine ones predict nothing. The effect is stronger in smaller companies. | Feature and analyst input. Classify routine against non-routine. |
| Analyst estimate revisions | Licensed estimates | Supported. Prices keep drifting after revisions and earnings surprises. Zacks builds its ranking on this. | Analyst input once estimates are licensed |
| Large-fund holdings | SEC Form 13F | 45 days old when published. Not checked for predictive value this session. | Feature |
| Congressional trades | House and Senate disclosure filings | Weak. A study of all members from 2012 to 2023 found they match or trail the market. One working paper finds party leaders do outperform. Funds that copy Congress have not significantly beaten the market. | Feature. Popular and transparent, but should not be sold as a way to make money. |
| Lobbying spend | Senate lobbying disclosures | Not checked | Feature |
| Government contracts | Federal spending records | Not checked | Feature and analyst input for contractors |
| Short interest | FINRA | Not checked this session | Feature and risk flag |

Kea's difference from a data platform: every signal shows its evidence grade, and every signal leads into the same company research. Quiver shows what Congress bought. Kea shows that, says honestly how much it has been worth, and puts it next to what the price requires and whether the numbers can be trusted.

Two cautions:

- **Buying this data costs more than building it.** Quiver's plans start at $30 a month for personal use; its commercial plan for small companies is listed at $250 a month. Building from the original public records costs time, not a subscription.
- **Congressional disclosures have a legal restriction.** My understanding is that federal ethics law limits commercial use of these reports outside news reporting to the public. Several platforms publish them anyway. I have not verified the current wording, and it belongs on the list for the lawyer.

### How other products do it

| Product | Method | Lesson for Kea |
|---|---|---|
| Morningstar | Analyst fair value, plus a moat rating and an uncertainty rating. Higher uncertainty needs a bigger discount before a stock earns a top rating. | Never show value without uncertainty. The earlier project had no margin-of-safety setting at all. |
| Zacks Rank | Built on changes in analyst earnings estimates. Its performance claims are its own. | A change-based signal can carry a rating without a valuation model. |
| Danelfin | AI score from 1 to 10 with the factors behind it, and a published track record. | Publish the record. |
| Quiver Quantitative | Alternative data feeds, strategies built on them, an API. | The feeds are public records; the product is the packaging. |
| Fiscal.ai and similar | AI chat over licensed financial data. | The data layer matters more than the chat. |

Vendor performance figures in this table are unaudited claims.

### Where AI earns its place

- **Reading at a scale no person can:** every footnote, every competitor's filing, every insider trade, every quarter.
- **Classifying:** routine against unusual insider trades; one-off against recurring costs; investment against upkeep spending.
- **Holding management to its word:** comparing what was promised each quarter with what happened.
- **Choosing the method openly:** deciding how long a company's advantage lasts and which comparison companies are fair, with the choice written down and reviewed. This is the judgment the earlier project locked away from the model.

AI does not do the arithmetic and does not get to state a conclusion that the tested signals do not support.

## Revision 3: the analyst council

Added November 25 at the user's direction. The AI owns the judgment, justifies every assumption, debates it among several analysts with different outlooks, and then commits to a recommendation.

### Who decides what

| Decision | Owner |
|---|---|
| All arithmetic | Code |
| How long the company's advantage lasts | AI analyst |
| Which valuation method fits this company | AI analyst |
| What counts as investment and what counts as cost | AI analyst |
| What multiple is reasonable, against history and peers | AI analyst |
| What the figures leave out, and which evidence contradicts the story | AI analyst |
| The final recommendation | Council chair |

### The justification rule

Every assumption an analyst makes carries a justification of a named type:

1. **Reported fact:** a figure or statement from a filing, with its source.
2. **The company's own record:** what it has actually delivered over past years.
3. **Base rate:** how often companies in a similar position achieved this.
4. **Peer comparison:** what comparable companies show today.
5. **Outside evidence:** research, industry data or licensed analysis, cited.
6. **Judgment only:** allowed, but labelled as such.

The two or three assumptions that decide the recommendation may not be "judgment only". If the case rests on an unsupported assumption, the council cannot give it high conviction.

### The seats

Each analyst sees the same evidence file and calculated tables, and writes an independent view before seeing anyone else's.

| Seat | Outlook | Question it presses |
|---|---|---|
| Quality analyst | Durable businesses that compound | Is the advantage real and how long does it last? |
| Value analyst | Price discipline and the odds | What does the price require, and how often do companies deliver that? |
| Forensic analyst | Distrust of reported numbers | Can these figures be trusted? |
| Industry analyst | Markets, competitors, product cycles | What is changing around this company? |
| Market analyst | What other investors believe | Why is the price what it is, and what are insiders, funds and analysts doing? |
| Chair | Portfolio manager | Reads everything, decides, and records the dissent |

These outlooks are starting positions, not scripts. Where possible the seats should run on different underlying AI models, because the same model in five costumes shares the same blind spots.

### The process

1. **Independent views.** Each analyst states a stance, its deciding assumptions with justifications, and its valuation choices.
2. **Cross-examination.** Each analyst attacks the weakest assumption in the others' views. When a challenge changes a number, code recalculates. Reviewers can change numbers; the earlier project's could not.
3. **Decision.** The chair commits to one recommendation.
4. **Record.** The recommendation, the deciding assumptions, the dissent and the price are frozen and scored later.

### The output

- **One recommendation:** Buy, Hold or Avoid. The wording needs a legal check before public use.
- **Conviction:** high, medium or low, set by rule (below), not by how confident the prose sounds.
- **The deciding assumptions**, each with its justification.
- **The strongest argument against**, from the dissenting seat.
- **What would change the view**, as measurable conditions.

### How conviction is earned

The earlier project found that an AI's stated confidence is badly calibrated, and that five identical runs on one company gave different verdicts. So conviction is calculated:

- **High:** most seats agree, the forensic seat raises no serious flag, the deciding assumptions are evidence-backed, the recommendation holds across the reasonable range of settings, and a repeat run reaches the same answer.
- **Medium:** one of those fails.
- **Low:** two or more fail. The council still states its view.

The council must make a call on most companies it studies. The earlier tool mostly declined: two calls from six attempts. The share of "no call" results is measured and treated as a failure when it is high.

### What is not yet established

- **That this beats a human analyst.** That is the goal. It becomes a claim only when the track record shows it.
- **That debate improves accuracy.** The earlier project used councils for design decisions, never inside a run. This needs measuring against a single analyst.
- **Cost.** A council is several analyst runs plus a debate round, so it costs several times a single run. The earlier single run was a median $2.24. The council's cost has not been measured.

## Revision 4: justification as a tested argument, a smaller team, always a call, and cost

Added November 25 after the user's review of Revision 3. Where this differs from Revision 3, this section wins.

### Justification is an argument, not a citation

This is a higher bar than Revision 3, not a lower one. A typed citation can be satisfied by one number and a source, which proves nothing. Each deciding assumption needs:

1. **The claim**, stated plainly.
2. **Several pieces of support of different kinds**, for example the company's record, what peers show and how often this happens in general.
3. **The reasoning** that connects the support to the claim.
4. **The strongest evidence against it**, and why the analyst still holds the view.

A reviewer whose only job is to break the argument then attacks it. The test is whether the argument survives, not whether a form was filled in.

### Team shape: specialists with different jobs, not six debaters

Research on AI debate is mixed. Two 2025 studies found that multi-agent debate often fails to beat one strong agent, can make answers worse over successive rounds, and that a weaker participant can drag a stronger one down. Gains show up mainly when the agents are different models and a judge decides.

So the engine is four roles with distinct jobs:

| Role | Job |
|---|---|
| Lead analyst | Builds the full case and makes the judgment calls |
| Forensic checker | Tries to show the numbers cannot be trusted |
| Skeptic | Argues the price is right and the case is wrong |
| Chair | Weighs all three and commits to the rating |

Dropping the industry and market seats does not drop their questions. The lead analyst must still answer what is changing around the company, why the price is what it is, and what insiders, funds and analysts are doing. The skeptic argues the market's side.

**The team works from the whole evidence file, not from filings alone.** Filings are the company's own account. The evidence file also holds the material that tests it: insider trades, large-fund holdings, short interest, restatements and auditor changes, SEC comment letters, competitors' filings, industry averages and base rates, the alternative-data feeds in Revision 2, and prices, estimates, transcripts and news as each is licensed. See "Question A" below for the full list.

This should be tested against a single analyst and against the six-seat council on the same companies. Whichever is more accurate per dollar stays.

**Personas are a product feature, separate from the engine.** The app can present the same analysis through analysts with different risk appetites, such as cautious, balanced and aggressive, each saying what the rating means for that kind of investor. They must be clearly presented as AI, never as human analysts.

### Always a call, on a scale

- **Rating:** a five-step scale from Strong Avoid to Strong Buy, shown as a gauge.
- **Conviction:** shown separately, set by the rule in Revision 3.
- **No percentages that read as odds.** A "78%" looks like a probability, and nothing here is calibrated yet.
- **One exception:** when the data itself is missing or unreliable, Kea says "cannot rate" and names the gap. That is a data state, not indecision.

### Cost

The earlier project ran every step on a top-tier model at $5 and $25 per million tokens, with no caching, and re-sent the same text repeatedly. Its runs used about 345,000 input and 60,000 output tokens.

The same token volume at current list prices:

| Model | Input / output per million tokens | Same-size run |
|---|---|---|
| Earlier project's model | $5 / $25 | about $3.20 |
| Claude Opus 5.5 | $4 / $20 | about $2.58 |
| Claude Sonnet 5.5 | $2 / $10 | about $1.29 |
| Qwen4 Max | $1.50 / $4.50 | about $0.79 |
| DeepSeek V4 Pro | $0.66 / $1.98 off-peak, double at peak | about $0.35 |
| DeepSeek Flash | $0.15 / $0.60 off-peak, double at peak | about $0.09 |
| Qwen 3.8 Flash | $0.15 / $0.47 | about $0.08 |
| Claude Haiku 5.5 | $0.10 / $0.50 for prompts up to 100,000 tokens | about $0.07 |
| Qwen 3.7 Flash | $0.03 / $0.13 for prompts up to 32,000 tokens | about $0.02 |

Prices are from each provider's own pricing page, read November 25, 2026. Qwen prices are for its Singapore deployment.

Further reductions, none of which change the analysis:

- **Batch processing** is half price for work that does not need an instant answer, which nightly analysis does not.
- **Caching** bills repeated text at a fraction of the normal rate. The earlier project had none.
- **Feeding calculated tables instead of raw documents** cuts the input size.
- **A fixed model per step.** A cheap model reads and extracts; a stronger one is used only for the chair's decision. Switching models request by request loses the cache, so the assignment is fixed per step.

A rough estimate for the four-role team, assuming about 40,000 input and 6,000 output tokens per role: around $0.05 with every role on the low-cost tier, or around $0.15 with a mid-tier chair, before the batch discount. These token counts are assumptions, not measurements.

**What is not known:** whether any low-cost model is accurate enough for this work. That has to be measured on the same companies before it is relied on.

### DeepSeek and Qwen

Both are worth testing, for two reasons beyond price:

- **Their mid-tier models are much cheaper than the Claude mid-tier.** DeepSeek V4 Pro and Qwen4 Max cost roughly a quarter to two thirds of Claude Sonnet 5.5 for the same run. If one of them can do the lead analyst's job, that is where the real saving is. At the bottom tier all three providers cost about the same.
- **A different model family gives the checkers a different view.** The debate research found gains mainly when the participants are different models.

Things to settle before using them:

- **Where data is processed.** Only public filings should be sent until that is decided. Holdings and anything personal stay out.
- **DeepSeek doubles its price at peak hours** (01:00 to 04:00 and 06:00 to 10:00 UTC on weekdays). Overnight U.S. runs partly overlap, so jobs need scheduling.
- **Qwen prices by prompt size.** The whole request is billed at the tier it lands in, so requests should be kept under the threshold.
- **Qwen's batch and cache discounts cannot be combined.** DeepSeek's page lists no batch discount.

### The pipeline, designed for cost

| Stage | What happens | Model tier | How it runs |
|---|---|---|---|
| 0. Evidence, signals and tables | Collects every source in the evidence file, not only filings: insider trades, fund holdings, short interest, red-flag events, peers, industry data, alternative-data feeds, and licensed prices, estimates and news when available. Most of it is already structured, so code turns it into signals, quality checks and what the price requires. | None (code) | Nightly, every company |
| 1. Reading | Each long document (filing, proxy statement, comment letter, and transcript or news item once licensed) is read once and turned into structured notes, which are stored | Lowest | Batch, only when a new document arrives |
| 2. Lead analyst | Builds the case from the notes, signals and tables | Mid or lowest, decided by test | Batch |
| 3. Forensic checker and skeptic | Attack the case | Lowest, from a different provider than the lead | Batch |
| 4. Chair | Reads the three write-ups and commits to a rating | Strongest, on a small input | Batch |
| 5. Questions from users | Answered from the stored record | Lowest | Live, with caching |

The rules behind it:

1. **Read each document once.** The earlier project re-sent the same text to several steps. Stored notes are reused by every later step and every later quarter.
2. **Run only when something changed.** A new filing, an unusual insider trade, an estimate revision, a red-flag event or a large price move triggers a run. Nothing runs on a calendar.
3. **One analysis per company, shared by every user.**
4. **Batch everything that is not live.** Claude and Qwen both charge half price for batch work.
5. **Cache the shared material.** Repeated input is billed at 5 to 10% of the normal rate on Claude, 10% on Qwen and about 2% on DeepSeek. Shared material goes first in every request so it can be reused. A cache only works within one model, which is another reason to fix the model per step.
6. **Spend on the strongest model only where judgment is concentrated.** The chair reads three short write-ups, not the filings.
7. **Keep requests under each provider's size threshold**, where the price steps up.
8. **Every call is logged with its cost**, using the budget ledger Kea already has, with a hard monthly cap.

Whether Claude's batch and cache discounts stack was not checked this session.

## Revision 5: the test plan

Added November 25 at the user's direction. The user has put the Claude lane in charge of the assistant redesign; the work merges back into the GPT lane's branch later.

### What the test decides

1. **Team shape:** one analyst, the four-role team, or the six-seat council.
2. **Model per role:** which provider and tier reads, leads, checks and chairs.
3. **Real cost per company**, per stage and per model, replacing the assumed token counts in Revision 4.

It does not decide whether the ratings beat the market. Only the forward track record can show that.

### The companies

Thirty U.S. listed companies, chosen before any run and not changed afterwards.

- **Size:** ten large, ten mid-sized, ten small.
- **Sector:** no more than four from one sector.
- **Hard cases on purpose:** at least one bank, one loss-making software company, one cyclical business, one company in a heavy investment phase, two with a recent red-flag event (restatement, auditor change or late filing) and two with recent unusual insider buying.

Every setup receives the identical evidence file for each company, frozen on one date. The evidence is what Kea can supply today: filings, reported figures, insider trades, plus fund holdings and red-flag events if they are collected by then. Licensed estimates, transcripts and news are absent for every setup equally. A share price is needed for the rating, from the owner's private feed.

Because the data is current, no model knows what happens next. The ratings and prices from the winning setup are frozen and become the first entries in the track record.

### The answer key

Before any run, two or three **must-find facts** are written down for each company: the things a competent analyst could not leave out, such as the restatement, the unusual insider purchase, or a shift in where the profit comes from. At least one per company must come from outside the filings where such evidence exists. This gives an objective catch rate.

### What is measured

| Measure | How | Proposed bar |
|---|---|---|
| Factual accuracy | Code checks every figure in the write-up against the stored figures | No wrong figure in a deciding assumption; under 2% wrong or untraceable overall |
| Catch rate | Share of must-find facts the write-up addresses | Compared between setups; no fixed bar |
| Consistency | Ten of the companies are run three times | Same rating in all three runs for at least eight of the ten; never more than one step apart |
| Argument quality | Blind grading against the rubric below | Compared between setups |
| Call rate | Share of companies given a rating | "Cannot rate" only where a named data gap exists |
| Whether the checkers earn their cost | How often a challenge changed a number or the rating, and whether the change was right | Reported; if challenges never change anything, the checkers are dropped |
| Cost and time | From the cost log, per company, stage and model | Reported |

The bars are proposals. They are fixed before the first run and not moved afterwards.

**The grading rubric**, each item scored 0 to 2:

1. The deciding assumptions are named.
2. Each has support of more than one kind, with the reasoning shown.
3. The strongest evidence against is faced, not waved away.
4. Evidence from outside the filings is used where it exists.
5. Method choices (window, multiple, what counts as investment) are stated with their effect on the answer.
6. The conditions that would change the view are measurable.

Grading is done by an AI grader from a model family not used in the setup being graded, with the setup's identity hidden. The user grades a sample of ten write-ups by hand, and the two sets of grades are compared. If they disagree badly, the AI grades are not trusted and the rubric is revised.

### The stages

Testing every combination at once would be hundreds of setups. The test runs in order, each stage fixing one choice.

| Stage | Question | Setups compared | Runs |
|---|---|---|---|
| Pilot | Does the harness work, and what does a run really cost? | Four-role team on five companies | 5 |
| A. Reading | Which low-cost model extracts notes accurately? | Claude Haiku 5.5, DeepSeek Flash, Qwen 3.8 Flash, on the same documents, scored against stored figures and a hand-checked key for ten documents | 3 setups |
| B. Team shape | One analyst, four roles or six seats? | Three shapes, all on the same mid-tier model | 3 setups, 50 runs each |
| C. Model per role | Which model for lead, checkers and chair? | About six setups on the winning shape: lead on Claude Sonnet 5.5, DeepSeek V4 Pro, Qwen4 Max or the low-cost tier; checkers from the same or a different provider; chair on the strongest or the mid tier | About 6 setups, 50 runs each |

Fifty runs per setup is thirty companies once plus ten of them twice more.

### The decision rule

1. Any setup that misses the factual accuracy bar or the consistency bar is out.
2. Among the rest, rank by catch rate and argument quality.
3. If two setups are close, the cheaper one wins. "Close" is within three points out of a hundred on both.

Thirty companies is a small sample. Small differences between setups are noise, which is why ties go to the cheaper setup.

### Cost of the test

About 450 analysis runs plus grading. At the assumed token counts in Revision 4 that is somewhere between $25 and $135, and those counts are not measured. The pilot measures the real figure on five companies, and the budget for the rest is set from that. Kea's API budget today is $20 in total.

### What has to be in place first

1. **A budget for the test**, set by the user after the pilot.
2. **Accounts and API keys** for DeepSeek and Alibaba Model Studio. Opening them is the user's step.
3. **A rule on what may be sent.** Public company data only. No holdings and nothing personal goes to any provider in this test.
4. **A test harness.** Proposed as a standalone folder outside `backend/`, reading evidence files exported from Kea's existing store, so the canonical API contract is untouched. It logs every call with its cost.
5. **The list of thirty companies and the answer key**, written before the first run.

### First results, November 25

The harness is in `analyst-lab/`. Its README lists where the build differs from this plan. All runs below used Claude Sonnet 5.5 for every role. Total spent: $20.82.

| | One analyst | Four-role team | Six-seat council |
|---|---|---|---|
| Companies | 30 | 30 | 5 |
| Wrong or untraceable figures | 0 | 0 | 0 |
| Must-find facts caught | 59% | 71% | 67% |
| Rubric score | 79% | 76% | 75% |
| Cost per company | $0.09 | $0.26 | $0.56 |
| Time per company | 48 seconds | 2.2 minutes | 3.8 minutes |

- **Head to head, the four-role team beat one analyst on 26 of 30 companies** when a blind judge chose which write-up to rely on. Fields only a team produces were removed first. The judging mixed two judges by mistake (Claude Opus 5.5 on 22 companies, DeepSeek V4 Pro on 8); both leaned the same way.
- **The four-role team beat the six-seat council on 4 of 5 companies** at half the cost. Five companies is too few to settle it.
- **The chair overturned the lead analyst on 10 of 30 companies.** The team and the single analyst gave the same rating on 20 of 30.
- **The rubric does not separate setups.** Head-to-head judging does. The rubric is kept as a floor, not as the ranking.
- **Ratings lean negative:** 18 Avoid, 9 Hold, 3 Buy, and no Strong rating either way. The earlier project failed by calling everything too expensive, so this needs investigating before any rating is trusted. Likely causes: no peer or historical multiples in the evidence, and a single growth-required lens.
- **Without a share price every rating was Hold.** The first pilot showed this, and prices were added from one public web page for the test.
- **Not yet tested:** consistency across repeat runs, the reading stage, other models in each role, and Qwen (account not verified).

### The negative lean: what was found, November 25 to 26

Total spent after this work: $51.18.

**Cause.** The lean comes from one assumption: that a stock's multiple will fall. In the Sonnet runs, 24 of 30 base cases had the multiple shrinking over three years, by 15% at the midpoint, and none had it rising. Recalculating the same cases with the multiple held at today's level gave a balanced spread: 10 positive, 11 Hold, 9 negative. Two contributing causes were also fixed: the "growth the price requires" figure had a hidden ending multiple of 15 to 21 times, and both challenger roles pushed ratings down.

**Design changes that stay.**

- The ending multiple is always shown. Required growth is given for ending multiples of 15, 20, 25 and 30 times.
- The rating is calculated by code from the analyst's bear, base and bull cases (growth, ending multiple, weight) against a 9% market yardstick, with fixed thresholds at 2 and 6 points either side. The yardstick and thresholds are placeholders.
- The skeptic is now an opposing analyst who argues whichever way the lead is most likely wrong. After this change the chair moved ratings up from the lead's, not down.
- The chair can move the rating only by changing a number in the cases.
- The evidence now includes the market's multiple, a rank among the test companies, and each company's own multiples for five years.

**What did not fix it.** Two rewordings of the instructions (a consistency rule on multiples, and starting from what the price implies) left 24 and 27 of 30 base cases with a falling multiple. Adding each company's own five-year multiples reduced it only slightly.

**One analyst on four models, same evidence:**

| Model | Strong Avoid | Avoid | Hold | Buy | Strong Buy | Base cases with a falling multiple |
|---|---|---|---|---|---|---|
| Claude Sonnet 5.5 | 11 | 7 | 11 | 1 | 0 | 23 of 30 |
| Claude Opus 5.5 | 3 | 7 | 20 | 0 | 0 | 18 of 30 |
| Claude Haiku 5.5 (29 completed) | 6 | 14 | 9 | 0 | 0 | 18 of 29 |
| DeepSeek V4 Pro (9 completed) | 0 | 1 | 2 | 6 | 0 | 2 of 9 |

- **All three Claude models lean negative; DeepSeek, on the nine it completed, leans positive.** The lean is a disposition of the model family, not of the evidence. Nine companies is too few to rely on.
- **The models often disagree on the same company.** Which is right cannot be known today. Only the forward record can tell.
- **No model cited a wrong figure** (two untraceable out of 1,928 for Haiku).
- **DeepSeek V4 Pro had practical problems:** 21 of 30 runs failed because its answer ran past the output limit, calls averaged six minutes, and the run fell in its double-price hours.
- **Haiku needed about 29,000 output tokens per company**, four times Sonnet's, so its cost advantage is smaller than its price list suggests.

**Still open:** whether a team that mixes model families is balanced, consistency across repeat runs, the reading stage, and Qwen.

### The multiple model, November 26

Added after the user's direction that the multiple must be justified in depth, not guessed. Total spent after this work: $68.37.

**Confidence, as the user defines it:** enough evidence and justification to stand behind a decision on a company. Two models reaching opposite ratings from the same evidence fails that standard, whichever way they lean.

**What a multiple means.** Following Miller and Modigliani (1961), Mauboussin and Callahan (2014), Koller's *Valuation*, and the justified price-earnings ratio in Damodaran and the CFA curriculum, a multiple is shorthand for three things: how fast earnings grow, what return the company earns on reinvested money, and how many years it can sustain that before competition wears the advantage away. After that the company is worth a steady-state multiple of its earnings, one divided by the required return.

**How Kea uses it.**

- The analyst no longer picks a multiple. For each of three cases it argues earnings growth, return on new investment and the years of advantage left. Code calculates the multiple those justify, the value in three years, the return from today's price and the rating.
- The evidence shows how many years of advantage today's price is paying for, across a grid of growth rates and returns, next to the same figure for the U.S. market.
- Growth has to be paid for. If growth outruns the return on new investment, the model counts the outside money needed.
- Where reported earnings are not a normal year, the analyst gives a normal margin, with reasons, and code applies it.
- The required return is calibrated to the market: it is the return at which the market's multiple (25.4 times) is justified by 6% growth and an 18% return on new investment for 20 years. That gives 6.7% and a steady-state multiple of about 15 times. An average company at the market's multiple therefore comes out as Hold. The three market inputs are conventions and should be reviewed.

**Research base rates given to the analysts:** returns on capital are persistent and fade over a decade or more (McKinsey); growth rates fade much faster; and in the test companies' own five-year records, multiples that started above 30 times fell by a median 36% over three years while those that started at or below 30 rose by a median 44%. That last figure is from 15 surviving companies and is illustrative only.

**Result, one analyst on thirty companies:**

| Model | Strong Avoid | Avoid | Hold | Buy | Strong Buy |
|---|---|---|---|---|---|
| Claude Sonnet 5.5 | 7 | 6 | 4 | 3 | 10 |
| Claude Opus 5.5 | 5 | 8 | 7 | 5 | 5 |

- **The one-sided lean is gone.** Under the earlier design the same two models gave one Buy between them.
- **The two models agree on direction for 20 of 30 companies** and are within one rating step on 26. One company, Snowflake, gets opposite ratings. The median gap between their expected returns is 2.8 points a year.
- **No wrong figures cited.**

**Known weaknesses of this version.**

- **One required return for every company.** The model does not adjust for risk, so it favours low-multiple cyclical companies and lenders. Ford, Delta and JPMorgan come out as Buy or Strong Buy. A risk adjustment is the next change.
- **The normal-margin option was used on 23 of 30 companies.** It is a large lever and needs a challenger's scrutiny.
- **Tested with one analyst on two Claude models only.** The four-role team, DeepSeek, and repeat runs have not been run on this version.

### Holding periods, risk and the final check, November 26

Total spent: $93.76 of a $100 cap. Work is committed on `claude/analyst-redesign`. The build plan is in `docs/ANALYST-BUILD-PLAN.md`.

**Added at the user's direction.**

- **Holding periods.** Code derives the return and rating for 1, 3, 5 and 10 years from the same cases. The headline rating is three years. One year carries a caution; under a year needs a different method. Twenty years is left out: nothing is safe for that long.
- **Risk.** Each company's required return is the market's plus a premium that code sets from its ten-year record of losses, unstable margins, falling revenue and debt. It ranges from 6.2% (Apple, Costco, Walmart) to 10.2% (Intel, Rivian, Moderna).
- **Investor's own target.** For each holding period, code reports whether the stock clears 6, 8, 10, 12 and 15% a year.
- **Price levels.** Each rating comes with buy-below, about-right and avoid-above prices for a three-year hold.
- **Durability rule.** An advantage beyond about ten years needs specific evidence, and every case names what would disrupt it.

**Final check, four-role team on all thirty (Claude Sonnet 5.5 in every role):**

| Holding period | Strong Avoid | Avoid | Hold | Buy | Strong Buy |
|---|---|---|---|---|---|
| 3 years (headline) | 14 | 3 | 8 | 4 | 1 |
| 5 years | 11 | 6 | 10 | 3 | 0 |
| 10 years | 6 | 9 | 14 | 1 | 0 |

- All thirty rated. No wrong figure in 1,068 cited; ten were untraceable because the chair quoted the lead's calculated returns, which the checker does not yet read.
- The chair changed the lead's rating on 9 companies: 6 up, 3 down.
- Cost $0.34 and about three minutes per company.
- **Repeat check:** one analyst run twice on ten companies gave the same rating on 8 and was within one step on all 10.
- **Cross-family check:** DeepSeek V4 Pro on the same ten gave the same rating as Sonnet on 6 and pointed the same way on 7. It disagreed on Apple and Costco (Hold against Strong Avoid) and reversed on DoorDash (Buy against Avoid).

**The calibration decides the overall lean.** The same thirty sets of cases, recalculated under three assumptions about how many years of advantage the market's multiple normally pays for:

| Market priced for | Strong Avoid | Avoid | Hold | Buy | Strong Buy |
|---|---|---|---|---|---|
| 10 years | 7 | 3 | 2 | 3 | 15 |
| 15 years | 11 | 3 | 3 | 8 | 5 |
| 20 years (used for the headline) | 14 | 3 | 8 | 4 | 1 |

The order of companies from best to worst barely changes; where the Buy and Avoid lines fall does. So the ranking is the trustworthy output today, and the absolute labels depend on a convention that the track record has to test. All three are stored with every frozen rating.

**Track record.** The four-role ratings are frozen in `analyst-lab/track-record/2026-11-25.json` with prices, cases and a hash of each evidence file. `track.py score` compares them with the market later. This is a private research record on a hand-picked test set, with single-source prices.

### Backend port and a correction, November 26

The user left the choice of who changes `backend/` to the Claude lane. The Claude lane added a new package, `backend/analyst/`, and changed no existing backend file. It holds the calculation layer only: the value model, required returns, ratings and the figure checker, with 32 offline tests. The full offline suite passes: 291 tests on `main`, including these. The wiring that remains is written up for the GPT lane in `tasks/GPT-ANALYST-01-WIRING.md`.

**A correction the tests found.** The value model charged a company for reinvestment in the last year of its advantage, which buys no further growth. Fixing it raised expected returns by a median 0.7 points a year and changed three of thirty ratings. The corrected three-year spread is 12 Strong Avoid, 4 Avoid, 7 Hold, 6 Buy and 1 Strong Buy. The tables in the section above are from before the correction. The corrected record is `analyst-lab/track-record/2026-11-25-r2`; the first is kept and marked superseded.

One of the three changes was IREN, from Strong Avoid to Buy. Where a company's growth outruns what it earns on new money, the rating is very sensitive to small changes in the model, and should be treated as low confidence.

## The short version (first draft, kept for reference)

1. **SEC filings are the company's own account of itself.** A professional analyst spends most of their effort checking that account against other evidence. Kea today has the account and very little of the checking.
2. **Kea's assistant today is a careful quoter, not an analyst.** It reads one filing excerpt, quotes up to three facts and offers one hedged interpretation. It never sees the financial history, prices, estimates or news that Kea already stores.
3. **The earlier project already worked out the analyst method.** Its 18-step framework, its valuation rules and its failure log are the most valuable input here. Its main lesson: the forecasting was fine and the valuation was where it went wrong.
4. **The proposed design has four layers:** an evidence file per company, a calculation layer that runs without AI, a small number of bounded AI analyst steps, and a decision record with a public track record.
5. **Most of the first two layers cost nothing to run.** They use free government data and plain code. AI spend is only needed for the third layer, and it can be limited to companies people actually follow.
6. **Recommendations come in three levels with very different legal weight.** Published opinions that are the same for everyone are one thing. Telling a specific person what to do with their portfolio is regulated advice. Kea should build the first, design carefully for the second, and take legal advice before the third.

## Where Kea is today

| Area | Today | Gap |
|---|---|---|
| What the AI reads | One filing excerpt of up to 12,000 characters, plus up to six figures | It never sees XBRL history, insider data, estimates, prices or news, even though Kea stores them |
| What the AI writes | Up to three quoted facts, one interpretation that must say "may" and contain no numbers | No view on quality, valuation, risk or what would change the picture |
| Calculations | Year-over-year changes, margins, trailing twelve months, screens, a user-driven DCF | No checks on the quality of the numbers, no "what does the price assume" |
| Judgment | None. Docs rule out ratings, scores and picks until validated | This is the gap the user wants closed |
| Legal position | Research and education. No analysis of investment-adviser rules found in any doc | Needed before any recommendation feature |

Two documented decisions would have to be reversed on purpose: "no agent orchestration or tools" in `docs/ARCHITECTURE.md`, and the rule that estimates and brokerage data stay out of model prompts.

## Question A: what information, and where from

Grouped by the job each kind of evidence does. "Earlier project" means the personal analyst repository.

### 1. The company's own account

| Evidence | Source | Cost | Kea | Earlier project |
|---|---|---|---|---|
| Annual, quarterly and event filings; reported figures | SEC EDGAR | Free | Have | Built |
| Earnings releases (8-K exhibit 99.1) | SEC EDGAR | Free | Have | Built |
| Proxy statement: pay, incentives, board, related parties | SEC EDGAR (DEF 14A) | Free | Not used | Planned |
| Debt terms, maturities, covenants | SEC EDGAR exhibits | Free | Not used | Planned |
| Earnings call transcripts and investor slides | Licensed (Quartr was surveyed) | Sales quote needed | Links only | Planned, never built |

### 2. Evidence that tests the company's account

This is the direct answer to "filings have loopholes". Almost all of it is free.

| Evidence | What it reveals | Source | Cost | Kea |
|---|---|---|---|---|
| Restatements, "do not rely on prior statements" notices, auditor changes, late-filing notices | The numbers themselves are in doubt | SEC EDGAR (8-K items 4.01 and 4.02, amended filings, NT forms) | Free | Not used |
| SEC comment letters to the company | What the regulator questioned | SEC EDGAR correspondence | Free | Not used |
| Insider buying and selling | What management does with its own money | SEC insider data sets | Free | Have (not shown to the AI) |
| Large-fund holdings | Who owns it and who is leaving | SEC Form 13F data sets, quarterly | Free | Not used |
| Short interest | How much money is betting against it | FINRA | Believed free; not checked this session | Not used |
| Cash flow versus reported profit | Whether earnings turn into cash | Calculated from figures Kea has | Free | Not calculated |
| Reported profit versus the company's "adjusted" profit | How much the company's preferred number flatters | Earnings release tables | Free, hard to extract | Not calculated |
| Share-based pay and dilution | Cost that "adjusted" figures often leave out | Reported figures | Free | Not calculated |

### 3. What the market expects

| Evidence | Source | Cost | Kea |
|---|---|---|---|
| Share price and history | Licensed feed | Display licence needed for the public (see the data platform proposal) | Private Alpaca adapter only |
| Analyst estimates and price targets | Licensed (FMP adapter exists for 12 symbols; LSEG, FactSet, S&P, Intrinio sell this) | No public price found; sales quotes needed | Private display only, barred from prompts |

### 4. The industry and the odds

| Evidence | Source | Cost | Kea |
|---|---|---|---|
| Competitors' own filings | SEC EDGAR | Free | Have the data, peers by industry code only |
| Industry averages (margins, returns, growth, cost of capital) | Damodaran's published data sets | Free; terms of reuse not checked | Not used |
| Base rates: how often companies actually sustain a given growth rate | Mauboussin's *Base Rate Book* | Published study; reuse terms not checked | Not used |

### 5. The economy

Interest rates, inflation and employment. The earlier project used FRED. FRED's 2024 terms bar storing its data and using it with AI systems, so Kea should take these series from the original government publishers (Treasury, Bureau of Labor Statistics, Bureau of Economic Analysis). Their terms were not checked this session.

### 6. News

Licensed only. `docs/NEWS-DATA-OPTIONS.md` already recommends asking Benzinga for a quote. No change to that.

### 7. The person

Holdings, cost basis and, most importantly, a **mandate**: time horizon, the return they need, how much loss they can stand and how concentrated they are willing to be. The earlier framework makes this step one. Without it no recommendation can be right for a specific person.

### What the research says matters most

Two surveys back the list. A survey of 344 buy-side analysts (Brown, Call, Clement and Sharp, 2016) found annual and quarterly filings more useful than earnings calls and management guidance for their recommendations. A separate survey of 365 sell-side analysts by the same authors (2015) found industry knowledge to be the single most useful input. So filings are a sound base. What is missing is the cross-checking and the method.

This list is the public-information part of what professionals use. It leaves out what funds pay for or get through access: meetings with management, expert and customer interviews, and purchased data such as card spending or web traffic.

## Validation check, added November 25

The user asked whether steps 1 to 9 and the source list are standard practice and whether they are effective. They are two different questions.

- **Standard: yes.** The CFA Institute curriculum describes equity valuation as five steps: understand the business, forecast performance, choose a valuation model, turn forecasts into a valuation, apply the conclusion. The nine steps here are those five plus four practitioner additions (number-quality checks, management scorecard, countercase, falsifiers). The nine come from the earlier project's 18-step framework, which is the same method that project ran.
- **Effective at finding undervalued companies: not shown.** Most professionals who follow this process trail the index. The earlier project produced two directional calls, both wrong, and no scored forecast. Two calls prove nothing either way, which is itself the failure: the design could not be tested.
- **Why it could not be tested.** Each run was a slow, costly deep report on one company, most output was withheld by its own gates, and backtests of an AI model on past periods are contaminated because the model already knows what happened.
- **What research supports.** A replication of 452 published return signals found 65% failed and the survivors were smaller than first reported. The better-supported ones are statistical and modest: cheapness combined with profitability and quality, and earnings revisions with the drift that follows earnings news. They work across many stocks, not as a verdict on one.

**Change to the design.** Reverse the order. Start with systematic signals across every company, computed from figures only and tested on thousands of past company-quarters, which needs no AI and so has no contamination. Use the nine-step AI analysis as a second pass on that shortlist, to explain each candidate and to catch traps. Score every call forward from the first day, in baskets against the index.

## Question B: how to interpret it

The earlier project's framework has 18 steps. For an app they compress to nine, each with a defined output. Steps 2 to 5 are calculations in code. The AI is used where judgment and reading are needed.

| Step | Question | Output | Done by |
|---|---|---|---|
| 1. Business map | How does it make money and who pays? | Plain-language summary with sources | AI, cited |
| 2. Can the numbers be trusted? | Do profits turn into cash? Any warning signs? | Flags, each with its figures | Code |
| 3. Is it a good business? | Returns on capital, margins, cash conversion against peers and its own history | Quality table | Code |
| 4. Does management deliver? | Guidance versus outcome, buyback prices, dilution, pay alignment | Scorecard | Code plus AI reading of the proxy |
| 5. What does the price assume? | What growth and margins justify today's price? | Reverse valuation, with every assumption printed | Code |
| 6. Cases | What do bad, base and good outcomes look like? | Three cases with the drivers that differ | AI proposes drivers, code calculates |
| 7. Countercase | Why might the market be right and this view wrong? | Written challenge | A separate AI step that has not seen the conclusion |
| 8. What would change the view? | Two to four dated, measurable conditions | Falsifiers and a review date | AI proposes, code tracks |
| 9. Conclusion | What follows, and for whom? | A conditional statement, never a bare "buy" | Built from the record above |

### The warning-sign checks in step 2

- **Cash conversion:** operating cash flow divided by net income. The earlier project flagged below 0.8.
- **Receivables or inventory growing faster than sales.**
- **Accruals:** the gap between profit and cash. High accruals are linked to weaker later results, but they also rise with fast sales growth, so a high reading is a prompt to look, not proof.
- **Beneish M-score:** eight ratios that estimate the chance of manipulated earnings. It is probabilistic and does not apply to banks.
- **Piotroski F-score:** nine signals of financial strength. Evidence is weaker for large companies.
- **Share-based pay as a share of revenue**, and free cash flow after deducting it.
- **Hard events:** restatement, auditor change, late filing, going-concern language.

These are shown as flags with their inputs. None of them is a verdict.

### Lessons from the earlier project that the design must keep

1. **Code does the arithmetic. The AI must still choose the method openly.** The earlier project fixed the arithmetic but let defaults pick the horizon and discount rate. One company's result moved from −58% to +14% by changing two defaults. Every choice that moves the answer must be stated and shown.
2. **Print the exit multiple.** Terminal value was typically 76% of the valuation, and its implied multiple ranged from 9 to 27 without ever being shown.
3. **Start from what the price assumes.** Reverse valuation is more robust than a single "fair value", and published price targets have a poor record (about 45% average error in the cited literature).
4. **Growth must be paid for.** 65% of saved scenarios assumed growth that the reinvestment could not fund.
5. **No probabilities or confidence scores until they are measured.** State cases, not percentages.
6. **Form the view before seeing consensus**, then compare. This guards against anchoring.
7. **Checks must test correctness, not only consistency.** The valuation and market challenge roles existed on paper and were never run.
8. **Table extraction from documents is unsolved.** Prefer structured figures; treat numbers lifted from document tables as unverified.
9. **Be honest about the record.** The earlier project's directional calls were 0 for 2 and no forecast was ever scored. Most professional funds trail the index. Kea's default answer should be that the index is hard to beat.

## The architecture

```mermaid
flowchart TD
  subgraph L1[1. Evidence file per company]
    A1[Filings and figures] --> EF[Dated, sourced items<br/>with rights flags]
    A2[Red-flag events, insiders, 13F, short interest] --> EF
    A3[Peers, industry averages, economy] --> EF
    A4[Licensed: price, estimates, transcripts, news] -.when licensed.-> EF
  end
  subgraph L2[2. Calculation layer, no AI]
    EF --> C1[Number-quality flags]
    EF --> C2[Business-quality table]
    EF --> C3[Management scorecard]
    EF --> C4[What the price assumes]
  end
  subgraph L3[3. AI analyst steps, bounded]
    C1 & C2 & C3 & C4 --> S1[Business map]
    S1 --> S2[Cases and drivers]
    S2 --> S3[Countercase, separate reviewer]
    S3 --> S4[Falsifiers]
  end
  subgraph L4[4. Decision record]
    S4 --> DR[Frozen record:<br/>inputs, choices, conclusion, date, price]
    DR --> O1[Analyst card in the app]
    DR --> O2[Ideas list, same for everyone]
    DR --> TR[Track record, scored later]
  end
  U[The person: holdings and mandate] -.relevance only.-> O1
```

### Layer 1: evidence file

One file per company. Every item has a source, a date, a tier (company statement, regulator record, licensed data, news) and the rights flags Kea already uses (`model_use`, `excerpt_display`, `derivative_display`). An item the AI is not allowed to read is never sent to it.

### Layer 2: calculation layer

Plain code, run in the nightly build described in `docs/DATA-PLATFORM-PROPOSAL.md`. It needs no AI and no paid data, so it can cover every listed company. The earlier project has working versions of most of it (`tools/forensic.py`, `reinvestment.py`, `guidance.py`, `management.py`, `engine.py`, `expectations.py`). `docs/TEAM.md` forbids runtime links to that repository, so reuse means a reviewed copy, and that is the integration owner's call.

The reverse valuation needs a share price. Until a price licence exists, it can run on the owner's private feed or on a price the user types in.

### Layer 3: AI analyst steps

Four bounded jobs per company, not a free-roaming agent. Each has a fixed input packet, a strict output shape and Kea's existing evidence checks. The countercase is written by a separate step that does not see the conclusion.

**Cost.** The earlier project's full run cost a median of $2.24 per company. Covering 6,000 companies every quarter at that price is out of reach. Three things bring it down:

- Run AI steps only for companies someone holds or follows, and on request.
- Produce one analysis per company per quarter and share it with every user.
- Feed the AI the calculated tables from layer 2 instead of raw documents. About 45% of the earlier project's input was repeated text.

Kea's API budget today is $20 in total, so even this needs a spending decision from the user.

### Layer 4: decision record and outputs

The record is built before any prose and then frozen with its date and the price at the time.

- **Analyst card** on each company page: number-quality flags, business quality, what the price assumes, the three cases, the countercase and what would change the view.
- **Ideas list:** companies that pass stated screens and have a completed card, shown with the reasons. The same list for every user.
- **Track record:** every conclusion is scored against the index later and the results are published, good and bad. A picks feature without this is not credible.

Suggested labels follow the earlier project's final design: *research conclusion*, *conditional candidate* ("attractive if you need X return over Y years and can accept Z loss"), *fails a stated requirement*, *not assessable*. It also shows the alternatives, including cash and a broad index fund.

## Recommendations and the law

This section reports what the research found. It is not a legal opinion.

| Level | Example | Position |
|---|---|---|
| 1. Published opinion, same for everyone | An analyst card, a rating, an ideas list | U.S. law excludes genuine publishers of general, regular financial publications from adviser registration. The Supreme Court set this out in *Lowe v. SEC* (1985), and a federal court applied it to Seeking Alpha in 2024. |
| 2. Relevance to you | "Two of your holdings have new warning flags" | Still the same research for everyone, filtered by what you hold. Law firm commentary warns that tailored analytics are getting more scrutiny. |
| 3. Advice to you | "Sell half your position in X" | This is personalised advice. Services that do this are registered investment advisers with duties on suitability and disclosure, per SEC staff guidance from 2017. |

**Recommendation:** build level 1, design level 2 with care, and speak to a securities lawyer before any level 3 feature. Kea's own `docs/APP-STORE-READINESS.md` already says a disclaimer is no substitute for that analysis.

## Order of work, cheapest first

| Phase | What | New cost |
|---|---|---|
| A | Number-quality flags, hard red-flag events, insider and 13F ownership, business-quality table, management scorecard, for all companies | None beyond the nightly build |
| B | Let the AI read what Kea already stores (financial history, insider data, layer 2 tables); produce analyst cards for followed companies | AI spend, capped |
| C | Reverse valuation and cases, once a price source is settled | Price licence for public use |
| D | Decision records, ideas list and the published track record | AI spend |
| E | Transcripts, estimates and news as each is licensed | Vendor contracts |
| F | Mandate and personalised options | Legal review first |

## Decisions that are the user's

1. Whether to reverse the "no tools or orchestration" and "no ratings or picks" decisions in the current docs.
2. Whether estimates and holdings may be shown to the AI.
3. An AI spending limit for phase B.
4. Whether to reuse code from the earlier project, and who reviews the copy.
5. When to take legal advice on levels 2 and 3.

## Not verified

- FINRA short-interest data: availability, cost and reuse terms.
- Reuse terms for Damodaran's data, the *Base Rate Book*, and Treasury, BLS and BEA series.
- Any price for estimates, transcripts or news.
- Whether the earlier project's code runs unchanged on Kea's data.
- The earlier project's digest came from a subagent's read of that repository; file paths are cited but I did not reread each file myself.
- Academic findings are quoted as the earlier project and search summaries reported them, not from the papers.

## Sources

Earlier project: `research/ANALYST-PROCESS-FRAMEWORK.md`, `research/2026-07-21-dcf-methodology-research.md`, `research/2026-08-04-analyst-practice-and-success-metrics.md`, `evals/2026-08-04-where-the-valuation-leaks.md`, `evals/2026-08-05-the-multiple-nobody-chose.md`, `docs/02-analysis-methodology.md`, `docs/04-data-sources.md`, `docs/08-usage-boundary-policy.md`, `docs/20`, `docs/22`, `docs/25`.

Kea (`gpt/product-focus-08`): `docs/PRIVATE-ASSISTANT-API.md`, `docs/RESEARCH-PIPELINE.md`, `docs/MARKET-HISTORY.md`, `docs/APP-STORE-READINESS.md`, `docs/SEEKING-ALPHA-RESEARCH-ENGINE.md`, `docs/WORKFLOWS.md`, `backend/assistant_runtime.py`, `backend/owner_analyst.py`, `backend/owner_stock_screen.py`.

Web:
- [Lowe v. SEC, 472 U.S. 181](https://www.law.cornell.edu/supremecourt/text/472/181)
- [Greenberg Traurig on the Seeking Alpha ruling](https://www.gtlaw.com/en/insights/2024/8/no-need-for-seeking-alpha-to-seek-registration)
- [Katten on the Seeking Alpha ruling](https://katten.com/insights/advisories/judge-dismisses-case-against-seeking-alpha-implications-for-publishers-of-financial-information)
- [Wilson Sonsini on information providers and analytics](https://www.wsgr.com/en/insights/informationor-advice-sec-regulation-of-information-providers-may-expand-to-include-providers-of-innovative-investment-analytics.html)
- [SEC staff guidance on robo-advisers, 2017](https://www.sec.gov/newsroom/press-releases/2017-52)
- [SEC insider transactions data sets](https://www.sec.gov/data-research/sec-markets-data/insider-transactions-data-sets)
- [SEC Form 13F data sets](https://www.sec.gov/about/dera_form-13f)
- [FRED API terms of use](https://fred.stlouisfed.org/docs/api/terms_of_use.html) and the [2024 terms update](https://news.research.stlouisfed.org/2024/06/weve-updated-our-terms-of-use-action-requested/)
- [Beneish M-score](https://www.wikipedia.org/wiki/Beneish_M-score) and [Beneish, Lee and Nichols (2013)](https://ideas.repec.org/a/taf/ufajxx/v69y2013i2p57-82.html)
- [CFA Institute: where analysts look beyond management](https://blogs.cfainstitute.org/eic/2015/08/25/where-should-analysts-look-for-unique-insights-beyond-company-management/)
- [Intrinio estimates](https://intrinio.com/estimates)
- [Quiver Quantitative API and plans](https://api.quiverquant.com/)
- [Stop Overvaluing Multi-Agent Debate (2025)](https://arxiv.org/html/2502.08788v3)
- [Talk Isn't Always Cheap: failure modes in multi-agent debate (2025)](https://arxiv.org/html/2509.05396v2)
- [TradingAgents multi-agent framework, authors' own results](https://arxiv.org/abs/2412.20138)
- [Chinese model API pricing, November 2026](https://mofcloud.com/blog/2026-11-19-chinese-llm-api-pricing)
- [Model price and benchmark comparison, October 2026](https://9io.ai/blog/llm-api-pricing-benchmarks-comparison)
- [Open and closed models on financial analysis](https://sec-api.io/resources/open-source-vs-closed-source-ai-models-for-financial-analysis)
- [The hidden cost of model routing](https://towardsdatascience.com/the-hidden-cost-of-llm-routing-why-switching-models-costs-more/)
- [DeepSeek API pricing](https://api-docs.deepseek.com/quick_start/pricing)
- [Alibaba Model Studio (Qwen) pricing](https://www.alibabacloud.com/help/en/model-studio/model-pricing)
- [Claude API pricing](https://platform.claude.com/docs/en/about-claude/pricing)
- [Chen and Sacerdote, congressional trades, NBER w35041](https://www.nber.org/papers/w35041)
- [Congressional leaders' trades, CEPR summary](https://cepr.org/index%2Ephp/voxeu/columns/political-power-and-profitable-trades-us-congress)
- [Congress-tracking funds versus the market, Economics Letters 2025](https://ideas.repec.org/a/eee/ecolet/v250y2025ics0165176525001004.html)
- [Cohen, Malloy and Pomorski, Decoding Inside Information](https://www.nber.org/papers/W16454)
- [Morningstar stock ratings](https://www.morningstar.com/help-center/morningstars-approach-to-investing/morningstars-stock-ratings)
- [CFA Institute, Equity Valuation: Applications and Processes](https://www.cfainstitute.org/insights/professional-learning/refresher-readings/2026/equity-valuation-applications-and-processes)
- [Brown, Call, Clement and Sharp, buy-side survey](https://ideas.repec.org/a/eee/jaecon/v62y2016i1p139-156.html)
- [Hou, Xue and Zhang, Replicating Anomalies](https://nber.org/papers/w23394)

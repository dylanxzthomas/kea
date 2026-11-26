# Kea analyst: build plan

**Status:** plan written November 26, 2026 in the Claude lane, which the user has put in charge of the analyst redesign. The calculation layer is ported to a new package, `backend/analyst/`, with tests. No existing backend file has been changed. The design it describes was tested in `analyst-lab/`; the evidence and reasoning are in `docs/ANALYST-ARCHITECTURE-PROPOSAL.md`. This is not legal advice.

## What is being built

An analyst that rates a company by arguing about the business and leaving the arithmetic to code.

1. **Evidence file.** Code assembles one dated file per company: figures, ratios, valuation, the company's own past multiples, insider trades, red-flag events, and every other source Kea holds.
2. **Lead analyst.** An AI model argues three cases (bear, base, bull). Each states earnings growth, the return on new investment and how many years the company's advantage lasts, with the evidence for each.
3. **Challengers.** A forensic checker attacks the numbers. An opposing analyst argues whichever way the lead is most likely wrong.
4. **Chair.** A fourth role weighs the challenges and commits to final cases. It can move the rating only by changing a number and saying why.
5. **Calculation.** Code turns the final cases into a value, a return for each holding period, a rating against the company's risk-adjusted required return, and buy-below and avoid-above prices.
6. **Record.** Every rating is frozen with its price, cases and evidence hash, and scored against the market later.

## What the tests settled

| Decision | Basis |
|---|---|
| Four roles, not one analyst and not a six-seat council | A blind judge preferred the four-role write-up on 26 of 30 companies. It beat the council on 4 of 5 at half the cost. |
| Code calculates the rating from stated cases | Free-text ratings hid their key assumption. Calculated ratings exposed it within one run. |
| The analyst never picks a multiple | When models guessed the future multiple, Claude models leaned negative and DeepSeek positive on the same evidence. |
| The multiple comes from growth, returns and durability | Standard value-driver model. With it, two Claude models landed within one rating step on 29 of 30 companies. |
| Risk sits in the required return, set by code | A single required return favoured low-multiple cyclical companies and lenders. |
| One analysis serves every holding period and target return | Code derives 1, 3, 5 and 10 years from the same cases at no extra model cost. |
| Head-to-head judging ranks setups; the rubric is only a floor | The rubric scored every setup alike. |
| The label comes from rank; conviction comes from fixed checks | The absolute scale swings with one convention; the order of companies does not (0.994). |
| The design holds on companies it was not tuned on | Hold-out set of thirty, run once: all seven conditions fixed in advance passed. |

## What is not settled

- **Whether the ranking is right.** Figures-only history checks on 219 companies found the value model's mechanical ranking behaved like a cheapness sort (0.87) and, over the last three fiscal years, its top third did worse than its bottom third (rank correlation with outcomes -0.17). Year by year it helped in the one falling year and hurt in the three rising ones. Signals about change (revenue growth, improving margins) were positive in three of four years. On this evidence a valuation-only rating should not be shown to users as Buy or Avoid.
- **Signals about change are missing from the rating.** Estimate revisions, momentum and insider buying have research support. Testing and adding them needs a price history across many companies.

- **Whether the analysis adds anything over a cheapness screen.** The ranking correlates 0.64 with a plain sort by price-earnings ratio on the hold-out set.
- **Conviction for a single analyst.** 26 of 30 came out high on the hold-out set, which is too lenient to be useful.

- **Whether the ratings beat the market.** Only the track record can show this.
- **The market calibration.** The model treats 20 years of advantage as what the market's multiple normally pays for. The analysts argue for about 10. This one convention decides where the Buy and Avoid lines fall: the same cases give 15 Strong Buys at 10 years and one at 20. The ranking of companies is stable across it. Ratings are recorded under 10, 15 and 20 years so the record can show which holds up.
- **The risk scale.** The points for losses, unstable margins, falling revenue and debt are a convention.
- **Rating thresholds.** Two and six points either side of the required return are placeholders.
- **Cheaper models.** DeepSeek V4 Pro was slow and overran its output limit. Haiku used four times Sonnet's output. Neither is proven in any role.
- **Short holding periods.** Under a year needs a different method and data Kea does not have.

## The historical test to run once price data exists

The two history checks in the proposal were too small to settle anything. With a licensed price history the same test becomes meaningful, and it should be run before any rating reaches a user.

- **Universe:** every company in Kea's store with the figures, at every fiscal year end for which prices exist. Include companies that later failed or were delisted if the feed has them.
- **Signals, fixed in advance:** the value model with mechanical inputs; earnings yield; return on equity; revenue growth; price momentum; change in margin; insider buying.
- **Outcome:** total return over the next one and three years, against the market's.
- **Pass:** a signal's rank correlation with outcomes is positive in most years and across market conditions, not on average only.
- **No AI in this test.** A model already knows what happened in past years, so its judgment can only be tested forward, through the frozen records.

## Build order

| Step | What | Depends on |
|---|---|---|
| 1 | Move the evidence builder into the backend, reading the full SEC store for every company, not thirty | Integration owner's agreement to change `backend/` |
| 2 | Add free evidence: filing text and footnotes, fund holdings (13F), short interest, red-flag events (restatements, auditor changes, late filings), SEC comment letters | SEC contact header for fetching; FINRA terms check |
| 3 | A licensed price feed with history. It replaces the single public web page, makes scoring possible, and allows a proper historical test of value, quality and change signals across many companies before any rating is shown to users | Vendor contract |
| 4 | The four roles and the calculation, run as batch jobs when a filing or event arrives, one analysis per company shared by all users | Steps 1 and 3 |
| 5 | The track record: freeze on every run, score monthly, publish good and bad | Step 3 |
| 6 | App views: company analysis, holding-period selector, target-return filter, buy-below and avoid-above prices, the cases and what would change them | Step 4 and the legal check |
| 7 | Licensed evidence as each contract lands: analyst estimates, transcripts, news | Vendor contracts |
| 8 | A separate short-term view (six months to a year) built on estimate revisions, momentum and upcoming events | Step 7 |

## What moves from the lab

| Lab file | Becomes |
|---|---|
| `evidence.py`, `key.py` (evidence parts) | The evidence builder |
| `model.py`, `scenarios.py`, `conviction.py` | The calculation layer, already ported to `backend/analyst/`. Pure functions, no model calls. |
| `roles.py` | The four role prompts |
| `check.py` | The figure checker, run on every write-up before it is stored |
| `track.py` | The track record |
| `providers.py` | Replaced by the backend's own provider layer and budget ledger |

`docs/TEAM.md` forbids runtime links between repositories and assigns `backend/` to the GPT lane, so this is a reviewed copy made with the integration owner.

## Cost

Measured in the lab on Claude Sonnet 5.5, at list API prices, without batch pricing or caching:

- One analyst: about $0.12 a company.
- Four-role team: $0.34 a company and about three minutes, on the final version.

Batch pricing halves Claude costs for work that can wait, which this can. At roughly $0.17 a company after batch pricing, a full pass over 6,000 companies is on the order of $1,000, and most companies need a new analysis only when they file. These are estimates built on thirty companies.

## Decisions for the user

1. Decided November 26: the Claude lane adds new files only (`backend/analyst/`), and the GPT lane wires them in (`tasks/GPT-ANALYST-01-WIRING.md`).
2. A price data licence.
3. A monthly model budget.
4. A securities lawyer's view on: the words Buy and Avoid, published buy-below prices, and the target-return filter, which is closer to personalised advice than a published rating.
5. Whether to verify the Alibaba account so Qwen can be tested.

## Rules the build must keep

- No rating without a price, a required return and stated cases.
- No figure in a write-up that the checker cannot trace to the evidence file.
- "Cannot rate" only for a named data gap.
- Every rating shows its holding period, its required return and what would change it.
- Personas in the app are presentation only and are labelled as AI.
- Nothing personal goes to a model provider without a decision on where it is processed.

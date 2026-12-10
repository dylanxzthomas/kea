# Kea Analyst v2: a deeper, broader and more personal analyst

**Status:** proposed design, not built. Written December 10, 2026 by the Claude lane, which owns the analyst redesign.
**Supersedes nothing yet.** The v1 analyst in [the analyst design doc](../design/analyst.md) stays the live system until each phase below passes its test.
**Not legal or investment advice.** The personalization section names a regulatory boundary that needs counsel before it ships.

---

## 1. Summary

Kea v1 is a careful single-strategy analyst. It reads a company's filings and news, names the three to five variables that decide its value, argues bear, base and bull cases with four AI roles, and lets code turn those cases into a value, an implied return, a rank label and a conviction. Every quote and figure is checked against its source. It covers 61 prepared companies plus any SEC filer on demand. On the one free test of rightness available, it ranked companies no better than a plain cheapness sort.

v2 keeps v1's two core rules: the model argues and code calculates, and nothing ships without a check fixed in advance. It adds five things:

| | v1 today | v2 target |
|---|---|---|
| **Knowledge** | One eight-rule doctrine, applied the same way to every company | A curriculum: doctrine plus about 24 sector playbooks, a base-rate library computed from data, a library of graded example cases, and a memory for each company that carries across runs |
| **Strategies** | One value-driver valuation; three code lenses that re-rank but never change the call | About 12 strategy modules, each a tested rule set with its own track record. A house view blends value with signals about change, using weights fixed out of sample |
| **Analysis** | Four roles in a fixed order; one valuation method; loss-makers do not repeat | A planner that decides what to research, agents that call tools (filings search, figures queries, peer comparison, a calculator), a panel of five specialist challengers, a suite of valuation methods that cross-check each other, and a code-set starting point for loss-makers |
| **Breadth** | 61 deep plus on-demand; refreshed by hand or by a queue | Three tiers: about 300 deep memos refreshed on events, about 3,000 code-only quick reads, and the rest on demand |
| **Personal** | The same call for everyone; a target-return check | A profile (goals, horizon, risk, preferred strategies, exclusions, knowledge level) and the linked portfolio decide what Kea surfaces, how it explains itself and what it watches. The call itself stays impersonal (see section 9) |

The first thing to build is not a model change. It is the data needed to tell whether any of this works: a point-in-time store and a display-licensed daily price. Every later phase is judged against it.

---

## 2. Where v1 stands, and what it gets wrong

The full description is in [the analyst design doc](../design/analyst.md). The facts that shape v2:

1. **The evidence is narrow.** SEC figures, filing text, results releases, insider trades, one transcript source (Alpha Vantage, personal use only), and a code fan-out news search. There are no estimates or estimate revisions, no positioning data (13F, short interest), no licensed price history and no industry data.
2. **Valuation alone did not predict returns.** The history check ranked 60 companies as of three years ago. The model's rank against what happened next scored −0.13. A plain cheapness sort scored −0.12, and the two rankings correlated 0.89 ([proposal](../ANALYST-ARCHITECTURE-PROPOSAL.md#history-check-the-one-test-of-rightness-available-and-it-did-not-support-the-model)). It put the period's biggest winners last. Signals about change (estimate revisions, momentum, insider buying) have research support and are absent.
3. **The thinking is generic.** v1 gives every company the same doctrine and the same role prompts. The driver-first step fixed part of this, but a semiconductor supplier and a regional bank still get the same questions until the driver map is drawn.
4. **Loss-makers do not repeat.** For Rivian, four runs on the same evidence spanned 4.96% to 8.14% implied return, because each run chose its own normal margin and then a growth rate on top of it ([build plan](../ANALYST-BUILD-PLAN.md#next-a-starting-point-set-by-code-for-companies-with-no-earnings-specified-not-run)).
5. **Conviction barely separates.** For a single analyst on the hold-out set, 26 of 30 came out high.
6. **Refresh is manual and every run starts from zero.** `backend/analyst/refresh.py` decides when a memo needs redoing (new 10-K/10-Q/release, a passed check-by date, a 10% price move), but nothing calls it; today a memo is redone only when a user asks after seven days. No memory carries between a company's runs either. A refresh pays for the whole memo again (about $3.40 for a two-run memo) and can drift without saying why.
7. **No feedback reaches the analyst.** The track record freezes calls but cannot score them without licensed prices, and nothing feeds a score back into the prompts, playbooks or weights.
8. **It is the same for everyone.** Onboarding collects experience, goals, horizon, risk comfort, holdings and a watchlist. The chat reads them to set tone and order (`supabase/functions/kea-chat/chat.ts`); the memo pipeline reads none of them, and the linked brokerage never reaches the analyst.
9. **Some numbers go unchecked.** Figures that appear only in prose, and every figure in a chat reply, are not checked against the evidence or the desk.
10. **Labels rank against a frozen baseline.** `published/ranking-baseline.json` holds 60 figures-only gaps frozen on November 26 and never repriced, so a company's label can move because the baseline is stale.

---

## 3. Goals, measures and non-goals

Each goal has a measure. A phase ships only when its measure passes a test that was written and committed before the run, the same rule v1 followed.

| Goal | Measure | Bar |
|---|---|---|
| **G1 Better reasoning** | A blind judge from another model family, plus a human rubric panel, compares v2 and v1 memos on the same company and date | v2 preferred in at least 70% of pairs, in both presentation orders |
| **G2 Right more often** | (a) Driver forecasts against the next reported quarter. (b) Call returns against the sector benchmark, forward only. (c) Code strategies backtested point in time | (a) Beats a naive "same as last quarter" forecast on mean absolute error. (b) Reported with confidence intervals; no claim until 12 months of data exist. (c) Each strategy beats its benchmark out of sample after costs, or it is shown only as a lens |
| **G3 Broader** | Companies with a current deep memo, a quick read, or on-demand only | 300 / 3,000 / any SEC filer with three years of results |
| **G4 More strategies** | Strategy modules live, each with a published rule set and backtest | 12 |
| **G5 Personal** | Users who set a profile; open rate of personalized digests compared with generic ones | Profile set by at least 60% of onboarded users; digest open rate up in an A/B test |
| **G6 Honest** | Share of figures in the prose, not only the cited figures, that trace to evidence; repeat spread between runs | 100% traced; repeat spread inside the calibration band for at least 90% of companies, loss-makers included |
| **G7 Affordable** | Model and data cost per deep memo, per refresh and per quick read | At most $6, $1.50 and $0.05 |

**Non-goals.** Intraday or real-time signals, options, crypto, automated trading or order placement, claims to private information, and individual instructions to buy or sell based on a person's finances (section 9).

---

## 4. Architecture

```mermaid
flowchart TB
  subgraph Data["1. Point-in-time data platform"]
    SEC[SEC filings, XBRL, 8-K, Form 4, 13F, 13D/G]
    PX[Licensed daily prices and corporate actions]
    EST[Estimates and revisions]
    TR[Transcripts]
    NEWS[News fan-out]
    ALT[Free federal and public data]
  end
  subgraph Know["2. Knowledge"]
    DOC[Doctrine v2]
    PB[Sector playbooks]
    BR[Base-rate library]
    CL[Case library]
    MEM[Company memory]
  end
  subgraph Sig["3. Strategy engine (code)"]
    STRAT[Strategy modules]
    HOUSE[House-view blend]
  end
  subgraph Res["4. Research agents (AI with tools)"]
    PLAN[Planner]
    AG[Driver research agents]
    PANEL[Challenger panel]
    CHAIR[Chair]
  end
  subgraph Calc["5. Valuation suite (code)"]
    VAL[Value-driver, reverse DCF, DCF, peers, normalized, sum of parts, bank, REIT, loss-maker path]
  end
  subgraph Pub["6. Checks, pooling, publishing, track record"]
    CHK[Checks]
    POOL[Adaptive pooling]
    TRK[Track record and scoring]
  end
  subgraph Pers["7. Personal layer"]
    PROF[Profile]
    PORT[Portfolio analytics]
    RANK[Relevance ranking]
  end
  subgraph App["8. Delivery"]
    KEA[Kea tab, company pages, chat, digest, alerts]
  end
  Data --> Know
  Data --> Sig
  Know --> Res
  Sig --> Res
  Res --> Calc --> Pub
  Sig --> Pub
  Pub --> Pers --> App
  TRK -. feedback .-> Know
  TRK -. weights .-> HOUSE
```

The layers follow one direction. Code owns every number. Models own the arguments about a business and the words a reader sees. The dotted lines are the learning loop (section 5.6): scored results change the playbooks, base rates, case library and blend weights, never a live call in place.

Where it runs: today the analyst runs on the private Mac and the Supabase sync job copies results out ([serving design](../design/supabase-and-launch-serving.md)). v2 moves the worker to a hosted queue worker (section 12). The Mac becomes optional.

---

## 5. Knowledge: what "training" means for Kea

Kea will not train its own foundation model. For an analyst built on hosted models, "more trained" means four things: what it is told (doctrine, playbooks), what it is shown (base rates, examples, memory), what it is scored on (evaluation), and a loop that turns scores into better instructions and examples. Fine-tuning comes later and only for narrow extraction jobs (5.6).

### 5.1 Doctrine v2

The eight rules in `analyst-lab/doctrine.md` stay. v2 adds:

9. **State the expectations gap in numbers.** Before arguing a case, compute what the price implies (section 7.4, reverse DCF) and say which driver setting you disagree with and by how much.
10. **Separate the business from the stock.** A grade for business quality (returns, durability, balance sheet) and a grade for the price are reported separately. A good company at a full price is a Hold, said plainly.
11. **Name the regime.** Rates, credit and the industry cycle change what a normal multiple and a normal margin are. Say which phase of the cycle the company's own numbers suggest.
12. **Respect the scoreboard.** If Kea's past calls on this company or its playbook were wrong, say so and say what is different now.
13. **Prefer the cheapest decisive evidence.** One reported competitor number beats ten articles.
14. **Write for the reader you have.** The same analysis is told at the reader's level (section 9.3), and the numbers do not change with the telling.

### 5.2 Sector playbooks

A playbook is a versioned file (`backend/analyst/playbooks/<id>.md` plus `<id>.json`) that seeds the driver map, the research plan and the challenger questions for a kind of business. Each contains:

- **Drivers.** The usual three to six value drivers, each with how it reaches earnings, the reported measure, and the XBRL tag or the custom-tag pattern used to read it.
- **Normal ranges.** Through-the-cycle margin, growth fade and reinvestment ranges, computed from the base-rate library (5.3), not written by hand.
- **Best indicators.** Where the earliest reliable reading of each driver comes from (for example, a semiconductor equipment supplier's customers' capital-spending plans).
- **Specialist checks.** What an industry specialist looks at first: same-store sales and new-unit returns for restaurants, net interest margin and credit costs through a cycle for banks.
- **Valuation method.** Which methods in the suite apply and which do not. Banks are valued on excess return on equity, not free cash flow.
- **Traps and failure modes.** How companies of this kind have died.
- **Data needs.** Which sources the planner should request.

**First set (24, roughly GICS industry groups):** semiconductors; semiconductor equipment; software and SaaS; internet platforms and advertising; hardware with an installed base; IT services; telecom; media and entertainment; retail (general); restaurants and consumer chains; consumer staples brands; autos and EV makers; industrial machinery; aerospace and defense; transportation and logistics; energy producers; utilities; REITs; banks; insurers; payments and fintech; biotech (pre-revenue); pharma and medtech; pre-profit growth (cross-cutting).

A playbook is chosen by SIC/GICS mapping and confirmed by the planner. Mixed businesses (Amazon: retail, cloud, ads) load several playbooks, one per segment, and use the sum-of-parts method.

**How playbooks are written and tested.** A first draft comes from the doctrine, public professional material and the lab's 61 evidence files. It is then tested: run the driver map with and without the playbook on six companies in the group not used to draft it. The playbook ships if a blind judge prefers the playbook version for at least four of six, and the driver history test (v1's twelve-quarter check) finds at least as many consistent drivers.

### 5.3 Base-rate library

Code computes base rates from the point-in-time store and refreshes them each quarter. Each one is stored with its sample, its period and its spread:

- Revenue growth persistence by size band and starting growth (how often 30% growers are still at 20% three years later).
- Margin mean reversion by industry and starting percentile.
- Return on invested capital persistence by industry.
- Guidance accuracy by company and by management team, read from transcripts and results releases (the management scorecard).
- Dilution rates, buyback follow-through, and how often a stated capital-return plan was carried out.
- Earnings surprise drift, and post-event drift by event type, from licensed prices.
- How often companies in each playbook ran short of money, and on what warning signs.

The analyst is given the base rates for its company's playbook and size band, and must state where its cases sit against them. A case outside the 90th percentile needs a named reason (doctrine rule 5).

### 5.4 Case library

Every published memo is graded (section 10). High-grade memos and instructive failures go into a case library, indexed by playbook, situation (turnaround, cyclical peak, new product cycle, loss-maker, regulatory decision) and outcome. When a new run starts, the planner retrieves two or three similar past cases as worked examples: what the analyst argued, what happened, and what the grader said. Failures are shown with their lesson. This is how Kea learns from its own record without fine-tuning.

Contamination rule: a case may be shown only if its outcome is known as of the run date. Backtest runs see only cases closed before their simulated date.

### 5.5 Company memory (the dossier)

A dossier is stored per company and versioned with every run:

- The current driver map and each driver's reading history.
- The last published cases, call, conviction and change conditions.
- Open questions the analyst could not answer, and what would answer them.
- Management's statements and guidance with dates, so a later quarter can check them.
- A changelog: what changed between versions and why the call moved or did not.

A refresh starts from the dossier and the new evidence since its date (a "diff run"). It re-argues only the drivers the new evidence touches, and must explain any change in the call in terms of a driver. This makes refreshes cheaper (target $1.50 against about $3.40 today). It also stops silent drift: a call cannot move without a stated cause.

A full re-run from zero is forced every fourth refresh, or when the diff run's challengers say the driver map itself is wrong.

### 5.6 The learning loop

```
publish → freeze (track record) → score (driver forecasts quarterly, returns over time)
   → grade (blind judge + rubric) → update:
        base rates        (automatic, quarterly)
        case library      (automatic, after grading)
        playbooks         (proposed edit + A/B test, human-approved)
        prompts           (proposed edit + held-out eval, human-approved)
        house-view weights (re-estimated yearly, out of sample, frozen before use)
```

- **Driver forecasts give fast feedback.** Returns take years to score. Each memo also states, for every driver, its expected reading at the next report (for example "Data Center revenue $115–125B"). These are scored when the quarter is reported. That gives hundreds of scored predictions a quarter at no model cost, and it measures the part the analyst is responsible for: understanding the business.
- **Prompt and playbook changes go through the same gate as code.** A proposed edit is run on a held-out set against the current version. It ships only if it wins on a measure fixed before the run. Automated prompt search (DSPy-style optimizers) may propose edits; a person approves them.
- **Fine-tuning is limited to extraction.** The Haiku-class readers that pull a driver's value from a document and verify a quote are the one place a small fine-tuned model may pay off: high volume, a checkable answer and a cheap label (the verified quote). Judgment roles stay on general models.

### 5.7 Contamination: the model already knows what happened

A hosted model trained through mid-2026 knows how 2023 turned out. Any backtest of the AI parts on a period before the model's training cutoff is contaminated, whatever the prompt says. Rules:

1. AI-in-the-loop backtests run only on periods after the model's stated training cutoff. Until enough such periods exist, the AI parts are judged on forward results and on driver forecasts.
2. Code-only strategies (section 6) may be backtested over long histories. Their inputs are point-in-time and no model is involved.
3. Masked replays (company names, tickers and dates hidden) are allowed for testing reasoning quality, not for claiming returns. Masking reduces recall of outcomes but does not remove it.
4. Every reported backtest states which of these applies.

---

## 6. Strategy engine

### 6.1 What a strategy is

A strategy is a module with a fixed, published rule set, written in code, and an explanation template Kea speaks in its own voice. The v1 lenses (quality compounders, deep value, dividend growers in `backend/analyst/lenses.py`) are the first three. v2 makes strategies first-class:

```python
class Strategy(Protocol):
    id: str                       # "quality-compounder-v2"
    name: str                     # shown to readers
    horizon_years: tuple[int,int] # where it is meant to work
    data_needs: set[str]          # "sec_figures", "prices_daily", "estimates", "13f", ...
    def score(self, company: PITSnapshot) -> StrategyScore: ...
        # value in [0, 1] or None when not computable, the rule results behind it,
        # and the figures used, each with its source and as-of date
    def explain(self, score: StrategyScore, reader: ReaderLevel) -> str: ...
```

Each strategy carries its evidence: the published research it comes from, Kea's own point-in-time backtest (period, universe, costs, benchmark, result), and its live forward record since it was frozen. The app shows all three.

### 6.2 The modules

| # | Strategy | Rule outline | Data | Status |
|---|---|---|---|---|
| 1 | **Intrinsic value** | v1's value-driver model: implied return against required return from the argued cases | Memo | Built (v1) |
| 2 | **Market-implied expectations** | Reverse DCF: the growth and duration the price assumes, compared with base rates and the analyst's base case | Prices, figures | Partly built: `crosscheck.py` shows a reverse DCF beside the call but it does not feed the call |
| 3 | **Quality compounder** | Return on capital above 15% for 5 of 7 years, low leverage, steady growth; v2 adds reinvestment rate and margin stability | SEC | Built (v1 lens), extend |
| 4 | **Deep value** | Implied return well above required, price below buy-below; v2 adds an asset floor and a check against value traps (falling estimates, falling returns) | Memo, estimates | Built (v1 lens), extend |
| 5 | **Dividend growth** | 10 years of rising dividends, payout under 70% of free cash flow, balance-sheet room | SEC | Built (v1 lens) |
| 6 | **Growth at a reasonable price** | Expected growth from the base case and estimates, set against the multiple, with quality floors | Memo, estimates | New |
| 7 | **Earnings revision** | Direction and breadth of estimate changes over 1 and 3 months, and surprise history | Licensed estimates | New, needs data |
| 8 | **Price momentum with fundamentals** | 12-minus-1-month strength, kept only where driver direction is improving | Licensed prices | New, needs data |
| 9 | **Insider and owner signals** | Clustered open-market insider buying, 13D activism, buyback follow-through | Form 4, 13D/G, SEC | Partly built (Form 4 in evidence) |
| 10 | **Following an investor** | Disclosed 13F positions and changes for a chosen manager, read through Kea's memos, labeled 45 days late | 13F | New, free data |
| 11 | **Cyclical recovery** | Normalized through-cycle earnings against the price, at a trough in the playbook's cycle indicators | SEC, playbook | New |
| 12 | **Special situations** | Spin-offs, post-bankruptcy equity, large buyback launches, index deletions, with base-rate drift | SEC 8-K/10-12B, prices | New |

Strategies that need data Kea does not have (7, 8) are built against the point-in-time store first and stay hidden until the data is licensed.

### 6.3 The house view

v1's label is the value rank alone, and valuation alone failed the history check. v2's call is a blend:

```
house_score = w_value · rank(intrinsic value + expectations gap)
            + w_change · rank(revisions, momentum-with-fundamentals, insider signals)
            + w_quality · rank(quality composite)
            − penalties (value-trap flags, funding-risk flags, failed checks)
```

- The weights are estimated once a year on the point-in-time store over a training window. They are frozen, published, and tested on the following out-of-sample window before use. They are never tuned on the period they are scored on.
- The label still comes from rank (top 10% Strong Buy, and so on), because rank is the stable part (v1 finding).
- Conviction adds two checks to v1's: the value and change components agree in direction, and the valuation methods in the suite (7.4) agree within a band. Conviction then separates better than "26 of 30 high".
- The memo shows the breakdown: "Kea rates this a Buy: the value case is strong (top 15%), estimates are rising (top 30%), quality is average."

### 6.4 Regime awareness

A small code-only regime monitor (rates, credit spreads, the yield curve, and earnings-revision breadth from FRED and the licensed feed) tags the current regime. Strategy evidence is reported by regime ("momentum has worked in 9 of the last 12 years; it failed in sharp reversals"). The regime does not switch weights automatically. It is context for the reader and for the analyst's rule 11.

---

## 7. The research agent

### 7.1 Run outline

```mermaid
flowchart LR
  A[Trigger: schedule, event or user request] --> B[Planner]
  B --> C{Dossier exists?}
  C -- yes --> D[Diff: new evidence since last version]
  C -- no --> E[Full evidence build]
  D --> F[Driver map, seeded by playbook]
  E --> F
  F --> G[Driver research agents, in parallel, with tools]
  G --> H[Blind-spot pass]
  H --> I[Lead analyst: cases from drivers]
  I --> J[Challenger panel, in parallel]
  J --> K[Chair]
  K --> L[Valuation suite, code]
  L --> M[Checks]
  M --> N{Runs agree?}
  N -- no, under cap --> I
  N -- yes or cap reached --> O[Pool, label, conviction, publish]
  O --> P[Dossier update, track record freeze]
```

### 7.2 Roles

| Role | Job | Model class |
|---|---|---|
| **Planner** | Picks playbooks, lists the questions that would change the call, budgets searches per driver, retrieves similar cases | Sonnet |
| **Readers** | Pull a driver's value and a verbatim quote from a document; summarize a page into claims | Haiku (fine-tune candidate) |
| **Driver agents** | One per driver: find the best current reading and its direction from the tools; stop when the reading is current and sourced, or declared unknowable | Sonnet |
| **Lead analyst** | Writes three cases (later, optionally, a five-point distribution) with a setting for every driver, cited | Sonnet or Opus by tier |
| **Forensic accountant** | Attacks the numbers: accruals, capitalized costs, stock pay, adjusted-figure gaps, working-capital swings, restatements | Sonnet |
| **Short seller** | Builds the strongest case that the stock falls, from the same evidence | Sonnet |
| **Industry specialist** | Plays the playbook's specialist: what would an industry insider check first | Sonnet |
| **Base-rate auditor** | Places every case setting against the base-rate library and flags outliers without a named reason | Code first, then Haiku to word it |
| **Bull advocate** | Argues the strongest upside, used only when the lead's base case sits below the market-implied view | Sonnet |
| **Chair** | Weighs the challenges; may move a result only by changing a driver setting and saying why | Opus for deep tier, Sonnet otherwise |

### 7.3 Tools

Agents call tools; they do not receive one fixed evidence dump. Every tool returns data with its source, period and as-of time, so the checks can trace any figure.

| Tool | Returns |
|---|---|
| `figures.query(ticker, metric, periods)` | Point-in-time reported figures and code-computed ratios |
| `filings.search(ticker, query, forms, since)` | EDGAR full-text hits with passage and accession |
| `filings.read(accession, section)` | One section of one filing |
| `transcripts.search(ticker, query, quarters)` | Speaker-labeled passages (licensed source) |
| `estimates.get(ticker)` | Consensus, dispersion and revision history (licensed source) |
| `prices.get(ticker, range)` | Adjusted daily closes and corporate actions (licensed source) |
| `peers.compare(ticker, metrics)` | The same metrics for the playbook's peer set |
| `positioning.get(ticker)` | 13F holder changes, 13D/G, short interest, fails-to-deliver |
| `news.search(ticker, topic, since)` | v1's fan-out: verified-quote claims clustered into events |
| `baserates.get(playbook, metric, start_value)` | The distribution and sample |
| `calc.run(expression or model, inputs)` | A sandboxed calculator for the valuation suite; the only way an agent produces a derived number |
| `dossier.get(ticker)` | Company memory |

### 7.4 Valuation suite

v1 has one method. v2 runs every method the playbook allows and reports where they agree:

| Method | Use | Notes |
|---|---|---|
| Value-driver (v1) | Default for profitable operating companies | Growth, return on new investment, years of advantage |
| Reverse DCF | Every company | What the price assumes; feeds doctrine rule 9. v1 already computes one for display (`backend/analyst/crosscheck.py`); v2 makes it an input |
| Three-stage DCF | Where cash flows are meaningful | Explicit years from the cases, then fade, then terminal |
| Peer multiples | Cross-check only | EV/EBIT and P/E against the playbook's peers, adjusted for growth and returns |
| Normalized earnings | Cyclicals | Through-cycle margin from the base-rate library |
| Sum of parts | Multi-segment companies | One playbook per segment |
| Excess return on equity | Banks, insurers | Book value plus the present value of returns above the cost of equity |
| AFFO multiple and NAV | REITs | |
| Loss-maker path | No trailing earnings | Code sets one starting point; each case states only the end state (revenue per share and net margin in the last year of advantage). This fixes v1's Rivian problem and must pass the test specified in the build plan |
| Survival check | Pre-profit companies | Months of cash against burn and commitments; failing it caps the label at Hold, whatever the valuation says |

Agreement rule: if the methods that apply disagree by more than one label step, conviction drops one level and the memo says which method disagrees and why.

### 7.5 Adaptive pooling

v1 always averages two runs. v2 runs two, then adds runs (up to a cap of four for the deep tier) only while the pooled implied return's spread exceeds the calibration band. It publishes the average and the spread. Disagreement left at the cap is reported and lowers conviction, as v1 does for Rivian.

### 7.6 Event-driven refresh

Every published memo has change conditions, each naming a driver, a measure, a threshold and a date. In v2 they become watchers:

| Trigger | Source | Action |
|---|---|---|
| New 10-Q, 10-K or results 8-K | SEC filing watch (built) | Diff run within 24 hours |
| A change condition's measure is reported | Figures and transcripts | Check the threshold; on breach, a diff run plus a user alert to holders and followers |
| Guidance change in a transcript or release | Readers | Diff run |
| Price move beyond 3 standard deviations in a day, or 25% since the call | Licensed prices | Re-price at once (code only); diff run if it changes the label |
| Insider cluster or 13D | Form 4, 13D | Diff run on the deep tier |
| User request | `analysis_requests` queue (built) | Run, subject to per-user limits |

### 7.7 Memo v2: what the reader gets

New fields on top of the v1 shape (`backend/analyst/published/*.json`):

- `expectations_gap`: the reverse-DCF view in plain words and numbers.
- `business_grade` and `price_grade`, separately.
- `house_view`: the blend breakdown (value, change, quality, penalties).
- `strategy_fits[]`: every strategy's score, rule results and explanation.
- `valuation_methods[]`: each method's value, and whether it agrees.
- `driver_forecasts[]`: expected next-quarter reading per driver, scored later.
- `catalysts[]`: dated events with the driver each one tests.
- `what_would_change_my_mind`: the shortest path to the opposite call.
- `changelog`: what changed since the last version and why.
- `confidence`: the v1 conviction checks plus the new ones, each passed or failed by name.
- `peer_table`: the playbook's peers on the decisive metrics.

The app keeps v1's order (call, implied return, conviction and reasoning first, sources one tap away) per the analysis-first rule.

---

## 8. Coverage

| Tier | What it gets | Size | Refresh | Cost target |
|---|---|---|---|---|
| **Deep** | Full memo, pooled runs, Opus chair, watchers | About 300: every company held or followed by an active user, plus the largest names by market value and attention | Event-driven, at least each quarter | $6 first memo, $1.50 per diff run |
| **Quick read** | Code only: strategy scores, valuation suite with mechanical inputs, figures, a three-sentence Haiku summary labeled as a quick read | About 3,000 US-listed companies with three years of filed results | Weekly prices, quarterly figures | $0.05 |
| **On demand** | A deep memo when a user asks, via the queue | Any SEC filer that qualifies | Then joins the deep tier while anyone follows it | As deep |

Promotion and demotion are automatic: a company enters the deep tier when an active user holds or follows it, or when its quick read flags a large expectations gap. It leaves after 90 days with no followers.

**Estimated yearly model spend** at that size (assumes about six diff runs per deep company per year and batch pricing where latency allows): about 300 × $6 + 1,800 × $1.50 + 3,000 × 52 × $0.002 (re-pricing, code only) + 3,000 × 4 × $0.05 = roughly $5,100. Data licences are separate (section 11). These are planning numbers to be replaced by measured costs in Phase 1.

---

## 9. Personalization

### 9.1 The profile

Collected in onboarding (some is already asked; see the [accounts design](../design/accounts-analytics-growth.md)) and editable in Settings:

| Field | Values | Used for |
|---|---|---|
| Goal | Grow wealth, income, preserve, learn | Default strategies, digest emphasis |
| Horizon | Under 1 year, 1–3, 3–10, 10+ | Which holding-period return is the headline |
| Target return | 6, 8, 10, 12, 15% a year (v1 already computes this) | "Clears your target" flags |
| Risk comfort | Drawdown the user says they can sit through | Which risk facts are shown first |
| Preferred strategies | From section 6 | Lens defaults, discovery ranking |
| Exclusions | Sectors or company types the user does not want | Hidden from discovery, never from their own holdings |
| Knowledge level | New, comfortable, experienced | Explanation depth and vocabulary |
| Interests | Industries and themes | Discovery and digest |

### 9.2 Portfolio awareness (linked brokerage mode)

From the linked SnapTrade positions (built, read-only) code computes:

- Concentration: largest weights, top-five share, single-company risk.
- Exposure: by playbook or sector, by strategy fit, and by factors (value, momentum, quality, size) once prices are licensed.
- Overlap: holdings that move together, from licensed return history.
- Calendar: holdings reporting in the next 14 days, with the driver each report tests.
- Call coverage: for each holding, Kea's call, conviction, last refresh and any breached change condition.
- What-if: the effect on concentration and exposure of trimming or adding a position. Facts only, not instructions.

These are facts about the user's own portfolio, stated as facts. They drive the order of the digest ("two of your holdings report this week; one has a breached change condition") and which memos are refreshed first.

### 9.3 What changes per user, and what never does

| Changes with the profile | Never changes |
|---|---|
| Which companies are surfaced first, in the digest, discovery and alerts | The call, rank, conviction and implied return for a company |
| Which strategy lenses are shown by default | The evidence and the checks |
| Explanation depth, vocabulary, and which figures are shown before others | Any figure |
| Which holding-period return is the headline | Risk disclosures |
| The analyst's greeting and suggested next steps in chat | |

### 9.4 The regulatory boundary

Kea's calls are impersonal research: the same rating for every reader, published on a regular schedule. A US publisher of impersonal investment research can generally rely on the publisher's exclusion from the Investment Advisers Act (*Lowe v. SEC*, 1985). Advice tailored to a person's own finances, such as "you should sell 20% of your NVDA because of your goals", is personalized advice. Offering it generally requires adviser registration and the duties that come with it.

The design keeps to the impersonal side until counsel says otherwise:

1. Personal data changes relevance, order and explanation, never the call (9.3).
2. Portfolio analytics state facts ("NVDA is 31% of this account") and Kea's impersonal view of each company. They do not say what the user should do with their account.
3. The chat analyst can explain a call and the user's exposure. It declines individual buy, sell or sizing instructions, and says why, warmly. The persona is a knowledgeable research partner, not a personal adviser.
4. Copy is reviewed before launch. "For you" means relevant to you, not advice to you.
5. **Gate:** counsel reviews the profile fields, the portfolio panel, the chat guardrails and the marketing copy before Phase 3 ships. If Kea later chooses to register as an adviser, this section is rewritten.

### 9.5 Privacy

Profiles and positions stay in Supabase under row-level security ([Supabase design](../design/supabase-and-launch-serving.md)). Prompts to model providers carry only what the answer needs: tickers and weights, never account numbers or names. **This is a change from today:** the live `kea-chat` function sends the user's first name and self-reported holdings to OpenAI, which conflicts with the build plan's rule that nothing personal goes to a model provider. v2 drops the name and sends holdings only as tickers and weights. Users can see, export and delete their profile. The relevance model is code, not a model trained on user data. Any later training on behaviour needs its own consent.

### 9.6 The conversational analyst (chat v2)

Today's chat (`supabase/functions/kea-chat/`) is a single OpenAI call per message. It gets no tools and no streaming. Its context is the desk, one focused memo digest and the profile. The focused ticker is guessed from the message with a regex, and the reply is checked only for valid actions. v2:

| | Today | v2 |
|---|---|---|
| Context | Desk rows plus one memo digest, chosen by a ticker regex or the first word of a company name | Tools the model calls: `memo.get`, `dossier.get`, `figures.query`, `news.search`, `strategy.scores`, `portfolio.facts` (signed-in user only), `scenario.recompute` |
| What-if | None | "What if data-center growth is 10% lower?" changes one driver setting in a copy of the cases. Code re-runs the valuation and the reply quotes the code's numbers, labelled as the user's scenario, not Kea's call |
| Numbers | Prompt rule only | Every figure in a reply must come from a tool result in the same turn. Code checks this after generation and removes any sentence that fails |
| Delivery | One response after up to 45 s | Streamed tokens. Tool calls are shown as small status lines ("Reading the latest 10-Q…") |
| Memory | The last 40 messages on the device | A short server-side summary of the user's stated interests and open questions, editable and deletable in Settings |
| Guardrails | Prompt text | Prompt text plus a classifier on the draft reply for individualized buy, sell or sizing instructions (9.4). The classifier rewrites the reply or declines |
| One implementation | Python (`backend/analyst/chat.py`) and TypeScript copies that have drifted | One implementation, in the Edge Function or the hosted worker. The other copy is deleted |

Cost bound per reply stays enforced in Postgres (`take_chat_slot`, `record_chat_cost`). Tool calls count toward it.

---

## 10. Evaluation

| Level | What | How | When |
|---|---|---|---|
| L0 Checks | Every quote in its document, every figure traced (prose included in v2), every source returned by a tool, every driver set in every case | Code, every run (v1 built most) | Every run |
| L1 Repeatability | Spread across pooled runs; label and conviction stable | Code | Every run |
| L2 Reasoning quality | Blind pairwise judge from another model family, both orders; a human rubric panel (an investing-club volunteer panel; small, paid if needed) on a monthly sample | Judge plus panel | Each phase gate, then monthly |
| L3 Driver forecasts | Mean absolute error of next-quarter driver readings against reported values, compared with a naive forecast | Code | Quarterly, from Phase 1 |
| L4 Strategy backtests | Point-in-time, after costs, out of sample, by regime | Code, code-only strategies | Each phase gate, then yearly |
| L5 Forward record | Label portfolios (equal-weighted Strong Buy, Buy, and so on) against the sector and the market; hit rate and calibration of implied returns | Code, licensed prices | Monthly, public in the app after 12 months |

Rules carried from v1: every test is written and committed before it runs; a hold-out set is never tuned on; agreement between models or runs is not evidence of correctness; and numbers are reported with their sample sizes and spread.

**The public scorecard.** After 12 months of forward data, the Kea tab shows the record by label and by strategy, losses included. Before then it shows that the record is being kept and since when.

---

## 11. Data platform

### 11.1 The point-in-time store

Every fact is stored with four times: the period it describes, when it was filed or published, when Kea retrieved it, and when it was superseded (amendments and restatements). A query "as of" a date returns only what was knowable then. Without this, every backtest looks better than reality.

Tables (Postgres, hosted alongside or apart from the Supabase app database):

- `entities`: CIK, tickers with date ranges, FIGI, names, SIC/GICS mapping, playbook.
- `facts`: XBRL and extracted figures with the four times, source accession and tag.
- `prices_daily`: adjusted and raw closes, volume, corporate actions; licensed.
- `estimates`: consensus snapshots by date; licensed.
- `documents`: filing, transcript and release metadata, with text in object storage where the licence permits.
- `events`: 8-K items, insider transactions, 13F/13D changes, news events.
- `calls`: every frozen call with its evidence hash (extends `track_record.py`).
- `forecasts`: driver forecasts and their scored outcomes.

### 11.2 Sources and licences

Detailed options and prices are in [ANALYST-DATA-SOURCES.md](../ANALYST-DATA-SOURCES.md). The plan:

| Need | Source | Cost | Status |
|---|---|---|---|
| Filings, XBRL, Form 4, 13F, 13D/G, full-text search | SEC EDGAR | Free | Partly built |
| Short interest, fails-to-deliver | FINRA, SEC | Free | New |
| Macro | FRED, Treasury | Free (citation required) | New |
| Daily prices with display rights, history to at least 2000 | Licensed vendor (Intrinio, or similar) | About $300+/month | **Blocker for Phases 1–2** |
| Estimates and revisions | Licensed vendor (FMP Ultimate for testing; a display agreement for showing) | $139/month to test; display terms to negotiate | New |
| Transcripts, speaker-labeled, back to 2020 | Licensed (EarningsCall or FMP) | $69–139/month | Replaces the personal-use source |
| News | Code fan-out (built) on Exa or Parallel | Usage | Built; provider switch pending |

Licensing rule (unchanged from v1): nothing third-party is shown to users until its display and AI-processing terms are confirmed in writing.

---

## 12. Infrastructure

- **Worker.** A containerized Python worker (the existing `backend/analyst/pipeline` code) on a small hosted VM or container service. It drains the Supabase `analysis_requests` queue and writes results to the tables the app already reads (`kea_calls`, `kea_memos`, `kea_news`, `kea_desk`). The Mac's sync job retires once the worker holds parity.
- **Scheduling.** A scheduler enqueues refreshes from the watchers (7.6) and the quick-read sweep.
- **Budgets.** v1's cost ledger and spending cap become per-tier monthly budgets, per-user request limits (already in Postgres), and a kill switch.
- **Batch and caching.** Batch API pricing for non-urgent work (v1 does not use it), and prompt caching for doctrine, playbooks and evidence shared across pooled runs (v1 already caches the company file as a system block in `claude.py`).
- **Observability.** Every run writes the developer trace (v1 `trace.py`): plan, tool calls, costs, check results and the reasoning behind the call. The developer view in the app reads it.
- **Secrets** stay server-side, as now.

---

## 13. Rollout

Each phase has a test written before it runs, a budget and a decision rule. A failed phase is reported as measured and does not block unrelated phases.

| Phase | Builds | Test (fixed in advance) | Rough cost |
|---|---|---|---|
| **0. Ground truth** | Point-in-time store on SEC data; licensed daily prices; track-record scoring live; driver forecasts added to the memo; figures in the prose traced | Point-in-time queries reproduce the lab's 61 evidence files exactly; the v1 calls are scored | Data licence; about $20 model |
| **1. Knowledge** | Doctrine v2; first 8 playbooks; base-rate library; dossier with diff runs; loss-maker path; reverse DCF; survival check | Blind judge prefers playbook memos (≥4 of 6 per playbook); loss-maker repeat test (build plan spec); diff run within 0.5 points of a full run at ≤50% of the cost | About $150 |
| **2. Strategies** | Strategy interface; modules 2–6 and 9–12 on free data, then 7–8 with licences; house-view blend; regime monitor | Each code strategy backtested point in time, out of sample, after costs; house-view blend beats value-only out of sample | About $10 model; data licences |
| **3. Personal** | Profile; portfolio analytics; relevance ranking; chat v2 with tools and guardrails; legal review | Counsel sign-off; digest A/B test; chat guardrail red-team suite passes | About $100 |
| **4. Scale and learn** | Hosted worker; tiers; watchers; case library; remaining 16 playbooks; judgment-free reader fine-tune trial; public scorecard | Cost per tier at or under target for a month; driver forecasts beat naive; fine-tuned reader matches Haiku at lower cost | Running budget per section 8 |

The analyst budget is $185; the shared ledger (`analyst-lab/ledger.jsonl`) totals $166.99, about $18 left (December 10). Phase 0's model work fits. Phase 1 and later need a raised budget and the data licences, which are Dylan's decisions.

---

## 14. Risks and open questions

- **Valuation may never beat the market for these names.** The history check was one window. v2's answer is to measure many strategies honestly and show the record, not to promise outperformance.
- **Licensed data is the critical path.** Without point-in-time prices and estimates, Phases 2 and 4 cannot be tested and change signals cannot be used.
- **Contamination** limits what AI backtests can prove (5.7). Forward results and driver forecasts carry the weight.
- **Personalization and the law.** Section 9.4's gate must pass before Phase 3 reaches users.
- **Cost growth with users.** On-demand runs scale with users; per-user limits and the tier system bound it.
- **Model drift.** Changing the hosted model changes results. Pin model versions per run and re-run the phase gates when the model changes.

**Decisions needed from Dylan:**

1. Price and estimates vendor and budget (Phase 0 blocker).
2. Analyst model budget for Phases 1–2.
3. Whether to engage counsel for the personalization review, and when.
4. Where the hosted worker runs.

---

## Appendix A. Memo v2 field sketch

```jsonc
{
  "ticker": "NVDA", "written_on": "2027-02-27", "version": 7, "playbooks": ["semiconductors"],
  "label": "Buy", "rank": 41, "ranked_among": 300, "conviction": "medium",
  "house_view": { "value": 0.86, "change": 0.71, "quality": 0.93, "penalties": [] },
  "business_grade": "A", "price_grade": "C+",
  "expectations_gap": { "text": "...", "implied_growth": 0.18, "implied_advantage_years": 4.1, "base_case_growth": 0.24 },
  "valuation_methods": [ { "method": "value_driver", "value": 196.9, "agrees": true }, { "method": "reverse_dcf", "...": "..." } ],
  "strategy_fits": [ { "id": "quality-compounder-v2", "score": 0.91, "passed": ["roic", "leverage"], "failed": [], "reason": "..." } ],
  "drivers": [ { "name": "...", "forecast_next": { "low": 115e9, "high": 125e9, "period": "Q4 FY27" } } ],
  "catalysts": [ { "date": "2027-02-26", "event": "Q4 FY27 results", "tests_driver": "AI data center demand durability" } ],
  "what_would_change_my_mind": "...",
  "changelog": [ { "from_version": 6, "what_changed": "...", "why": "...", "driver": "..." } ],
  "confidence": { "passed": ["..."], "failed": ["methods_disagree"] },
  "runs_averaged": 3, "run_spread": 0.6
  // plus every v1 field
}
```

## Appendix B. How v2 maps to today's code

| v2 piece | Starts from |
|---|---|
| Valuation suite | `backend/analyst/value_model.py`, `risk.py`, `ratings.py` |
| Pooling | `backend/analyst/pooled.py` |
| Conviction | `backend/analyst/conviction.py` |
| Strategies | `backend/analyst/lenses.py` |
| Research run | `backend/analyst/pipeline/run.py`, `fanout.py`, `evidence_build.py` |
| Checks | `backend/analyst/sources.py`, `figures.py` |
| Track record | `backend/analyst/track_record.py` (built, not wired) |
| Event refresh | `backend/analyst/refresh.py` (built, not wired) |
| Cross-checks | `backend/analyst/crosscheck.py` (reverse DCF, owner-earnings yield; display only) |
| Re-pricing | `backend/analyst/pricing.py` |
| Trace | `backend/analyst/trace.py` |
| Queue and serving | Supabase `analysis_requests`, `scripts/kea_supabase_sync.py` |
| Chat | `supabase/functions/kea-chat/`, `backend/analyst/chat.py` |
| Lab harness | `analyst-lab/` (doctrine, history checks, base rates, blind judge) |

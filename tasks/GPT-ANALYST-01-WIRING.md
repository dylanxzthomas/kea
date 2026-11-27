# GPT-ANALYST-01: wire the analyst into the backend

**Status:** prepared November 26, 2026 by the Claude lane and extended the same day with the researched memo, which the user approved for wiring after reading three test memos. Not started. A prepared task is not an active run.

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
  - `conviction.py`: `relative_labels` (the label from rank), `conviction_by_implied_return` (high, medium or low from fixed checks; use this one), `spearman`, `fragile`. The older `conviction` is kept only because the frozen track records used it. `analyst-lab/convictioncheck.py` shows the call, including the calibration spread.
  - `figures.py`: `check_figures(cited, evidence, tables)`.
  - `latest.py`: `figure_in_quote`, `verify_latest_quarter` and `roll_forward`, which bring trailing figures up to date from a results release only when code can confirm them.
  - `refresh.py`: `decide(last_price=..., documents_read=..., change_conditions=..., price_now=..., today=..., filings_now=...)` returns `research`, `recalculate` or `none` with plain reasons; `what_changed(before, after)` says whether the word or the conviction moved, which is the only time a reader should be told.
  - `track_record.py`: `freeze(memo)` keeps the call with a fingerprint, `intact` detects any later edit, `outcomes` sets each call's return against the market's, and `summary` reports every label and conviction level, marking groups under 20 calls as too few to judge.
  - `sources.py`: `verify_notes` (keeps a note only if its quote is in the document word for word), `label_sources` (drops any source the search did not return and labels the rest corroborated or single source), and `check_memo` (quotes, figures, citations and structure of a finished memo).
- `tests/test_analyst_calculation.py`, `test_analyst_conviction.py`, `test_analyst_evidence.py`, `test_analyst_sources.py`, `test_analyst_latest.py`, `test_analyst_refresh.py`, `test_analyst_track_record.py` — 127 offline tests. The full offline suite (386 tests) passes with `python3 -m unittest discover -s tests -p 'test_*.py'`.
- `analyst-lab/` — the test harness the design came from. Reference only. `docs/TEAM.md` forbids runtime links to it.

The backend port was checked against the lab on all sixty test companies: required return, earnings multiple, market value and revenue per share match exactly. `sources.check_memo` gives the same verdicts as the lab on the three test memos.

**One deliberate difference.** The lab's evidence files still carry two blocks from earlier versions (`growth_the_price_requires` and `scenario_inputs`, which mention a 9% market return). The backend `evidence.py` leaves them out, because the multiple model replaced them. The analysts in the hold-out test saw those blocks, so the first backend run should be scored against the hold-out conditions in the proposal before it is relied on.

## What is needed

1. **Merge** `backend/analyst/` and its tests onto the current backend branch. They touch no existing file.
2. **Evidence rows.** Read annual rows, the latest balance-sheet items, the share count and insider trades from the backend's own stores (`financial_history`, `insider_history`, `market_history`) for any issuer, and pass them to `backend/analyst/evidence.py`. `analyst-lab/evidence.py` shows which SEC concepts feed each field, including the fallbacks for capital spending and share count.
3. **Roles.** Run the four roles in `analyst-lab/roles.py` through the backend's provider layer and budget ledger, as a job that starts when a filing or event arrives. One analysis per company, shared by every user.
4. **Storage.** Store each analysis with its cases, the calculated block, the figure check and a hash of the evidence. Freeze a track-record entry on every run (`analyst-lab/track.py` shows the shape).
5. **Contract.** Add an additive field for the app. A proposed shape is below. The Claude lane will build the views: company analysis, holding-period selector, target-return filter and price levels.
6. **Rank.** The label needs every company rated in the same pass, because it comes from rank. Store `implied_minus_required` from `ratings.evaluate` per company and label the set together with `conviction.relative_labels`. Do not rank on the three-year expected return: 37 of 63 stored ratings moved two or more steps on a two-point change in the required return under that method, and none did under the implied return.
7. **Headline.** Show the rank label, the implied return beside the required return, and `price_that_offers` for the reader's target. The holding-period returns are a secondary view. The fixed-threshold `rating` field stays for the record only.

## The researched memo

The figures-only analyst ranked companies much as a cheapness sort does. The approved design gives the four roles the company's own documents and recent news, and publishes a memo. The lab files to copy from are `analyst-lab/documents.py`, `reader.py`, `news.py` and `memo.py`. Three finished examples, with every intermediate output, are in `analyst-lab/memos-v1/`.

**Pipeline, as a backend job per company:**

1. **Fetch.** The latest 10-K, 10-Q, results release (8-K item 2.02, all exhibits) and earnings call, stored by accession number. `backend/documents.py` already fetches filing text; the release exhibits and the transcript are new.
2. **Read once.** Claude Haiku 5.5 reads each document in parts of at most about 60,000 tokens into notes with quotes. Pass the notes through `sources.verify_notes`. Store notes by accession number and never reread a document.
3. **News.** One Claude Sonnet 5.5 call with the web search tool capped at five searches. Collect the URLs the tool returns and pass every cited source through `sources.label_sources`.
4. **Company file.** Figures, verified notes and labelled news in one JSON block. It is the cached system prefix shared by the four roles.
5. **Roles.** Lead, then forensic checker and opposing analyst in parallel, then chair. Prompts and the memo shape are in `analyst-lab/memo.py`.
6. **Check.** `ratings.evaluate` on the chair's cases, then `sources.check_memo`. A memo that fails is not published.
7. **Store and freeze** as in item 4 above.

**Wider document set, adopted November 26, 2026.** Beyond the four core documents, fetch and read: last year's 10-K, the latest DEF 14A, every non-results 8-K since the last 10-K or 10-Q (as one document), the two earlier earnings calls, and the latest results release of up to two competitors that file with the SEC. Total Form 4 open-market purchases and sales over 180 days in code and put the totals in the figures. `analyst-lab/wide.py` shows each fetch, the note cap and the reading focus per document, and the note id prefixes (PA, PX, CU, E2, E3, C1, C2). Run news as three search groups of five (`news.gather_wide`), each with its own topics, before fetching competitor filings, because the news step names the competitors and their tickers. When checking figures, trace them to the lead's calculation as well as the chair's. Measured cost with the wider set: $1.40 to $1.60 a company live.

**Triggers.** A new 10-K or 10-Q, a results release, or a share price more than 10% from the price at the last memo. No daily search. When only the price moves, recalculate with `ratings.evaluate` from the stored cases; no model call. A change condition whose check-by date has arrived also triggers research, so no memo outlives its own promises. `refresh.decide` makes this choice; run it daily for every covered company, since it costs nothing. After any refresh, freeze the new memo with `track_record.freeze` before showing it, and notify the reader only when `refresh.what_changed` says so.

**Cost, measured on three companies at list prices:** $0.77 to $0.99 a refresh live: reading 3 to 5 cents, news about 20 cents, roles 55 to 73 cents. Run reading and the roles through the batch service (three rounds for the roles) for about half on those parts, roughly $0.48 to $0.60 in all. Keep the company file byte-identical across the four roles so the cache is read, not rewritten.

**Tried and not adopted:** news on Haiku (its reply was cut off and one company lost all its news) and a shortened chair reply (no saving).

**Known gaps to carry into the build:**

- **Fixed in the lab, to carry over:** when a results release is newer than the structured figures, `backend/analyst/latest.py` verifies the new quarter's figures against the release and rolls the trailing twelve months forward (`verify_latest_quarter`, `roll_forward`). `analyst-lab/latest.py` shows the extraction prompt and how the starting earnings are updated. On Nvidia the stale base had overstated the expected return by about eight points.
- The lab's reader prompt allows up to 60 notes per part, which made company files of 46,000 to 60,000 tokens.
- The test used Alpha Vantage's free transcript endpoint. Showing transcript quotes to users needs a feed with display rights.

**Memo fields for the contract**, in addition to the shape below: `what_the_price_assumes`; `reasons` (up to three, each with citations); `risks`; `change_conditions` (each with a measure, a threshold and a date); `competitors`; `versus_consensus`; each case's `build`; and a `sources` map from citation id to the document quote or the news item with its URLs and corroboration label. See `final.memo` and `sources` in `analyst-lab/memos-v1/NVDA.json`.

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
- The design is frozen. A change needs a failed pass condition, not a hunch.
- No quote is published that `verify_notes` or `check_memo` cannot find, and a claim resting on single-source news alone is labelled as such.
- SEC requests carry the operator's `SEC_USER_AGENT` and go only to sec.gov. Nothing personal goes to a model provider.

## Done means

A researched memo for any covered issuer can be produced by a backend job, stored, checked and served through an additive contract field, with the offline suite passing. Record actual execution and tests honestly.

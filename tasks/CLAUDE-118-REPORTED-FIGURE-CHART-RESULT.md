# CLAUDE-118 result: Read a fiscal figure and its source from the chart

Actual Claude Opus 5.5, November 25, 2026 (overnight), included allowance only. Branch `claude/kea-reported-figure-chart-118`, from `f21d728`. Not pushed. No paid call; no test data in the app (the simulator fixtures lived only in a scratch copy).

Changed:
- `App/OwnerFinancialHistoryView.swift`: the reported-history chart, its readout and period chips, and the order of the Financials metric view;
- `tests/native/statement_presentation_check.swift`: 15 new cases, 33 in total;
- this note and `tasks/CLAUDE-118-screens/`.

Stock-price and portfolio charts are untouched.

## Observed first (base code, own simulator "Fable13 iPhone 17")

The route was Companies search "NVDA" → "NVDA Financials", with included SEC history and the private desk disconnected.
- **The chart was far below its controls.** The Metric picker and Annual/Quarterly sit at the top. Below them came margins, revenue growth, the balance sheet, the statement summary, cash flow and NVIDIA's free cash flow, and only then the metric's chart (`00-before-nvda-financials.png`). Changing the metric changed nothing visible.
- **The change only covered the newest period.** A "+x% YoY" card above the chart described the newest period only. Below the chart were a "Chart period" menu, an amount line and "Open selected SEC filing". The amount and its change were never shown together for a chosen period.
- **At accessibility sizes the chart area was empty.** The plot was hidden there, and with it the period control and the selected amount.

## What changed

- **The readout follows the Robinhood pattern:** the selected figure leads and updates as you pick or scrub. For the selected period it shows, in order:
  - the metric and period, named from the filing's dates: "Revenue · Year ended Jan 25, 2026" or "… Three months ended Jul 26, 2026";
  - one Light amount, "USD 215.94B";
  - the verified change as Kea's change pill with what it's compared to: "+65.5% vs year ended Jan 26, 2025";
  - the basis and filing, "US GAAP · Form 10-K filed …";
  - "Original Form 10-K" (the shared `CompactSECFilingLink`).
- **The change comes from the existing rule** (`ReportedChange.change(for:in:)`): exactly one period of the same length ending a year earlier, within a week; a non-negative current amount; a positive baseline. For the newest period it matches the existing `yearOverYear` result exactly. Otherwise it says "No verified year-over-year comparison for this period"; nothing is estimated.
- **Period chips replace the menu**, newest first. They are buttons, so the keyboard and VoiceOver work, and each chip's spoken label names the full interval. Scrubbing the plot selects the nearest period, and the chips follow.
- **The plot treatment is kept:** the same understated bars, elapsed calendar time so missing quarters stay gaps (NVDA's 10-K-only Q4), a zero baseline for negatives, and the selected bar highlighted. The plot is still hidden at accessibility sizes, but the readout and chips now remain.
- **The chosen metric leads Financials:** its readout, chips, plot and per-period rows sit directly under the Metric and Annual/Quarterly controls. The other sections follow in their previous order.
- **No stale selection.** The chart is identified by company, metric, period kind and history range, so changing any of them starts again at the newest period.
- **Preserved:** the statement-family switch and statement tables, exact amounts in the per-period rows, statement dates, the original-source routes, the TSM quarterly history (same chart, its basis passed through) and the Anthropic views.

## What ran

- **`check_statement_presentation.py`: 33 checks passed, 15 of them new.**
  - It decodes the bundled NVDA and AAPL histories.
  - For each, annual and quarterly, the newest-period change equals the existing `yearOverYear` comparison.
  - An earlier selection compares only with its own year-earlier period, and the oldest period shows no change.
  - It also covers the change text (an explicit plus, one decimal).
- **Also passed:** `check_ant_quarterly_financials.py`, and the iPhone source typecheck (zero errors; one existing warning in `PortfolioPositions.swift` is not from this branch).
- **Simulator UI tests (final runs):** `test1` passed (the full NVDA walkthrough) and `test2` passed (light and large type).
  1. **Annual newest:** "Revenue · Year ended Jan 25, 2026 · USD 215.94B · +65.5% vs Jan 26, 2025 · Original Form 10-K".
  2. **Earlier annual (Jan 2024 chip):** "USD 60.92B · +125.9% vs Jan 29, 2023".
  3. **Quarterly newest:** "Three months ended Jul 26, 2026 · USD 96.22B · +105.9% vs Jul 27, 2025". The earlier quarter (Jul 2025 chip) shows "USD 46.74B · +55.6% vs Jul 28, 2024".
  4. **Another metric:** after the earlier quarter was selected for Revenue, switching Metric to Net income opened at its newest period ("Three months ended Jul 26, 2026 · USD 59.69B · +125.9%"), with no stale selection.
  5. **Original filing:**
     - the selected 10-Q opened in the in-app browser and closed back to the identical screen (`08-source`, `09-after-source`);
     - in an earlier run the sec.gov filing page actually rendered, the first time it loaded in this simulator.
  6. **Lighter state:** AAPL in light mode reads "Revenue · Year ended Sep 26, 2026 · USD 478.83B · +15.1%".
  7. **Larger type:** NVDA at Accessibility Large shows the readout and chips (`11-nvda-ax`); before, this area was empty (`00-before-nvda-ax`).
- **Not run:** a connected service, VoiceOver itself (only the labels were checked), a physical iPhone and a Release build.
- **Caveat:** a figure carries the filing that most recently reported it. NVDA's fiscal 2024 revenue reads "Form 10-K filed Feb 25, 2026" because that 10-K's comparative columns supply it, which is accurate to the Company Facts receipt.

## Screens (`tasks/CLAUDE-118-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | The base code |
| `01`, `02` | Annual: newest and earlier |
| `04`, `05` | Quarterly: newest and earlier |
| `06`, `07` | Metric menu, then Net income |
| `08`, `09` | Source opened, and after closing |
| `10-aapl-light` | Light mode |
| `11-nvda-ax` | Accessibility Large |

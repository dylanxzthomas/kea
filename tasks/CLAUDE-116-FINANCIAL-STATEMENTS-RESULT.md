# CLAUDE-116 result: Reported financial statements, fast to read

Actual Claude Opus 5.5, November 25, 2026, included allowance only. Branch `claude/kea-financial-statements-116`, from `d48d88b`. Not pushed. No provider call, account change, signing or install on a device. Simulator artifacts stayed in Claude's scratch area; the selected screenshots are in `tasks/CLAUDE-116-screens/`.

There are two commits:
1. **Statements:** `App/OwnerFinancialHistoryView.swift`, plus the new `tests/native/check_statement_presentation.py` and `statement_presentation_check.swift`, this note and the screenshots.
2. **Typography:** `App/DesignSystem.swift` and `tests/native/kea_type_check.swift`, the user's typeface decision. See `tasks/TYPE-DATA-DIGITS-DIRECTION.md`.

## What was observed first

Observed before editing, on my own simulator "Fable13 iPhone 17", using the included SEC history with the private desk disconnected:
- **AAPL Cash flow from Companies search** opened under a header with a menu titled only "Statement".
- **Period:** a dropdown of bare end dates.
- **Amounts:** unscaled, e.g. "145,097,000,000".
- **Original filing:** the link sat below the figures, near the bottom of the first screen.
- **NVDA Income statement:** the same layout.
- **Anthropic balance sheet:** "No compatible statement for this period."

The references point the same way:
- Seeking Alpha's financials keep Income, Balance and Cash flow adjacent with a period control (`research/reference-apps/seeking-alpha-stock-page-2026-11-23.md` and the REA notes in `robinhood-seeking-alpha-kea-2026-11-23.md`).
- Robinhood's screenshots favor figures you can scan at a glance.

## What changed

- **The statement family is visible.** An Income / Balance sheet / Cash flow switch replaces the "Statement" menu, and "All financials" is one tap away. It becomes a menu at accessibility sizes. The selected fiscal period type is kept when switching.
- **Periods are chips.** Each filed period is a chip, such as "Sep 2026", and one tap changes it. The chip's spoken label names the full interval.
- **The header says what you're reading before any number:**
  - the period from the filing's own dates: "Year ended", "Three months ended", "Six months ended", "Nine months ended", or "As of" for balance sheets;
  - the span, form and filed date;
  - the unit: currency, basis and scale ("USD · US GAAP · in billions");
  - the original document (the app's existing `CompactSECFilingLink`).
- **Readable amounts.** One scale for each statement, two decimals ("145.10"), and the lead line emphasized. "Show exact amounts" switches to the filed figures and is remembered. Per-share rows are never scaled. VoiceOver always reads the exact figure with its currency.
- **Interim cash flows are named honestly.** NVDA's 10-Q cash flow reads "Six months ended Jul 26, 2026", because the filing is year-to-date. Before, it looked like a single quarter.
- **The unavailable case is specific:** "No balance sheet for annual periods in these SEC figures", followed by why and the filing links.
- **History range.** In a single-statement view, Recent / Long term moves below the statement it changes.
- **Unchanged:**
  - metrics, formulas and validation;
  - share-class identity;
  - the TSM and Anthropic routines (`ANT QUARTERS` and the TSM views untouched);
  - local navigation;
  - free cash flow as "calculated";
  - the cash-flow comparison and the "All financials" view, which now uses the same table inside its disclosures.

## What ran

- **`check_statement_presentation.py`: 18 checks passed.** It covers one scale per statement (sign-safe), two-decimal and exact formatting, unit wording, and period naming for year, quarter, six and nine months and as-of dates. An odd interval is never given a name.
- **Passed:** `check_ant_quarterly_financials.py` and `check_kea_type.py`.
- **iPhone source typecheck:** zero errors or warnings.
- **Simulator UI-test walkthrough: all 4 passed** in the final run. It ran in a scratch copy with a temporary test target, a live-mode empty feed and a disconnected private desk, so every figure is included SEC history.
  1. **AAPL:** Companies search "AAPL" → Statements → Cash flow.
     - Year ended Sep 26, 2026, USD · US GAAP · in billions.
     - Chips: picked Sep 2025, then Sep 2024.
     - Original Form 10-K opened and closed, and the selected period was kept.
     - Exact amounts toggled.
     - Balance sheet: "As of Sep 26, 2026".
     - Back to Companies with "AAPL" still in search.
  2. **NVDA:** Income statement, "Year ended Jan 25, 2026", in billions. Quarterly reads "Three months ended Jul 26, 2026"; quarterly Cash flow reads "Six months ended Jul 26, 2026 · Form 10-Q filed Aug 26, 2026".
  3. **Availability:** Anthropic's Balance sheet shows the specific unavailable message; Income works.
  4. **Light mode and Accessibility Large** (NVDA): the switch and period become menus, and the header and rows reflow.
- **Caveats:**
  - The in-app browser renders sec.gov black in the simulator, so the original page itself was not checked.
  - Earlier runs hit a full disk, and their missing steps were re-run.
  - Cash flow and balance sheet keep separate selected periods, so the balance sheet opens at its newest date.
- **Not run:** a connected service, VoiceOver, a physical iPhone and a Release build.

## Screens (`tasks/CLAUDE-116-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | The base code |
| `AAPL-00` … `AAPL-07` | The full AAPL route |
| `NVDA-01` … `NVDA-04` | NVDA income statement, quarterly, and the six-month cash flow |
| `ANT-*` | The availability case |
| `AAPL-light` | Light mode |
| `NVDA-ax` | Large text |

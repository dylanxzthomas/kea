# CLAUDE-N4 result: Named screens on Companies, with their top results

Actual Claude Opus 5.5, overnight November 25, 2026, included allowance only. Branch `claude/kea-screen-presets-n4`, from `9624658` (CLAUDE-N3). Not pushed. Presentation only: no new data, formula or screen rule.

## Changed

- **`App/ReportedStockScreen.swift`:**
  - the screener's private `Preset` became the shared `ReportedScreenPreset` (same four presets, wording and thresholds);
  - `apply(to:)` writes the same saved settings the screener's Presets menu writes;
  - `figureText` (percent, or percentage points for margin change) and `top(_:)` read a receipt's first ranked results.
- **`App/CompanyViews.swift`:** a "Screens" rail under the Explore cards on Companies, shown when search is empty and not in sample mode. It has one card per preset: the question, its criteria, and its top three tickers with their ranked figures from the included SEC archive. A card applies its preset and opens the screener.
- **`tests/native/screener_result_presentation_check.swift`:** 5 new cases, 16 in total.
- This note and `tasks/CLAUDE-N4-screens/`.

## What ran

- **Checks:**
  - iPhone source typecheck: zero errors;
  - `check_screener_result_presentation.py`: 16 passed, covering figure wording, both presets' saved settings and the empty case;
  - `check_screener_scope.py`: passed.
- **Simulator (own "Fable13 iPhone 17", signed out, included archive):**
  - **Cards on Companies:**
    - "Profitable growth: MU 345.7%, SMCI 297.5%, ALAB 153.7%";
    - "Improving margins: MSTR +13,647.5 pp, OSCR +4,296.5 pp, INSM +240.1 pp";
    - "Cash generation: COF 324.2%, STT 77.8%, CME 64.3%";
    - "Lower liabilities: TPL 9.4%, CRDO 9.4%, RDDT 9.6%".
  - **Improving margins** opened the screener ranked by "Operating margin change", MSTR first, the same as the card.
  - **Cash generation** opened "Free cash flow margin" (annual only, so no period control), COF first, the same as the card. The test's last log line failed only because it looked for an Annual/Quarterly control that annual-only metrics don't have; the screenshot (`n4-cash-screen`) shows the result.
- **Not run:** VoiceOver and a physical iPhone.

## For root (screen rules are yours)

Some presets' first results are outliers the screener ranks faithfully but a reader may misjudge:
- **Improving margins:** MSTR +13,647.5 pp and OSCR +4,296.5 pp, operating-margin swings on small or volatile revenue.
- **Cash generation:** banks lead (COF 324.2%, STT 77.8%), where free-cash-flow margin isn't comparable.

You may want a revenue floor, a cap on margin-change magnitude, or excluding financials from these presets. Neither the cards nor the screener filter anything themselves.

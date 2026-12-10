# Tools: screener, calendar, price alerts, briefs, saved

**Status:** current as of December 10, 2026.

## Stock screener

Code: `App/ReportedStockScreen.swift`.

**Controls:**

| Control | What it does |
|---|---|
| **Rank by** menu | Chooses the ranking metric |
| **Presets** menu | Loads a saved screen |
| Fiscal period | Segmented control |
| **Industry** and **Thresholds** capsules | Each opens a side panel with toggles and minimum-percent pickers. Active capsules are tinted with the focus colour |

**Toolbar:**
- **Refresh**
- **Compare** / **Cancel**. Compare mode shows a bottom bar.
  - Pick exactly two companies, then **Compare … figures** (primary).
  - Or **Compare included history**.

**Rows:** tapping a row opens the listing or the company's financials.

**Other behaviour:**
- Pull to refresh.
- Empty and error states offer **Clear filters**, **Try again** and **Show all industries**.
- Only same-filing figures are compared. Where a figure can't be computed, it is shown as unavailable rather than zero.

## Earnings calendar

Code: `App/EarningsCalendarViews.swift`.

**Layout:**
- **Upcoming / Reported** segmented control.
- Month header with chevrons (VoiceOver labels "Previous month" and "Next month") and **Back to current month**.
- Day filter chips, with a selection haptic.
- A scope picker in a side panel.
- For linked accounts, a **Reports / Dividends** control.

**Actions:**
- Tapping a quarter opens the earnings document sheet.
- Sources open in Safari.
- **Explore sample calendar** shows fictional data, labelled as such.

**Reminders:**
- A confirmed date offers a reminder, which is scheduled as a local notification.
- An unconfirmed date says "date not verified" and offers no reminder.

## Price alerts

Code: `App/PriceAlertsViews.swift`.

**List:**
- Scope title and a one-line explanation.
- **Add price alert** (secondary) and **Check active alerts** (primary; shows "Checking…" while running).
- Alerts are grouped by quote. Each group offers **Edit rule**, **Pause/Resume**, **Remove** (asks for confirmation) and **Check X quote**.

**Editor** (side panel):
- `KeaPanelBar` titled "New price alert" or "Edit price alert".
- Company picker.
- **Trigger** tabs: above or below.
- A USD price field with a decimal pad.
- **Save**, disabled until the rule is valid.
- The tab bar and navigation bar hide while editing.

**Empty and sample states:**
- Empty: "No price alerts yet."
- Sample mode: a banner and **Try a matching sample rule**.

## Brief reader (private briefs and samples)

Code: `App/BriefViews.swift`, `App/EvidenceViews.swift`, `App/OwnerDraftReader.swift`.

**Order:**
1. The note on the field
2. Provenance
3. Facts
4. Comparisons
5. Analysis
6. Constructive and cautious readings
7. Questions
8. Original filing
9. Sources
10. Disclaimer

**Bookmark (toolbar):**
- Saves an exact copy of the version, with a success haptic.
- Unsaving gives a selection haptic.
- The symbol swaps with a replace transition.

**Resume:** reopening a partly read brief shows a "Resumed where you left off · Back to top" pill.

**Evidence tokens:**
- Each claim carries tokens such as "E1 ↗".
- Tapping one opens the **evidence sheet**: chip switcher, title, owner, dates, excerpt, Done.
- Viewed tokens change to "✓".

**Cited questions (owner):**
- Ask a question about the exact version.
- The answer cites that version's evidence.
- A pending answer polls for up to 90 s.

## Saved (legacy)

Code: `App/SavedViews.swift`. Saved no longer has a tab, and this view is not reachable today. It is kept for saved-brief data.

It supported:
- search;
- swipe to **Remove**;
- a context menu: Open company, Remove from Saved.

Empty state: "No public or sample saves".

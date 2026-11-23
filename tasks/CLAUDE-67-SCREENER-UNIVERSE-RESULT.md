# CLAUDE-67 result: screener company scope

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-screener-universe-67` from `7a6b62d`; CLAUDE-66 is preserved on `claude/kea-watchlist-research-sort-66`.

Not edited: financial history model or views, About, runtime, API, project generation or deployment. No paid usage, and no real user settings or private data were read by the checks.

## Files

- `App/CompanyViews.swift`:
  - new marked block `FOUNDATION SCREENER SCOPE`, containing `ScreenerScope`, `ScreenerPortfolio` and `ScreenerScopeResolution`;
  - the scope control, notes and wiring in `CompanyComparisonDesk`.
- `tests/native/screener_scope_check.swift` and `tests/native/check_screener_scope.py` (new).

## Behavior (Compare → Screen and compare)

### Scope control

- A compact **Companies** menu sits under the Screener row: **All covered** (the default), **Following**, and a **Portfolios** section listing each locally saved portfolio by name.
- The choice is stored under its own key, `kea.comparison.scope`. Saved screens (`kea.comparison.savedScreen`), the active screen and their criteria are untouched.

### How scope combines with screens and filters

- Scope picks which covered companies are screened, then the existing preset filter or named screen applies. A screen's thresholds and sort are unchanged.
- **Manual comparison rows** (the selected tickers and the comparison table) are unaffected by scope. A selected company that falls outside the new scope stays in the table.
- **Data:** figures still load for every covered company (`LoadKey` is unchanged), so switching scope reads nothing new and only uses already loaded data.

### Following

- Uses the current private watchlist selection, matched by exact ticker *and* CIK against covered companies.
- Followed listings outside comparison coverage are counted, e.g. "1 followed company outside comparison coverage: ANT".

### Portfolio

- **Data:** reads the local `PositionBook` once when the desk opens.
- **Membership:** by exact ticker. GOOGL doesn't match GOOG, and lowercase doesn't match.
- **Holdings outside coverage:** counted and named, e.g. "3 holdings outside comparison coverage: GOOGL, VOO, nvda".
- **Holdings in scope without figures:** once loading has finished, a note says "N in this scope have no reported annual/quarterly figures to screen".

### Explicit states (none widens to all)

- **Empty portfolio:** "<name> has no holdings yet."
- **All holdings outside coverage:** "None of the N holdings in <name> are in comparison coverage."
- **Deleted or missing portfolio:** the menu shows "Unavailable portfolio", and the screen says the portfolio is no longer saved on this device and lists nothing.
- **Unreadable portfolio file:** "Saved portfolios couldn't be read…", and nothing is listed.
- **While the file is being read:** nothing is listed.
- **Recovery:** every empty state offers **Show all covered companies**. The scope changes only when tapped.

### Sample

- In sample mode, or the sample preview, the control is replaced by a note: "Following and portfolio scopes use your own companies…".
- The sample lists every fictional company whatever scope is saved. Private following and holdings are never applied to fictional figures, and portfolio names aren't shown.

## Checks

- **`python3 tests/native/check_screener_scope.py`: passed.**
  - It compiles the marked Foundation block with `App/ResearchModels.swift` and `screener_scope_check.swift`.
  - **Scope cases:**
    - stored-scope round-trip and fallback;
    - All covered;
    - Following, with dedupe, wrong-CIK rejection, outside-coverage count and empty state;
    - portfolio overlap (NVDA and AAPL in; GOOGL, VOO and `nvda` outside);
    - empty portfolio, an all-outside portfolio, and deleted, unreadable and loading portfolios, none of which widen;
    - sample isolation under every saved scope;
    - pure, repeatable results.
  - **Static checks on the SwiftUI desk:**
    - scope code never references `selections`;
    - `LoadKey` doesn't depend on scope;
    - `selections` is still mutated at exactly the same five sites as before;
    - saved-screen storage keys are unchanged.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - widening a missing portfolio to all covered;
  - case-insensitive ticker matching.
- **iOS Swift typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`.

### Existing check

`tests/native/check_company_comparison.py` fails at the base `7a6b62d` with exactly the same errors as on this branch, so this is not caused by this change and was not fixed here (outside my scope):

1. Its source list lacks `CompanyCashGeneration.swift` and `CompanyScorecardViews.swift`.
2. With those added, `company_comparison_check.swift` still calls an older `ComparisonFigures` initializer ("missing arguments for parameters 'symbol', 'period'").

## Not verified

- **Simulator:** not run. The disk is at 100% with 3.2 GB free, and the existing derived data is from another base, so a rebuild didn't fit the limit.
- **Suggested walkthrough:**
  1. Compare → Screen and compare. Companies shows **All covered**.
  2. Select NVDA and AMD for comparison, then switch to **Following** and to a portfolio. The comparison table keeps both.
  3. Apply a saved screen (e.g. growth ≥ 10%) with a portfolio scope: only covered holdings meeting it appear, and the outside-coverage count shows.
  4. Choose an empty portfolio.
  5. Rename or create portfolios in Portfolio, then reopen: the names update.
  6. Sample mode shows the note and every fictional company.
  7. Large text: the menu wraps.
- **Real data:** not exercised. The checks used synthetic tickers; no real watchlist or portfolio file was read.

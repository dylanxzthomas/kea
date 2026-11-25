# CLAUDE-115 result: From screening a stock to comparing it

Actual Claude Opus 5.5, November 25, 2026, included allowance only. Branch `claude/kea-screener-research-route-115`, from `e45bbb4`. Not pushed. No paid call, provider, metric formula, settings surface or watchlist added.

Changed:
- `App/ReportedStockScreen.swift`;
- new `tests/native/check_screener_result_presentation.py` and `screener_result_presentation_check.swift`;
- `tasks/CLAUDE-115-screens/` and this note.

Existing callbacks, routes and exact listing identifiers are unchanged: `openResult`, `toggle`, `.secListing`, `.includedSECListing`, `.companySection`, and the shared `.includedSEC(Quarterly)ComparisonPair`.

## Route tested

**Companies → Explore "Stock screener" → ranked results → switch to Annual → open result 1 (MU) → Back → Compare → pick results 1 and 2 → "Compare annual figures" → "Compare MU" (the shared comparison page) → Back.**

This was run in three states:
- **Offline:** the included archive.
- **Connected:** the real store and validator, answering with the bundled screen receipts as authored fixtures.
- **Connected, no results:** the same receipt with zero rows.

## What already worked on the base

Checked first, before any change (`00-before-*`):
- opening the exact company;
- Back to the same screen with the Annual filter and the same first row;
- picking two results;
- opening the shared comparison;
- Back with the selection kept;
- the no-results message.

## Observed blocker, fixed

**In connected results, compare mode never appeared on the rows** (`00-before-connected-05/06`). After tapping Compare, the rows kept their "open" chevrons and showed no selection, although taps were selecting: the bar read "MU, CRDO". So the first two connected results looked like links rather than choices.

The cause: the screen shows the included rows while the connected read loads, then replaces them with rows for the same listings. The `LazyVStack` kept drawing the earlier rows.

The results now use a plain `VStack` (at most 50 rows), and each row is its own view (`ScreenResultRow`) with explicit inputs. Verified: connected picks now show as selected (`a=true b=true`), highlighted with a checkmark, and stay selected after returning from the comparison.

## Presentation changes

- **Ranked results:**
  - rank numbers (1, 2, 3…, announced as "Rank 1");
  - the ticker in Geist Mono, the issuer name wrapping under it;
  - the figure always in the right-hand column, in Geist Regular at title2. Before, long names such as Credo pushed the figure under the name.
  - Rows stack only at accessibility sizes.
- **Period, basis and unit:** "Quarter ended", "Fiscal year ended" or "As of", then the date, basis and currency, e.g. "Fiscal year ended Sep 3, 2026 · US GAAP · USD".
- **Archive distinction:** connected results now say "Connected SEC archive · as of …"; included results keep "Included SEC screen · …" (`screen.connectedSource` / `screen.includedSource`).
- **Original source:** the original filing and SEC industry record are unchanged, under "Figures and source".
- **Compare mode:**
  - a clear circle or checkmark selection with a highlighted pick;
  - a progress line ("1 of 2 chosen · annual figures");
  - removable ticker chips.
  - A row that can't be picked says why, instead of being silently disabled: "No included annual figures to compare" or "Same issuer as MU".

## What ran

- **Typecheck:** iPhone source typecheck, zero errors or warnings.
- **New `check_screener_result_presentation.py`: 11 checks passed.** It covers the date wording per period and metric, the two source labels kept apart, the comparison notes, and the selection progress.
- **Passed:**
  - `reported_stock_screen_check` (compiled with the owner sources);
  - `check_screener_scope.py`, `check_sec_peer_comparison.py`, `check_saved_comparisons.py`;
  - `python3 -m unittest tests.test_owner_stock_screen` (11 tests).
- **`check_company_comparison.py` fails at line 816**, `QuarterlyRevenueGrowth.make` point count. It compiles only `CompanyViews.swift`, the shared sources and its own test, none of which this branch changes. It is reported for Codex, not fixed here.
- **Simulator UI-test walkthrough: all 4 passed.** It ran on my own "Fable13 iPhone 17", in a scratch copy with a temporary UI-test target and fixtures. Log extract:

```
[offline] source=Included SEC screen · Nov 24, 2026
[offline] row0 Rank 1, MU, MICRON TECHNOLOGY INC, Revenue growth, 345.7%
[offline] back: screener=true annual=true same first=true
[offline] two picked: a=true b=true chosen=2 of 2 chosen · annual figures
[offline] comparison title=Compare MU ; back2: screener=true annual=true a still=true
[connected] source=Connected SEC archive · as of Nov 24, 2026
[connected] row1 Rank 2, CRDO, Credo Technology Group Holding Ltd, Revenue growth, 205.7%
[connected] back: screener=true annual=true same first=true
[connected] two picked: a=true b=true chosen=2 of 2 chosen · annual figures
[connected] comparison title=Compare MU ; back2: screener=true annual=true a still=true
[noresults] rows=0 source=Connected SEC archive · as of Nov 24, 2026 text=true
```

- **Also checked:** light mode (`light-01`).
- **Not captured:** the Accessibility Large screenshot failed to save in both runs. The large-type reflow was checked by typecheck only.
- **Not run:** a live private service, a physical iPhone, VoiceOver and a Release build.

## Screens (`tasks/CLAUDE-115-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | The base, including the stale connected compare rows |
| `offline-*` and `connected-*` | Steps 01–06 of the route |
| `noresults-01` | No results |
| `light-01` | Light mode |

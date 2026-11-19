# CLAUDE-08 result: first useful result and no-dead-end recovery

Executed November 19, 2026 on branch `claude/first-value-08` (base main `792de66`). Not merged, pushed or published.

Only `App/TodayViews.swift`, `App/CompanyViews.swift` and `App/DesignSystem.swift` changed. Store, persistence, models, API, contracts, fixtures, backend, project config and the untracked CLAUDE-02 task are untouched. No fictional content was added to connected mode, and no real-company publication was created.

## How the connected state was produced

Connected mode is the state a real user reaches today, so the audit used a real local server rather than a fixture:

- `python3 -m backend.operator_cli init` created a **new, empty** pilot database in the session scratchpad. It seeds no research, reviews or publications.
- `python3 -m backend.pilot_api` served that database read-only on 127.0.0.1:8787, with `SEC_USER_AGENT` and `OPENAI_API_KEY` unset. Per `docs/LOCAL-PILOT.md`, a reader refresh never runs AI or fetches sources.
- The server answered `/v1/feed` in live mode with no items and four warnings, the last being "No currently publishable reviewed research for these companies yet."
- For the failure state the server was stopped, leaving nothing listening on 127.0.0.1:8787.
- The SEC EDGAR button was **not tapped**, so no request went to sec.gov. Its presence and placement were checked; opening it was not.

## Findings (before)

All on the iPhone 17 simulator (402 pt, dark, default text size), fresh install, path Welcome → Connect research → Load connected research.

| # | Where | Observed friction | Frame |
|---|---|---|---|
| 1 | Today, connected, no items | "Nothing to read yet… Its notes above say why", but the reason was the 4th server note, folded behind "Show 3 more notes". Only a generic pilot-coverage note was visible. The primary action, Refresh, re-reads the same stored publications. | 01 |
| 2 | Company → Overview, followed, nothing loaded | Three stacked empty blocks (Latest, The business, readings). The first block's only action was "Refresh research"; the one useful destination, original filings on SEC EDGAR, sat mid-screen under The business. "Nothing new for NVDA" implied that earlier research existed. | 02 |
| 3 | Company → Research tab, same state | **Dead end**: "Nothing new for NVDA" plus "Refresh research", with no other action. | 03 |
| 4 | Unfollowed company (Apple) | Not a dead end: Follow is in the header, and Overview offers EDGAR. The Research tab offered no filings route. | — |
| 5 | Server down | Already handled: Today shows "Couldn't refresh Today" with Try again / Connection settings; the company page shows Try again plus EDGAR. Unchanged. | 07 |

AX5 pre-existing defects found during the narrow-phone pass (iPhone 17e, 390 pt):

| # | Defect | Frame |
|---|---|---|
| 6 | The Today empty-state primary button was a capsule that clipped its wrapped label ("Your companies"). | 10 |
| 7 | Company rows with a short name ("NVIDIA") were centered, so they looked indented next to "Microsoft". | 12 |
| 8 | `SectionStatusView`'s icon sat in a fixed 22 pt column and ran into the title. | 13 |

## Changes

1. **Company Research empty state, connected** (`CompanyViews.researchEmpty`): "No research for NVDA yet."
   - Message: "The research server has no published items for NVIDIA. That says nothing about the company itself. Its original filings are available now."
   - Primary action: **Read original filings on SEC EDGAR**. Secondary: **Check again**.
   - Sample mode keeps its refresh, retitled "Nothing loaded for …" (it used to say "Nothing new"). When not following in connected mode, the EDGAR button is added under the Follow prompt.
2. **Company Overview, connected, nothing loaded:**
   - Latest now carries the filings action (above), so The business no longer repeats it.
   - The empty readings block is omitted when no research is loaded at all. With no research there can be no interpretations, and the coverage line still says "Coverage: 0 loaded".
   - Sample mode and any loaded research keep the readings section unchanged.
3. **Today, connected, server answered with no items:**
   - The empty state comes first. All server notes follow it, unfolded, so "notes below say why" is true and the decisive note is visible without a tap. At AX5 the actions stay ahead of several screens of notes.
   - Primary action: **Your companies** (or "Open <name>" when exactly one company is followed). Secondary: Refresh.
   - The message names the useful route: "each company page links to its original filings."
4. **AX5 fixes** (shared): the Today empty-state button and `SecondaryButtonStyle` use a rounded rectangle with vertical padding at accessibility sizes. At default size they keep the same capsule look (22 pt radius on a 44 pt height). Company row labels are leading-aligned at full width. `SectionStatusView` stacks its icon above the text at accessibility sizes.

## Verified after (final build unless noted)

| Check | Result | Frames |
|---|---|---|
| Today connected-empty, default size | Empty state, then Your companies / Refresh, then all four notes, including "No currently publishable reviewed research…" | 04 |
| Your companies → NVIDIA Overview | Latest shows "No research for NVDA yet" with the prominent filings button and Check again. Business has no duplicate. Coverage line on the first screen. No empty readings block. | 05 (default, before the button-shape change; that change is visually identical at this size) |
| Research tab | Filings + Check again; Check again ran with no crash and the same state returned | 06 |
| Server stopped, Check again | "Couldn't refresh research · Could not connect to the server" with Try again + EDGAR | 07 |
| AX5 Today on 17e | Interim build: notes first, actions over two screens down (08). Final: empty state on the first screen (09); actions right after the message and before the notes, with the wrapped label fitting (11; compare 10) | 08–11 |
| AX5 Companies / company page on 17e | Row aligned (14; compare 12). Status icon stacked above the title (15; compare 13). Filings button wraps inside its shape. | 14, 15 |

## Task-07 narrow-phone AX5 analysis check (completed)

iPhone 17e, AX5, dark. Opened via Debug **Settings → Contract state previews → reviewed_analysis.json**. Nothing was loaded into Today.

- **Source statement label** on the lead now wraps within the right margin. This is the label that overflowed in CLAUDE-06 frame 09 and was never re-captured after the `FlowLayout` fix; it is now verified on the narrower phone (16).
- The claim-row "Source statement" label wraps onto two lines. The "Our analysis" header and the "AI-assisted interpretation" kicker are within width (17).
- The analysis claim ends with "Possible interpretation, not a forecast." The "Interpretation" label and the E1 token fit (18).
- The analysis E1 opens Evidence. **Cited by** lists "What the source says" and "Our analysis · AI-assisted interpretation" as separate entries (19).
- **Done** returned to the identical reader position (20 matches 18).

## Checks

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; `project.pbxproj` unchanged |
| Generic iOS unsigned Debug build | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned Release build | BUILD SUCCEEDED, no App warnings |
| Simulator Debug builds (iPhone 17, iPhone 17e) | BUILD SUCCEEDED |
| `git diff --check` | OK |

The native fixture, data-control, async and API checkers were not rerun. They compile the model, store and API files, none of which changed.

## Simulator state

- Both simulators were fresh-installed at the start; the app holds only test state.
- The 17e content size was set to AX5 temporarily and restored to `large`. The iPhone 17 stayed at `large`. Appearance was dark on both. No host setting was changed.
- The scratchpad pilot database is empty and outside the repo.

## Not verified / limits

- Opening SEC EDGAR from the new buttons (deliberately not tapped). The button reuses the existing `SafariLinkButton`.
- VoiceOver order and announcements, Reduce Motion, haptics, physical devices.
- **Cold launch:** on two Debug relaunches the screen was black for about 4 s before the first frame (3 s into capture still black; the app drew by 6 s). Not measured on Release and not attributed to a cause.
- The sample first-read path was not re-run end to end this pass. Its views are unchanged apart from the shared secondary-button shape, which is identical at default size.
- No real reviewed publication exists, so a non-empty connected company page was not observed. Nothing here shows research quality or user demand.

## Dependencies / reported, not changed (outside owned files)

- `SettingsViews.swift`:
  - At AX5 on the 17e, Settings hyphenates a heading as "Con-…" (seen on the first Settings screen).
  - The onboarding "Connection" sheet has no Done/Cancel button; it closes only by swiping down.
- `ResearchApp.swift` `RouteUnavailableView`: a missing `.brief` route offers Today/Companies only. It could offer that brief's company page when the symbol is known. This needs the route to carry the symbol, a model/router change.
- `EvidenceViews.swift`: in synthetic previews the excerpt note says "Open the original for the surrounding context" directly above "Links in synthetic fixtures are disabled." Harmless in Debug previews; unchanged.

## Screenshots (`tasks/CLAUDE-08-screenshots/`)

01–03 before (connected empty: Today, hub Overview, hub Research) · 04–06 after · 07 server down · 08 interim AX5 regression (notes before actions, fixed) · 09, 11 AX5 Today after · 10, 12, 13 AX5 defects before · 14, 15 AX5 after · 16–20 task-07 narrow AX5 analysis → evidence → return.

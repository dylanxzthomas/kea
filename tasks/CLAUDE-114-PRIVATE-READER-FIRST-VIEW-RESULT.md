# CLAUDE-114 result: Private research reader first view

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-private-reader-first-view-114`, from `152c8b8`. Not pushed. No provider call, account change, signing, install or publication. Every simulated provider response came from test fixtures.

Changed files:
- `App/OwnerDraftReader.swift`: the first view, the compact comparisons below it, the Ask placement, and the removed arrival animation.
- `tests/native/owner_brief_presentation_check.swift`: 12 new first-view cases.
- `tasks/CLAUDE-114-screens/` and this note.

Not changed: Ask (`OwnerQuestionViews.swift`), Save and the store, exact-version resolution (`OwnerDraftRouteView`, `OwnerDraftRouteIdentity`), the evidence sheet, the status strip and sheet, the desk, models, the backend and the financial archive.

## What changed

Before (`00-before-figure.png`, `00-before-rich.png`): a plain stack of ticker line, title, provenance, then the comparison section or a long interpretation section. Ask lived only in the toolbar and in a section near the end.

1. **The note card on the shared field (`keaFluidField`), identified as `owner.reader.note`.** Its contents, in order:
   - **Kicker:** "PRIVATE BRIEF · NVDA" in Geist Mono, with the disclosure's **original publication date** (its first source's `publishedAt`, not the generation time). It stacks at large text sizes.
   - **Company link:** the same `OwnerRoute.company` route as before.
   - **Headline.**
   - **The verified comparison as the single strong figure,** when the version has one. It shows the exact supplied result in Light (`@ScaledMetric` 52, capped at 84), the metric above it and the period ends below, marked "calculated from cited figures, not reviewed". "Source figures and method" opens that comparison and scrolls to it.
   - **The finding, using the desk hero's existing policy (`OwnerBriefPresentation.heroContent`) and its exact labels:**
     - **"Possible interpretation · AI-written · not reviewed"**, followed by the claim's own qualifier;
     - **"Source statement"**, shown as quoted text;
     - **"Selected source brief"** for a source-only table, described by count and never shortened.
     - Without a figure, the finding leads in large prose.
   - **Evidence actions:** one pill opens the finding's first source in the existing `OwnerEvidenceSheet`, focused on its exact quotes (`owner.reader.firstSource`, with a checkmark once viewed). **Ask** sits beside it (`owner.reader.noteAsk`). Ask uses the same `canOpenQuestions` gate and the same `OwnerAskSheet` as the toolbar, so it does not appear when offline or without a transport.
   - **A counted evidence line,** such as "3 source statements · 2 calculated comparisons · 1 acquired excerpt", which keeps calculations apart from source statements.
2. **Under the card:** the source line, the prepared time, the "Source statements only · no interpretation" kicker where it applies, the private save notice, and "Read a newer version". The synthetic-fixture banner comes before the card.
3. **One strong figure.** Comparisons in the section below are compact until opened, so the lead result isn't repeated at full size. Opening one shows its source figures and method, as before.
4. **Steady type.** The opening fade and offset on the lead figure and first statement (`figureArrived`) is removed. Only `FinancialNumberText`'s own change transition remains, and it honors Reduce Motion.
5. **Kept as they were:**
   - section ids and their order (`sectionOrder`), so saved positions restore;
   - the anchor save and restore, including while a sheet covers the reader;
   - the toolbar Ask and Save, the status strip and sheet, the newer-version link, and the end sections;
   - old and offline saved versions keep their wording and restrictions.

Management expectations: this reader has no separate kind for them. A management statement arrives as a quoted source statement and is labeled that way. Interpretations stay "AI-written · not reviewed", and coverage limits stay under "Coverage and record".

## What ran

- **`tests/native/check_owner_brief_presentation.py`: 81 cases passed (12 new).** The new cases cover:
  - the kicker and original publication date;
  - the overview wording for a source-only table;
  - **the route for each lead:** the first excerpt with all its quotes when nothing is cited, a quoted statement's own citation, an interpretation's own first citation and lines, and a comparison's cited figure;
  - only the interpretation label says AI;
  - evidence counts;
  - nothing in the version is rewritten.
- **Passed:** `python3 -m unittest tests.test_owner_quote_display tests.test_owner_reader_layout`.
- **iPhone source typecheck:** zero errors or warnings.
- **Simulator UI-test taps: all 4 passed.** These ran in a scratch copy with a temporary `KeaUITests` target, on my own "Fable13 iPhone 17", after a clean install.
  - **Store:** the real `OwnerResearchStore`, validator and private saves, with loaders built on the existing `OwnerSyntheticFixtures` (two-figure and no-figure NVDA versions).
  - **Source-rich case:** a scratch-only variant with three acquired excerpts. It passed the real validator.
  - **Ask:** an assistant transport answering with the authored answer shape from `owner_questions_check.swift`.
  - **Original links:** the scratch run omitted the synthetic-fixture environment so that the original link was enabled.
  - **Two-figure version, connected:**
    - the figure, finding, source pill, Ask and counts are on the first screen (the pill ends at y = 705 of 874);
    - the source sheet opened and closed back to the reader, and the pill then read "viewed";
    - **Ask by the finding:** the sheet opened, the question "What drove the change?" was sent, and the authored cited answer showed; closing returned to the reader;
    - Save → "Remove this private save";
    - "Source figures and method" opened the inputs and method;
    - **Original filing:** "Read the original filing" opened the in-app browser and closed back to the identical position (y = 522.67 before and after). The browser page renders black in the simulator, so the page load is not verified;
    - after relaunch, the saved copy reopened at its section.
  - **Source-rich version:** the interpretation leads, the route is E1, and "5 source statements · 3 acquired excerpts" shows.
  - **Offline saved:**
    - the saved copy opens with "Saved privately…" and a resumed section;
    - there is **no Ask** in the note or the toolbar;
    - the source sheet opens and closes back to the reader.
  - **Also checked:** light mode on the no-figure version, and Accessibility Large (stacked kicker, reflowed finding; pill and Ask present).
- **Not run:**
  - a live owner server, a model, or a real question job;
  - VoiceOver, a physical iPhone and a Release build;
  - the original page's own content;
  - Reduce Motion, which was not toggled. The only remaining motion is the existing `FinancialNumberText` change transition.

## Screens (`tasks/CLAUDE-114-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | The base code |
| `01` | Figure first view |
| `02` | Source sheet |
| `03`, `04` | Ask sheet and authored answer |
| `05` | Figures and method |
| `06`, `08` | Before and after the original filing |
| `07` | Browser (black in the simulator) |
| `09` | Reopened saved copy |
| `10`, `11` | Source-rich first view and sources |
| `12`, `13`, `14` | Offline saved: resumed, top, source |
| `15` | No-figure version, light |
| `16` | Accessibility Large |

## Notes for root

- **Repeated interpretation.** When an interpretation leads (`10`), the same sentence appears again as the first row of "Possible interpretation" just below, where its quoted lines and chips live. I kept that section intact because it is a saved-position checkpoint. A follow-up could fold the first row into a "lines it rests on" disclosure.
- **`askNearHeader` is still the tested policy and still drives the "Source statements only" kicker.** The early `OwnerAskEntry` placement was replaced by Ask in the note; the entry (with the question thread) now always follows the open questions.

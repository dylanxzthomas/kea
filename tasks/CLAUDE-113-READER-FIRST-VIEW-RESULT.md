# CLAUDE-113 result: Research reader first view

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-reader-first-view-113`, from `cd8148a`. Not pushed. No provider change, paid call, install or publication.

Changed: `App/BriefViews.swift` only (the first view of `BriefReader`), plus a new check (`tests/native/check_brief_reader_lead.py` with `brief_reader_lead_check.swift`), screenshots in `tasks/CLAUDE-113-screens/`, and this note. No model, store, route, backend or contract change.

## Dependency to report: cited Ask is not in this reader

`BriefReader` (`BriefViews.swift`, the feed reader behind `.brief` and `.savedBrief`) has Save, sources, saved versions and samples, but **no Ask**. Cited Ask exists only in the private desk reader, `OwnerDraftReader.swift` (`OwnerAskSheet`, toolbar "Ask"), which is a separate file outside this brief. I did not change it. If root wants the same first view on private briefs, that is a separate brief for `OwnerDraftReader.swift`. The pure selection here (`BriefReaderLead`) is shaped so it could be mirrored there.

## Reference decisions

- **Cosmos board, "Morning John" element** (opened in the browser pane): a short heading, then the finding as large prose, then a quiet evidence line and one pill action at the bottom.
- **Kea's own rules:**
  - one Light focal figure per surface;
  - the shared fluid field behind a featured note;
  - source statements, summaries and interpretations labeled apart;
  - no figure where none is supplied.

## What changed

Before (`00-before-nvda.png`, `00-before-aapl.png`): a plain stack of company link, title, metadata, coverage and finding. NVDA's calculated +62.49% sat two screens down, and the only source route was a small E1 token.

1. **The note card on the brand field (`keaFluidField`), identified as `reader.note`.** Its contents, in order:
   - **Kicker:** a Geist Mono line such as "EARNINGS · NVDA", with the disclosure date on the right. It stacks at large text sizes.
   - **Company:** a link to the company page.
   - **Headline.**
   - **Material change:**
     - **With a figure:** when the brief has a reviewed comparison (never for metadata-only briefs), its exact supplied result leads as one Light figure (`@ScaledMetric` 52, capped at 84). The metric label sits above it and the period ends below, with "calculated from cited figures". A "Source figures and method" link scrolls to the full comparison section.
     - **Without a figure:** the plain-language finding leads in large prose.
   - **Finding label:** "Source statement" when the summary quotes a cited fact, "Filing field" for metadata, "Summary" when paraphrased, "Fictional finding" for samples.
   - **Source pill:** one compact route to the first source, beside the finding (`reader.firstSource`). It opens the finding's first cited source, otherwise the brief's first source, in the existing evidence sheet. It shows a checkmark once viewed. Other sources the finding cites keep their own tokens.
   - **Evidence line:** a count of what is supplied, such as "3 source statements · 2 sources".
2. **Provenance (published/retrieved, coverage badge, "What this covers", or the sample banner) directly under the card.** The saved-version note follows. A synthetic contract fixture's notice now comes *before* the card.
3. **Readability on the field.** Secondary text on the card uses a light ink (`KeaField.onField` at 78%). The reading-canvas gray washed out over the ice-cyan corner; this was caught in the first simulator pass.
4. **Selection is pure and tested:** `BriefReaderLead` (Foundation block `READER LEAD`). Nothing supplied is rewritten, rounded or recomputed.
5. **Unchanged:** the source, historical (saved snapshot) and preview states, every section below the first view, scroll ids (`top`, `lead`, …), anchor save and restore, Save, and evidence viewed state.

## What ran

- **`tests/native/check_brief_reader_lead.py`: 23 checks passed.** It runs against the repository's contract fixtures and covers:
  - which change leads; a metadata notice never takes a figure;
  - finding labels;
  - citation order and a missing source record;
  - the no-source case;
  - sample wording, singular and plural counts, and spoken signs.
- **`check_owner_brief_presentation.py`: passed.** It is unrelated, as a guard.
- **iPhone source typecheck:** zero errors or warnings. The scratch simulator build of the final file also succeeded.
- **Not run:** the full owner native suite, because no file it compiles changed.
- **Simulator UI-test taps: all 3 passed** (log below). These ran in a scratch copy with a temporary `KeaUITests` target and an authored live-shaped feed, on my own "Fable13 iPhone 17".
  - **Authored feed:**
    - NVDA Q3 fiscal 2027 revenue, from the same receipt figures used since CLAUDE-107: 57,006 against 35,082 USD millions, giving the validator-checked result 62.49.
    - An AAPL 10-K brief with no comparison and no constructive reading.
    - Excerpt wording was authored for QA, and its source titles say so.
  - **NVDA:**
    - the figure leads, and the source pill ends at y = 658 of 874, on the first screen;
    - the pill opens E1's evidence sheet; closing it returns to the same brief, and the pill then reads "viewed";
    - **Save:** "Remove from Saved" appears;
    - **Original filing:** "Open on sec.gov" opened the in-app browser and closing it returned to the same brief at the same position (y = 674.67 before and after). The browser page rendered black in the simulator, as in 107 and 110, so the page load itself is not verified.
    - **Relaunch:** the brief reopened at the saved section, still saved. In light mode the "Resumed where you left off · Back to top" notice appeared and Back to top worked.
  - **AAPL:** the finding leads; "These sources don't support a constructive reading…" shows for the missing reading.
  - **Samples:** the kicker "FICTIONAL SAMPLE · NVDA", "Fictional finding", fictional counts, and the sample banner under the card.
  - **Also checked:** light mode and Accessibility Large (stacked kicker; the pill is reachable).
- **Not run:** a live research server, VoiceOver, a physical iPhone, a Release build and private-desk Ask (see the dependency above).

UI log:

```
nvda route=true label=Open source E1, Exhibit 99.1 · Q3 fiscal 2027 results (authored QA excerpt) maxY=658.0 screenH=874.0
nvda figure=true company=true
sheet E1 shown=true
after sheet: note=true routeLabel=Open source E1, Exhibit 99.1 · Q3 fiscal 2027 results (authored QA excerpt), viewed
saved=true
after filing: nav NVDA=true filing frame=(20.0, 674.67, 177.0, 44.0) same=true
resumed (dark run): filing visible=true; (light run) resumed pill=true
aapl missing reading shown=true
sample kicker=2 banner=2
ax route hittable=true
```

## Screens (`tasks/CLAUDE-113-screens/`)

| Screens | What they show |
|---|---|
| `00-before-*` | The base code |
| `01` | NVDA first view |
| `02` | Evidence sheet |
| `03`, `05` | Before and after the filing |
| `04` | Filing browser (renders black in the simulator) |
| `06` | Relaunch, resumed |
| `07` | AAPL finding lead |
| `08` | Missing reading |
| `09` | Sample, light |
| `10`, `10b` | NVDA light, resumed and at the top |
| `11`, `11b` | Accessibility Large |

## Notes for root

- **Back to top hides the kicker.** "Back to top" scrolls `top` to the top edge, so the kicker sits under the translucent navigation bar (`10b`). This predates the change; the old header behaved the same way. It is a candidate for a small follow-up.
- **Mirror the first view on private briefs.** Apply it to `OwnerDraftReader.swift`, keeping Ask beside the finding, if root wants private briefs to match.

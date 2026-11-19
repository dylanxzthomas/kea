# CLAUDE-06 result: source-backed analysis reader QA

Executed November 18, 2026 on branch `claude/research-qa-06` (base `730c3d9`). Not merged or published.

Only `App/BriefViews.swift` and `App/DesignSystem.swift` changed. Store, persistence, models, API, contracts, fixtures, backend and project generation are untouched. Root's analysis presentation and the `Motion.animation` reduced-motion fix (`nil` for reduced-motion transactions) are preserved as integrated.

## Device and build

- **Device:** iPhone 17 simulator (iOS 27.0, UDID `170270D6-…`, 402 pt wide), dark appearance. Screenshots were captured with a 20-second timeout, and each evidence frame was taken as a second capture.
- **Builds:** Debug simulator builds of this branch's working tree. Frames 01–07 were captured on the base code before the fixes; 08–11 on the final code.
- **What was opened:** only the Debug **Settings → Contract state previews** gallery. No fixture was loaded into Today, no publication was forged, and no live source, model or paid request was made.

## Runtime checks

| # | Check | Observed | Frames |
|---|---|---|---|
| 1 | `reviewed_analysis.json`: Our analysis in the reader body, separate from source statements | **Pass.** The lead is labeled "Source statement" with E1. "What the source says" lists the quoted fact as *Source statement*. A separate **Our analysis** section follows, with kicker **AI-assisted interpretation**, a "Reasoning from the cited excerpts…" note and the claim ending **"Possible interpretation, not a forecast."**, labeled *Interpretation*. With no constructive or cautious content, no empty readings section appears. | 01, 02 |
| 2 | Analysis evidence token → supporting text → backlink → return | **Pass.** The analysis E1 token opens the Evidence sheet with the supplied excerpt and dates. **Cited by** lists *What the source says* and *Our analysis* as separate entries. Original links read "Links in synthetic fixtures are disabled." Done returns to the same reader position. The preview shows **no save action**, and tokens are not marked viewed afterwards (no tracking). | 03, 04, 05 |
| 3 | Legacy `source_excerpt.json`: no invented analysis; lead labeling; no mixing | **No analysis invented.** Its constructive and cautious content stays in the labeled "Two readings — Interpretation, not a forecast" blocks, separate from source statements. **Defect:** the lead was unlabeled; fixed (below). | 06, 07, 08 |
| 4 | Analysis at default size and at AX5 (largest accessibility size) | Default: clean. **AX5:** the header, the AI-assisted label, the qualifier text, the Interpretation label and the E1 token all wrap within the width. **Defect:** claim and watch-next numbers sat in fixed 16–18 pt columns and pressed into the text; fixed (below). | 09, 10, 11 |
| 5 | Reduce Motion | **Unverified at runtime.** I didn't change the simulator's system accessibility setting. Still screenshots can't show whether interpolation is suppressed, so any capture would not have been valid evidence. The root `nil` animation change is preserved and compiles. | — |

## Defects fixed

1. **Unlabeled paraphrased lead** (`BriefViews.lead`). In legacy `source_excerpt.json` the summary is a producer paraphrase ("…reports revenue…"), not a quotation of a cited fact. The exact-match rule correctly withheld "Source statement", but left the lead with no label, so it could read as a quote or as interpretation. A non-quoted lead on a non-sample brief is now labeled **Summary**, with a VoiceOver hint pointing to the cited source statements below. Quoted leads keep "Source statement" or "Filing field". Samples keep their Sample banner directly above. (Frame 08, after the fix.)
2. **Claim and watch-next number columns at AX5** (`ClaimRow`, `questionsSection`). Fixed 18 pt and 16 pt frames are now `@ScaledMetric` minimum widths, so the number no longer collides with the text. (Frames 10, 11, after the fix; compare 09.)
3. **`FlowLayout` overflow** (`DesignSystem`). A child wider than its row, such as the "Source statement" label at AX5 in frame 09, ran past the right content edge into the gutter, because children were measured unwrapped. A child wider than the row is now proposed the row width so it wraps. **This was built but not re-captured on that exact label after the fix**; frame 11 shows the Interpretation row fitting, but that row didn't overflow before either.

## Reported, not fixed (outside this task's file scope)

- In the Evidence sheet's **Cited by** list, the "Our analysis" entry has the same kicker style as "What the source says", because the accent equals ink in the monochrome palette. The section name separates them, but the entry doesn't repeat "AI-assisted". If root wants it, this is a one-line change in `EvidenceViews.swift`, which isn't in my allowed files for this task.

## Checks

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; `project.pbxproj` unchanged |
| Generic iOS unsigned Debug build | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned Release build | BUILD SUCCEEDED, no App warnings |
| Simulator Debug build (iPhone 17) | BUILD SUCCEEDED |
| `git diff --check` | OK |

Foundation, data-control and backend checks were not rerun: no model, store, persistence, API, fixture or backend code changed, as the task allows.

## Not verified

- Reduce Motion behavior, VoiceOver reading order and announcements, haptics, and any physical device.
- Narrow-width (iPhone 17e) analysis: AX5 was checked on the 402 pt iPhone 17 only.
- The company Research tab with real or reviewed analysis: deliberately not exercised. No forged publications or fixtures in the feed.
- The `FlowLayout` fix on the specific overflowing label (see defect 3).

# CLAUDE-10 result: exact-reference number hierarchy, local evidence labels and number motion

Executed November 19, 2026 on branch `claude/exact-number-motion-10`. The branch starts at root's `ea036d1`, with the approved shared helper `c401532` cherry-picked on top as `789aa90`. Not merged, pushed or published.

My commit changes only `App/BriefViews.swift`, `App/EvidenceViews.swift`, `App/CompanyViews.swift` and `App/SettingsViews.swift` (the Debug route only), plus this report, frames and short clips. DesignSystem, models, store, API, contracts, fixtures, backend and project files are unchanged by me. The four Cosmos assets were inspected in scratch storage only; none were copied into the app or the repo.

## What the references were used for

- **464361182 (MP4):** the one reference with motion. Large, light numerals stay anchored while the digits replace in place and settle, with no odometer strip. Implemented through the shared helper's finite glyph replacement. This is an adaptation, not a measured reproduction (see the timing below).
- **1567299416, 307229196, 1905780437 (stills):** used only for hierarchy:
  - a quiet label above a large, light primary number;
  - the unit or scale set smaller beside it;
  - flat surfaces and a clear named period.

  No motion is claimed from them. Their palettes, balances, chips, payment controls, charts and projections were not used.

## Changes

1. **Comparison hierarchy (`BriefViews.ComparisonRow`):**
   - A quiet label reads "Revenue · year over year".
   - The exact `+12.00%` shows in light weight at 52 pt, scaling with Dynamic Type up to an 84 pt cap and wrapping rather than shrinking.
   - "Calculated from the two figures below" sits underneath.
   - Each figure's exact value is light 30 pt (scaled), with "USD millions" on its baseline. At accessibility sizes the scale moves to the line below.
   - Signs, decimals, periods, units, citations and the definition/method disclosure are unchanged.
2. **Local evidence labels for opaque IDs:**
   - `BriefReader` supplies `brief.evidenceLabels` to its whole tree, so EvidenceToken and SourceRow show E1/E2.
   - `SourceRow` shows the local label, falling back to the ID only if it is 8 characters or fewer, else "Source".
   - EvidenceSheet's picker chips, "Source E1" header and VoiceOver labels use `brief.evidenceLabel(_:)`. The unavailable state no longer prints the raw ID.
   - The company page's aggregated readings caption and its VoiceOver text map IDs to local labels.
   - Lead tokens follow source order rather than sorted opaque IDs.
   - Full IDs still drive resolution, viewed-tracking and data.
3. **Calculation backlink:** EvidenceSheet resolves "Financial comparison · Calculated" entries through root's `comparisonID`, replacing explanation-text matching. Source and AI entries carry nil and render as before.
4. **Shared number helper applied (`FinancialNumberText`):**
   - **Reader:** the comparison result and both figure values.
   - **Sample financials:** the headline figure and its change, and the metric table's current, prior and change cells.
   - **Context ID for comparisons (updated after the independent review):** brief mode, symbol, ID, retrieval time and viewed context (current, saved timestamp or preview); the comparison's id, kind, basis, result unit, formula and rounding; and both figures' full identity (id, entity, metric, definition, unit, currency, scale, period start and end, period type, fiscal period, accounting basis, scope, fact kind).
   - **Context ID for sample metrics:** metric id, unit, basis and both period labels.
   - **Quarter/Year switch:** a user-selected context replacement. The whole metric block (figures plus period labels) is keyed by the selection and cross-fades for 0.2 s through `Motion.animation`, which is nil under Reduce Motion. Because the period is part of the context ID, values never count from quarter to year.
   - The headline figure no longer uses `minimumScaleFactor(0.5)`; it caps at 96 pt and wraps instead.
5. **Debug route (`SettingsViews`):** Settings → Developer → "Number motion preview" opens `FinancialNumberMotionPreview()`, inside the existing `#if DEBUG` section. The footer says it uses fictional local numbers and touches no saved data, follows or server. The Release executable contains none of "Number motion preview", "Fictional number motion" or "Contract state previews" (`strings` count 0; "Read original filings" counts 1 as a control).

## Runtime verification (simulator)

### Recorded motion

Measured from `simctl io recordVideo` H.264 captures. The recorder writes frames only when the screen changes, at up to 60 per second. Frames were decoded with their presentation timestamps, and the number region was diffed against the final frame ("settle" means the mean absolute grayscale difference stays below 0.5 from then on). Clips in `tasks/CLAUDE-10-screenshots/rec-*.mp4` are downscaled and resampled to 30 fps for viewing only; the measurements come from the original variable-frame recordings.

Fictional preview on the iPhone 17 (402 pt, dark, default text size), local and system Reduce Motion off (rec-01, frames 06):

| Action | Observed |
|---|---|
| Increase 1250.05 → 1350.06 | Native glyph replacement: the old digits slide and blur into the new ones. The changed digits move upward, and the trailing `.05`→`.06` animates. Visually settled at +0.55 s; last sub-pixel change at +0.88 s. Final string exact. |
| Decrease → 1250.05 | Same treatment with the direction reversed. Settled at +0.64 s; last change at +0.99 s. |
| Unchanged refresh | Zero pixel change in the number region. |
| Replace period and value (context) | Single-frame replacement 1250.05 → 2098.04 (static). The "Fictional year" label switched in the same frame. |
| → −12.75, → 0, → 9007199254740993.01 | Each animated (settled at +0.53 s, +0.35 s and +0.75 s). Final strings exact, including all 16 integer digits and both decimals of the long value. |

**Long-value finding:** at 402 pt the long value wraps its final "1" onto a second line, a property of the preview's `.largeTitle` text and no truncation. It does not occur in the app's financial views.

**Reduce Motion:**

| Case | Observed |
|---|---|
| Local Reduce Motion on before a change (iPhone 17) | Two increases each changed in exactly one recorded frame, with nothing after: a static replacement. |
| Local Reduce Motion switched on during a transition (rec-02, frames 07) | The 1450.07 → 1550.08 glyph transition started at 2.125 s. When the switch flipped, the number jumped straight to the exact final "1550.08" at 2.270 s, about 0.145 s in, and never changed again. No stale glyph layer remained. |
| **System** Reduce Motion on (iPhone 17e, 390 pt; frame 14, rec-04) | Turned on in the simulator's own Settings → Accessibility → Motion; the preview reported "System Reduce Motion is on." Increase and decrease each changed in a single frame, with 5 recorded frames in all, so both were static replacements. |

**Restoring the system setting:** while Reduce Motion was on, the Motion page showed an extra "Prefer Cross-Fade Transitions" row. Because rows had shifted, a stray tap of mine turned "Auto-Play Message Effects" off. I turned it back on, then turned Reduce Motion off. The page then matched its starting state: Reduce Motion off, three auto-play options on, Non-Blinking Cursor off, Limit Frame Rate off. No host setting was touched.

### Product views

| Check | Device | Observed | Frames |
|---|---|---|---|
| Comparison hierarchy and E1 on the 73-character opaque ID | iPhone 17, default | Large light `+12.00%`, quiet label; `100`/`112` light with "USD millions" on the baseline; all tokens E1 | 01 |
| Source row label | iPhone 17 | Sources row leads with `E1`; no hash | 02 |
| Token → evidence → backlink → return | iPhone 17 | The sheet shows "Source E1". Cited by shows the comparison through `comparisonID` with both figures. Done returns to the same reader position. | 03 |
| Sample Quarter → Year → Quarter (rec-03, frames 08–09) | iPhone 17, samples | Each switch changes over about 0.15 s with intermediate blended frames (ghost of the old values and labels under the new). Values, column headers (Q3 FY-X → FY-X), headline, change and period caption switch together; no counting. Final Year values 18.9%, −0.6 pts, 418/380, +10.0%, 79/74, +6.8%. | 08, 09 |
| AX5 comparison | iPhone 17e AX5 | Result fits within the width at the capped size; periods wrap; "USD millions" stacks below each value; E1 token, no hash | 11 |
| AX5 E1 → evidence → Done | iPhone 17e AX5 | "Source E1" header; Done returns to the identical position | 12, 13 |
| Root's welcome → Connection → Cancel | iPhone 17e, fresh install | The sheet shows Cancel (10). After Cancel, the welcome screen returns and the stored state shows `onboardingComplete: false` with no mode key. | 10 |

**Test error during the Cancel check:** my first attempt tapped where "Load connected research" sits once the sheet settles at full height, which connected the app. That was my mistake, not app behavior. I reinstalled fresh and repeated the check, tapping the actual Cancel button.

## Checks

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; project unchanged |
| Generic iOS unsigned Debug build | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned Release build | BUILD SUCCEEDED, no App warnings; Debug preview strings absent from the executable |
| Simulator Debug builds (iPhone 17, iPhone 17e) | BUILD SUCCEEDED |
| `git diff --check` | OK |

I didn't rerun the native suites; root reports all five pass on the integrated base. No model, store, API or fixture file changed in my commit.

## Simulator state

- Text size was restored to `large` on both devices, and the system Motion settings to their starting values.
- Both devices hold only test data:
  - The iPhone 17 is now in fictional-sample mode.
  - The 17e was reinstalled fresh, then entered through "Explore sample research".
- A file-export sheet opened by a mis-tap on the 17e was closed without saving.

## Not verified / limits

- VoiceOver, haptics, a physical device and real published research. All comparison views are synthetic fixtures or fictional samples.
- **Glyph-motion visual quality** beyond the measured frames. Glyph motion in the in-app comparison and sample table cells was not triggered at runtime: their values never change within one context in this build (the only in-app change is the Quarter/Year context switch, which by design replaces rather than counts). Same-context glyph motion is verified only in the Debug preview.
- **0.5 s curve versus observed settle:** the helper's 0.5 s ease-out is a product choice. Visually it settled in 0.35–0.75 s depending on how many glyphs changed, measured to the recorder's change-only frames. It is not a reproduction of the reference video's roughly 1.37 s visible settle.
- Reduce Motion during the sample Quarter/Year switch was not recorded. Code passes nil animation under Reduce Motion.
- Saved-snapshot reopen with a comparison: not exercised (previews cannot save; no live comparison exists).
- **Light appearance:** not re-checked this pass.
- **Long preview value:** wraps on a 402 pt phone (preview only, noted above).

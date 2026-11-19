# CLAUDE-09 result: inspectable financial comparison in the brief

Executed November 19, 2026 on branch `claude/comparison-reader-09`, created from root's integrated `c78360f` in the dedicated worktree. Not merged, pushed or published.

Only `App/BriefViews.swift` and `App/EvidenceViews.swift` changed. Models, store, persistence, API, contracts, fixtures, backend, project configuration and root's Company/Today views are untouched. No model dependency was needed: the reader uses `ResearchComparison` / `ResearchComparisonFigure` and `ResearchBrief.claims(citing:)` exactly as integrated.

## What was built

**Financial comparison section** in `BriefReader`, directly after "What the source says". It appears only when `brief.comparisons` is non-empty and the brief is not metadata-only, so legacy and metadata briefs get no empty section.

- **Header:** "Financial comparison", kicker **Calculated from source figures**, and the note "A selected year-over-year comparison, not complete financial coverage." The note is plural when there are several comparisons.
- **Each comparison (`ComparisonRow`), leading with the answer:**
  - Metric, then `signedResult` + "%" in large type, followed by "year over year" and a "Calculated" label.
  - The result is neutral ink: no color, arrow or good/bad cue.
- **Two flat figure rows, Previous then Current.** Each shows:
  - Fiscal period and the period dates (`Jul 1, 2025 – Sep 30, 2025`).
  - The **exact supplied value string** with the scale label beside it in both rows (`100  USD millions`, `112  USD millions`).
  - A "Source figure" label and that figure's own evidence tokens, deduplicated per figure. Both rows cite E1 in the fixture, since one comparative filing supports both.
- **"Definition and method" disclosure**, one tap away: definition, accounting basis, scope, unit and scale, formula (monospaced), rounding ("Two decimal places, half-even"), and a note that the figure is calculated from the cited figures, not quoted and not AI-written.
- **Exact values throughout:** no Double, no recalculation, no regrouping or rounding of values, no inferred quarter-over-quarter. Every number shown is the model's supplied string.
- **Accessibility labels:** the result reads as "Revenue: plus 12.00 percent year over year. Calculated from the source figures below." Each figure reads role, value and scale, fiscal period, dates and basis. Evidence tokens remain separate buttons.

**Evidence sheet "Cited by" (`EvidenceViews.swift`).** The model already supplies a `Financial comparison · Calculated` backlink with an explanation that uses raw ISO dates. For that entry the sheet now shows:
- the metric and signed result "year over year";
- the Previous and Current values with scale and formatted dates;
- which figures this source supports ("Supports both the previous and current figures", or the single one);
- "Calculated from the figures, not quoted."

Source statements and Our analysis entries render as before. If a calculation entry ever failed to match a comparison, it falls back to the model's explanation text.

## Runtime verification

Only through Debug **Settings → Contract state previews**, with synthetic fixtures. Nothing was loaded into Today, and no publication was forged.

| Check | Device / size | Observed | Frame |
|---|---|---|---|
| Comparison section, default size | iPhone 17, 402 pt, dark | Header, kicker, coverage note; "Revenue +12.00% year over year · Calculated"; Previous `Fiscal Q3 · Jul 1, 2025 – Sep 30, 2025`, `100 USD millions`, E1; Current `… 2026`, `112 USD millions`, E1; disclosure collapsed | 01 |
| Definition and method | iPhone 17 | Consolidated revenue · GAAP · consolidated · "USD millions, as reported in both periods" · `(current - previous) / previous * 100` · half-even 2 dp · calculated-not-quoted note | 02 |
| Figure token → evidence → Cited by | iPhone 17 | The Current E1 opens Evidence. Cited by lists "What the source says" (the quote) and, separately, "Financial comparison · Calculated" with result, both figures and "Supports both the previous and current figures." Original reads "Links in synthetic fixtures are disabled." | 03 |
| Done → return | iPhone 17 | Same reader position with the disclosure still expanded. E1 tokens not marked viewed (the preview does not track). No save button in the preview. | 04 (compare 02) |
| AX5 header and result | iPhone 17e, 390 pt, AX5 | Header, kicker, note, metric, `+12.00%` and "year over year" all wrap within the width | 05 |
| AX5 figures | iPhone 17e AX5 | Period lines wrap. Each value keeps "USD millions" adjacent (wrapping to the next line). The token stays under its own figure. | 06 |
| AX5 formula disclosure | iPhone 17e AX5 | The monospaced formula wraps at word boundaries within the width; rounding and the note are readable | 07 |
| AX5 evidence → Cited by | iPhone 17e AX5 | The Previous E1 opens Evidence; the calculation backlink wraps cleanly | 08 |
| AX5 Done → return | iPhone 17e AX5 | Identical reader position after Done | 09 |
| Legacy: `reviewed_analysis.json` | iPhone 17 | "What the source says" goes straight to "Our analysis"; **no** comparison section | 10 |
| Legacy: `source_excerpt.json` | iPhone 17 | Source statements go straight to "Two readings"; **no** comparison section | 11 |
| Metadata-only | — | Not opened at runtime. The section is guarded by `!brief.isMetadataOnly`, and the contract forbids comparisons on metadata-only briefs. | — |

## Root's integrated connected-empty recovery (recaptured, not edited)

Root's `ddff219` / `c78360f` copy on this branch's build, iPhone 17, default size. The connected server was a real local `backend.pilot_api` reading an **empty** pilot database (created earlier with `operator_cli init`, nothing seeded), with `SEC_USER_AGENT`/`OPENAI_API_KEY` unset. It was stopped afterwards.

- **Today (12):** "Nothing to read yet", then Your companies / Refresh, then all four server notes. The second note now reads that Reader v1 displays "up to three supported year-over-year source-figure comparisons", that this is not complete financial coverage, and that bull/bear positions are not inferred.
- **Company Overview (13) and Research (14), followed:**
  - Title: "No research loaded for AAPL". Message: "No items loaded for Apple. This says nothing about the company itself. You can open its SEC filings page or check again."
  - Prominent "Read original filings on SEC EDGAR", then Check again, then the source notes below the actions.
- **Not followed (15):** "Nothing loaded for AAPL · Follow Apple above…" with the EDGAR button.
- The EDGAR buttons were **not tapped**; no request went to sec.gov.

**Test-state note:** the Companies tab restored an Apple page left from CLAUDE-08. My tap meant for the first company row landed on its Follow button and followed Apple, which is why 13 and 14 show "Following". I unfollowed Apple afterwards (15). This was simulator test data only.

## Checks

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; project unchanged |
| Generic iOS unsigned Debug build | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned Release build | BUILD SUCCEEDED, no App warnings |
| Simulator Debug builds (iPhone 17, iPhone 17e) | BUILD SUCCEEDED |
| `git diff --check` | OK |

The native fixture/contract/data-control checkers were not rerun: no model, store, API or fixture file changed. Root runs the combined checks.

## Simulator state

- The 17e was set to AX5 temporarily and restored to `large`; the iPhone 17 stayed at `large`. Both were in dark appearance. No host settings were changed.
- Both devices hold only test state, now on this branch's Debug build.

## Not verified / limits

- VoiceOver reading order and announcements, Reduce Motion, haptics and physical devices. Accessibility labels are code paths only.
- A **real** reviewed comparison. This is a synthetic fixture walkthrough, not a first useful real-company result. Multiple comparisons (up to three), negative results, count units and non-GAAP or IFRS labels were not exercised at runtime. Only the single synthetic revenue comparison exists.
- A saved snapshot containing a comparison was not opened. Saving is disabled in previews by design, and no live comparison exists.
- **Cold-launch timing.** Simctl screenshot timestamps suggested 7–10 s of black screen after relaunch. The simulator's own launch log showed launch measurement ending about 3 s after the process started. Simctl captures also returned stale frames during this pass, so no launch delay is claimed. Release-build measurement is still open.
- With the server stopped, the 17e showed "Checking 2 companies…" for about 10–13 s by capture timestamps before "Couldn't refresh Today". The same capture-timing caveat applies, so this is not measured.

## Notes for root (outside owned files)

- `ResearchComparison.explanation` (model) uses raw ISO dates and a bare accounting-basis token. The evidence sheet no longer displays it when the comparison matches, but any other consumer, such as future share/export text, would show it raw.
- Matching a "Cited by" calculation entry back to its comparison uses equality of `explanation` text. A comparison identifier on the backlink, an additive model field, would be more robust if more than one comparison could produce identical text.

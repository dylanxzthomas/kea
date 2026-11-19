# Number motion and callsite audit

November 19, 2026, 10:07 AM Pacific. Reviewed helper `c401532` (root integrated as `5a0ff2d`) in `/Users/dylanszeto/Projects/investment-research-number-motion-10`. Read actual Claude's evolving task10 presentation diff and screenshots without editing its worktree or controlling its simulator. No helper change was warranted by this audit.

## Actionable callsite finding — result context omits financial identity

At inspection, `App/BriefViews.swift:477–478,555–557` built the result key from viewed version, comparison ID, current metric/definition/scope, comparison basis and result unit. It omitted both figures' financial unit/currency/scale, accounting basis and period identities. Figure-value keys included more of these fields. Therefore the result can treat a semantic replacement as a same-context numeric change.

A standalone Foundation diagnostic reproduced the collision using the actual synthetic `reviewed_comparison` fixture and `ResearchFeedValidator.validBrief`:

1. Keep the brief ID, retrieval time, comparison ID, definition and scope fixed.
2. In a second synthetic record, change both figures from GAAP to non-GAAP, current figure `112` to `113` and result `12.00` to `13.00`; update the synthetic source excerpt, summary, fact and exact citation quotes consistently.
3. Both records pass the actual native validator, and the inspected result context key is identical despite the changed accounting basis and result.

Diagnostic: `/tmp/number-motion-10-context-audit.swift` and executable `/tmp/number-motion-10-context-audit`. This demonstrates the callsite key's missing semantic dimension; it does **not** establish that the real publication service mutates immutable versions. Normal version changes already suppress motion. Include both figures' full basis/unit/currency/scale/period identity in the result/common number context so correctness does not depend only on version naming. Root has sent this finding to actual Claude, who owns that fix.

## Helper review

- Exact display text is supplied unchanged. Decimal is used for direction/equality only, with no binary floating-point conversion, numeric counter or intermediate formatted values.
- Keyed inner state initializes at the final value for a new context. No first-mount delay or zero animation exists in the implementation.
- No timer, task or callback queue accumulates updates. Each eligible change synchronously replaces the target inside a finite native transition; actual visual interruption/retargeting remains a runtime check.
- Unchanged target snapshots do not trigger `onChange`; formatting-only, missing/NaN and context replacements take the static transaction path. Explicit NaN snapshot equality avoids repeated invalidation.
- Reduce Motion suppresses the transition and resets text identity with a disabled-animation transaction; the Debug override cannot turn off the system preference. Mid-transition visual cancellation cannot be proved by the pure policy checks.
- Actual Claude's Quarter/Year sample replacement uses a keyed opacity transition around period labels and values together, statically consistent with task10. It is not presented as a live quote. Native parent-layout/motion behavior still needs runtime evidence.

## Checks and observed frames

In the helper worktree (base `f0990d8` plus the helper), all **16** actual-source Foundation motion-policy checks passed again, all **157** native reader response-boundary checks passed, and the native fixture/gallery/state checker passed all seven fixtures and its rejection/persistence checks. Temporary executables are `/tmp/number-motion-10-reader-audit` and `/tmp/number-motion-10-native-audit`. These checks made no network request and did not touch app data. `git diff --check` passed.

Read-only screenshot inspection: task10 frames 01 and 03 show the enlarged exact `+12.00%`, both dated/scaled source figures and short E1 source labels. Frame 05 shows the Debug preview initially at the exact `1250.05` with fictional/local labeling. These are state/layout observations. They do not prove animation, timing, Reduce Motion, VoiceOver, device performance or current financial research. Actual Claude owns the forthcoming recordings and runtime QA.

## Follow-up: fixed contexts and independent recording review

Reviewed actual Claude's completed `c0ad9ce` presentation changes, integrated by root as `9878b8a`, and `tasks/CLAUDE-10-RESULT.md`. The earlier result-key issue is closed: the common context now includes both figures' complete semantic identities, plus comparison kind, basis, result unit, formula and rounding. Figure and result views share that context. No further actionable regression was found in the four presentation files or inspected default/AX5 captures. Exact `+12.00%`, dated `100`/`112` figures, `USD millions` and local E1 labels remain readable. AX5 source-sheet and return captures support preserved layout/position; they do not establish VoiceOver behavior.

Independently decoded all frames of the four committed viewing exports in `tasks/CLAUDE-10-screenshots/`. They are constant **30 fps**, not the original variable-frame recordings: rec-01 is 408 frames/13.6 s; rec-02 108/3.6 s; rec-03 137/4.5667 s; rec-04 98/3.2667 s. Inspected full-crop contact sheets and consecutive frames around each change; a grayscale number-region adjacent-frame difference was used only to locate changes, not to infer an authored easing curve.

| Export | Independent observation |
| --- | --- |
| rec-01 | Finite glyph replacements settle at exact `1350.06`, then `1250.05`; the subsequent unchanged interval has no visible number movement. Frame 183→184 replaces `1250.05`/“Fictional quarter” with `2098.04`/“Fictional year” together, without intermediate glyph motion. Later endpoints are `-12.75`, `0`, and `9007199254740993.01`. The last decimal digit wraps onto the next line in this Debug preview; it is retained, not truncated. The crop omits the unchanged-refresh counter and touch events, so the action attribution comes from Claude's report. The clip begins after the increase has already started and does not independently test first mount. |
| rec-02 | The visible local Reduce Motion toggle engages while `1450.07`→`1550.08` glyphs are moving. The number reaches exact `1550.08` at frame 68 (about 2.267 s) and remains visually stable through the rest of the clip as the toggle completes its own movement. No lingering old numeral layer is visible. This supports interruption behavior at export resolution; it does not independently reproduce the report's original-recording **0.145 s** measurement. |
| rec-03 | Quarter→Year→Quarter uses a short opacity blend of the metric block, including period labels, headline/change and table headers/values, rather than numeric counting. Year settles at `18.9%`, `-0.6 pts`, revenue `418`/`380`/`+10.0%` and operating income `79`/`74`/`+6.8%`; returning Quarter restores `17.0%`, `-3.0 pts`, `112`/`100`/`+12.0%` and `19`/`20`/`-5.0%`. Both faded contexts are briefly visible during the crossfade, as expected; the settled periods and values agree. |
| rec-04 | `1250.05`→`1350.06` at frame 26 and back to `1250.05` at frame 96 are discrete replacements with no intermediate moving glyphs in the export. The clip's crop omits the system preference label. Separate capture 14 visibly states “System Reduce Motion is on” with local Reduce Motion off; continuity of that preference during recording is supported by Claude's report, not independently shown in the cropped clip itself. |

The exports close the earlier absence of observed motion and support acceptance within these limits. Original VFR settle/sub-pixel timings remain Claude's measurements; the 30 fps exports cannot reproduce them precisely. Same-context glyph transitions are exercised by fictional Debug numbers, not by changing published financial data. Product Quarter/Year motion is directly recorded; saved-version reopen, Reduce Motion during that product crossfade, light appearance, physical devices and VoiceOver remain outside this review. No simulator, host setting, app data or source file was changed for this follow-up. No additional build or repeated policy suite was needed.

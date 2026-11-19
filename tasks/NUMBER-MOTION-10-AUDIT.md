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

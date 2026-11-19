# CLAUDE-05: show reviewed AI analysis in the reader

User wants source-backed AI explanation as well as original articles, with polished native UX. Start only after CLAUDE-04 is committed and root has integrated the coordinated branch into your worktree. Do not merge branches yourself.

## Agreed additive interface

- `ResearchBrief.analysis: [ResearchClaim]` is now available, default empty for legacy payloads and saved snapshots. Explicit wire null rejects.
- These are already reviewed, neutral interpretations, not bullish/bearish analyst opinions or source statements. Backend exports cited interpretations with the exact qualifier appended: “Possible interpretation, not a forecast.” Maximum eight claims, each <=2,000 Unicode code points including that qualifier.
- `brief.claims(citing:)` includes an “Our analysis” group automatically. Sources/evidence IDs, sample labeling, saved snapshots and API v1 remain intact. No live research or model-quality validation is claimed.
- `contracts/fixtures/reviewed_analysis.json` and its embedded Debug preview are synthetic, live-shaped contract data. Preview keeps links/save/tracking disabled. Never load it into Today as real content.

## Owned files

Only `App/BriefViews.swift`, `App/CompanyViews.swift` if needed, `tasks/CLAUDE-05-RESULT.md` and task screenshots. Do not edit models, API, store, persistence, backend, contracts, generated fixture copies or project config. Preserve all CLAUDE-04 motion and Reduce Motion behavior.

## Implement and verify

1. Display nonempty neutral analysis in the brief under “Our analysis,” with clear AI-assisted interpretation copy. Separate it from “What the source says.” Use existing claim/evidence components, readable typography and stable analysis anchors. Retain the exported qualifier in visible/selectable text.
2. Do not show a contradictory “No interpretations supported” block when neutral analysis exists. Bull/bear blocks remain only for actual explicitly classified inputs; do not classify neutral reasoning yourself.
3. Label a lead that exactly equals a fact as a source statement so a quotation is not mistaken for the app's generated summary. Do not label metadata as analyzed.
4. If the company perspectives tab otherwise says no interpretations while neutral analysis is available, show a restrained “Our analysis” list with a route to the actual brief, preserving provenance and limits.
5. Use the synthetic Debug fixture preview to verify analysis text, evidence tap/backlinks, no save or external links, and reading hierarchy. Also verify a legacy fixture has no invented analysis. Check default and narrow/large Dynamic Type; no fake publication or live provider call.
6. Build Debug and Release. Record exact runtime evidence, limitations and commit. Keep screenshots bounded and leave system settings as found. No new SDK/assets/accounts/network/provider calls.

Stop after report and commit; root reviews and merges.

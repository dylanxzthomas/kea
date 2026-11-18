# NATIVE-01: original native research experience

## Open this checkout

`/Users/dylanszeto/Projects/investment-research-claude`

Required branch: `claude/native-experience`. This is a worktree of the new first-app repository. **Do not open or edit the old AI investment analyst repository.**

Read AGENTS.md, CLAUDE.md, docs/PRODUCT.md, docs/ARCHITECTURE.md, docs/WORKFLOWS.md, docs/BRAND-AND-UX.md and docs/API-CONTRACT.md. Use contracts/fixtures/ when present. If these canonical files are absent, stop and report that your worktree needs the reviewed main commit; do not compensate with a different architecture.

## Goal

User visual reference: https://www.cosmos.so/dylanszeto/finance-app . Inspect when accessible; record transferable design principles and build an original interface. State access limitations honestly. This reference takes priority over provisional palette descriptors.

Build a first-app experience that takes substantial inspiration from Seeking Alpha's research workflow, with original branding and a much more deliberate native reading experience. The product must support researching a company for the first time and keeping up with followed companies. It is not only a change journal, chatbot or ticker/news list.

## Owned scope

- App/ presentation, design-system components, view/store lifecycle, local saved/read state.
- New UI-specific test or preview fixtures clearly labeled fictional.
- Update scripts/generate_project.py only if new Swift source discovery requires it; describe that shared-file change for review.
- Keep native networking and Codable API v1 compatible. Request additions rather than altering backend/ or contracts/.

## Deliver one cohesive slice

1. Navigation: Today, Companies and Saved, with settings as a secondary destination.
2. Today: readable event/research cards with strong hierarchy, meaningful age/coverage, explicit sample mode, and retained scroll/read state.
3. Company: business orientation and paths into latest research, financial/earnings evidence and opposing interpretations. Unimplemented/live-unavailable sections say so; do not fill them with fictional facts in connected mode. Well-labeled fixture views may demonstrate planned coverage.
4. Research detail: facts versus interpretations, actual disagreement/assumptions, supporting sources and open questions. Use progressive disclosure without deleting financial depth.
5. Evidence sheet: source identity, date, supplied excerpt, coverage limits and original link; return to the exact reading context. Do not invent passage anchors not supplied by the service.
6. Save/reopen and state: robust local persistence, preserved context after a source visit, and explicit empty/loading/partial/error/offline states. Never overwrite unreadable data with empty defaults.

No finalized consumer name exists. Keep the working name Research. Choose a coherent original visual direction; do not copy Seeking Alpha assets or treat a beige background as sufficient branding. Preserve Dynamic Type, VoiceOver labels, contrast, tabular numbers and comfortable tap targets. Color is not the only carrier of meaning.

No model-generated facts, live prices, analyst ratings, predictions or notification claims without a real source/service. No brokerage links, trade execution, paywall, account signup or public release in this task.

## Check and return

Use docs/BUILD-STATUS.md commands for unsigned iOS Debug/Release builds and the native fixture compatibility check. If a simulator/device is available, test the entire follow → company → brief → source → back → save → reopen path and record device/OS. A compilation is not a UI test.

Commit owned changes in your branch. Return: commit hash; changed paths; which workflows actually work; checks performed; any screenshot/preview available; unresolved live/device gaps; and any requested contract additions. Do not merge main or publish to Apple.

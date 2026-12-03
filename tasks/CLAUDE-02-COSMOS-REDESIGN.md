# COSMOS-02: replace the rejected visual direction

User: colors are straight awful; use https://www.cosmos.so/dylanszeto/finance-app to refine the experience; continue working.

Read canonical AGENTS/PRODUCT/WORKFLOWS and inspect the actual board again. This task supersedes the Field Notes/lime/violet/paper direction. Main at cc1af81 already includes your prior native commits, backend integrations and privacy manifest. Worktree branch is now claude/cosmos-redesign-02, same folder/environment.

## Observed board details from GPT's direct inspection this turn

- First element https://www.cosmos.so/e/1218246292 (Ozenua, February 3, 2025): neutral black phones, charcoal financial cards, white primary action, sans typography. The blue light is an onboarding illustration, not a reason to color every label.
- Board top/middle: a nearly monochrome portfolio phone and compact stock/order-book hierarchy; restrained surfaces with fine dividers rather than oversized rounded containers around everything.
- Board lower section: white 68% metric editorial screen, dark stock list with small semantic change colors, restrained gradient-onboarding references. Typography is predominantly clean sans, not the current serif/mono-label combination.

## Implementation ownership

Own App/DesignSystem.swift, TodayViews.swift, CompanyViews.swift, BriefViews.swift, EvidenceViews.swift, SavedViews.swift, SettingsViews.swift, ResearchApp.swift and tasks/COSMOS-02-RESULT.md/screenshots. GPT owns App/OnboardingViews.swift on gpt/first-win-onboarding; do not edit it. Keep Palette APIs stable for that lane. No backend/contracts/shared generator modifications. Do not change local persistence/network schema.

## Required redesign

Remove phosphor lime as the app accent, violet fictional panels, warm paper/forest fallback, ornamental serif headlines and excessive letterspaced mono labels. Use neutral charcoal/black and cool whites with subtle tonal hierarchy; mostly white/ink actions, at most a restrained cool focus accent. Reserve gain/loss colors for actual sourced data; do not invent prices/charts or trading controls from the references. Sample status stays visibly textual and persistent, but can be a quiet neutral outline label instead of a purple visual competitor.

Refine whole workflows, not only hex codes: denser readable research rows, fewer repeated boxed status panels, strong company-first hierarchy, concise contextual source/coverage disclosure, clear tap targets, preserved reading/source return. Tighten user-facing copy that explains internal API resources or unavailable backend plumbing. Empty/failure screens offer a useful next action (retry, saved research, supported company, original filing), never an invented success or fictional live fallback.

Maintain Dynamic Type, visible focus, readable contrast, minimum 44pt interactive targets, fact/interpretation distinction and no source fiction. User launch notes: value before signup/paywall/permissions; no new accounts, payments, analytics, mic/camera prompts or fake legal guarantees. Root handles verified compliance/support web work separately.

Inspect rendered iPhone screenshots, iterate visually, and verify light/dark, large type, Today/company/brief/evidence/Saved/error and first-time flow when the onboarding branch is available. Run appropriate unsigned build/native checks. Commit owned changes, report hash, actual checks and limits. Do not merge or publish. Keep working through a complete, substantially improved visual slice, not a palette swap.

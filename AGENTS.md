# Project collaboration rules

## Product

Build an original, research-first investing app that uses Seeking Alpha's product workflow as a detailed reference. The user explicitly wants substantial company research and strong branding/UX. Read docs/PRODUCT.md and docs/SEEKING-ALPHA-BLUEPRINT.md first. Do not turn the app into a narrow journal or a contract calculator. Do not copy proprietary content, licensed data, branding or interface assets.

## Shared source of truth

- docs/ARCHITECTURE.md: canonical engineering architecture and implementation stages.
- docs/WORKFLOWS.md: canonical user journeys, screen transitions and acceptance checks.
- docs/API-CONTRACT.md: current reader API. Preserve v1 fields unless an explicit versioned migration is reviewed.
- docs/TEAM.md: worktree ownership, task status and merge order.
- contracts/: executable shared data definitions and fixtures, once present.

Documents describe targets separately from implemented behavior. Metadata-only filings are not completed research. Synthetic examples stay labeled; failures never silently substitute samples. No fake author, rating, forecast or continuous alert coverage.

## Product research

When a feature depends on how another product behaves, use REA where it can observe the relevant public workflow, or cite the product's own documentation when direct observation is unavailable. Record the page, date, user action, visible result and observation limits in [the research blueprint](docs/SEEKING-ALPHA-BLUEPRINT.md). Apply the finding to Kea's own design and verify the resulting flow in Kea. Use the source repository and simulator for ordinary Kea development.

## Parallel development

GPT and Claude must use separate worktrees and branches. Do not work directly on main. Use only the files assigned in your task. Shared contract changes require integration review before adoption by both lanes. If a change needs another owner's file, describe the interface need instead of editing it unannounced.

Recommended ownership: GPT owns backend/, contracts/, backend tests and ingestion/research services. Claude owns native App/ presentation, design system, UI lifecycle behavior and UI checks. The integration owner maintains root project configuration, canonical docs, CI and final merges. Cross-review each other's changes.

Commit completed scoped changes in your branch; do not merge another branch, force-push, rebase another agent's work or publish a release. Report exact changed files, checks run, unverified behavior and commit hash. The integration owner reviews and merges.

## Scope and correctness

Do not import the old analyst as an application dependency. Extract small evidence, metric-identity and calculation components only after tests establish their behavior. No full DCF/completion gate for ordinary research updates.

No secrets, .env values, private portfolio records, historical analyst datasets or generated build directories in commits. API keys remain server-side. Do not add paid providers, send messages, enable public access or submit to Apple without explicit task authorization. New source access must have a documented permitted basis.

Validate meaningful changes with the commands in docs/BUILD-STATUS.md and backend/README.md. Report a successful generic iOS build separately from physical-device UI testing. Fixture tests are not live-provider or model-quality tests. Cite only sources actually acquired; preserve source, publication/retrieval time, period, units and accounting basis.

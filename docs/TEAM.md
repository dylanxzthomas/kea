# GPT + Claude team

This is the **first-app repository**, `/Users/dylanszeto/Projects/investment-research-app`, with independent Git history. The old analyst repository at `/Users/dylanszeto/finance/investing/ai-investment-analyst` is outside this project and must remain unchanged. No runtime import, symlink or submodule points to it.

## Ownership and independent worktrees

| Lane | Branch | Absolute worktree | Responsibility |
|---|---|---|---|
| Integration / lead GPT | main | /Users/dylanszeto/Projects/investment-research-app | Canonical decisions, contract review, CI, integration tests and merges |
| GPT architecture | gpt/architecture | /Users/dylanszeto/Projects/investment-research-architecture | Architecture, user workflows and staged implementation plan |
| GPT contracts | gpt/contracts | /Users/dylanszeto/Projects/investment-research-contracts | Shared wire schema, clearly synthetic fixtures and semantic validation |
| GPT ingestion | gpt/filing-documents | /Users/dylanszeto/Projects/investment-research-documents | Bounded SEC document acquisition and evidence extraction with offline tests |
| Claude native experience | claude/native-experience | /Users/dylanszeto/Projects/investment-research-claude | Brand/design system, Today/Companies/Saved, company/brief/evidence reading, UI state and accessibility |

Agents in different worktrees never edit the same checkout. GPT workers implemented ingestion, evidence binding, research validation, storage, reader export/API, budget, model provider and operator workflows. Actual Claude Desktop Code executed the native task in the `First App Native` environment on `claude/native-experience`, returning native commit `42981bd48d88c40bc898ac1756b79f6d8ce704c4` and refinement `c21b4ccdd65c05a3a99a9a15dcf706c3821f451b`, both integrated. It inspected Dylan's Cosmos board and delivered build/native/simulator evidence in `tasks/CLAUDE-01-RESULT.md`. The CLI remained unauthenticated; this was the signed-in desktop Claude worker, not a relabeled GPT agent. GPT integrated the reviewed native refinement, privacy manifest and native CI checks on separate branches. See BUILD-STATUS.md for the actual merged verification and remaining release gates.

No recurring wake-up was successfully registered. A desktop heartbeat request failed; the remaining scheduler supports at most hourly checks and cannot supply the requested 15–30 minute cadence. Do not claim background continuation or a timer is active.

GitHub's CLI could not connect from the execution host; the browser new-repository flow was interrupted before creation. A remote URL is not asserted until returned by a successful creation or read. The local repository and worktrees are already usable independently.

## Start each session

1. Open only your worktree. Run `git branch --show-current` and `git status --short`.
2. Read AGENTS.md, docs/PRODUCT.md, docs/ARCHITECTURE.md, docs/WORKFLOWS.md and your task in tasks/.
3. Keep contract v1 stable. Ask the integration owner for a versioned/additive contract change; do not improvise mismatched Swift and Python fields.
4. Implement one reviewable slice and its meaningful checks. Record actual unavailable network/device/model paths explicitly.
5. Commit only owned files. Return the commit hash, paths, tests and unresolved limitations. Do not merge or force-push main.

## Merge sequence

The integration owner reviews architecture/workflows, then contracts/fixtures, then ingestion. Re-run the combined Python and contract checks. Update Claude's clean worktree to the reviewed main commit before its first implementation session. Claude then implements presentation against the shared fixtures while GPT develops backend source-to-research behavior behind the same contract. Review both branches and rerun iOS builds plus API-fixture compatibility before merging.

Later shared-model changes are coordinated first: commit/review the contract and fixture update, bring both lanes to that base, then let each lane consume it. A successful merge is not proof of runtime or research quality.

## First reviewable tasks

| ID | Owner | Deliverable | Acceptance |
|---|---|---|---|
| ARCH-01 | GPT architecture | docs/ARCHITECTURE.md, WORKFLOWS.md, IMPLEMENTATION-PLAN.md | Concrete modules, state/data transitions, source boundaries, current versus target distinction |
| CONTRACT-01 | GPT contracts | contracts/, scripts/check_contracts.py, tests/test_contracts.py | Existing v1 payloads accepted; malformed citations/modes/timestamps rejected; no fabricated live fixtures |
| SOURCE-01 | GPT ingestion | backend/documents.py and tests | Strict source URLs, bounded fetch/extraction, provenance, hidden-content handling and honest truncation |
| NATIVE-01 | Claude | tasks/CLAUDE-01-NATIVE-EXPERIENCE.md | Cohesive original reader; source sheets; state continuity; same API; actual build evidence |
| RESEARCH-01 | GPT backend next | tasks/GPT-01-RESEARCH-PIPELINE.md | One supported primary-source event produces a source-checked research artifact; no full valuation dependency |
| INTEGRATE-01 | Lead GPT | Integrated tree + validation report | Contract/backend tests and unsigned iOS builds pass; real-device and live-service gaps remain explicit |

Both models can independently review the same product, but they must not independently invent incompatible APIs or rewrite each other's assigned files.

## COSMOS-02 / launch-note refinement

User rejected the old palette. GPT owns the neutral visual/reader/help integration on gpt/cosmos-visual-02; gpt/first-win-onboarding delivered d801479, gpt/local-data-controls-02 delivered658eb93, gpt/http-hardening-02 delivered0c019af, gpt/support-site-02 delivered73f1d98, gpt/launch-compliance-02 delivered76c0674. Integration is on gpt/ux-integration-02. Actual Claude's next branch is claude/cosmos-redesign-02 in the same dedicated worktree, but its restart is not confirmed because the Mac locked. Do not label it active. Root must update its base to reviewed main before resuming, then assign visual QA/refinement rather than duplicate the implemented neutral palette.

Source review candidate b5a3b22 is only under research/drafts with a publication hold. It is not loaded by any live feed and contains no forged provider/cost/reviewer receipt.

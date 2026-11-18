# RESEARCH-01: one complete company-research slice

Owner: GPT backend lane, new first-app repository only. Run after ARCH-01, CONTRACT-01 and SOURCE-01 are reviewed and integrated. Use a new branch/worktree from that integrated main commit.

## Goal

For one supported company/event family, turn independently acquired permitted original material into a concise, inspectable research artifact. Preserve the broad company-research product: new filings are one input, not the final experience.

## Inputs and outputs

- Input: supported company ID, verified source-document identity, acquired content, publication/retrieval clocks and explicit coverage; prior source/version when a change is asserted.
- Output: known sourced facts, deterministic comparable metrics, possible interpretations labeled as such, contrary evidence where available, unresolved questions, original-source references and a research coverage state.
- Keep the existing v1 feed working. New detail/generation APIs must follow the reviewed additive/versioned contract.

## Boundaries

Use the new document provider and shared contracts. Existing analyst code can be inspected for small reusable algorithms, but no import/path/submodule dependency on that repository is allowed. No full DCF, target-price or autonomous agent-consensus requirement for a brief.

Model requests are server-side, bounded and explicitly configured; no secret is placed in the app, logged or committed. Do not call paid services without the task's configured authorization. A fixture-only integration must remain labeled unverified. Do not turn filing metadata or a cover page into an earnings analysis.

Every numerical comparison needs the same concept, period, unit and accounting basis. Citation existence alone does not establish entailment. Missing opposing evidence stays absent rather than manufacturing a second expert. Source failures are not “nothing changed.”

## Acceptance

Offline fixtures cover an ordinary disclosure, missing exhibit, incompatible periods/units, amended disclosure, conflicting claims, extraction failure and malicious instructions embedded in source text. A model contract test uses injected responses and rejects invented/mismatched evidence. A later real-source/model run must record what was actually acquired, checked and still unknown before being called live research.

Return a scoped commit, check results and known limits for cross-review by the Claude/UI lane and integration owner. No notifications, prediction-market adapter, recommendation score or production deployment in this slice.

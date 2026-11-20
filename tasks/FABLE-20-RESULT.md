# FABLE-20 result: cited questions and return updates (native)

Branch `claude/personal-assistant-20`, worktree `/Users/dylanszeto/Projects/investment-research-assistant-20`, base `8191aea`. Started 12:48 AM PT, November 20, 2026. Model: Opus 5.5 as selected by the user; included allowance (5-hour window 0% used at start). No model, provider or source calls, no credential reads, no billing change.

## Proposed files and seams (12:55 AM)

### New files, mine

| File | Holds |
|---|---|
| `App/OwnerQuestionModels.swift` | Wire DTOs for capabilities, submission, job envelope, answer and error, decoded with closed key sets like the owner records. A validator that checks job identity (request, symbol, version), state/result consistency, and that every answer citation names a source of **this exact draft** (same evidence id and source version) with a quote found literally in that source's excerpt. An answer that fails is not shown. Provisional until Root closes the schema; kept in one file so the change is local. |
| `App/OwnerQuestionStore.swift` | `OwnerQuestionStore`, memory only, bound to one owner session like `OwnerFilingCheckStore`. Injected `OwnerQuestionTransport` closures (capabilities, submit, job). One thread per symbol+version: unsent text, submitted turns, job ids. Never sends on view appearance. One submission in flight per thread; a retry of the same text reuses its `request_id`, so the server returns the same job. Polls only its own job ids with bounded backoff, stops at a fixed limit and offers "Check again". Cleared on disconnect or session change. |
| `App/OwnerQuestionViews.swift` | "Ask about this brief" entry in the reader and its sheet: company, version and generation date; "answers use only this version's N excerpts"; suggested questions from the draft (tap fills the field, never sends); 500 code point limit with counter; pending, answer, missing-evidence, failed and blocked states; answer paragraphs with E-chips that open the existing evidence sheet; cited sources with publication and retrieval clocks; private, AI-written, not reviewed status. |
| `App/OwnerReturnLedger.swift` (second phase) | Per-company last-read exact version and its original generation time, written when a reader opens. Return summary for the desk: newer stored version than the one last read, with its own date and a read action; quiet line otherwise. |

### Changes to my existing presentation files

- `App/OwnerDraftReader.swift`: the entry point, a sheet, and treating the open sheet as covering the reader so the reading position is not recorded under it. No change to the draft, saves, checkpoints or motion helpers.
- `App/OwnerWorkspaceViews.swift` (second phase): the return summary on the desk.

### Shared seams that need Root's agreement before I edit them

1. `OwnerResearchAPIClient`: a `post` alongside `get` with the same memory-only session, no redirects, bounded bytes, `application/json` only, and `capabilities()`, `submitQuestion(_:)`, `job(id:)`. I can write it to Root's exact contract, or Root can add it.
2. `OwnerResearchLoaders`: one optional member `questions: OwnerQuestionTransport?`, built from the client.
3. `OwnerResearchStore`: `let questions: OwnerQuestionStore`, adopted in `connect` and `disconnect` exactly as `filingChecks` is.
4. Return ledger persistence: a separate `owner-last-viewed.json` in the private owner file store, keyed by symbol, holding only version id, event id, generation time and the local time it was read. No address, token or text. Question: should it also be scoped by owner server address?
5. `scripts/generate_project.py` already globs `App/*.swift`. I regenerate locally to compile and do not commit `project.pbxproj`; Root regenerates on integration.

Until 1–3 are agreed, the store and views run against injected closures, and the reader shows the entry only when a transport is present.

## Work log

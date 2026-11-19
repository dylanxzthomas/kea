# CORE-08: explicit earlier-source context

November 19, 2026. Worktree `/Users/dylanszeto/Projects/investment-research-core-08`; branch `gpt/core-research-08`; base `792de66`.

## Implemented slice

Optional strict `baseline_source` config adds one exact earlier same-company primary-filing excerpt to the existing operator generation packet. Current event remains first; each source retains independent immutable identity, publication/retrieval clocks, selected ranges and full acquired/normalized hashes in labeled limitations. Both requested descriptors must be uniquely present before acquisition; no single-source fallback. Same filing, later/equal baseline publication, mismatched issuer/accession, identical selected text and failed excerpt/input bounds do not spend model budget. Existing single-source configuration works unchanged.

This enables a draft to inspect earlier disclosed context alongside current context. It does not extract comparable financial facts, compute a change, discover historical filings, establish independent corroboration or publish research. All existing explicit rights, one-call budget, default dry-run and substantive publication-review controls remain in place. Reader v1 unchanged.

## Changed files

- `backend/generate_research.py`: additive typed baseline config and bounded two-source composition.
- `tests/test_generate_research.py`: nine focused two-source tests with synthetic documents and temporary real SQLite stores.
- `docs/TWO-SOURCE-GENERATION.md`: exact interface, operator meaning and limitations.
- `tasks/CORE-08-RESULT.md`: this report.

## Checks

- `python3 -m unittest tests.test_generate_research -v`: **27 passed**.
- `python3 -m unittest discover -s tests -p 'test_*.py'`: **268 passed**.
- `python3 scripts/check_contracts.py`: **6 fixtures passed**, no API changes.
- Presence-only named environment check: neither `SEC_USER_AGENT` nor `OPENAI_API_KEY` configured in worker shell. No values searched or printed.

No live SEC/model calls, paid provider enablement, real corpus publication, UI changes, device tests or release occurred. Structural tests are not semantic research or source-rights verification. Baseline must still be in the existing latest-three metadata window, a known usability limit addressed only by a separate future discovery change.

## Follow-up: exact recent-submissions resolution

The lead approved a second bounded slice to remove the latest-three limitation for operator source selection. `backend/source_selection.py` now lists up to 100 supported metadata descriptors or resolves 1–2 exact IDs across one issuer's recent-submissions JSON (at most 5,000 aligned rows). Generation and source-preview CLI compose this shared operator resolver; their injected core seams remain compatible. `backend/research_api.py`, public feed limits, routes and v1 payloads are unchanged.

Exact selection refuses missing/duplicate requested IDs, malformed/unsupported matching rows and mismatched issuers; it does not guess a prior period or load archives. Model-free listing remains dry-run by default and only `--fetch` reads the named SEC identity/uses the existing metadata cache. No primary documents, model, budget or publication are involved in listing. Preview still acquires one explicitly selected bounded primary document only when separately requested. Fiscal-period comparability remains an operator review task.

Additional changed files: `backend/source_selection.py`, `backend/source_preview.py`, `tests/test_source_selection.py`, `tests/test_source_preview.py`, `docs/RECENT-FILING-SELECTION.md`; generation CLI composition and the new two-source doc updated. Twelve new tests include a baseline outside public top3 through source preview and unpublished two-source generation, malformed/duplicate arrays, list/row bounds and dry-run/SEC-only configuration behavior.

- Focused generation/preview/selection suite: **52 passed**.
- Full Python suite after follow-up: **280 passed**.
- Reader v1 fixtures: **6 passed**.
- `git diff --check`: clean.

No live requests, paid model calls, real corpus, actual fiscal comparison, UI/device tests or release were performed. This supersedes only the earlier latest-three operator limit recorded above; the public reader remains latest-three metadata.

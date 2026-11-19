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

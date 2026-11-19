# Private owner backend result

November 19, 2026. Implemented after root approved `63cb4b3` and the explicit local owner-inspection basis. Worktree branch: `gpt/private-owner-design-13`, based on `2102a7a`. No App, shared contract, storage schema, public reader, generation, source ingestion or budget code changed.

`backend.owner_api` is a separate opt-in loopback service with a dedicated session bearer token, explicit `--owner-inspection`, existing read-only database and the existing HTTP origin/framing/rate/worker protections. It serves authenticated company catalog, bounded newest-stored draft summaries and exact company/version detail. No source/model/ledger/review writer is supplied. Reads cannot generate, retry, approve or publish.

`backend.owner_projection` returns an independent closed owner DTO with `private_owner`, immutable `review_required`, `review_status=not_verified` and checked `publication_status=unpublished`. It preserves exact acquired source versions/quotes/clocks, qualified model interpretations, typed deterministic comparisons, all unknowns, original false public display flags and a bounded provenance subset. It never manufactures a human receipt. Sources with expired permission cannot return full text; list titles are redacted and detail returns the same unavailable/company-sources action as missing/wrong-company/published IDs. Actual publication-table absence is checked in the SQLite read transaction; immutable `review_required` alone is insufficient.

Exact route/DTO/startup/native-preservation documentation: `docs/PRIVATE-OWNER-API.md`. The authenticated catalog reuses the existing static registry; subsequent catalog additions are consumed from that registry and do not claim generated research coverage. Independent owner-native decoding, secure session-token handling, save/restart retention and simulator workflow integration remain root/Fable work. This commit does not make an ordinary reviewed `ResearchBrief` out of a draft.

## Checks

- `python3 -m unittest discover -s tests -q`: **363 passed**.
- New owner tests: **15**, covering fixture generation → save → process reopen → authenticated detail; exact closed shapes/citations/qualifiers/comparison values/unknowns/cost; false public display flags; unchanged SQLite bytes/no new ledger; public reader/export withholding; bounded company listing and `has_more`; immutable-state versus actual publication exclusion; expired detail/title redaction; authenticated company registry without DB access; token/origin/framing/body/request validation and sanitized logs/errors; response/rate limits; missing-database/token/assertion startup refusals; legacy policy preservation; supported arithmetic tampering and source/generation clock violations.
- Focused owner/public-reader/export/storage/HTTP suite before two final regressions: **80 passed**; complete suite above includes both final regressions.
- `python3 scripts/check_contracts.py`: **7 public v1 fixtures passed**, unchanged.
- `git diff --check`: passed.

Tests use authored fictional excerpts/provider metadata and temporary SQLite databases. No real credential, operator directory, source artifact, model/source network request, review, publication or paid call was read or performed. No public listener or native runtime test was performed. Existing source/model/cost/call/publication limits were not expanded.

# Source preview 07 result

Implemented `backend/source_preview.py` on `gpt/source-preview-07`, based on main `7a605fd`. Only the assigned new module, new tests, new documentation and this report changed. No reader API, existing generation/review code, source policy, database schema or cache architecture changed.

The CLI takes explicit supported symbol, exact current canonical filing ID, operator source-use basis and bounded start/maximum/context values. Default mode validates configuration only: no environment access, SEC/document client construction, network/model request, source echo or pretend receipt. Explicit `--fetch` reads only `SEC_USER_AGENT`, resolves exact non-demo metadata through the existing service and acquires one primary document with the same metadata/document throttle. No arbitrary source URL option, paid model, provider key, budget, research store, approval or publication is involved.

The acquired surrounding window is at most 12,000 Unicode code points, split without duplication into chosen text plus before/after context. The chosen size remains 200–6,000; context is 0–3,000 per side; offset is strict integer 0–2,999,999 and must exist at runtime. Whitespace-only chosen text fails even when context is available. Exact normalizer receipt parsing checks range, full length, raw digest binding and truncation; unknown parser/receipt formats, duplicate/missing/conflicting receipts fail closed. JSON names the surrounding extraction receipt separately from the chosen range, preserves raw/normalized hashes and original timestamps, and does not claim a generation source version or semantic review.

Explicit fetch may use the existing bounded SEC metadata cache. No primary HTML, excerpt, preview receipt, research version or cost DB is persisted by this command. Source text is deliberately printed only for `--fetch`; shell redirects/capture are operator-controlled copies. Source-use basis is an operator assertion; adapter consistency checks use denied downstream model/display flags and grant no rights.

Checks run:

- `python3 -m unittest tests.test_source_preview -v`: 13 tests passed.
- `python3 -m unittest discover -s tests -v`: 259 tests passed.
- `python3 scripts/check_contracts.py`: all 6 fixtures passed.
- `git diff --check`: passed.

Offline tests exercise later windows, exact hashes/clocks, Unicode offsets, 12k total cap/no full-document echo, short tails, outside/whitespace selections, strict config, current descriptor failures, malformed receipt failures, dry-run/no-environment safety, named SEC contact only, shared throttle and no model/provider/budget/storage module imports. Every acquisition uses synthetic HTML and an injected transport; no actual SEC or paid-model call occurred. No live content usefulness, source-rights audit, real review or production readiness is claimed.

Remaining operator work: inspect actual selected and surrounding text, decide whether scope is adequate, and compare final generation snapshot raw/normalized hashes, parser and chosen range before reviewing output. Generation re-fetches source; equal offsets alone do not prove equal content. No local-file mode or automatic section finder was added.

Integration documentation note (outside ownership): `docs/GENERATE-RESEARCH.md` and `docs/FILE-INGESTION.md` still describe a preview command as proposed/nonexistent. Root was notified to replace those stale paragraphs with a link to `docs/SOURCE-PREVIEW.md` during integration. The new command is implemented here; broader local-file/cached-source preview remains absent.

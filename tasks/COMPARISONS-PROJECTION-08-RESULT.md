# COMPARISONS-PROJECTION-08 result

November 19, 2026. Pure bounded reader projection/validation of the root-approved BRIEF-COMPARISONS scope. No source acquisition, paid model request, real review, live publication or native UI is claimed.

## Changed files

- `backend/financial_comparisons.py`: `validate_comparisons(comparisons, sources, *, company_id=None)` raises `ComparisonError` on invalid wire shape/context/arithmetic; `project_comparisons(packet)` projects up to three eligible immutable typed calculations. Neither function performs I/O or mutates the supplied packet/payload.
- `backend/reader_export.py`: projection hook after existing source-bound substantive review/current-permission checks; optional `comparisons` key appears only when nonempty, preserving legacy omission. Safe `ReaderExportError` wraps projection failure. Reader limitations explain selected YoY scope and omitted unsupported legacy calculations/precision.
- `tests/test_financial_comparisons.py`: 16 meaningful arithmetic, identity, provenance, bounds, legacy/export and rejection tests.

## Enforced behavior

Actual currency/count figures, supported scales and bounded canonical decimal strings; previous value strictly positive; identical metric/definition/entity/period type/fiscal label/unit/currency/scale/accounting basis/scope; nonoverlapping comparable-duration quarter/year periods with a 350–380-day YoY end-date separation. Exact citations reference existing source excerpts, canonical SEC archive issuer paths match the figure CIK, and each figure's period end is no later than its cited source's publication day (UTC day for timestamp publications).

The validator independently checks Decimal arithmetic under a local 80-digit context and two-place ROUND_HALF_EVEN, normalizing rounded zero to `0.00`. Positive/negative half-even ties are tested under an intentionally low ambient decimal precision. No binary float arithmetic is used. Both fact roles may cite the same acquired comparative filing.

The projector reconstructs/revalidates the typed packet, including the original comparable_change result/formula/ID and exact source-version citation bindings. It does not extract arithmetic from model text. Unsupported legacy calculation kinds/bases, unit/period/fact kinds, scale/input precision, citation counts or output precision remain in the full record; they are not relabeled, rounded inputs or replaced by an empty section. Supported calculations with invalid source/issuer/date context fail rather than silently disappearing. Metadata-only evidence cannot provide a projected figure.

The wire validator checks exact fields, up to three calculations, distinct calculation IDs, distinct previous/current fact IDs, same-ID fact-content consistency across a brief, 1–4 distinct citation pairs, known source IDs, exact quotes and value occurrence. Structural value/quote checks do not prove table/header/metric meaning; source review is still substantive work.

## Verification

- `python3 -m unittest discover -s tests -p test_financial_comparisons.py -v`: **16 passed**.
- Unchanged `test_reader_export.py`: **22 passed**.
- `python3 -m unittest discover -s tests -p 'test_*.py'`: **275 passed** on this branch's main-792de66 base plus projection changes; core discovery/generation follow-ups and root contract/native changes are separate branches.
- Root's actual new `contracts/fixtures/reviewed_comparison.json` payload was accepted directly by the pure validator. No fixture copy was edited here.
- Ad hoc malformed-field mutation sweep across comparison/figure/citation objects produced no exception classes outside `ComparisonError`.
- `git diff --check`: passed.

Export regression tests use deliberately fictional source excerpts and a fake non-test provider identity to exercise a live-shaped in-memory publication boundary; no actual model/reviewer/source authenticity is represented. Root owns the coordinated schema/checker/native integration. A typed SQLite save/reopen regression remains important: the core worker independently found an existing storage decoder `_construct(..., value, **changes)` argument collision when decoding NormalizedFact.value. That storage fix belongs to the root/core lane and is not hidden by these successful in-memory tests.

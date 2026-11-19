# COMPARISON-CROSSREVIEW-08: combined backend/native review

November 19, 2026. Reviewer worktree `investment-research-core-08`; read-only integration target `investment-research-focus-08`. Reviewed the integrated operator normalization, pure projector/export and actual Foundation native model/validator. Integration HEAD observed `a0e1fdd` with native follow-up edits still in progress; this is a working-tree review, not a final immutable-release certification.

## Independently exercised combined path

Ran an explicitly fictional injected provider and authored synthetic SEC-shaped HTML through the **combined integration code**, using temporary real SQLite research/cost stores only:

1. Parse operator financial context and acquire the one comparative current filing through an injected transport.
2. Generate exactly one bounded draft and save typed source figures/calculations as unpublished `review_required`.
3. Confirm unpublished records are absent, and a rejected-review fixture cannot publish.
4. Supply a clearly synthetic review-flag fixture solely to exercise the publication boundary; no actual source, person, provider or substantive review is claimed.
5. Close SQLite, reopen read-only and compare the restored immutable version.
6. Export the published fixture through actual `reader_export.export_brief` and validate the full response through actual `scripts.check_contracts.validate_response`.
7. Spy on the projector to confirm invalid publication approval is rejected **before** projection.

Four cases passed end to end, preserving exact input strings and two-decimal half-even results: 10→12 = 20.00; 20000→20001 = 0.00; 20000→19999 = 0.00; 99999999999999.9998→99999999999999.9999 = 0.00. One model-fixture call and 0.005 fixture dollars settled per case; no actual model/network request or expenditure occurred.

The independently inspected precision/range behavior uses bounded Decimal inputs. Publication/review validation precedes projector invocation in reader export. Unsupported legacy precision/kinds are omitted under the documented selected-comparison policy; invalid supported source identity/arithmetic causes export refusal. The reader does not reconstruct calculations from model prose.

## Reproduced findings and resolution

- The other reviewer reproduced that the operator range guard used ambient-precision `abs(rounded)` outside its local context. At Decimal precision 3, a representable result 99999999999899.99 was rounded upward by the guard and incorrectly refused. Fixed with `rounded.copy_abs()` in scoped commit `61387f4`, with a regression test.
- The operator binder accepted bare `sec.gov`, explicit :443 or shorter accession paths that the approved canonical acquisition/projector shape refused. Actual CLI acquisition already prevented these inputs; the pure seam was inconsistent. Fixed by reusing `documents.validate_filing_url` in `61387f4`, with a regression test. Permissions/storage unchanged.
- Python core/projector/contract validation accepted Unicode decimal-digit tokens (fullwidth or Arabic Nd) in source quotations while native `Decimal(string:)` refused them. Reproduced with the **actual compiled native validator**: an ASCII exported feed accepted and the identical fullwidth-digit feed rejected. Root chose native numeric-token-only digit normalization, preserving original source quote bytes. Recompiled root's current working tree after that patch: both ASCII and fullwidth exports accepted. Own core-binding policy test for fullwidth/Arabic values and exact quote bytes is `22aaf7e`; projection/native regressions belong to their owners.
- A further exact-identity mismatch was reported to root: Python accepts byte-distinct NFC/NFD fact IDs `fact:café` and `fact:café`; native Swift String equality treats them equal and rejects the same generated/exported/contract-valid response. Actual compiled reproduction confirmed rejection after the digit fix. Root is deciding/applying the identity resolution separately; this report does not claim it fixed.

## Scope and limits

All inspection of the integration worktree was read-only. Temporary scripts/response files/executables under `/tmp/core08_*` are local review aids, not project/runtime dependencies. No user databases, app container, portfolio data, secrets or real source/model provider were used. No simulator, physical device, paid operation, live research publication or release was exercised.

Actual source semantics remain outside structural testing: quoted number occurrence cannot establish table header, metric, period, scale or accounting meaning. Final full-suite/native/build evidence and the stabilized shared commit belong to the integration owner. The scoped normalization fixes passed 66 focused tests; the subsequent Unicode policy regression passed all 20 financial-context tests.

## Stable integration replay: `9a8382d`

Recompiled the actual `App/ResearchModels.swift` + `App/ResearchAPI.swift` from integration HEAD `9a8382d67178426db62b9960dcb86e35c3ffa94f` and replayed the exported ASCII, fullwidth-digit and NFC/NFD-distinct figure-ID responses. **All three accepted.** Root's exact UTF-8 figure-ID comparison and Data-keyed conflict map resolve the reported figure identity mismatch without changing source text or collapsing distinct wire identities.

Re-ran all four independent combined generate→temporary SQLite→review gate→close/reopen→export→actual contract-validation cases at that stable HEAD. **All four passed.** No remaining confirmed issue was observed in these specific exercised paths. This does not claim every Unicode identity/citation combination, real source/model quality, UI rendering, device persistence or production operation was tested.

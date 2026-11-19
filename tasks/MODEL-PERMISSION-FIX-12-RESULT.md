# MODEL-PERMISSION-FIX-12 result

November 19, 2026. Scoped implementation of root-approved private model permission separation, based on numeric-policy-v2 integration `a4e1467`. No real source, key, network/model call, reviewer approval or public publication was performed by this worker.

## Change

Added `SourcePermissions.permits_model(at)` requiring explicit model use and existing exclusive expiry. The operator generator preflight and per-source core generation checks use it, so an authorized private evaluation need not assert excerpt/derivative display rights. Fixed rejection text now names model-use permission.

The original combined `permits(at)` implementation is unchanged. `publish_research`, storage public selection, current publication/export checks, substantive review, immutable packet/version/provenance binding and reader serving are unchanged. Stored private drafts retain their exact display flags. Explicit storage basis remains separately required; no storage codec/schema, public API, app, policy-version constant, numeric guard, capacity/default, one-attempt accounting or other execution bound changed in this slice.

Updated only permission-semantics paragraphs in RESEARCH-PIPELINE.md and GENERATE-RESEARCH.md. The earlier independent audit/report remains a separate commit (`42eeed5`); this implementation does not depend on it being cherry-picked.

## Regression evidence

New `tests/test_model_permissions.py` exercises:

- Private model permission vs unchanged full display permission, including expiry equality and absent model grant.
- Every core source checked: missing/expired model use or metadata-only acquisition blocks before reservation/provider work.
- Generator missing/expired model use blocks before metadata/document/provider/budget access.
- Each missing-display-flag combination generates one synthetic `review_required` version, then actual temporary SQLite close/reopen preserves the flags and fictional settled cost.
- An otherwise approving synthetic receipt still fails direct core publication, transactional storage publication, local operator publication, forged-wrapper export and public reader serving. No partial review/publication is inserted; reader refresh makes no new model/source call. Authorized local operator inspection can still read the private draft.
- Post-generation display-flag mutation cannot reuse old immutable bindings, even if an attempted review changes its packet hash.
- Model-only CLI dry-run reads no environment, constructs no source/model client and creates no cost database.

Fixtures deliberately use a fake non-test provider identity in selected cases solely to exercise the live-shaped export boundary; all source text and receipts are explicitly synthetic. No resulting record leaves its temporary test directory or becomes actual research.

## Checks

`python3 -m unittest tests.test_model_permissions -v`: **6 passed**, including local operator-publication denial. Full branch Python suite: **336 passed**. Shared contract fixtures: **7 passed**. `git diff --check`: passed. Root/core's optional capacity patch is separate and was not applied here; this branch retains the existing default and bound.

# COMPARISON-PIPELINE-08 result

November 19, 2026. One synthetic subsystem-composition regression in `tests/test_comparison_pipeline.py`; no real source/model/person review or live publication is claimed. The fake non-test provider identity exists only to exercise the live-shaped export boundary in temporary files, following the existing pilot-roundtrip test convention.

## What the test exercises

1. An exact authored filing outside the public latest-three window resolves from one injected recent-submissions snapshot. One fictional primary HTML document contains both comparative periods; no baseline document is configured.
2. Actual `generate` binds the operator's two declared figures, derives the YoY calculation, calls the injected fixture provider once, settles its fictional receipt in a real temporary SQLite budget and saves only an unpublished research version.
3. The research store is closed and reopened read-only. Typed Decimal values, citations, packet fingerprint and complete immutable version survive the actual storage decoder. The public read-only reader returns no item before the explicit test receipt is published.
4. A clearly synthetic version/packet-bound receipt passes through the actual publication transaction. After another close/reopen, `PublishedResearchService(DatabaseReader(...), exporter=export_brief)` returns a payload accepted by the shared v1 checker, including `20.00`, both input values/scales/periods and their shared source ID.
5. Repeated reader refresh preserves the same payload without another provider or source call. On the source-permission expiry boundary the item is withdrawn without sample substitution. Recorded fictional cost remains `0.005` after reopening its separate ledger.

No server listener, network socket, user data, external provider or actual reviewer identity is used.

## Cross-review findings

Reviewed core `ec8b093` and integrated resolver manually. The one-current-source path, separate publication gate, no-spend invalid-context paths and minimal storage `_construct` decoder fix are coherent. Header/metric/accounting meaning is still an operator assertion requiring substantive source review; a numeric literal's presence does not prove that identity.

Reported two reproducible input-consistency defects to root/core: broader source URL acceptance than the approved canonical archive projector, and a result-bound `abs` outside the local Decimal context. Core fixed both in `61387f4`: reuse `validate_filing_url`, and use `rounded.copy_abs()`. Root authorized that fix to be cherry-picked for this test branch (local equivalent `9a728c5`). No core/root files were edited by the audit worker.

Core separately found Unicode digit-token/native parsing parity. Root selected native normalization of parsed Unicode Nd tokens while retaining the original quote bytes; backend behavior is unchanged. That native patch is outside this test's verification.

## Checks

- Based on stable root shared commit `b928a7b` plus approved core fix `61387f4`.
- `python3 -m unittest tests.test_comparison_pipeline -v`: **1 passed**.
- `python3 -m unittest discover -s tests -p 'test_*.py'`: **317 passed** on this branch before the separate Unicode projection cases.
- `python3 scripts/check_contracts.py`: **7 fixtures passed**.
- `git diff --check`: passed.

This test closes the offline typed-figure generation → SQLite → review gate → public reader contract seam. It does not close the actual configured source/model/reviewer run, semantic quality, hosted service or native runtime gate.

## Separate Unicode projection regression

At root's request, `tests/test_financial_comparisons.py` adds fullwidth and Arabic-Indic digit-source cases. Both produce canonical ASCII figure/result strings while preserving the exact original source excerpt and citation-quote UTF-8 bytes through projection/export. This exercises the existing Python Decimal token behavior and changes no production allowlist or quote content. The native token-normalization change is owned and verified separately by root.

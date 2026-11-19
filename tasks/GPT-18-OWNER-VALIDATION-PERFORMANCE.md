# Owner validation cost — evidence and proposal only

November 19, 2026. Root reference `6d437d9`; no production code/cache change. Read only the explicitly allowed MSFT, GOOG02, TSM01 and ANT02 owner DTO copies under `/tmp/investment-owner-pilot13/`, copied into a temporary benchmark directory. No token/key/session file, actual app container, UI, source/model/network or paid call was accessed.

## Method

Actual root Foundation sources, stable copies: `OwnerResearchModels.swift` SHA-256 `50c7258c2e8554be73447a443597c7118d188f6303fc9fd67e631df0dca2902d`; client `27bb971adee9a06d9dfddd3536dca468593bdc273139ff8d718856eae74a88a7`. Host: **arm64 macOS 27.0.1**, Apple Swift **6.4**, Swift5 language. Built separately with **-O** and **-Onone**, approximating Release/Debug optimization. This is not an iPhone/simulator or actual SwiftUI frame trace.

`tests/native/owner_validation_benchmark.swift` measures `OwnerResearchValidator.validate(draft, now: Date())` on the **main thread** using monotonic `DispatchTime.uptimeNanoseconds`. File I/O/Codable decoding are outside timing. Each DTO/build uses three fresh processes; each records its first validation, four unrecorded warmups, then 100 repeated validations (300 repeated samples). Each call has a local autorelease pool. Other desktop work continued, so wall times include scheduling/contention; first-process samples are not cold-boot measurements.

Two passes were run. The second also measures **complete sorted-JSON Data encoding + Data.hashValue**, with a new encoder/key each iteration. It creates no cache. Key cost excludes dictionary lookup/byte equality, cached-proof retrieval and clock checks; do not describe it as measured cache speedup.

## Observed elapsed times (milliseconds)

| DTO | -O median, pass1 → pass2 | -O P95 / P99, pass2 | Full Data encode/hash median / P95, pass2 | Key bytes |
|---|---:|---:|---:|---:|
| MSFT, 3 comparisons / 6K source | 1.532 → 2.200 | 6.426 / 11.577 | 0.258 / 1.018 | 14,982 |
| GOOG02, 1 comparison / 1,851 source chars | 0.994 → 1.427 | 2.750 / 4.109 | 0.210 / 0.458 | 14,343 |
| TSM01, 1 comparison / 4,200 source chars | 0.959 → 1.643 | 2.721 / 3.999 | 0.226 / 0.569 | 17,012 |
| ANT02, no comparison / 6K source | 0.179 → 0.252 | 0.686 / 1.366 | 0.132 / 0.299 | 12,495 |

| DTO | -Onone median, pass1 → pass2 | -Onone P95 / P99, pass2 | First validation median, -O pass1 → pass2 |
|---|---:|---:|---:|
| MSFT | 1.698 → 3.814 | 7.680 / 9.899 | 8.334 → 14.683 |
| GOOG02 | 1.451 → 2.757 | 5.064 / 8.167 | 6.099 → 9.877 |
| TSM01 | 1.228 → 1.988 | 3.561 / 4.306 | 6.675 → 10.324 |
| ANT02 | 0.269 → 0.568 | 1.913 / 2.731 | 4.790 → 6.312 |

First-validation -O samples ranged **4.13–25.07 ms** across both passes. Debug first-validation medians in pass2 were **8.25–16.68 ms**. Pass2's largest -O repeat was an MSFT **50.66 ms** outlier; its first-pass max was **3.54 ms**. This large difference is a reason to retain the contention caveat, not to claim a deterministic 50 ms validator CPU cost. Debug key encode/hash medians were **0.151–0.318 ms** in pass2.

**Conclusion:** ANT's simple record is relatively cheap; repeated comparison-rich validation is not comfortably free inside UI evaluation. Several 1–4 ms checks can materially consume a 16 ms frame. For illustration only, four pass2 Release MSFT medians total about 8.8 ms, before layout; this is not a measured frame or a sum-of-percentiles frame estimate. Actual per-frame call counts/jank were not profiled. A narrow structural-proof cache merits review; no generic optimization pass or launch blocker is inferred.

## Proposed bounded structural-proof cache — not implemented

1. **Exact full-content key:** serialize the entire immutable OwnerDraft with sorted JSON keys and use the resulting **Data with byte equality** as the dictionary key. Include all claims/citations, exact source text/version, permissions/expiry, comparisons, clocks, provenance, status, company and unknowns. Never key by version ID, fingerprint alone or synthesized OwnerDraft/Swift String Hashable equality: canonical NFC/NFD equality can treat a changed citation as equal even when literal/UTF8 source matching rejects it. A hash collision must still require complete Data equality. A cached encoding attached to an immutable validated wrapper could later avoid repeated encoding, but that is a separate reviewed interface, not this benchmark.
2. **Structural proof once, time eligibility every lookup:** validate the exact full value using its rigorously parsed original inspection instant, retaining the existing complete citation/numeric/qualifier/period/arithmetic rules. Cache only a successful proof together with the immutable inspection instant and earliest source expiry, parsed with the **same precise timestamp semantics** as validation. On every lookup require `currentNow >= inspectedAt` and `currentNow < earliestExpiry` when present. This preserves clock-rollback/future-read rejection and finite expiry. Never turn a temporary clock/expiry rejection into a permanent structural verdict. Do not remove full validation on uncached/oversized values or weaken network/store input boundaries.
3. **Bounded/process-local:** proposed maximum **32 entries and 2 MB total exact-key bytes**, whichever comes first, with bounded eviction; larger values fall back to full validation rather than become invalid. No disk cache, credential field or new network capability. Clear private proof entries on disconnect/reset and remove affected entries on private deletion. A proof never grants session authentication, public display rights or human approval; existing pinned-session guards, current-access refresh wakeups and foreground checks remain independent.
4. **Acceptance before adoption:** NFC versus NFD citation tampering with the same version ID must miss/reject; all source/permissions/clock/metric mutations must miss; expiry and backward clock transitions must still withdraw access without requests or rewriting saves. Existing 16 access / 61 lifecycle tests remain required. Measure hit-path encoding+lookup+time-check cost with the same inputs after implementation rather than claiming the encoding-only figures above are final UI performance.

This proposal is deliberately limited to avoiding repeated immutable semantic/structural work; it does not justify a version-ID bypass or skipping current source eligibility. Root must approve before implementation.

## Reproduction / retained numeric evidence

Compile the benchmark with the four Foundation files used by `owner_api_check.swift` and `-O` or `-Onone`, then run `owner_validation_benchmark /absolute/path/to/approved-owner-draft.json 100`. It emits first-call and individual repeat/key timings as JSON, with no source text. Numeric sample sets remain at `/tmp/owner-validation-benchmark18-results.json` (pass1) and `/tmp/owner-validation-benchmark18-with-keys.json` (pass2). No actual DTO copy is committed. `git diff --check` passed.

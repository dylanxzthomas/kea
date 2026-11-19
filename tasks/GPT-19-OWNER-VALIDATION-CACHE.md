# Exact-value owner read validation cache

Only `OwnerResearchStore.availableDraft` now uses an in-memory positive-proof cache. Network reads, desk reads, saves, persisted snapshot decoding, and the public `OwnerResearchValidator` continue to run complete validation. There is no API, wire, policy, source-rights, publication or persistence change.

Each lookup encodes the entire immutable OwnerDraft with sorted JSON keys and uses `Data` byte equality. Version IDs, synthesized OwnerDraft equality, and canonical Swift String equality are not cache keys. Successful complete validation at the exact inspection clock establishes the immutable proof. Every hit independently checks `inspectedAt <= current clock` and `current clock < earliest source expiry`; expiry equality fails closed. The validator's precise UTC/fraction arithmetic is retained, including offsets and sub-millisecond values.

LRU eviction bounds this cache to 32 entries and 2,000,000 retained serialized-key bytes, plus bounded bookkeeping. The dictionary and recency list share the stored Data backing value; a cache hit does not retain its newly encoded input buffer. An individually oversized key receives complete validation on every call and is never retained. Failed structural validations create no proof. Disconnect and successful saved-item removal clear the cache; no token or cache is written to disk. Session ownership and existing expiry notifications remain separate requirements.

Verification: 99 new exact-byte cache/Store checks passed, including an NFC/NFD citation change that compares equal as OwnerDraft but fails the unchanged literal source validator, same-ID valid/invalid changed bodies, positive-only caching, rollback before inspection, exact expiry boundaries, timezone/sub-millisecond parity, real 32-entry LRU eviction, byte pressure from valid large Unicode records, uncached oversized fallback, and Store candidate/expiry behavior. Existing 61 Store/persistence, 16 local expiry and 16 independent desk-read checks also passed. All use fictional temporary fixtures and no network.

The standalone check is `tests/native/owner_validation_cache_check.swift`; the read-only performance runner is `tests/native/owner_validation_cache_benchmark.swift`. Compile either with Swift 5 and the Foundation ResearchModels/ResearchAPI/ResearchPersistence, OwnerResearchModels/OwnerResearchAPIClient/OwnerResearchPersistence/OwnerResearchStore files; the check takes the fixture directory produced by `python3 -m tests.native.write_owner_fixtures /tmp/owner-cache-fixtures`. The benchmark takes explicit safe DTO JSON paths and uses ContinuousClock, interleaving 100 cache hits (including complete key encoding) with 100 full validations. It reads no app container or credential files. Performance is a local CPU-path measurement, not a UI frame or device benchmark.

Final optimized Swift 5 run on this arm64 Mac, 100 interleaved repetitions per safe actual DTO (milliseconds; concurrent integration activity can affect wall times):

| DTO | Cache median / p95 | Full validator median / p95 | Cold cache | Key bytes |
| --- | ---: | ---: | ---: | ---: |
| MSFT unpublished | 0.340 / 0.819 | 2.499 / 4.291 | 8.112 | 14,982 |
| GOOG private 02 | 0.268 / 0.729 | 1.791 / 4.233 | 4.649 | 14,343 |
| TSM private 01 | 0.292 / 0.806 | 1.830 / 2.929 | 2.066 | 17,012 |
| ANT private 02 | 0.174 / 0.454 | 0.322 / 0.815 | 0.708 | 12,495 |

The cache maximum observed hit was 2.052 ms; first validation remains complete and can be slower. A prior run of the same cache before the stored-buffer reuse tweak measured lower wall times under a quieter load. No UI performance guarantee is inferred. These copies were explicitly provided for safe read-only work under `/tmp/investment-owner-pilot13`; their bodies and benchmark output are not committed.

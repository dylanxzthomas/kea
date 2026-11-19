# Reader restore and asynchronous-state correctness

Changed ResearchPersistence.swift and ResearchStore.swift without changing API v1 or local-state format v2. Work stays in the separate first-app repository.

- Future/invalid local-state versions are rejected and preserved rather than silently downgraded. Saved snapshots must pass content validation and have unique IDs; a bad snapshot quarantines the original file rather than silently discarding user data.
- Restored connected caches pass the same semantic feed checks as network responses, require a valid server and match their recorded requested symbols. Sample content, broken citations and insecure/mismatched caches are not rendered as connected research.
- Cache rejection has a visible explanation. If an unreadable cache cannot be moved aside, later automatic cache writes are blocked until explicit local reset succeeds. Source switching does not erase quarantined recovery copies.
- Default API loaders remain unchanged in purpose; controlled loaders allow real store tasks to receive deliberately late offline test responses. Tests check source-switch identity, retained freshness on refresh failure, reset/relaunch and sample/live isolation.

Validation: native fixture/validator/state checker passes (65 individual checks); injected local data checks pass (43); asynchronous lifecycle checker passes (10); unsigned generic iOS Release build succeeds (`/tmp/first-app-state-04-build.log`); diff whitespace check passes. CI now includes the asynchronous checker, but no remote CI execution is claimed.

All state tests use temporary directories and controlled synthetic responses. No actual app data, HTTP/source/model call, paid provider, SDK, account, analytics event or public content was touched. Compilation and these checks do not replace Claude's integrated UI/system-picker/VoiceOver verification.

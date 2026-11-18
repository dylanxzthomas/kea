# Offline native checks

From the repository root on a Mac with Xcode command-line tools:

```sh
xcrun swiftc -swift-version 5 -parse-as-library -D DEBUG App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ContractFixtures.swift tests/native/native_fixture_check.swift -o /tmp/native_check
/tmp/native_check "$PWD"
```

The checker compiles actual Foundation-only app sources. It checks canonical fixture wrappers, wire validation, embedded fixture copies, sample labels and local-state migration/quarantine. It makes no network/model requests and is not a simulator UI test.

After intentionally changing contract fixtures, regenerate embedded Debug copies with `python3 tests/native/embed_contract_fixtures.py` and review the diff before running this check. Generic builds and actual simulator evidence are recorded in docs/BUILD-STATUS.md and tasks/CLAUDE-01-RESULT.md.

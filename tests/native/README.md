# Offline native checks

From the repository root on a Mac with Xcode command-line tools:

```sh
xcrun swiftc -swift-version 5 -parse-as-library -D DEBUG App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ContractFixtures.swift tests/native/native_fixture_check.swift -o /tmp/native_check
/tmp/native_check "$PWD"
```

The checker compiles actual Foundation-only app sources. It checks canonical fixture wrappers, wire validation, embedded fixture copies, sample labels and local-state migration/quarantine. It makes no network/model requests and is not a simulator UI test.

After intentionally changing contract fixtures, regenerate embedded Debug copies with `python3 tests/native/embed_contract_fixtures.py` and review the diff before running this check. Generic builds and actual simulator evidence are recorded in docs/BUILD-STATUS.md and tasks/CLAUDE-01-RESULT.md.

## Local data controls

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ResearchStore.swift tests/native/data_controls_check.swift -o /tmp/data_controls_check
/tmp/data_controls_check
```

This check uses injected temporary stores, including corrupt/recovery files and failure cases. It does not reset actual app data or test the system export picker UI.

## Asynchronous reader lifecycle

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ResearchStore.swift tests/native/async_store_check.swift -o /tmp/async_store_check
/tmp/async_store_check "$PWD"
```

This checker releases controlled, deliberately late responses through the actual store tasks. It verifies source-switch isolation, dated retained content on refresh failure, reset/relaunch without stale response resurrection and sample/live separation. It uses temporary files and synthetic contract data, with no HTTP server, actual app container or provider requests. Persistence checks also reject future state versions, malformed saved claims and invalid connected caches while preserving original bytes.

## Reader response boundaries

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift tests/native/reader_api_check.swift -o /tmp/reader_api_check
/tmp/reader_api_check "$PWD"
```

This separate Foundation check validates the actual directory/feed validators against all v1 fixtures, malformed/duplicate company IDs, citations and source fields, credential-bearing URLs, filing authorities and real date/time ordering. It makes no network call and does not edit local persistence or SwiftUI files. General HTTPS evidence links remain supported, including issuer IR links and valid nonstandard HTTPS ports; only live `filing_url` is restricted to the documented official SEC authorities/port. Mode safety relies on `is_demo` and illustrative coverage, without a wording regex for custom demo text. `validBrief(_:)` retains its existing call signature for saved-state validation; feed validation additionally checks the response's generation time and, when supplied, requested symbols.

The native client still checks its transport byte cap after URLSession has allocated the response. This change does not introduce a streaming transport or claim live HTTP/device testing.

## Account-free HTTP transport

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift tests/native/transport_privacy_check.swift -o /tmp/transport_privacy_check
/tmp/transport_privacy_check "$PWD"
```

Five assertions inspect the actual shipping session factory: ephemeral configuration with cookie storage/acceptance, credential storage and URL-cache storage disabled, and explicit refresh policy. Five separate in-memory URLProtocol checks exercise API routing and headers. The stub emits Set-Cookie/cacheable JSON but bypasses normal HTTP cookie/cache handling, so its result does not prove normal HTTP behavior. A temporary mutation removing the shipping overrides makes the policy assertions fail. Real HTTP cookie/cache integration, Safari, hosting logs, OS diagnostics and the existing post-allocation response-size limit remain outside this check. No actual cookie jar, keychain, app data or network is used.

# Native owner data/client foundation

November 19, 2026. This is a data/transport foundation for `PRIVATE-OWNER-API.md`, not the completed native workspace. Root owns Xcode target references, owner Store/session connection, independent persistence and UI integration; Fable owns presentation when its session is available.

New files: `App/OwnerResearchModels.swift`, `App/OwnerResearchAPIClient.swift`. No existing native models/client/store/persistence or public v1 code was changed.

```swift
let client = try OwnerResearchAPIClient(
    address: "http://127.0.0.1:8788",
    sessionToken: tokenHeldOnlyInMemory
)
let companies: [ResearchCompany] = try await client.companies()
let list: OwnerDraftListResponse = try await client.drafts(symbol: "NVDA")
let draft: OwnerDraft = try await client.draft(
    symbol: "NVDA", versionID: list.items[0].versionId
)
```

`OwnerDraft` and every nested owner record are independent immutable Codable/Hashable types. Properties follow native `versionId`, `eventId`, `sourceVersion`, `evidenceId`, `packetHash` spelling. `OwnerDraft`/summary/source are Identifiable. Its company is closed `OwnerResearchCompany` with `symbol`, `name`, `cik`, convenience `.researchCompany` and `.edgarURL`. Catalog results return existing `ResearchCompany` directory values; no research brief conversion is provided.

All owner records require their closed fields, including an explicit nullable source expiry. Wire decoding uses `ResearchJSON.decoder` snake-case strategy; local Codable roundtrips use ordinary JSONEncoder/JSONDecoder. Reusable validation is mandatory after local decode, before presentation:

```swift
try OwnerResearchValidator.validate(
    draft, expectedSymbol: "NVDA", expectedVersionID: requestedVersion,
    now: Date()
)
try OwnerResearchValidator.validate(list, expectedSymbol: "NVDA", now: Date())
try OwnerResearchValidator.validate(catalogResponse)
```

This checks explicit private/unpublished/not-verified status, version/hash formatting and provenance binding, company CIK, source versions and literal quotations, acquisition, actual source/generation/read clocks, source expiry, bounded claims/unknowns, exact extractive summary and interpretation qualifiers. Supported comparison validation uses the transmitted company CIK, never an eight-symbol whitelist. It preserves exact decimal/scale strings, Unicode source quotes, canonical SEC issuer URLs, actual fiscal periods, UTC publication days and Decimal half-even arithmetic. Source evidence is not human-reviewed merely because it passes these checks. The DTO omits some original generation inputs; native validates transmitted identity bindings, not a recomputed complete packet/version cryptographic hash or model semantic entailment.

Saved owner files must stay outside ordinary reviewed v1 caches/exports and preserve the complete wrapper/status/provenance/unknowns. Decode and revalidate independently; expiry makes fulltext unavailable, but a load error must not erase the saved file or silently relabel it current/reviewed. Root implements retention/recovery. The DTO contains no credential, raw provider output, reviewer receipt or `ResearchBrief`.

The client accepts only an HTTP/HTTPS loopback root URL and a separate 64-hex session token. It sends the token only as Authorization on the three explicit GET routes. Its ephemeral session disables cookies, shared credentials and HTTP caching, refuses redirects and bounds request/resource timeouts to 15/20 seconds. Response data is streamed with a 2,000,000-byte limit and the stream task is canceled on completion/error. No generation, retry, budget or publication API exists. Drop the client on disconnect; tokens are not Codable, saved, exported or used as cache keys. UI errors are static; raw server/provider bodies, URLs and headers are not reflected.

## Offline Foundation checks

From the repository root, write authored test fixtures to a temporary directory, compile and run:

```sh
python3 -m tests.native.write_owner_fixtures /tmp/owner-native13-fixtures
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/OwnerResearchModels.swift App/OwnerResearchAPIClient.swift tests/native/owner_api_check.swift -o /tmp/owner-native13-check
/tmp/owner-native13-check /tmp/owner-native13-fixtures
```

The Python helper creates a temporary fixture SQLite database, saves/reopens a generation-shaped fictional version and uses the actual owner service projections. It never reads the operator database or calls a provider/source. The native runner uses URLProtocol in memory for actual client paths. This verifies the Foundation data/client boundary; it is not a native UI, simulator, physical-device, hosted service, real-source or paid model test.

## Independent Store and persistence lifecycle runner

Once root's `OwnerResearchStore.swift` / `OwnerResearchPersistence.swift` are present, the same helper additionally supplies genuine second-version and expiring-source fixtures. Run from the integrated checkout:

```sh
python3 -m tests.native.write_owner_fixtures /tmp/owner-native13-store-fixtures
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/OwnerResearchModels.swift App/OwnerResearchAPIClient.swift App/OwnerResearchPersistence.swift App/OwnerResearchStore.swift tests/native/owner_store_check.swift -o /tmp/owner-native13-store-check
/tmp/owner-native13-store-check /tmp/owner-native13-store-fixtures
```

The independent review compiled read-only copies of the two root-owned files in `/tmp`; it did not edit or commit them. The runner uses only temporary reading directories and controlled continuations that deliberately ignore cancellation until released. It checks private save/restart/status/rights/unknowns/provenance/anchor preservation, no persisted token or reviewed feed files, retained list clocks after failure, exact version transitions, late catalog/list/detail responses after disconnect/session changes, expired-source unavailability without erasure, corrupt/future-envelope byte preservation and write failures without saved-memory mutation. It does not exercise SwiftUI, simulator presentation, Keychain or actual HTTP transport. Regenerate the expiring fixtures before a run rather than reuse them after their five-minute expiry.

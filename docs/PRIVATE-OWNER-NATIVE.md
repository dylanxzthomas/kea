# Native owner data/client foundation

Run `python3 scripts/check_owner_native.py` for the current private-client checks, including reported Financials. The dated sections below record earlier acceptance runs. [Current build and live verification](BUILD-STATUS.md)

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

The integrated model/transport, Store/persistence, current-access, independent desk-read and
exact-byte validation-cache regressions also have one offline entry point:

```sh
python3 scripts/check_owner_native.py
```

It compiles the six Foundation runners, then creates fresh authored expiry fixtures in a
temporary directory, runs all 281 checks and removes that directory. It reads no operator
database, session file or provider credential and makes no source/model/network request.
The same command runs in the macOS CI job; its success is separate from actual HTTP or UI acceptance.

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

The expanded runner also covers `connect(bootstrapData:)`: exact keys/schema/value types, malformed/empty data, a valid padded 4,097-byte JSON refusal before factory access, exact 4,096-byte acceptance, and invalid-token refusal through the production client constructor without HTTP. It now passes **52** lifecycle/bootstrap checks.

With root's owner persistence version 2, the runner adds a fractional-clock regression: `inspectedAt` ends in `.250`, actual Store save time in the same second ends in `.500`, and a file/restart roundtrip must retain the exact save Date without falsely quarantining it. It checks numeric version-2 save encoding independently of the shared second-precision ISO encoder. A valid version-1 ISO snapshot still loads and migrates to numeric version 2 on the next real save, retaining the original recorded timestamp; the future-version-999 recovery check still preserves exact bytes. The combined Store/bootstrap/persistence runner now passes **61** checks. Root owns the persistence implementation; this lane adds regression coverage only.

## Current read-access and expiry checks

After root's `availableDraft` / `refreshAccess` Store implementation is integrated, run the focused access check with the same authored fixtures:

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/OwnerResearchModels.swift App/OwnerResearchAPIClient.swift App/OwnerResearchPersistence.swift App/OwnerResearchStore.swift tests/native/owner_access_check.swift -o /tmp/owner-access-check
/tmp/owner-access-check /tmp/owner-native13-store-fixtures
```

**16 checks pass** using controlled-clock and short real-clock expiry variants of the fictional DTO. They prove that an old loaded predicate may remain true while `availableDraft` refuses its expired text, saved metadata/bytes remain intact, explicit `refreshAccess` changes the published revision without loaders, a real local deadline notifies a Combine observer and withdraws eligibility, disconnect cancels the former unsaved deadline, and saved sources still expire while disconnected without network requests or file rewrites. Each controlled wait is bounded to eight seconds; short real deadlines are constructed at runtime. Existing **61** lifecycle/bootstrap/persistence checks pass against the same Store inputs. The tests do not render SwiftUI; reader/hero/evidence views must actually consume the shared helper and revision updates. Root/Fable own that integration and runtime verification.

## Actual loopback HTTP acceptance

The Foundation URLProtocol check alone does not prove networking. Run the separate bounded acceptance from an integrated checkout that contains the root-owned Store/persistence:

```sh
python3 -m tests.native.check_owner_http
```

From a separate test branch, `--native-root /absolute/path/to/integration-checkout` supplies only those two Swift review inputs. The script copies them into a temporary directory, compiles the actual client/Store runner (240-second compile bound), seeds one authored fictional version into temporary SQLite, then binds a temporary server to an OS-selected `127.0.0.1` port. A cryptographically random **test-only** owner session token goes to Swift on stdin and Authorization headers; it is never a CLI argument, URL parameter, credential file or model key. The Swift run has a 60-second bound. Python supplemental requests bypass proxies, use five-second timeouts and check unauthenticated/query-token refusals, absent public/generation/publication routes and POST refusal. A test-only bounded peer burst of 24 prevents unrelated rate exhaustion during the short acceptance sequence; production defaults are unchanged.

The shipping Swift client performs real URLSession HTTP for catalog/list/detail and a wrong-token 401, then the production Store imports the bootstrap, connects, loads, saves, disconnects and restores its independent owner snapshot. It preserves original false public flags/status/calculation/provenance/anchor, writes no reviewed v1 state/cache and persists no token. The script checks SQLite bytes unchanged and stops/closes/joins the temporary server before deleting all test state. It never contacts a source/model provider or reads operator credentials/private databases. If the environment prohibits a loopback listener it reports **BLOCKED**, with no URLProtocol substitute or success claim.

Observed acceptance: **14 actual Swift HTTP/Store checks and 9 actual Python HTTP checks passed**. The initial sandbox blocked loopback binding; the same authorized local-only test passed with local-network permission. This is actual terminal Foundation networking, not a native UI/simulator, physical-device, hosted or paid-model test.

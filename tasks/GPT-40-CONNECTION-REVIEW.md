# Explicit HTTPS connection import review

GPT phase on `gpt/connection-review-20` from Root `efb8c9f`. Scoped to client construction, Store connection assembly, `OwnerConnectionView`, the new ephemeral import/checker and this report. No backend, project generator, CI, Info.plist, certificate, keychain, signing or deployment file changed. No actual host, source/model request, credential or app-container data was accessed.

## User flow

Choosing a valid local session file keeps the existing quick connection. A remote session file instead stages a memory-only capability and shows the **exact canonical HTTPS origin** inline with Connect/Cancel. Nothing is requested by that import until explicit Connect. The text explains where the separate private session token will be sent, normal system certificate validation and redirect refusal. Import is available while another connection exists: staging, Cancel and rejected data leave that connection and its verified return-marker namespace intact.

Cancel, replacing an import, Done and leaving the connection view discard the staged token. The token is never rendered in the review UI. Only the endpoint/review state is exposed outside its implementation file; descriptions are redacted. Its consumed capability cannot be replayed. Swift does not guarantee erasure of earlier String allocations; this code drops owned references and does not claim secure memory zeroization.

Manual entry and `owner.connect(bootstrapData:)` remain local-only. Raw bootstrap data cannot silently enable remote access even with injected factories. A remote HTTPS address in a source, redirect or capabilities response is not an origin grant. No new account/token format or provider credential belongs in this flow.

## APIs and boundaries

- `OwnerResearchAPIClient.init(address:sessionToken:session:allowedHTTPSOrigins:)` adds the optional allowlist **after** the existing `session` argument; default `[]` preserves the original loopback-only calls/acceptance through `OwnerConnectionPolicy.baseURL`. The base is immutable. Cookie/credential/cache-free transport, strict response URL checks, normal TLS and refusal of all redirects remain unchanged.
- `OwnerConnectionImport(data:)` accepts only bounded UTF-8 `private-owner-session-v1` JSON with exactly `schema`, `address`, `session_token`; it refuses malformed types, unknown/duplicate fields (including escaped duplicate keys), wrong token shape, insecure remote HTTP, URL credentials/query/fragment/non-root paths, Unicode/percent-encoded or ambiguous addresses and unsupported origins/ports. It is not Codable or persisted.
- Exposed metadata: `address`, `displayOrigin`, `requiresReview`. `discard()` invalidates its private credential reference. Only the same-file Store connection extension reads that reference.
- `owner.connect(imported:)` accepts local choices; `owner.connectRemote(approved:)` is the explicit user-review route. The latter constructs a client with exactly the staged origin in its allowlist. A failed construction does not disconnect the earlier connection. The staged token is consumed in either successful establishment or failed construction.
- Store initialization retains the existing two-argument factory and adds an optional three-argument `remoteFactory(address, token, approvedOrigin)` for controlled tests. Internal `importedConnectionLoaders`/`beginConnect` share the existing cancellation, session replacement, directory validation and assistant adoption. Root can add research-job adoption after integration. `returnOrigin` becomes non-null only after the new directory is verified; staging never changes it, and an actual approved switch clears the old connection normally.

Root integration must include `App/OwnerConnectionImport.swift` in the project/shared Foundation sources and add `owner_connection_import` to the native runner. No runner/project changes were committed in this lane.

## Verification

- **62 new native checks passed** with an authored token/endpoints and intercepted URLProtocol: zero new requests before approval/Cancel/rejection; local quick flow; default remote refusal; exact singleton approval; wrong authority refusal; consumed/cancelled capability cannot replay; bearer only in header; verified namespace adoption; malformed/duplicate/escaped/oversized input; same-authority/cross-authority redirect refusal; no redirect follow-up request; wrong final response URL rejection; no session/token persistence.
- Existing **71 owner API/model/transport** and **75 Store/persistence lifecycle** checks passed with the new dependency. These include existing local/bootstrap flows; no production helper call signature was removed.
- Unsigned generic iOS Simulator Debug build passed from a temporary snapshot of tracked App sources plus the new import (33Swift files) using the unchanged generator, preserving Root-owned project files. Swift parse and `git diff --check` passed.
- The tests intercept HTTPS requests; they do **not** prove a real certificate/handshake, reachable hosted service, reverse proxy, physical-device installation or successful user gestures. No app was installed/launched. Remaining runtime QA: exact long-origin review at large text, Cancel/Done/replacement cleanup, keeping the prior connection, local import picker continuity and explicit approved connection to a separately authorized real TLS endpoint.

This prepares the native connection contract. A reachable trusted HTTPS front end, device availability and signing remain separate Root/operator work; this phase created none of them.

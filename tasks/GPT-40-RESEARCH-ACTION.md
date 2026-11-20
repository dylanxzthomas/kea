# GPT-40 — Explicit native research action

Branch: `gpt/research-action-20`. Original component based on `2b30021`; parent-authorized integration reviewed against `7e1401b`.

## Delivered scope

- `App/OwnerResearchJobStore.swift`: session-scoped, memory-only explicit filing research requests using the existing assistant transport, submission, job and result contracts.
- `App/OwnerResearchJobViews.swift`: compact reusable SwiftUI filing action, availability, pending/recovery/error states, and an explicit exact-version Read action.
- `tests/native/owner_research_jobs_check.swift`: authored in-memory component and parent-connection checks. No credential, owner cache, live source, network, model or paid request is accessed.

The original component commit touched only these files and this report. The follow-up integration changes the owner store, workspace routing, company page and filing notices, plus the generated project and Foundation runner. It preserves the imported HTTPS session review, return ledger, existing reader and API client. No project generator or CI logic changes. No new fonts, libraries or React surface. Existing native palette, buttons, disclosure motion and text styles are reused; settings and numeric motion are unchanged.

## Integrated entry points

- `OwnerResearchStore` owns one `researchJobs`. Only a validated company-directory connection adopts its assistant transport. Disconnect clears it synchronously alongside questions. Connect, list reload, detail read and metadata check do not submit research or even read assistant availability.
- Each checked filing notice offers a compact expandable **Research this filing** control. The company page offers the same control for the exact SEC filing behind its newest stored draft, plus a separate one-company SEC metadata check. A failed or empty research path retains the original-source routes and stored briefs.
- Expanding reads only free capability. Create is a second explicit, allowance-labeled tap. Synthetic gallery entries cannot expose this live action. `research_enabled: false` retains honest stored-research-only language.
- `researchSelection` uses a baseline only from the current connected service's validated listing. A retained request for that symbol/filing keeps its own original baseline across reload/reopen, prioritizing an uncertain request. Saved research from another service is never silently selected as the current server's baseline. A successful request remains available to read during this owner session; this UI does not automatically create another same-filing draft after completion.
- Only the explicit result **Read** tap appends `.draft(symbol: company.symbol, versionID: result.versionId, preferSaved: false)` to the existing private navigation stack. The captured owner session must still match. Ordinary exact-version reader validation, source access, saving and local read-marker behavior remain in force. No automatic navigation, save, list replacement, review or publication occurs on job completion.
- The native runner now includes the research-job checks and the already-authored imported-connection checks. Its Foundation source set now contains `OwnerConnectionImport.swift` and `OwnerResearchJobStore.swift`. Regenerated project entries include both job files and the imported-connection file.

## Reusable component interface

1. Keep one `let researchJobs = OwnerResearchJobStore()` on the session-owning store, alongside the question store. Do not allocate it in the filing view body.
2. On a verified assistant connection, call `researchJobs.adopt(sessionID: sessionID, transport: assistantTransport)`. On disconnect, adopt the replacement session with `transport: nil`; cancellation and late-completion guards clear the old session's in-memory requests. Re-adopting the same connected session preserves attempts across view close/reopen.
3. Embed:

   ```swift
   OwnerResearchJobAction(
       company: company,
       filingID: canonicalFilingID,
       sourceLabel: sourceLabel,
       filedAt: sourceDate,
       previousVersionID: selectedPreviousVersionID,
       store: ownerStore.researchJobs,
       didComplete: { result in
           // Explicit Read button only. Load this exact result.versionId;
           // keep prior reads/saves and show verified-reader errors normally.
       },
       originalSourceAction: {
           // Use the parent's existing validated original-source route.
       }
   )
   ```

   `sourceLabel`, `filedAt` and `originalSourceAction` are optional. `filedAt` is rendered as a source date, preserving date-only values and displaying zones for actual instants. The callback never runs automatically when generation completes. Route its exact returned version to the existing private reader; a result is not a review, publication or automatic replacement of a saved brief.

4. The identity key is **symbol + canonical selected SEC filing ID + optional previous exact version ID**. Supply the actual known baseline, including `nil` when none is known. A caller with a later explicit baseline selection can use a different key; the integrated filing control retains its existing request. A successful attempt for the same key is offered for reading, not silently replaced.
5. Keep existing brief, original source, reload and metadata-only filing-check actions in their parent paths. Creating research is separate from all four. The optional source fallback lets this component offer that parent route on unavailable/error states.

## Request and lifecycle behavior

- Appearance performs only a capability GET. `research_enabled: false` renders stored-research-only language and never submits work. Checking capability again is explicit and free.
- A Create tap produces exactly one immutable lowercase UUID and immutable request body. Repeated Create calls for the same key do nothing. Requests are kept on the session-owned store while a view closes/reopens.
- A lost POST remains uncertain. The only offered resend repeats the same ID and body. Known-job recovery only polls that job; it cannot submit generation. Unknown and rejected identities do not grant a fresh UUID.
- Polling waits at least one second, backs off, and pauses within a monotonic 90-second window. The default backoff totals 84 seconds before network time. Explicit Check request status starts another bounded read-only status window.
- Only a verified terminal failed/blocked receipt permits an explicit new request. There is no automatic generation retry. The server retains final admission, entitlement, source-selection and spending authority.
- Result validation binds kind, request, symbol, previous version, exact selected filing, job identity, clocks and initial/unchanged semantics. Invalid data never exposes a Read result. Source dates from an unchanged result retain their original age.
- Success distinguishes initial research, different filing, changed source snapshot, same-source draft and unchanged version from the actual server `changeKind`. Every success is labeled private, AI-written, unreviewed and unpublished.
- Maximum 32 source keys per connected session; maximum four verified earlier terminal receipts per key. At capacity, new source requests are refused without evicting an unknown request. Disconnect clears this memory; it does not claim to cancel an admitted server job or to persist client receipts across app relaunch.

## Validation

The combined Foundation runner passed **12 suites / 905 checks**, including **65 research-job checks**. Those cover explicit-only creation, independent research capability, canonical filing identity, same-ID replay with one modeled admission, queued→running→success, bounded production backoff, pending/lost-contact recovery, kind/symbol/filing/baseline/job/clock rejection, unchanged exact-version reuse, explicit terminal retry, disconnected late completion, closed request encoding and bounded memory without unknown-request eviction. They also exercise the actual parent connection/list/detail seams: verification before adoption, no assistant call from connection, baseline retention after list reload, exact-version reads, no auto save and failed/disconnected authority. The other suites include imported HTTPS review, return-ledger, saved-version persistence, question, metadata, access and refresh regressions.

```sh
python3 scripts/check_owner_native.py
```

The original component and combined integration each passed an unsigned generic iOS Simulator build from a temporary copy of `App/` and the unchanged project generator, with private DerivedData. This compiles the SwiftUI action, navigation callback, company page and filing-notice integration. It does not verify a simulator tap, physical device, screen layout, live HTTP, provider output or actual allowance usage. No simulator installation/launch was performed. End-to-end verification remains the integration owner's work.

Logs: `/tmp/investment-research-action20-integration-build.log` and `/tmp/investment-research-action20-native.log` (ephemeral, not committed).

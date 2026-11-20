# GPT-40 — Explicit native research action

Branch: `gpt/research-action-20`, based on `2b30021`.

## Delivered scope

- `App/OwnerResearchJobStore.swift`: session-scoped, memory-only explicit filing research requests using the existing assistant transport, submission, job and result contracts.
- `App/OwnerResearchJobViews.swift`: compact reusable SwiftUI filing action, availability, pending/recovery/error states, and an explicit exact-version Read action.
- `tests/native/owner_research_jobs_check.swift`: 52 authored in-memory checks. No credential, owner cache, live source, network, model or paid request is accessed.

No shared store, reader, workspace view, client, project generator, generated project, runner or CI files changed. No new fonts, libraries or React surface. Existing native palette, buttons and text styles are reused. The component does not alter settings or numeric motion.

## Integration seam for the parent owner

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

4. The identity key is **symbol + canonical selected SEC filing ID + optional previous exact version ID**. Supply the actual selected baseline, including `nil` for first research. After reading a result, a later deliberate draft can use that returned version as its new baseline. An existing successful attempt for the same key is offered for reading, not silently replaced.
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

Passed **52** Foundation checks covering explicit-only creation, independent research capability, canonical filing identity, same-ID replay with one modeled admission, queued→running→success, bounded production backoff, pending/lost-contact recovery, kind/symbol/filing/baseline/job/clock rejection, unchanged exact-version reuse, explicit terminal retry, disconnected late completion, closed request encoding and bounded memory without unknown-request eviction.

```sh
xcrun swiftc -swift-version 5 -parse-as-library \
  App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift \
  App/OwnerResearchModels.swift App/OwnerResearchAPIClient.swift \
  App/OwnerResearchPersistence.swift App/OwnerFilingChecks.swift \
  App/OwnerQuestionModels.swift App/OwnerQuestionStore.swift \
  App/OwnerResearchJobStore.swift tests/native/owner_research_jobs_check.swift \
  -o /tmp/owner-research-jobs20-check
/tmp/owner-research-jobs20-check
```

An unsigned generic iOS Simulator build passed from a temporary copy of `App/` and the unchanged project generator, with private DerivedData. This compiles the SwiftUI view and explicit callback interface. It does not verify a simulator tap, physical device, screen layout, live HTTP, provider output or actual allowance usage. No simulator installation/launch was performed. Parent integration and end-to-end verification remain the integration owner's work.

Build log: `/tmp/investment-research-action20-build.log` (ephemeral, not committed).

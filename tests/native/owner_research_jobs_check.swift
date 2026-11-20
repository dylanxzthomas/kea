import Foundation

// Authored research-job receipts, controlled continuations and in-memory closures only.
// No real token, source, network, model or user research is accessed.
@MainActor private final class ResearchJobFixture {
    var capabilityCalls = 0
    var capabilities = OwnerAssistantCapabilities(questionsEnabled: false, researchEnabled: true)
    var posts: [OwnerResearchSubmission] = []
    var submit: ((OwnerResearchSubmission) async throws -> OwnerAssistantJob)?
    var polls: [String] = []
    var poll: ((String) async throws -> OwnerAssistantJob)?
    var transport: OwnerAssistantTransport {
        OwnerAssistantTransport(capabilities: { self.capabilityCalls += 1; return self.capabilities },
            submitQuestion: { _ in preconditionFailure("Research flow cannot submit a question") },
            submitResearch: { request in self.posts.append(request); return try await self.submit!(request) },
            job: { id in self.polls.append(id); return try await self.poll!(id) })
    }
}

@main struct OwnerResearchJobsCheck {
    @MainActor static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ text: String) { precondition(condition, text); checks += 1 }
        func settle() async { for _ in 0..<40 { await Task.yield() } }
        let company = ResearchCompany(symbol: "NVDA", name: "Authored issuer fixture", cik: "0001045810")
        let filing = "sec:0001045810:0001045810-26-999999"
        let previous = "research:" + String(repeating: "1", count: 64)
        let next = "research:" + String(repeating: "2", count: 64)
        let jobID = "11111111-2222-4333-8444-555555555555"
        let stamp = "2026-11-20T09:00:00Z"
        func receipt(_ request: OwnerResearchSubmission, state: OwnerAssistantJob.State = .succeeded,
                     kind: OwnerAssistantJob.Kind = .research, eventID: String? = nil,
                     change: OwnerResearchJobResult.ChangeKind? = nil, identity: String? = nil,
                     symbol: String? = nil, previousID: String? = nil) -> OwnerAssistantJob {
            let result = OwnerResearchJobResult(versionId: next, eventId: eventID ?? request.filingId,
                previousVersionId: request.previousVersionId, changeKind: change ?? (request.previousVersionId == nil ? .initialResearch : .sameSourceNewDraft), sourceCheckedAt: stamp)
            return OwnerAssistantJob(jobId: identity ?? jobID, requestId: request.requestId, kind: kind, state: state,
                symbol: symbol ?? request.symbol, versionId: previousID ?? request.previousVersionId,
                createdAt: stamp, updatedAt: stamp, result: state == .succeeded ? .research(result) : nil,
                error: [.failed, .blocked].contains(state) ? .init(code: "needs_source_selection", message: "Authored selection is unavailable.") : nil)
        }
        func state(_ store: OwnerResearchJobStore, previousID: String? = previous) -> OwnerResearchJobStore.Attempt? {
            store.entry(company: company, filingID: filing, previousVersionID: previousID)?.current
        }
        func configured(_ fake: ResearchJobFixture, delays: [TimeInterval] = [1, 1]) async -> OwnerResearchJobStore {
            let store = OwnerResearchJobStore(sleep: { _ in await Task.yield() }, pollDelays: delays)
            store.adopt(sessionID: UUID(), transport: fake.transport); store.prepare(); await settle(); return store
        }

        check(OwnerResearchJobStore.key(company: company, filingID: filing, previousVersionID: previous) != nil, "Exact supported issuer filing key")
        check(OwnerResearchJobStore.key(company: company, filingID: "sec:0001652044:0001045810-26-999999", previousVersionID: previous) == nil, "Wrong issuer refused before creating a request")
        check(OwnerResearchJobStore.key(company: company, filingID: filing + "?token=x", previousVersionID: previous) == nil, "Query input cannot enter filing identity")
        check(OwnerResearchJobStore.key(company: company, filingID: filing.uppercased(), previousVersionID: previous) == nil, "Canonical filing spelling required")
        check(OwnerResearchJobStore.key(company: company, filingID: filing, previousVersionID: "wrong") == nil, "Invalid earlier version refused")
        let foreignAgent = ResearchCompany(symbol: "ANT", name: "Authored issuer", cik: "0002130357")
        check(OwnerResearchJobStore.key(company: foreignAgent, filingID: "sec:0002130357:0001628280-26-999999", previousVersionID: nil) != nil, "Filing-agent accession prefix need not equal issuer CIK")

        let fake = ResearchJobFixture()
        fake.submit = { receipt($0) }
        let store = await configured(fake)
        check(fake.capabilityCalls == 1 && fake.posts.isEmpty, "Adoption and availability never submit paid work")
        check(store.availability == .enabled, "Research availability independent of disabled questions")
        check(state(store) == nil, "No request on view lookup")
        store.prepare(); await settle()
        check(fake.capabilityCalls == 1 && fake.posts.isEmpty, "View reopen reuses capability state, no generation")
        store.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        let completed = state(store)!
        check(completed.phase == .ready && completed.result?.versionId == next, "Explicit creation returns exact version")
        check(OwnerQuestionValidator.lowercaseUUID(completed.id), "Request identity canonical UUID")
        check(fake.posts.count == 1 && fake.posts[0].previousVersionId == previous && fake.posts[0].filingId == filing, "Immutable exact request fields")
        store.create(company: company, filingID: filing, previousVersionID: previous)
        store.requestAgain(company: company, filingID: filing, previousVersionID: previous)
        store.checkAgain(company: company, filingID: filing, previousVersionID: previous)
        store.adopt(sessionID: store.sessionID!, transport: fake.transport); await settle()
        check(fake.posts.count == 1 && fake.polls.isEmpty && state(store)?.id == completed.id, "Ready request cannot be silently recreated by reopen or retry")

        // Lost POST, server admission and same-ID replay: two transport calls, one modeled admission.
        let loss = ResearchJobFixture(); var admitted = Set<String>()
        loss.submit = { request in
            let first = admitted.insert(request.requestId).inserted
            if first { throw OwnerResearchError.timedOut }
            return receipt(request)
        }
        let replay = await configured(loss)
        replay.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        guard case .notSent = state(replay)!.phase else { preconditionFailure("Lost POST must stay unknown") }
        let originalID = state(replay)!.id
        replay.create(company: company, filingID: filing, previousVersionID: previous)
        replay.requestAgain(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(loss.posts.count == 1 && state(replay)?.id == originalID, "Unknown admission cannot acquire a new identity")
        replay.resend(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(loss.posts.count == 2 && admitted.count == 1 && loss.posts[0] == loss.posts[1], "Replay preserves request body and modeled single admission")
        check(state(replay)?.phase == .ready && state(replay)?.id == originalID, "Replay completes original request")

        // Automatic polling follows the acknowledged job, without another submission.
        let completing = ResearchJobFixture(); var completingRequest: OwnerResearchSubmission?
        completing.submit = { request in completingRequest = request; return receipt(request, state: .queued) }
        completing.poll = { _ in receipt(completingRequest!, state: completing.polls.count == 1 ? .running : .succeeded) }
        let automatic = await configured(completing)
        automatic.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(automatic)?.phase == .ready && completing.polls.count == 2 && completing.posts.count == 1,
              "Queued then running then success uses two status reads and one submission")
        check(completing.polls.allSatisfy { $0 == state(automatic)?.jobID }, "Automatic completion binds the acknowledged job ID")

        // Polling remains about a known ID and stops after a bounded window.
        let pending = ResearchJobFixture(); var submitted: OwnerResearchSubmission?
        pending.submit = { request in submitted = request; return receipt(request, state: .queued) }
        pending.poll = { _ in receipt(submitted!, state: .running) }
        var clock = 0.0; var sleeps: [Double] = []
        let bounded = OwnerResearchJobStore(monotonic: { clock }, sleep: { delay in sleeps.append(delay); clock += delay }, pollDelays: [1, 1, 1, 1], pollingWindow: 3)
        bounded.adopt(sessionID: UUID(), transport: pending.transport); bounded.prepare(); await settle()
        bounded.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(bounded)?.phase == .stillPending, "Polling pauses with original pending identity")
        check(pending.polls.count == 2 && sleeps.allSatisfy { $0 >= 1 }, "No poll begins at or after deadline or faster than once per second")
        let boundedID = state(bounded)!.id
        bounded.requestAgain(company: company, filingID: filing, previousVersionID: previous)
        check(pending.posts.count == 1 && state(bounded)?.id == boundedID, "Pending result never becomes another paid attempt")
        pending.poll = { _ in receipt(submitted!) }
        bounded.checkAgain(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(bounded)?.phase == .ready && pending.posts.count == 1, "Explicit status recovery only polls existing job")
        check(pending.polls.allSatisfy { $0 == jobID }, "All status calls bind exact server job")

        let longPending = ResearchJobFixture(); var longRequest: OwnerResearchSubmission?
        longPending.submit = { request in longRequest = request; return receipt(request, state: .queued) }
        longPending.poll = { _ in receipt(longRequest!, state: .running) }
        var longClock = 0.0; var defaultSleeps: [Double] = []
        let defaultWindow = OwnerResearchJobStore(monotonic: { longClock }, sleep: { delay in defaultSleeps.append(delay); longClock += delay })
        defaultWindow.adopt(sessionID: UUID(), transport: longPending.transport); defaultWindow.prepare(); await settle()
        defaultWindow.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(defaultWindow)?.phase == .stillPending && longClock <= 90 && longPending.polls.count == defaultSleeps.count,
              "Production backoff pauses within ninety seconds and retains the request")
        check(defaultSleeps.count > 2 && zip(defaultSleeps, defaultSleeps.dropFirst()).allSatisfy { $0 <= $1 },
              "Production polling backs off without a fast loop")

        // An unchanged reply must return the exact earlier version and keeps its older source clock.
        let reuse = ResearchJobFixture()
        reuse.submit = { request in
            let result = OwnerResearchJobResult(versionId: previous, eventId: request.filingId, previousVersionId: previous,
                changeKind: .unchanged, sourceCheckedAt: "2026-11-19T09:00:00Z")
            return OwnerAssistantJob(jobId: jobID, requestId: request.requestId, kind: .research, state: .succeeded,
                symbol: request.symbol, versionId: previous, createdAt: stamp, updatedAt: stamp, result: .research(result))
        }
        let reused = await configured(reuse); reused.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(reused)?.phase == .ready && state(reused)?.result?.versionId == previous && state(reused)?.result?.changeKind == .unchanged,
              "Unchanged result returns the exact earlier version without inventing freshness")

        let lostPoll = ResearchJobFixture(); var pollRequest: OwnerResearchSubmission?
        lostPoll.submit = { request in pollRequest = request; return receipt(request, state: .running) }
        lostPoll.poll = { _ in throw OwnerResearchError.offline }
        let unknown = await configured(lostPoll)
        unknown.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        guard case .lostContact = state(unknown)!.phase else { preconditionFailure("Failed poll must preserve unknown state") }
        let unknownID = state(unknown)!.id
        unknown.requestAgain(company: company, filingID: filing, previousVersionID: previous)
        unknown.resend(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(lostPoll.posts.count == 1 && state(unknown)?.jobID == jobID, "Lost poll never resubmits")
        lostPoll.poll = { _ in receipt(pollRequest!) }
        unknown.checkAgain(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(unknown)?.phase == .ready && state(unknown)?.id == unknownID, "Unknown result recovered by same job lookup")

        for wrong in ["kind", "symbol", "filing", "previous", "change", "clock"] {
            let bad = ResearchJobFixture()
            bad.submit = { request in
                if wrong == "kind" { return receipt(request, kind: .question) }
                if wrong == "symbol" { return receipt(request, symbol: "GOOG") }
                if wrong == "filing" { return receipt(request, eventID: "sec:0001045810:0001045810-26-888888") }
                if wrong == "previous" { return receipt(request, previousID: "research:" + String(repeating: "9", count: 64)) }
                if wrong == "change" { return receipt(request, change: .initialResearch) }
                let job = receipt(request)
                return OwnerAssistantJob(jobId: job.jobId, requestId: job.requestId, kind: job.kind, state: job.state, symbol: job.symbol, versionId: job.versionId,
                    createdAt: "2026-11-20T10:00:00Z", updatedAt: stamp, result: job.result)
            }
            let rejected = await configured(bad); rejected.create(company: company, filingID: filing, previousVersionID: previous); await settle()
            guard case .rejected = state(rejected)!.phase else { preconditionFailure("Wrong bound " + wrong + " must reject") }
            check(state(rejected)?.result == nil, "No result shown for wrong " + wrong)
            rejected.requestAgain(company: company, filingID: filing, previousVersionID: previous); await settle()
            check(bad.posts.count == 1, "Invalid " + wrong + " response cannot be treated as retry permission")
        }

        let wrongPoll = ResearchJobFixture(); var wrongPollRequest: OwnerResearchSubmission?
        wrongPoll.submit = { request in wrongPollRequest = request; return receipt(request, state: .queued) }
        wrongPoll.poll = { _ in receipt(wrongPollRequest!, identity: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee") }
        let wrongJob = await configured(wrongPoll); wrongJob.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        guard case .rejected = state(wrongJob)!.phase else { preconditionFailure("Poll must not change job ID") }
        check(state(wrongJob)?.jobID == jobID && state(wrongJob)?.result == nil, "Wrong poll ID preserves original known identity without result")

        let blocked = ResearchJobFixture(); blocked.submit = { receipt($0, state: .blocked) }
        let recover = await configured(blocked); recover.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        let blockedID = state(recover)!.id
        guard case .blocked = state(recover)!.phase else { preconditionFailure("Known block retained") }
        check(blocked.posts.count == 1, "Known blocked work never retries itself")
        blocked.submit = { receipt($0) }
        recover.requestAgain(company: company, filingID: filing, previousVersionID: previous); await settle()
        check(state(recover)?.phase == .ready && state(recover)?.id != blockedID, "Only explicit terminal retry creates a new identity")
        check(recover.entry(company: company, filingID: filing, previousVersionID: previous)?.history.first?.id == blockedID, "Prior terminal receipt retained")

        let unsupported = ResearchJobFixture(); unsupported.capabilities = .init(questionsEnabled: true, researchEnabled: false)
        let readonly = await configured(unsupported)
        readonly.create(company: company, filingID: filing, previousVersionID: previous)
        check(readonly.availability == .disabled && unsupported.posts.isEmpty, "Old/read-only capability cannot generate")
        unsupported.capabilities = .init(questionsEnabled: false, researchEnabled: true)
        readonly.prepare(force: true); await settle()
        check(readonly.availability == .enabled && unsupported.posts.isEmpty, "Explicit capability retry remains free")

        let late = ResearchJobFixture(); var continuation: CheckedContinuation<OwnerAssistantJob, Error>?
        late.submit = { _ in try await withCheckedThrowingContinuation { continuation = $0 } }
        let disconnect = await configured(late); disconnect.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        let captured = late.posts[0]
        disconnect.adopt(sessionID: UUID(), transport: nil)
        continuation?.resume(returning: receipt(captured)); await settle()
        check(disconnect.entries.isEmpty && disconnect.availability == .unknown, "Late old-session result cannot enter disconnected/new session")

        // Null earlier version remains encoded, and first research cannot claim a delta.
        let initial = ResearchJobFixture(); initial.submit = { receipt($0) }
        let first = await configured(initial); first.create(company: company, filingID: filing, previousVersionID: nil); await settle()
        check(state(first, previousID: nil)?.result?.changeKind == .initialResearch, "Initial result has no invented baseline")
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(initial.posts[0])) as! [String: Any]
        check(encoded["previous_version_id"] is NSNull && encoded.count == 4, "Wire request retains explicit null and closed fields")

        // A bounded per-session source table does not evict unknown requests to make space.
        let capacityFake = ResearchJobFixture(); capacityFake.submit = { _ in throw OwnerResearchError.offline }
        let capacity = await configured(capacityFake)
        for index in 0..<OwnerResearchJobStore.maximumSources {
            let id = "sec:0001045810:0001045810-26-" + String(format: "%06d", index)
            capacity.create(company: company, filingID: id, previousVersionID: nil)
        }
        await settle()
        check(capacity.entries.count == OwnerResearchJobStore.maximumSources, "Request memory bounded without dropping unknown identities")
        capacity.create(company: company, filingID: filing, previousVersionID: nil); await settle()
        check(capacityFake.posts.count == OwnerResearchJobStore.maximumSources && state(capacity, previousID: nil) == nil, "Full table refuses new source rather than evicting unknown work")

        // Parent integration adopts only after the directory authenticates. Its ordinary
        // connection/list/detail paths cannot submit work or substitute a saved baseline.
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("owner-research-integration-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let integrated = ResearchJobFixture(); integrated.submit = { _ in throw OwnerResearchError.offline }
        var directory: CheckedContinuation<[ResearchCompany], Error>?
        var listingVersion = previous
        var detailReads: [(String, String)] = []
        func listing() throws -> OwnerDraftListResponse {
            let value: [String: Any] = ["schemaVersion": "owner-drafts-v1", "inspectedAt": stamp, "symbol": company.symbol,
                "items": [["versionId": listingVersion, "eventId": filing, "title": "Authored unpublished fixture", "generatedAt": stamp, "state": "review_required"]],
                "hasMore": false, "warnings": ["Authored, private, unreviewed fixture."]]
            return try JSONDecoder().decode(OwnerDraftListResponse.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let loaders = OwnerResearchLoaders(companies: { try await withCheckedThrowingContinuation { directory = $0 } },
            drafts: { _ in try listing() }, draft: { symbol, version in detailReads.append((symbol, version)); throw OwnerResearchError.offline }, assistant: integrated.transport)
        let parent = OwnerResearchStore(files: ResearchFileStore(directory: temporary), now: { Date(timeIntervalSince1970: 1_800_000_000) }, factory: { _, _ in loaders })
        try parent.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "c", count: 64)); await settle()
        check(parent.connection == .connecting && !parent.researchJobs.hasTransport(for: parent.sessionID), "Unverified directory cannot adopt research transport")
        check(parent.researchSelection(symbol: company.symbol, filingID: filing) == nil && integrated.capabilityCalls == 0 && integrated.posts.isEmpty,
              "Connecting does not read capabilities or submit research")
        directory?.resume(returning: [company]); await settle()
        check(parent.isConnected && parent.researchJobs.hasTransport(for: parent.sessionID), "Verified connection adopts the session-owned research store")
        check(integrated.capabilityCalls == 0 && integrated.posts.isEmpty, "Verified adoption itself performs no assistant request")
        check(parent.researchSelection(symbol: company.symbol, filingID: filing)?.previousVersionID == nil, "No listing means no invented previous version")
        parent.loadDrafts(symbol: company.symbol); await settle()
        check(parent.researchSelection(symbol: company.symbol, filingID: filing)?.previousVersionID == previous && integrated.posts.isEmpty,
              "Validated current-server listing supplies an exact baseline without generation")
        check(parent.researchSelection(symbol: "GOOG", filingID: filing) == nil && parent.researchSelection(symbol: company.symbol, filingID: "wrong") == nil,
              "Company action requires the connected registry and canonical issuer filing")
        parent.researchJobs.prepare(); await settle()
        parent.researchJobs.create(company: company, filingID: filing, previousVersionID: previous); await settle()
        let originalParentRequest = parent.researchJobs.entry(company: company, filingID: filing, previousVersionID: previous)!.current.id
        listingVersion = next
        parent.loadDrafts(symbol: company.symbol); await settle()
        check(parent.listings[company.symbol]?.items.first?.versionId == next && parent.researchSelection(symbol: company.symbol, filingID: filing)?.previousVersionID == previous,
              "Reload/reopen keeps the uncertain request's original baseline while exposing the new list")
        parent.loadDraft(symbol: company.symbol, versionID: next); await settle()
        check(detailReads.count == 1 && detailReads[0].1 == next && parent.requestedDraftID == next && integrated.posts.count == 1,
              "Exact returned-version reading uses the ordinary reader and never submits another research request")
        check(parent.saved.isEmpty && parent.researchJobs.entry(company: company, filingID: filing, previousVersionID: previous)?.current.id == originalParentRequest,
              "List/detail reading neither saves nor replaces the unknown request")
        let oldSession = parent.sessionID
        parent.disconnect()
        check(parent.sessionID != oldSession && parent.researchJobs.entries.isEmpty && !parent.researchJobs.hasTransport(for: parent.sessionID),
              "Parent disconnect synchronously cancels and clears its research session")
        check(parent.researchSelection(symbol: company.symbol, filingID: filing) == nil && !parent.questions.hasTransport(for: parent.sessionID),
              "Questions and filing research lose authority together")
        try parent.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "c", count: 64)); await settle()
        directory?.resume(throwing: OwnerResearchError.authenticationRequired); await settle()
        check(!parent.isConnected && !parent.researchJobs.hasTransport(for: parent.sessionID) && parent.researchJobs.entries.isEmpty,
              "Failed connection cannot restore a previous research capability or request")
        print("PASS: \(checks) explicit research-job identity, lifecycle, polling, recovery and wire checks; authored closures only, no network or model.")
    }
}

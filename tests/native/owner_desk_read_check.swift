import Foundation

@MainActor private final class DeskReader {
    var catalogs:[CheckedContinuation<[ResearchCompany],Error>] = []
    var details:[(String,String,CheckedContinuation<OwnerDraft,Error>)] = []
    var monitor:[CheckedContinuation<OwnerFilingWatch?,Error>] = []
    var loaders:OwnerResearchLoaders {
        OwnerResearchLoaders(companies:{try await withCheckedThrowingContinuation {self.catalogs.append($0)}},
            drafts:{_ in throw OwnerResearchError.invalidResponse},
            draft:{symbol,id in try await withCheckedThrowingContinuation {self.details.append((symbol,id,$0))}},
            filingWatch:{try await withCheckedThrowingContinuation {self.monitor.append($0)}})
    }
}

@main struct OwnerDeskReadCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath:CommandLine.arguments[1])
        func fixture(_ name:String) throws -> OwnerDraft {try ResearchJSON.decoder.decode(OwnerDraft.self,from:Data(contentsOf:input.appendingPathComponent(name+".json")))}
        let first = try fixture("draft"), second = try fixture("second-draft")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-desk-read-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        var checks = 0
        func check(_ value:Bool,_ label:String) {precondition(value,label);checks += 1}
        func summary(completedAt: String) throws -> OwnerDraftSummary {
            let wire = ["version_id": first.versionId, "event_id": first.eventId, "title": "Unverified listing title",
                        "generated_at": completedAt, "state": "review_required"]
            return try ResearchJSON.decoder.decode(OwnerDraftSummary.self, from: JSONSerialization.data(withJSONObject: wire))
        }
        let listing = try summary(completedAt: first.provenance.completedAt)
        let company = first.company.researchCompany
        let alias = ResearchCompany(symbol: company.symbol + "A", name: company.name, cik: company.cik)
        check(listing.matches(first, company: company), "Exact detail may name a desk listing")
        check(!listing.matches(first, company: alias), "Same issuer and version under a different ticker cannot name a listing")
        check(!listing.matches(second, company: company), "A different detail cannot fill a listing's title")
        check(try !summary(completedAt: "2000-01-01T00:00:00Z").matches(first, company: company),
              "A conflicting completion date cannot be replaced with an earlier cached title")
        func waitFor(_ condition:()->Bool) async throws {
            for _ in 0..<1600 {if condition(){return};try await Task.sleep(for:.milliseconds(5))}
            preconditionFailure("Desk transition exceeded eight seconds")
        }
        func rejectsCancelled(_ task:Task<OwnerDraft,Error>) async {
            do {_ = try await task.value;preconditionFailure("Old/cancelled desk result accepted")}
            catch is CancellationError {checks += 1}
            catch {preconditionFailure("Expected cancellation, not a stale request error")}
        }
        func variant(_ expiry:Date) throws -> OwnerDraft {
            var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(first)) as! [String:Any]
            var sources = object["sources"] as! [[String:Any]]
            let formatter = ISO8601DateFormatter();formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            for index in sources.indices {
                var permission = sources[index]["permissions"] as! [String:Any]
                permission["expiresAt"] = formatter.string(from:expiry);sources[index]["permissions"] = permission
            }
            object["sources"] = sources
            return try JSONDecoder().decode(OwnerDraft.self,from:JSONSerialization.data(withJSONObject:object))
        }
        let reader = DeskReader()
        let owner = OwnerResearchStore(files:ResearchFileStore(directory:root.appendingPathComponent("race")),factory:{_,_ in reader.loaders})
        try owner.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"f",count:64))
        try await waitFor {reader.catalogs.count == 1}
        reader.catalogs[0].resume(returning:[first.company.researchCompany])
        try await waitFor {owner.isConnected}
        owner.loadDraft(symbol:first.company.symbol,versionID:first.versionId)
        try await waitFor {reader.details.count == 1}
        let desk = Task {try await owner.readDraftForDesk(symbol:second.company.symbol,versionID:second.versionId)}
        try await waitFor {reader.details.count == 2}
        reader.details[1].2.resume(returning:second)
        check(try await desk.value == second,"Independent desk read returns exact requested version")
        check(owner.requestedDraftID == first.versionId && owner.detailPhase == .loading && owner.selectedDraft == nil,"Desk completion cannot cancel or complete pending foreground detail")
        reader.details[0].2.resume(returning:first)
        try await waitFor {owner.detailPhase == .loaded}
        check(owner.selectedDraft == first,"Original foreground operation still completes after desk read")

        let wrong = Task {try await owner.readDraftForDesk(symbol:second.company.symbol,versionID:second.versionId)}
        try await waitFor {reader.details.count == 3}
        reader.details[2].2.resume(returning:first)
        do {_ = try await wrong.value;preconditionFailure("Wrong desk identity accepted")} catch OwnerResearchError.invalidResponse {checks += 1}
        check(owner.selectedDraft == first && owner.requestedDraftID == first.versionId,"Rejected desk data cannot replace foreground reader")

        let cancelled = Task {try await owner.readDraftForDesk(symbol:second.company.symbol,versionID:second.versionId)}
        try await waitFor {reader.details.count == 4}
        cancelled.cancel();reader.details[3].2.resume(returning:second)
        await rejectsCancelled(cancelled)
        let old = Task {try await owner.readDraftForDesk(symbol:second.company.symbol,versionID:second.versionId)}
        let oldError = Task {try await owner.readDraftForDesk(symbol:second.company.symbol,versionID:second.versionId)}
        try await waitFor {reader.details.count == 6}
        try owner.connect(address:"http://127.0.0.1:8789",sessionToken:String(repeating:"a",count:64))
        try await waitFor {reader.catalogs.count == 2}
        reader.catalogs[1].resume(returning:[first.company.researchCompany])
        try await waitFor {owner.isConnected}
        reader.details[4].2.resume(returning:second);reader.details[5].2.resume(throwing:OwnerResearchError.offline)
        await rejectsCancelled(old);await rejectsCancelled(oldError)
        check(owner.selectedDraft == nil && owner.requestedDraftID == nil && owner.detailPhase == .idle,"Late old-session success/error leaves new foreground state untouched")
        owner.disconnect()
        do {_ = try await owner.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId);preconditionFailure("Disconnected desk read accepted")} catch is CancellationError {checks += 1}

        try owner.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "a", count: 64))
        try await waitFor { reader.catalogs.count == 3 }
        reader.catalogs[2].resume(returning: [first.company.researchCompany])
        try await waitFor { owner.isConnected }
        var observedSessions: [UUID] = []
        owner.didReadFilingWatch = { _, session in observedSessions.append(session) }
        func receipt(schema: String) throws -> OwnerFilingWatch {
            let json: [String: Any] = ["schema_version": schema, "status": "active", "issuers": [], "items": [],
                "last_checked_at": ISO8601DateFormatter().string(from: .now)]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let currentWatch = try receipt(schema: "owner-filing-watch-v1")
        let accepted = Task { try await owner.readFilingWatch() }
        try await waitFor { reader.monitor.count == 1 }
        var waitingForMonitor = false
        let joined = Task {
            waitingForMonitor = true
            return try await owner.readFilingWatch()
        }
        try await waitFor { waitingForMonitor }
        check(reader.monitor.count == 1, "Two active screens share one monitor request")
        accepted.cancel()
        reader.monitor[0].resume(returning: currentWatch)
        do { _ = try await accepted.value; preconditionFailure("Cancelled monitor subscriber was accepted") }
        catch is CancellationError { checks += 1 }
        check(try await joined.value == currentWatch, "The remaining screen receives the same verified receipt")
        check(observedSessions == [owner.sessionID] && owner.currentFilingWatch == currentWatch,
              "A shared verified monitor receipt triggers one observer and supplies current-session evidence")
        let invalid = Task { try await owner.readFilingWatch() }
        try await waitFor { reader.monitor.count == 2 }
        reader.monitor[1].resume(returning: try receipt(schema: "unrecognized"))
        do { _ = try await invalid.value; preconditionFailure("Unrecognized monitor accepted") }
        catch OwnerResearchError.invalidResponse { checks += 1 }
        let interrupted = Task { try await owner.readFilingWatch() }
        try await waitFor { reader.monitor.count == 3 }
        owner.disconnect()
        reader.monitor[2].resume(returning: currentWatch)
        do { _ = try await interrupted.value; preconditionFailure("Old session monitor accepted") }
        catch is CancellationError { checks += 1 }
        check(observedSessions.count == 1 && owner.currentFilingWatch == nil,
              "Invalid and disconnected receipts never reach the observer or leave evidence in the new session")

        // The app-wide alert poll uses both retained watches and keeps the cadence across foreground reentry.
        var clock = Date(), issuerReads = 0, listedReads = 0, failIssuerRead = false
        let listedWatch = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [])
        let alerts = OwnerResearchStore(files: ResearchFileStore(directory: root.appendingPathComponent("foreground-alerts")),
                                        now: { clock }, factory: { _, _ in
            OwnerResearchLoaders(companies: { [first.company.researchCompany] },
                                 drafts: { _ in throw OwnerResearchError.invalidResponse },
                                 draft: { _, _ in throw OwnerResearchError.invalidResponse },
                                 filingWatch: {
                                     issuerReads += 1
                                     if failIssuerRead { throw OwnerResearchError.timedOut }
                                     return currentWatch
                                 }, listingWatch: {
                                     listedReads += 1
                                     return listedWatch
                                 })
        })
        var acceptedIssuerReads = 0, acceptedListedReads = 0
        alerts.didReadFilingWatch = { _, _ in acceptedIssuerReads += 1 }
        alerts.didReadListingWatch = { _, _, _ in acceptedListedReads += 1 }
        try alerts.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "a", count: 64))
        try await waitFor { alerts.isConnected }
        let alertSession = alerts.sessionID, enablement = UUID()
        let spacing = OwnerResearchStore.filingAlertRefreshInterval
        let firstPoll = await alerts.refreshForegroundFilingAlerts(session: alertSession, enablement: enablement)
        check(firstPoll == spacing && issuerReads == 1 && listedReads == 1
              && acceptedIssuerReads == 1 && acceptedListedReads == 1, "First foreground check reads and observes both watches")
        clock += 30
        let remaining = await alerts.refreshForegroundFilingAlerts(session: alertSession, enablement: enablement)
        check(remaining == spacing - 30 && issuerReads == 1 && listedReads == 1, "Early reentry waits only the remaining interval")
        clock += spacing - 30
        failIssuerRead = true
        _ = await alerts.refreshForegroundFilingAlerts(session: alertSession, enablement: enablement)
        check(issuerReads == 2 && listedReads == 2 && acceptedIssuerReads == 1 && acceptedListedReads == 2,
              "A timed-out issuer watch still delivers the successful exact-listing read")
        failIssuerRead = false
        _ = await alerts.refreshForegroundFilingAlerts(session: alertSession, enablement: UUID())
        check(issuerReads == 3 && listedReads == 3, "Turning alerts back on starts their fresh baseline immediately")
        alerts.disconnect()
        let stalePoll = await alerts.refreshForegroundFilingAlerts(session: alertSession, enablement: enablement)
        check(stalePoll == nil && issuerReads == 3 && listedReads == 3, "An old session cannot restart the foreground poll")
        try alerts.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "a", count: 64))
        try await waitFor { alerts.isConnected }
        _ = await alerts.refreshForegroundFilingAlerts(session: alerts.sessionID, enablement: enablement)
        check(issuerReads == 4 && listedReads == 4, "The first check in a new private session is independent of the old cadence")
        alerts.disconnect()

        // No selected/saved draft exists: desk-only deadlines still publish access changes.
        let deadline = Date().addingTimeInterval(1.4)
        var transient = try variant(deadline)
        var reads = 0
        let finite = OwnerResearchStore(files:ResearchFileStore(directory:root.appendingPathComponent("finite")),factory:{_,_ in
            OwnerResearchLoaders(companies:{[first.company.researchCompany]},drafts:{_ in throw OwnerResearchError.invalidResponse},draft:{_,_ in reads += 1;return transient})
        })
        try finite.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"a",count:64))
        try await waitFor {finite.isConnected}
        let returned = try await finite.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId)
        let revision = finite.readAccessRevision
        check(finite.selectedDraft == nil && finite.saved.isEmpty && finite.availableDraft(returned) != nil,"Desk-only result is not retained as foreground or saved text")
        try await waitFor {Date() > deadline && finite.readAccessRevision != revision}
        check(finite.availableDraft(returned) == nil && reads == 1,"Desk-only expiry wakes without re-fetching or mutating reader")
        transient = try variant(Date().addingTimeInterval(1.0))
        _ = try await finite.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId)
        finite.disconnect()
        let disconnectedRevision = finite.readAccessRevision
        try await Task.sleep(for:.milliseconds(1150))
        check(finite.readAccessRevision == disconnectedRevision && reads == 2,"Disconnect clears desk-only deadline ownership")

        // Bounded registrations fail closed; duplicate deadlines need no new record.
        var value = first
        let bounded = OwnerResearchStore(files:ResearchFileStore(directory:root.appendingPathComponent("bounded")),factory:{_,_ in
            OwnerResearchLoaders(companies:{[first.company.researchCompany]},drafts:{_ in throw OwnerResearchError.invalidResponse},draft:{_,_ in value})
        })
        try bounded.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"a",count:64))
        try await waitFor {bounded.isConnected}
        let base = Date().addingTimeInterval(60)
        for index in 0..<32 {
            value = try variant(base.addingTimeInterval(Double(index)))
            _ = try await bounded.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId)
        }
        let beforeDuplicate = bounded.readAccessRevision
        _ = try await bounded.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId)
        check(bounded.readAccessRevision == beforeDuplicate,"Duplicate expiry reuses existing bounded registration")
        value = try variant(base.addingTimeInterval(33))
        do {_ = try await bounded.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId);preconditionFailure("Untracked 33rd expiry accepted")} catch OwnerResearchError.invalidResponse {checks += 1}
        bounded.disconnect()
        try bounded.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"a",count:64))
        try await waitFor {bounded.isConnected}
        _ = try await bounded.readDraftForDesk(symbol:first.company.symbol,versionID:first.versionId)
        check(bounded.selectedDraft == nil && bounded.requestedDraftID == nil,"New session has clean deadline capacity and no desk foreground mutation")
        bounded.disconnect()
        print("PASS: \(checks) independent desk/foreground/session/expiry checks; no network.")
    }
}

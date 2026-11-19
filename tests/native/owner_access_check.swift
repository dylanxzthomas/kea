import Foundation
import Combine

// Authored owner DTO variants, real Store methods and local expiry wakeups.
// No HTTP/model/source call, actual token, UI or standard app directory.
@main struct OwnerAccessCheck {
    @MainActor static func main() async throws {
        let fixtureURL = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("draft.json")
        let original = try ResearchJSON.decoder.decode(OwnerDraft.self,from:Data(contentsOf:fixtureURL))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-access-check-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        var checks = 0
        func check(_ value: Bool,_ label: String) { precondition(value,label); checks += 1 }
        func files(_ name: String) -> ResearchFileStore { ResearchFileStore(directory:root.appendingPathComponent(name)) }
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<1600 { if condition() { return }; try await Task.sleep(for:.milliseconds(5)) }
            preconditionFailure("Local access change did not arrive within eight seconds")
        }
        func variant(expiring deadline:Date) throws -> OwnerDraft {
            var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as! [String:Any]
            var sources = object["sources"] as! [[String:Any]]
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            for index in sources.indices {
                var permission = sources[index]["permissions"] as! [String:Any]
                permission["expiresAt"] = formatter.string(from:deadline)
                sources[index]["permissions"] = permission
            }
            object["sources"] = sources
            return try JSONDecoder().decode(OwnerDraft.self,from:JSONSerialization.data(withJSONObject:object))
        }
        func testLoaders(_ draft:OwnerDraft,_ onRead:@escaping ()->Void) -> OwnerResearchLoaders {
            OwnerResearchLoaders(companies:{onRead();return[draft.company.researchCompany]},
                drafts:{_ in onRead();throw OwnerResearchError.invalidResponse},
                draft:{_,_ in onRead();return draft})
        }
        func connectAndLoad(_ store:OwnerResearchStore,_ draft:OwnerDraft) async throws {
            try store.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"e",count:64))
            try await waitFor {store.isConnected}
            store.loadDraft(symbol:draft.company.symbol,versionID:draft.versionId)
            try await waitFor {store.detailPhase == .loaded}
        }

        // Deterministic reproduction of the former unsaved loadedHere hole.
        let deadline = Date().addingTimeInterval(60)
        let candidate = try variant(expiring:deadline)
        var clock = deadline.addingTimeInterval(-1)
        var reads = 0
        let disk = files("injected")
        let injected = OwnerResearchStore(files:disk,now:{clock},factory:{_,_ in testLoaders(candidate){reads += 1}})
        try await connectAndLoad(injected,candidate)
        check(reads == 2 && injected.saved.isEmpty && injected.availableDraft(injected.selectedDraft) == candidate, "Unexpired unsaved loaded draft is eligible")
        try injected.save(candidate)
        let savedBytes = try Data(contentsOf:disk.url("owner-saved.json"))
        let savedMetadata = injected.saved
        let beforeRefresh = injected.readAccessRevision
        let readsBeforeRefresh = reads
        injected.refreshAccess()
        check(injected.readAccessRevision != beforeRefresh && reads == readsBeforeRefresh, "Explicit access refresh publishes without any loader request")
        clock = deadline.addingTimeInterval(1)
        injected.refreshAccess()
        check(injected.detailPhase == .loaded && injected.selectedDraft != nil, "Original loaded predicate can remain true; access is separate")
        check(injected.availableDraft(injected.selectedDraft) == nil && injected.availableDraft(candidate) == nil, "Current-read helper withholds expired selected and pinned candidates")
        check(injected.availableSavedDraft(candidate.versionId) == nil && injected.saved == savedMetadata, "Expired saved access is withheld while metadata/wrapper stays intact")
        check(try Data(contentsOf:disk.url("owner-saved.json")) == savedBytes, "Clock refresh never rewrites saved bytes")
        check(reads == readsBeforeRefresh && injected.availableDraft(nil) == nil, "Expired/nil eligibility performs no reads")
        injected.disconnect()

        // Real clock: no refresh call or injected clock advance at the deadline.
        let liveDeadline = Date().addingTimeInterval(1.5)
        let liveDraft = try variant(expiring:liveDeadline)
        var liveReads = 0
        let live = OwnerResearchStore(files:files("real-live"),factory:{_,_ in testLoaders(liveDraft){liveReads += 1}})
        try await connectAndLoad(live,liveDraft)
        check(live.availableDraft(live.selectedDraft) != nil, "Real-clock finite source starts readable")
        let liveRevision = live.readAccessRevision
        var observedAccessRevisions: [Int] = []
        let accessSignal = live.$readAccessRevision.dropFirst().sink { observedAccessRevisions.append($0) }
        try await waitFor {Date() > liveDeadline && live.readAccessRevision != liveRevision}
        check(live.availableDraft(live.selectedDraft) == nil && liveReads == 2, "Real expiry wakeup invalidates read eligibility without fetching")
        check(observedAccessRevisions.contains(live.readAccessRevision), "Actual published access signal notifies an observer at expiry")
        let stoppedRevision = live.readAccessRevision
        try await Task.sleep(for:.milliseconds(120))
        check(live.readAccessRevision == stoppedRevision, "Expired live source does not start a local polling loop")
        withExtendedLifetime(accessSignal) {}
        live.disconnect()

        // Disconnect removes the old unsaved candidate's wakeup ownership.
        let cancelDeadline = Date().addingTimeInterval(1.2)
        let cancelDraft = try variant(expiring:cancelDeadline)
        var cancelReads = 0
        let cancelled = OwnerResearchStore(files:files("cancelled"),factory:{_,_ in testLoaders(cancelDraft){cancelReads += 1}})
        try await connectAndLoad(cancelled,cancelDraft)
        cancelled.disconnect()
        let cancelledRevision = cancelled.readAccessRevision
        try await waitFor {Date() > cancelDeadline.addingTimeInterval(0.1)}
        check(cancelled.selectedDraft == nil && cancelled.connection == .disconnected, "Disconnect discards the old loaded candidate")
        check(cancelled.readAccessRevision == cancelledRevision && cancelReads == 2, "Cancelled loaded deadline cannot publish a stale wakeup or read")

        // A separately saved source must still wake/revalidate while disconnected.
        let savedDeadline = Date().addingTimeInterval(1.3)
        let savedDraft = try variant(expiring:savedDeadline)
        var savedReads = 0
        let savedDisk = files("saved-disconnected")
        let savedStore = OwnerResearchStore(files:savedDisk,factory:{_,_ in savedReads += 1;return testLoaders(savedDraft){savedReads += 1}})
        try savedStore.save(savedDraft)
        let beforeDisconnectBytes = try Data(contentsOf:savedDisk.url("owner-saved.json"))
        savedStore.disconnect()
        let savedRevision = savedStore.readAccessRevision
        check(savedStore.availableSavedDraft(savedDraft.versionId) != nil, "Disconnected saved source initially stays readable")
        try await waitFor {Date() > savedDeadline && savedStore.readAccessRevision != savedRevision}
        check(savedStore.availableSavedDraft(savedDraft.versionId) == nil && savedStore.saved.count == 1, "Saved source still withdraws fulltext after disconnect at its real deadline")
        let afterSavedExpiryBytes = try Data(contentsOf:savedDisk.url("owner-saved.json"))
        check(savedReads == 0 && afterSavedExpiryBytes == beforeDisconnectBytes, "Saved expiry makes no request and preserves exact file bytes")
        print("PASS: \(checks) owner current-access/local-expiry checks; injected and real clocks, no network.")
    }
}

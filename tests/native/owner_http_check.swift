import Foundation

// Actual URLSession HTTP against an explicitly temporary loopback test server.
// The random test session arrives on stdin, never as a URL/argument/saved field.
@main struct OwnerHTTPCheck {
    @MainActor static func main() async throws {
        let bootstrap = FileHandle.standardInput.readDataToEndOfFile()
        let value = try JSONSerialization.jsonObject(with:bootstrap) as! [String:Any]
        let address = value["address"] as! String, token = value["session_token"] as! String
        let directory = URL(fileURLWithPath:CommandLine.arguments[1])
        var checks = 0
        func check(_ condition: Bool,_ label: String) { precondition(condition,label); checks += 1 }
        func waitFor(_ predicate: () -> Bool) async throws {
            for _ in 0..<2000 { if predicate() { return }; try await Task.sleep(for:.milliseconds(5)) }
            preconditionFailure("Temporary HTTP Store transition timed out")
        }
        let client = try OwnerResearchAPIClient(address:address,sessionToken:token)
        let companies = try await client.companies()
        check(companies.contains { $0.symbol == "NVDA" }, "Actual authenticated HTTP catalog")
        let list = try await client.drafts(symbol:"NVDA")
        check(list.items.count == 1 && !list.hasMore, "Actual authenticated HTTP list")
        let draft = try await client.draft(symbol:"NVDA",versionID:list.items[0].versionId)
        check(draft.access == "private_owner" && draft.reviewStatus == "not_verified" && draft.publicationStatus == "unpublished", "Actual HTTP preserves private unreviewed status")
        check(!draft.sources[0].permissions.excerptDisplay && !draft.sources[0].permissions.derivativeDisplay && draft.comparisons[0].result == "20.00", "Actual HTTP preserves false grants and exact financial result")
        let bad = try OwnerResearchAPIClient(address:address,sessionToken:String(repeating:token.first == "0" ? "1" : "0",count:64))
        do { _ = try await bad.companies(); preconditionFailure("Bad token accepted") }
        catch OwnerResearchError.authenticationRequired { checks += 1 }
        let files = ResearchFileStore(directory:directory)
        let store = OwnerResearchStore(files:files)
        try store.connect(bootstrapData:bootstrap)
        try await waitFor { store.isConnected || { if case .failed = store.connection { return true }; return false }() }
        check(store.isConnected, "Production Store connects through actual HTTP bootstrap/client")
        store.loadDrafts(symbol:"NVDA")
        try await waitFor { store.listings["NVDA"] != nil || store.listErrors["NVDA"] != nil }
        check(store.listings["NVDA"]?.items[0].versionId == draft.versionId, "Production Store lists same actual HTTP version")
        store.loadDraft(symbol:"NVDA",versionID:draft.versionId)
        try await waitFor { if case .loaded = store.detailPhase { return true }; if case .failed = store.detailPhase { return true }; return false }
        check(store.selectedDraft?.versionId == draft.versionId && store.selectedDraft?.packetHash == draft.packetHash, "Production Store opens exact HTTP version")
        let opened = store.selectedDraft!
        try store.save(opened)
        try store.setAnchor("source:"+opened.sources[0].id,for:opened.versionId)
        let original = try Data(contentsOf:files.url("owner-saved.json"))
        check(!String(decoding:original,as:UTF8.self).contains(token), "Actual private save omits session token")
        store.disconnect()
        check(store.connection == .disconnected && store.selectedDraft == nil && store.listings.isEmpty && store.saved.count == 1, "Disconnect clears HTTP state while retaining private save")
        let restart = OwnerResearchStore(files:files)
        check(restart.connection == .disconnected && restart.availableSavedDraft(opened.versionId) == opened, "Independent restart restores original owner draft without HTTP")
        check(restart.saved[0].anchor == "source:"+opened.sources[0].id && restart.saved[0].draft.provenance == opened.provenance, "Actual save/restart preserves anchor and provenance")
        check(!FileManager.default.fileExists(atPath:files.url("reading-state.json").path) && !FileManager.default.fileExists(atPath:files.url("feed-cache.json").path), "Actual HTTP owner flow never writes reviewed v1 state/cache")
        check(try Data(contentsOf:files.url("owner-saved.json")) == original, "Disconnect/restart leaves saved bytes unchanged")
        print("PASS: \(checks) actual loopback HTTP → shipping Swift client → private Store save/restart checks.")
    }
}

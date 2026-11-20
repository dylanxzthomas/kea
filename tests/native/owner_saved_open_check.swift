import Foundation

// Settings › Privately saved opening decision, using the actual Store and the production helper
// extracted from App/OwnerWorkspaceViews.swift. Authored owner fixtures and temporary files only:
// no real app data, credentials, network, providers, sources or UI.
@main struct OwnerSavedOpenCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let first = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: input.appendingPathComponent("draft.json")))
        let second = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: input.appendingPathComponent("second-draft.json")))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-saved-open-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<1600 { if condition() { return }; try await Task.sleep(for: .milliseconds(5)) }
            preconditionFailure("Store change did not arrive within eight seconds")
        }
        /// The same draft with every source's access ending at `deadline`.
        func expiring(_ draft: OwnerDraft, at deadline: Date) throws -> OwnerDraft {
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as! [String: Any]
            var sources = object["sources"] as! [[String: Any]]
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            for index in sources.indices {
                var permission = sources[index]["permissions"] as! [String: Any]
                permission["expiresAt"] = formatter.string(from: deadline)
                sources[index]["permissions"] = permission
            }
            object["sources"] = sources
            return try JSONDecoder().decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: object))
        }

        check(first.company.symbol == second.company.symbol && first.versionId != second.versionId, "Authored fixtures are two versions of one company")
        let deadline = Date().addingTimeInterval(3_600)
        let older = try expiring(first, at: deadline)
        let newer = second
        var clock = Date()
        var reads = 0
        let disk = ResearchFileStore(directory: root.appendingPathComponent("store"))
        // The connected server answers lists with an error, so nothing it holds is "listed" here.
        let owner = OwnerResearchStore(files: disk, now: { clock }, factory: { _, _ in
            OwnerResearchLoaders(
                companies: { reads += 1; return [older.company.researchCompany] },
                drafts: { _ in reads += 1; throw OwnerResearchError.invalidResponse },
                draft: { _, version in reads += 1; return version == older.versionId ? older : newer })
        })

        check(owner.savedOpening(older.versionId) == nil, "Nothing saved: no row opens")

        try owner.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64))
        try await waitFor { owner.isConnected }
        for draft in [older, newer] {
            owner.loadDraft(symbol: draft.company.symbol, versionID: draft.versionId)
            try await waitFor { owner.detailPhase == .loaded && owner.selectedDraft?.versionId == draft.versionId }
            try owner.save(draft)
        }
        check(owner.saved.map(\.id) == [newer.versionId, older.versionId], "Newest save first, older save retained")
        let savedBytes = try Data(contentsOf: disk.url("owner-saved.json"))
        func savedNow() -> Data? { try? Data(contentsOf: disk.url("owner-saved.json")) }
        let readsAfterSetup = reads

        // Connected: each row opens its own exact version, not the newest or the server's.
        check(owner.savedOpening(older.versionId) == OwnerSavedOpening(symbol: older.company.symbol, versionID: older.versionId),
              "Older readable save opens that exact older version")
        check(owner.savedOpening(newer.versionId) == OwnerSavedOpening(symbol: newer.company.symbol, versionID: newer.versionId),
              "Newer readable save opens that exact newer version")
        check(owner.resumable?.id == newer.versionId && owner.savedOpening(older.versionId)?.versionID != owner.resumable?.id,
              "The list is not limited to Continue's newest save")
        check(owner.savedOpening("research:" + String(repeating: "0", count: 64)) == nil, "An unknown version never opens")
        check(reads == readsAfterSetup, "Deciding a saved opening makes no request while connected")
        check(owner.availableSavedDraft(older.versionId) == older, "The destination's guard resolves the saved copy itself")

        // The reader's existing marker path for a saved copy while connected to a server that
        // does not list it: no marker is attributed to that server.
        owner.markReturnRead(older)
        check(!FileManager.default.fileExists(atPath: disk.url(OwnerReturnLedger.filename).path),
              "Opening a local save does not mark it read for an unverified connected server")
        check(owner.saved.map(\.id) == [newer.versionId, older.versionId] && savedNow() == savedBytes,
              "Opening decisions never replace or rewrite saved versions")

        // Offline: still opens, with no request and no marker.
        owner.disconnect()
        check(!owner.isConnected, "Disconnected")
        check(owner.savedOpening(older.versionId)?.versionID == older.versionId && owner.availableSavedDraft(older.versionId) == older,
              "Readable older save opens offline from this device")
        owner.markReturnRead(older)
        check(reads == readsAfterSetup && !FileManager.default.fileExists(atPath: disk.url(OwnerReturnLedger.filename).path),
              "Offline opening requests nothing and writes no read marker")

        // Expired: the row stays a placeholder and the destination withholds the text.
        clock = deadline.addingTimeInterval(1)
        owner.refreshAccess()
        check(owner.savedOpening(older.versionId) == nil && owner.availableSavedDraft(older.versionId) == nil,
              "Expired save neither opens nor exposes its text at the destination")
        check(owner.isSaved(older.versionId), "Expired save is preserved, so the reader shows unavailable instead of requesting")
        check(owner.savedOpening(newer.versionId)?.versionID == newer.versionId, "Another save's access is unaffected")
        check(reads == readsAfterSetup && savedNow() == savedBytes,
              "Expiry handling makes no request and leaves saved bytes unchanged")

        // Removal keeps working and removes only that row.
        try owner.removeSaved(older.versionId)
        check(owner.saved.map(\.id) == [newer.versionId] && owner.savedOpening(older.versionId) == nil, "Remove deletes only the chosen save")
        check(reads == readsAfterSetup, "Remove makes no request")
        print("PASS: \(checks) saved-version opening checks; authored fixtures and temporary files, no source/model/network/user data.")
    }
}

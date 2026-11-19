import Foundation

/// Injected temporary directories only. No live API, standard app container,
/// actual user reading data, account or sharing destination is accessed.
@main
struct DataControlsCheck {
    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("research-data-controls-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        var checks = 0
        func check(_ value: Bool, _ message: String) {
            precondition(value, message)
            checks += 1
        }
        func rejects(_ message: String, _ action: () throws -> Void) {
            do { try action(); preconditionFailure(message) }
            catch { checks += 1 }
        }
        func storeAt(_ name: String) -> ResearchFileStore {
            ResearchFileStore(directory: root.appendingPathComponent(name, isDirectory: true))
        }
        func decodedState(_ files: ResearchFileStore) throws -> ResearchLocalState {
            try ResearchFileStore.decoder.decode(ResearchLocalState.self, from: Data(contentsOf: files.url("reading-state.json")))
        }

        let files = storeAt("current")
        let store = ResearchStore(files: files)
        try store.configure(address: "https://research.example.com/private", mode: .demo)
        let sample = ResearchSamples.feed(symbols: ["NVDA"]).first!
        store.toggleSaved(sample)
        store.markOpened(sample.id)
        store.setAnchor("source-section", for: sample.id)
        store.markEvidenceViewed("E1", in: sample.id)
        store.setTodayAnchor(sample.id)
        let export = try store.exportLocalReadingData()
        let object = try JSONSerialization.jsonObject(with: export) as! [String: Any]
        let reading = object["reading"] as! [String: Any]
        check(object["format"] as? String == "research-reading-data-v1", "Export has an explicit format")
        check(object["exportedAt"] is String, "Export records its own timestamp")
        check(reading["server"] as? String == "https://research.example.com/private", "Source address is explicitly included")
        check((reading["symbols"] as? [String])?.contains("NVDA") == true, "Follow preferences are included")
        check((reading["saved"] as? [[String: Any]])?.count == 1, "Saved snapshot is included")
        check((reading["reads"] as? [String: Any])?[sample.id] != nil, "Pending in-memory reading state is included")
        check(reading["todayAnchor"] as? String == sample.id, "Current reading position is included")
        check(object["exclusions"] is [String], "Excluded cache/recovery/scope are disclosed")
        check(object["account"] == nil && object["feed_cache"] == nil, "No account or downloaded cache is invented in the export")
        check(store.saved.count == 1 && store.reads[sample.id] != nil, "Export does not clear or change local reading state")

        // All reset removals below occur only under this injected temp store.
        try Data("private-cache".utf8).write(to: files.url("feed-cache.json"))
        try Data("private-state-recovery".utf8).write(to: files.url("reading-state.unreadable-2026-11-18T10-00-00Z.json"))
        try Data("private-cache-recovery".utf8).write(to: files.url("feed-cache.unreadable-2026-11-18T10-00-00Z.json"))
        let unrelated = files.url("unrelated.json")
        let similar = files.url("reading-state-backup.json")
        try Data("unrelated".utf8).write(to: unrelated)
        try Data("not-an-app-recovery-prefix".utf8).write(to: similar)
        let nested = files.url("unrelated-folder")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        let nestedRecord = nested.appendingPathComponent("reading-state.json")
        try Data("nested-user-data".utf8).write(to: nestedRecord)
        try store.resetLocalReadingData()
        check(store.symbols.isEmpty && store.saved.isEmpty && store.reads.isEmpty, "Reset clears private in-memory reading records")
        check(store.items.isEmpty && store.mode == nil && !store.onboardingComplete, "Reset returns to an empty recoverable onboarding state")
        check(store.server == ResearchLocalState().server && store.recentlyRemoved == nil, "Server and undo snapshot are cleared")
        check(store.phase == .idle && store.warnings.isEmpty && store.retained == nil, "Feed state is cleared without a request")
        check(store.persistenceWarning == nil, "Successful reset has no incomplete-success warning")
        check(!manager.fileExists(atPath: files.url("feed-cache.json").path), "Downloaded feed cache is removed")
        let namesAfterReset = try manager.contentsOfDirectory(atPath: files.directory.path)
        check(!namesAfterReset.contains(where: { $0.hasPrefix("reading-state.unreadable-") || $0.hasPrefix("feed-cache.unreadable-") }), "App recovery copies are removed")
        check(try Data(contentsOf: unrelated) == Data("unrelated".utf8), "Unknown top-level files are retained")
        check(try Data(contentsOf: similar) == Data("not-an-app-recovery-prefix".utf8), "Similar but unowned names are retained")
        check(try Data(contentsOf: nestedRecord) == Data("nested-user-data".utf8), "Reset does not recurse into unrelated directories")

        // A previously scheduled reading save must not recreate the old records.
        try await Task.sleep(for: .milliseconds(750))
        store.flush()
        let cleared = try decodedState(files)
        check(cleared.symbols.isEmpty && cleared.saved.isEmpty && cleared.reads.isEmpty && cleared.mode == nil, "Delayed/flush writes cannot recreate old records")
        check(cleared.todayAnchor == nil && !cleared.onboardingComplete, "Cleared reading state persists")
        let reopened = ResearchStore(files: files)
        check(reopened.symbols.isEmpty && reopened.saved.isEmpty && !reopened.onboardingComplete, "Relaunch retains reset rather than restoring starter follows")
        if let starter = ResearchCompany.initial.first { reopened.toggleCompany(starter) }
        reopened.exploreSamples()
        check(!reopened.items.isEmpty && reopened.items.allSatisfy(\.isDemo), "Explicit first-win sample action remains recoverable after reset")

        // Normal unreadable-state recovery still preserves bytes until reset.
        let recoveryFiles = storeAt("recovery")
        try manager.createDirectory(at: recoveryFiles.directory, withIntermediateDirectories: true)
        let corrupt = Data("corrupt-private-reading-state".utf8)
        try corrupt.write(to: recoveryFiles.url("reading-state.json"))
        let recoveryStore = ResearchStore(files: recoveryFiles)
        let recoveryNames = try manager.contentsOfDirectory(atPath: recoveryFiles.directory.path)
        let preservedName = recoveryNames.first { $0.hasPrefix("reading-state.unreadable-") }!
        check(try Data(contentsOf: recoveryFiles.url(preservedName)) == corrupt, "Normal load still preserves unreadable original bytes")
        let recoveryExport = try recoveryStore.exportLocalReadingData()
        check(!String(decoding: recoveryExport, as: UTF8.self).contains("corrupt-private-reading-state"), "Export excludes unreadable recovery bytes")
        try recoveryStore.resetLocalReadingData()
        check(!manager.fileExists(atPath: recoveryFiles.url(preservedName).path), "Confirmed reset removes the actual quarantined copy")

        // A decodable cache can still be the wrong mode. Restoring it must not
        // bypass connected-feed checks or silently display fictional content.
        let cacheFiles = storeAt("invalid-connected-cache")
        var connectedState = ResearchLocalState()
        connectedState.mode = .live
        connectedState.onboardingComplete = true
        connectedState.server = "https://research.example.com"
        try cacheFiles.save(connectedState, to: "reading-state.json")
        let sampleResponse = ResearchFeedResponse(mode: .demo, generatedAt: "2026-11-18T12:00:00Z", items: [sample], warnings: [])
        let invalidCache = ResearchFeedCache(server: connectedState.server, symbols: [sample.symbol], response: sampleResponse, fetchedAt: .now)
        let cacheBytes = try ResearchFileStore.encoder.encode(invalidCache)
        try cacheBytes.write(to: cacheFiles.url("feed-cache.json"))
        let restoredStore = ResearchStore(files: cacheFiles)
        check(restoredStore.mode == .live && restoredStore.items.isEmpty, "Invalid cached samples never appear as connected research")
        check(restoredStore.persistenceWarning?.contains("couldn't be verified") == true, "Rejected cached content is explained rather than silently trusted")
        let cacheRecoveryName = try manager.contentsOfDirectory(atPath: cacheFiles.directory.path).first { $0.hasPrefix("feed-cache.unreadable-") }!
        check(try Data(contentsOf: cacheFiles.url(cacheRecoveryName)) == cacheBytes, "Rejected connected cache is preserved byte-for-byte")
        restoredStore.exploreSamples()
        check(manager.fileExists(atPath: cacheFiles.url(cacheRecoveryName).path), "Changing source does not erase a quarantined recovery copy")
        try restoredStore.resetLocalReadingData()
        check(!manager.fileExists(atPath: cacheFiles.url(cacheRecoveryName).path), "Explicit reset covers quarantined semantic-cache failures")

        // A known-name directory is not recursively deleted. Failure remains
        // visible and old pending content must not be written back afterward.
        let failingFiles = storeAt("partial-failure")
        let failingStore = ResearchStore(files: failingFiles)
        failingStore.exploreSamples()
        failingStore.toggleSaved(sample)
        failingStore.markOpened(sample.id)
        let blocker = failingFiles.url("feed-cache.unreadable-blocked.json")
        try manager.createDirectory(at: blocker, withIntermediateDirectories: true)
        let blockedContent = blocker.appendingPathComponent("keep-me.txt")
        try Data("preserve-directory-content".utf8).write(to: blockedContent)
        rejects("Incomplete reset cannot report success") { try failingStore.resetLocalReadingData() }
        check(failingStore.persistenceWarning?.contains("incomplete") == true, "Failure is visible to the caller/store")
        check(failingStore.saved.isEmpty && failingStore.reads.isEmpty, "Failure still clears old in-memory private content")
        try await Task.sleep(for: .milliseconds(750))
        failingStore.flush()
        check(!manager.fileExists(atPath: failingFiles.url("reading-state.json").path), "Failure blocks delayed or flush recreation of old state")
        check(try Data(contentsOf: blockedContent) == Data("preserve-directory-content".utf8), "Reset never recursively deletes a matched directory")
        try manager.removeItem(at: blocker) // Test-only resolution of the injected obstacle.
        try failingStore.resetLocalReadingData()
        let retriedState = try decodedState(failingFiles)
        check(failingStore.persistenceWarning == nil && retriedState.saved.isEmpty, "A later successful reset unblocks clean persistence")

        // A managed file symlink is unlinked; its external destination is kept.
        let linkFiles = storeAt("file-link")
        try manager.createDirectory(at: linkFiles.directory, withIntermediateDirectories: true)
        let external = root.appendingPathComponent("outside-app.json")
        try Data("outside-user-file".utf8).write(to: external)
        try manager.createSymbolicLink(at: linkFiles.url("feed-cache.json"), withDestinationURL: external)
        try linkFiles.resetLocalReadingData()
        check(try Data(contentsOf: external) == Data("outside-user-file".utf8), "File-symlink destination is untouched")
        check(!manager.fileExists(atPath: linkFiles.url("feed-cache.json").path), "Only the managed file link is removed")

        // A symlink replacing the app folder itself is rejected outright.
        let outsideDirectory = root.appendingPathComponent("outside-folder", isDirectory: true)
        try manager.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        let outsideState = outsideDirectory.appendingPathComponent("reading-state.json")
        try Data("outside-folder-state".utf8).write(to: outsideState)
        let folderLink = root.appendingPathComponent("app-folder-link", isDirectory: true)
        try manager.createSymbolicLink(at: folderLink, withDestinationURL: outsideDirectory)
        rejects("Directory symlink must not grant deletion outside the app folder") {
            try ResearchFileStore(directory: folderLink).resetLocalReadingData()
        }
        check(try Data(contentsOf: outsideState) == Data("outside-folder-state".utf8), "Rejected folder-link reset retains outside data")

        let missing = storeAt("new-empty")
        try missing.resetLocalReadingData()
        check((try decodedState(missing)).symbols.isEmpty, "Reset of a missing/empty local folder is safe and recoverable")
        print("PASS: \(checks) injected local export/reset checks; no real app data or API requests used.")
    }
}

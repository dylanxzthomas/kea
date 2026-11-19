import Foundation

/// Controlled responses deliberately ignore cancellation until released. This
/// exercises real ResearchStore tasks without an HTTP server or real app data.
@MainActor private final class ControlledReader {
    var feeds: [CheckedContinuation<ResearchFeedResponse, Error>] = []
    var directories: [CheckedContinuation<[ResearchCompany], Error>] = []
    var loaders: ResearchLoaders {
        ResearchLoaders(feed: { _, _ in
            try await withCheckedThrowingContinuation { self.feeds.append($0) }
        }, companies: { _ in
            try await withCheckedThrowingContinuation { self.directories.append($0) }
        })
    }
}

@main struct AsyncStoreCheck {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        struct Fixture: Decodable { let payload: ResearchFeedResponse }
        let fixture = try ResearchJSON.decoder.decode(Fixture.self, from: Data(contentsOf: root.appendingPathComponent("contracts/fixtures/source_excerpt.json")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("research-async-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ResearchFileStore(directory: directory)
        let controlled = ControlledReader()
        let store = ResearchStore(files: files, loaders: controlled.loaders)
        var checks = 0
        func check(_ value: Bool, _ message: String) {
            precondition(value, message)
            checks += 1
        }
        func waitFor(_ predicate: () -> Bool) async throws {
            for _ in 0..<1000 {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(1))
            }
            preconditionFailure("Controlled store transition did not finish")
        }
        func response(_ suffix: String) -> ResearchFeedResponse {
            var value = fixture.payload
            value.items[0].id += suffix
            return value
        }
        let old = response("-old"), current = response("-current")
        try store.configure(address: "https://old.example.com", mode: .live)
        try await waitFor { controlled.feeds.count == 1 && controlled.directories.count == 1 }
        try store.configure(address: "https://current.example.com", mode: .live)
        try await waitFor { controlled.feeds.count == 2 && controlled.directories.count == 2 }
        controlled.feeds[1].resume(returning: current)
        controlled.directories[1].resume(returning: ResearchCompany.initial)
        try await waitFor { store.phase == .loaded }
        check(store.items == current.items, "Current response loads")
        controlled.feeds[0].resume(returning: old)
        controlled.directories[0].resume(returning: [.init(symbol: "OLD", name: "Synthetic obsolete directory", cik: "0000000001")])
        // Give cancelled continuations time to return through the actual task.
        try await Task.sleep(for: .milliseconds(20))
        check(store.server == "https://current.example.com" && store.items == current.items, "Late old-server response cannot replace current research")
        check(!store.companies.contains { $0.symbol == "OLD" }, "Late directory cannot replace current company identity")

        // A failed refresh retains the previous real-mode copy and its clock;
        // it must neither mark it freshly fetched nor substitute demo content.
        let priorTime = store.lastSuccessAt
        store.refresh()
        try await waitFor { controlled.feeds.count == 3 && controlled.directories.count == 3 }
        controlled.feeds[2].resume(throwing: ResearchAPIError.offline)
        controlled.directories[2].resume(throwing: ResearchAPIError.offline)
        try await waitFor { if case .failed = store.phase { return true }; return false }
        check(store.items == current.items && store.items.allSatisfy { !$0.isDemo }, "Failed refresh keeps the earlier connected copy")
        check(store.lastSuccessAt == priorTime && store.retained?.fetchedAt == priorTime && store.retained?.reason == .refreshFailed, "Failure keeps original freshness and explicit retained status")

        try store.configure(address: "https://reset.example.com", mode: .live)
        try await waitFor { controlled.feeds.count == 4 && controlled.directories.count == 4 }
        try store.resetLocalReadingData()
        controlled.feeds[3].resume(returning: current)
        controlled.directories[3].resume(returning: ResearchCompany.initial)
        try await Task.sleep(for: .milliseconds(20))
        store.flush()
        check(store.mode == nil && store.items.isEmpty && store.symbols.isEmpty && store.reads.isEmpty && store.saved.isEmpty, "Late responses cannot repopulate reset memory")
        check(!FileManager.default.fileExists(atPath: files.url("feed-cache.json").path), "Late response cannot recreate reset feed cache")
        let relaunched = ResearchStore(files: files, loaders: controlled.loaders)
        check(relaunched.mode == nil && !relaunched.onboardingComplete && relaunched.items.isEmpty && relaunched.symbols.isEmpty, "Relaunch after reset stays cleared")

        try store.configure(address: "https://switch.example.com", mode: .live)
        store.toggleCompany(ResearchCompany.initial[0])
        try await waitFor { controlled.feeds.count == 5 && controlled.directories.count == 5 }
        store.exploreSamples()
        let sampleItems = store.items
        controlled.feeds[4].resume(returning: current)
        controlled.directories[4].resume(returning: ResearchCompany.initial)
        try await Task.sleep(for: .milliseconds(20))
        check(store.mode == .demo && !sampleItems.isEmpty && store.items == sampleItems && store.items.allSatisfy(\.isDemo), "Late live response cannot mix into explicitly chosen samples")
        check(!FileManager.default.fileExists(atPath: files.url("feed-cache.json").path), "Cancelled live response cannot cache after sample switch")

        // The store also validates injected/future loaders; typed Swift values
        // do not automatically satisfy the network client's semantic contract.
        let boundaryFiles = ResearchFileStore(directory: directory.appendingPathComponent("loader-boundary"))
        let boundaryReader = ControlledReader()
        let boundaryStore = ResearchStore(files: boundaryFiles, loaders: boundaryReader.loaders)
        try boundaryStore.configure(address: "https://boundary.example.com", mode: .live)
        try await waitFor { boundaryReader.feeds.count == 1 && boundaryReader.directories.count == 1 }
        var unrelated = fixture.payload
        unrelated.items[0].symbol = "OTHER"
        boundaryReader.feeds[0].resume(returning: unrelated)
        boundaryReader.directories[0].resume(returning: [ResearchCompany.initial[0], ResearchCompany.initial[0]])
        try await waitFor {
            if case .failed = boundaryStore.phase, case .failed = boundaryStore.directoryState { return true }
            return false
        }
        check(boundaryStore.items.isEmpty, "Unrequested injected company cannot enter the current feed")
        check(boundaryStore.companies == ResearchCompany.initial, "Duplicate injected directory IDs cannot replace the valid directory")
        check(!FileManager.default.fileExists(atPath: boundaryFiles.url("feed-cache.json").path), "Rejected injected response is not persisted as a connected cache")
        boundaryStore.refresh()
        try await waitFor { boundaryReader.feeds.count == 2 && boundaryReader.directories.count == 2 }
        let validDirectory = [ResearchCompany(symbol: "NVDA", name: "Synthetic directory recovery", cik: "0001045810")]
        boundaryReader.feeds[1].resume(returning: fixture.payload)
        boundaryReader.directories[1].resume(returning: validDirectory)
        try await waitFor {
            if case .loaded = boundaryStore.phase, case .loaded = boundaryStore.directoryState { return true }
            return false
        }
        check(boundaryStore.items == fixture.payload.items, "A subsequent valid injected feed recovers normally")
        check(boundaryStore.companies == validDirectory, "A subsequent valid injected directory recovers normally")
        print("PASS: \(checks) asynchronous store lifecycle checks; temporary state and controlled responses only.")
    }
}

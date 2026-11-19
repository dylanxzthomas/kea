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

        // A successful empty response can contain the only useful explanation of source
        // coverage. Failure must retain that explanation as dated history, never current
        // warnings, and never carry it into a different company selection or dataset.
        let notesFiles = ResearchFileStore(directory: directory.appendingPathComponent("previous-notes"))
        let notesReader = ControlledReader()
        let notesStore = ResearchStore(files: notesFiles, loaders: notesReader.loaders)
        let requested: Set<String> = ["NVDA", "MSFT"]
        var firstNotes = fixture.payload
        firstNotes.items = []
        firstNotes.warnings = ["Synthetic previous source could not supply an excerpt.", "Synthetic publication coverage was incomplete."]
        var newNotes = fixture.payload
        newNotes.warnings = ["Synthetic later response has a different coverage note."]

        func startNotesRequest(_ action: (() throws -> Void)? = nil) async throws -> Int {
            let index = notesReader.feeds.count
            if let action { try action() } else { notesStore.refresh() }
            try await waitFor { notesReader.feeds.count == index + 1 && notesReader.directories.count == index + 1 }
            return index
        }
        func finishNotesRequest(_ index: Int, _ result: Result<ResearchFeedResponse, Error>) async throws {
            notesReader.feeds[index].resume(with: result)
            notesReader.directories[index].resume(returning: ResearchCompany.initial)
            try await waitFor { notesStore.phase != .loading }
        }
        func notesRoundTrip(_ result: Result<ResearchFeedResponse, Error>) async throws {
            let index = try await startNotesRequest()
            try await finishNotesRequest(index, result)
        }

        let firstNotesRequest = try await startNotesRequest { try notesStore.configure(address: "https://notes.example.com", mode: .live) }
        try await finishNotesRequest(firstNotesRequest, .success(firstNotes))
        let firstNotesTime = notesStore.lastSuccessAt
        check(notesStore.items.isEmpty && notesStore.warnings == firstNotes.warnings && notesStore.previousResponseNotes == nil,
              "Successful empty response shows its own current notes without a duplicate history section")
        try await notesRoundTrip(.failure(ResearchAPIError.offline))
        let priorNotes = notesStore.previousResponseNotes
        check(priorNotes?.notes == firstNotes.warnings && priorNotes?.fetchedAt == firstNotesTime && priorNotes?.requestedSymbols == requested,
              "Failure after an empty response keeps exact prior notes, original fetch time and requested company scope")
        check(notesStore.warnings.isEmpty && notesStore.items.isEmpty && notesStore.lastSuccessAt == firstNotesTime && notesStore.retained == nil,
              "Historical notes do not become current warnings, fresh content or a retained-items claim")
        check({ if case .failed = notesStore.phase { return true }; return false }(), "Historical notes do not turn the failed request into an empty success")
        try await notesRoundTrip(.failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes == priorNotes && notesStore.warnings.isEmpty,
              "Repeated failures preserve one dated response rather than duplicating or redating notes")

        let msft = ResearchCompany.initial.first { $0.symbol == "MSFT" }!
        let changedFollows = try await startNotesRequest { notesStore.toggleCompany(msft) }
        check(notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty, "Changing follows immediately removes whole-response notes from the wrong scope")
        try await finishNotesRequest(changedFollows, .failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes == nil, "A failed subset request does not inherit the earlier multi-company notes")
        let restoredFollows = try await startNotesRequest { notesStore.toggleCompany(msft) }
        try await finishNotesRequest(restoredFollows, .failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes == nil, "Returning to an old selection does not resurrect a discarded snapshot")

        let lateFollows = try await startNotesRequest()
        let newerFollows = try await startNotesRequest { notesStore.toggleCompany(msft) }
        try await finishNotesRequest(newerFollows, .failure(ResearchAPIError.offline))
        try await finishNotesRequest(lateFollows, .success(firstNotes))
        try await Task.sleep(for: .milliseconds(20))
        check(notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty,
              "A late successful response for the old follows cannot restore unrelated source notes")
        let restoreForSuccess = try await startNotesRequest { notesStore.toggleCompany(msft) }
        try await finishNotesRequest(restoreForSuccess, .success(newNotes))
        let replacementTime = notesStore.lastSuccessAt
        check(notesStore.previousResponseNotes == nil && notesStore.warnings == newNotes.warnings, "Next successful response replaces historical presentation with its own current notes")
        try await notesRoundTrip(.failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes?.notes == newNotes.warnings && notesStore.previousResponseNotes?.fetchedAt == replacementTime && notesStore.warnings.isEmpty,
              "A later failure uses only the newest successful response notes, including with retained items")
        check(notesStore.items == newNotes.items && notesStore.retained?.fetchedAt == replacementTime && notesStore.retained?.reason == .refreshFailed,
              "Dated retained content stays intact when its notes move out of current warnings")
        var noNotes = fixture.payload
        noNotes.warnings = []
        try await notesRoundTrip(.success(noNotes))
        try await notesRoundTrip(.failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty, "A successful response without notes clears the previous snapshot for future failures")

        // Explicit source changes and deliberately late completions cannot import notes.
        try await notesRoundTrip(.success(newNotes))
        let lateSource = try await startNotesRequest()
        let freshSource = try await startNotesRequest { try notesStore.configure(address: "https://other-notes.example.com", mode: .live) }
        check(notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty, "Changing server clears note context before its new request completes")
        try await finishNotesRequest(freshSource, .failure(ResearchAPIError.offline))
        try await finishNotesRequest(lateSource, .success(firstNotes))
        try await Task.sleep(for: .milliseconds(20))
        check(notesStore.previousResponseNotes == nil && notesStore.lastSuccessAt == nil && notesStore.warnings.isEmpty,
              "Late old-server success cannot repopulate either previous notes or current warning state")

        try await notesRoundTrip(.success(newNotes))
        let lateMode = try await startNotesRequest()
        notesStore.exploreSamples()
        try await finishNotesRequest(lateMode, .success(firstNotes))
        try await Task.sleep(for: .milliseconds(20))
        check(notesStore.mode == .demo && notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty && notesStore.items.allSatisfy(\.isDemo),
              "Sample mode and late live success cannot share connected source notes")

        let beforeReset = try await startNotesRequest { try notesStore.configure(address: "https://reset-notes.example.com", mode: .live) }
        try await finishNotesRequest(beforeReset, .success(newNotes))
        try await notesRoundTrip(.failure(ResearchAPIError.offline))
        check(notesStore.previousResponseNotes != nil, "Reset scenario begins with actual retained note context")
        let lateReset = try await startNotesRequest()
        try notesStore.resetLocalReadingData()
        try await finishNotesRequest(lateReset, .success(firstNotes))
        try await Task.sleep(for: .milliseconds(20))
        notesStore.flush()
        let notesRelaunched = ResearchStore(files: notesFiles, loaders: notesReader.loaders)
        check(notesStore.previousResponseNotes == nil && notesStore.warnings.isEmpty && notesStore.mode == nil && notesStore.phase == .idle,
              "Reset clears previous notes even after a late successful response")
        check(notesRelaunched.previousResponseNotes == nil && notesRelaunched.warnings.isEmpty && !FileManager.default.fileExists(atPath: notesFiles.url("feed-cache.json").path),
              "Reset cannot restore note history from memory or cache on relaunch")

        // Existing cache format can supply historical context only for its exact request.
        let cachedAt = Date(timeIntervalSince1970: 1_795_000_000)
        for (name, stateSymbols, cacheSymbols, cacheServer, shouldRestore) in [
            ("matching", ["MSFT", "NVDA"], ["NVDA", "MSFT"], "https://cache-notes.example.com", true),
            ("different-follows", ["NVDA"], ["NVDA", "MSFT"], "https://cache-notes.example.com", false),
            ("different-server", ["MSFT", "NVDA"], ["NVDA", "MSFT"], "https://other-cache.example.com", false),
            ("no-follows", [], [], "https://cache-notes.example.com", false)
        ] {
            let cachedFiles = ResearchFileStore(directory: directory.appendingPathComponent("cached-notes-\(name)"))
            var state = ResearchLocalState()
            state.mode = .live; state.onboardingComplete = true
            state.server = "https://cache-notes.example.com"; state.symbols = stateSymbols
            try cachedFiles.save(state, to: "reading-state.json")
            try cachedFiles.save(ResearchFeedCache(server: cacheServer, symbols: cacheSymbols, response: firstNotes, fetchedAt: cachedAt), to: "feed-cache.json")
            let cachedReader = ControlledReader()
            let cachedStore = ResearchStore(files: cachedFiles, loaders: cachedReader.loaders)
            check(cachedStore.warnings.isEmpty, "Cached \(name) notes never appear as a fresh response's warnings")
            check((cachedStore.previousResponseNotes != nil) == shouldRestore, "Cached \(name) note visibility requires the exact request context")
            cachedStore.refresh()
            if stateSymbols.isEmpty {
                check(cachedStore.previousResponseNotes == nil && cachedReader.feeds.isEmpty && cachedStore.phase == .loaded,
                      "No-follow recovery remains a company-selection state without historical notes or a feed request")
                continue
            }
            try await waitFor { cachedReader.feeds.count == 1 && cachedReader.directories.count == 1 }
            cachedReader.feeds[0].resume(throwing: ResearchAPIError.offline)
            cachedReader.directories[0].resume(returning: ResearchCompany.initial)
            try await waitFor { if case .failed = cachedStore.phase { return true }; return false }
            check((cachedStore.previousResponseNotes?.notes == firstNotes.warnings) == shouldRestore && cachedStore.warnings.isEmpty,
                  "Failed refresh restores only properly scoped validated cached notes (\(name))")
            if shouldRestore {
                check(cachedStore.previousResponseNotes?.fetchedAt == cachedAt && cachedStore.lastSuccessAt == cachedAt,
                      "Cache history uses its persisted fetch time without inventing a new one")
            }
        }
        print("PASS: \(checks) asynchronous store lifecycle checks; temporary state and controlled responses only.")
    }
}

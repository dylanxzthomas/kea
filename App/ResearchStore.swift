//
//  ResearchStore.swift
//  Kea
//
//  The public-feed store: app mode (Sample or connected), followed companies, the feed and its cached
//  copy, saved snapshots, read state and onboarding completion. Loads the feed through `ResearchLoaders`
//  (ResearchAPI by default) and persists to `reading-state.json` and `feed-cache.json` via
//  ResearchFileStore. Created once in KeaApp; `mode == .demo` is the app-wide Sample-mode switch.
//  Design: docs/design/ios-app.md
//

import Foundation
import Combine

/// Network operations are replaceable by controlled, offline loaders for
/// lifecycle checks. The shipping defaults use the same validated API client.
struct ResearchLoaders {
    var feed: (String, [String]) async throws -> ResearchFeedResponse
    var companies: (String) async throws -> [ResearchCompany]

    static var network: Self {
        .init(feed: { address, symbols in
            try await ResearchAPI(address: address).feed(symbols: symbols, mode: .live)
        }, companies: { address in
            try await ResearchAPI(address: address).companies()
        })
    }
}

/// Main-actor store behind Today, Saved, Settings and Sample mode. Saves are debounced by 600 ms and
/// flushed when the app leaves the foreground; if the saved state could not be read and not moved
/// aside, saving is blocked for the session so the original file is not overwritten.
@MainActor
final class ResearchStore: ObservableObject {
    enum FeedPhase: Equatable { case idle, loading, loaded, failed(String) }

    /// Items currently on screen came from an earlier successful connected request.
    struct RetainedFeed: Equatable {
        enum Reason: Equatable { case savedCopy, refreshFailed }
        var fetchedAt: Date
        var reason: Reason
    }

    /// Notes belong to one successful response, not to a later failed request.
    /// Kept in memory (or derived from the existing validated cache), never a new history file.
    struct ResponseNotes: Equatable {
        let notes: [String]
        let fetchedAt: Date
        let requestedSymbols: Set<String>
    }

    enum DirectoryState: Equatable { case bundled, loading, loaded(Date), failed(String) }

    @Published private(set) var companies = ResearchCompany.initial
    @Published private(set) var directoryState = DirectoryState.bundled
    @Published private(set) var symbols: Set<String> = ["NVDA", "MSFT"]
    @Published private(set) var saved: [SavedSnapshot] = []
    @Published private(set) var reads: [String: ReadRecord] = [:]
    @Published private(set) var items: [ResearchBrief] = []
    @Published private(set) var mode: FeedMode?
    @Published private(set) var server = "http://127.0.0.1:8787"
    @Published private(set) var warnings: [String] = []
    @Published private(set) var phase = FeedPhase.idle
    @Published private(set) var generatedAt: String?
    @Published private(set) var lastSuccessAt: Date?
    @Published private(set) var retained: RetainedFeed?
    @Published private(set) var persistenceWarning: String?
    @Published private(set) var onboardingComplete = false
    @Published private(set) var recentlyRemoved: SavedSnapshot?
    private(set) var todayAnchor: String?

    private var request: Task<Void, Never>?
    private var directoryRequest: Task<Void, Never>?
    private var requestID = UUID()
    private var directoryRequestID = UUID()
    private var pendingSave: Task<Void, Never>?
    private var persistenceBlocked = false
    private var cachePersistenceBlocked = false
    private var lastResponseNotes: ResponseNotes?
    private let files: ResearchFileStore
    private let loaders: ResearchLoaders
    private static let stateFile = "reading-state.json"
    private static let cacheFile = "feed-cache.json"

    init(files: ResearchFileStore = .standard, loaders: ResearchLoaders = .network) {
        self.files = files
        self.loaders = loaders
        switch files.load(ResearchLocalState.self, from: Self.stateFile) {
        case .missing: break
        case .loaded(let state): apply(state)
        case .unreadable(let preserved):
            if preserved != nil {
                persistenceWarning = "Your previous reading state couldn't be opened. A copy was kept on this device; new changes will be saved normally."
            } else {
                persistenceBlocked = true
                persistenceWarning = "Your previous reading state couldn't be opened. To protect it, changes in this session won't be saved."
            }
        }
        if mode == .live {
            switch files.load(ResearchFeedCache.self, from: Self.cacheFile) {
            case .loaded(let cache) where cache.server == server:
                items = cache.response.items.filter { symbols.contains($0.symbol) }
                // Cached notes are dated previous-response context, never current warnings.
                if Set(cache.symbols) == symbols, !cache.response.warnings.isEmpty {
                    lastResponseNotes = ResponseNotes(notes: cache.response.warnings, fetchedAt: cache.fetchedAt, requestedSymbols: symbols)
                }
                generatedAt = cache.response.generatedAt
                lastSuccessAt = cache.fetchedAt
                retained = RetainedFeed(fetchedAt: cache.fetchedAt, reason: .savedCopy)
                phase = .loaded
            case .unreadable(let preserved):
                cachePersistenceBlocked = preserved == nil
                if persistenceWarning == nil {
                    persistenceWarning = preserved != nil
                        ? "The previous downloaded feed couldn't be verified. A recovery copy was kept on this device. Refresh to load research again."
                        : "The previous downloaded feed couldn't be verified or moved aside. It will not be overwritten; downloaded feeds won't be saved until local reset succeeds."
                }
            default: break
            }
        }
    }

    private func apply(_ state: ResearchLocalState) {
        symbols = Set(state.symbols)
        saved = state.saved
        mode = state.mode
        server = state.server
        reads = state.reads
        onboardingComplete = state.onboardingComplete
        todayAnchor = state.todayAnchor
    }

    func bootstrap() {
        guard mode != nil else { return }
        refresh()
    }

    // MARK: Mode and connection

    func configure(address: String, mode newMode: FeedMode?) throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if newMode == .live { _ = try ResearchAPI(address: trimmed) }
        let changedDataset = newMode != mode || trimmed != server
        request?.cancel()
        requestID = UUID()
        server = trimmed
        mode = newMode
        onboardingComplete = true
        if changedDataset {
            // Never mix datasets across modes/servers.
            items = []; warnings = []; generatedAt = nil; retained = nil; lastSuccessAt = nil; lastResponseNotes = nil
            phase = .idle
            if !cachePersistenceBlocked { files.remove(Self.cacheFile) }
            if newMode == .demo { companies = ResearchCompany.initial; directoryState = .bundled }
        }
        saveState()
        refresh()
    }

    func exploreSamples() { try? configure(address: server, mode: .demo) }

    func exitSamples() {
        guard mode == .demo else { return }
        try? configure(address: server, mode: nil)
    }

    func completeOnboarding() {
        onboardingComplete = true
        saveState()
    }

    // MARK: User-controlled local reading data

    func exportLocalReadingData() throws -> Data {
        try ResearchFileStore.encoder.encode(ResearchReadingDataExport(exportedAt: .now, reading: currentReadingState))
    }

    /// Call only after explicit user confirmation. Old content is cleared from
    /// memory and every asynchronous writer is invalidated before deletion.
    /// If any file operation fails, saving remains blocked until reset succeeds.
    func resetLocalReadingData() throws {
        request?.cancel(); request = nil
        directoryRequest?.cancel(); directoryRequest = nil
        pendingSave?.cancel(); pendingSave = nil
        requestID = UUID()
        directoryRequestID = UUID()
        persistenceBlocked = true
        apply(ResearchFileStore.clearedReadingState)
        companies = ResearchCompany.initial
        directoryState = .bundled
        items = []; warnings = []; phase = .idle
        generatedAt = nil; lastSuccessAt = nil; retained = nil; lastResponseNotes = nil
        recentlyRemoved = nil
        do {
            try files.resetLocalReadingData()
            persistenceBlocked = false
            cachePersistenceBlocked = false
            persistenceWarning = nil
        } catch {
            persistenceWarning = "Reset is incomplete. Old reading data will not be saved again in this session. Try resetting again to finish removing app-owned files."
            throw error
        }
    }

    // MARK: Following

    func isFollowing(_ symbol: String) -> Bool { symbols.contains(symbol) }

    func toggleCompany(_ company: ResearchCompany) {
        if symbols.contains(company.symbol) { symbols.remove(company.symbol) } else { symbols.insert(company.symbol) }
        saveState()
        if mode != nil { refresh() }
    }

    var followedCompanies: [ResearchCompany] {
        let known = companies.filter { symbols.contains($0.symbol) }
        let unknown = symbols.subtracting(known.map(\.symbol)).sorted().map { ResearchCompany(symbol: $0, name: $0, cik: "") }
        return known + unknown
    }

    func company(_ symbol: String) -> ResearchCompany? {
        companies.first { $0.symbol == symbol } ?? ResearchCompany.initial.first { $0.symbol == symbol }
    }

    // MARK: Saved snapshots

    func isSaved(_ id: String) -> Bool { saved.contains { $0.id == id } }
    func savedSnapshot(_ id: String) -> SavedSnapshot? { saved.first { $0.id == id } }

    func toggleSaved(_ brief: ResearchBrief) {
        if let existing = savedSnapshot(brief.id) { remove(existing) }
        else {
            saved.insert(SavedSnapshot(brief: brief, savedAt: .now), at: 0)
            recentlyRemoved = nil
            saveState()
        }
    }

    func remove(_ snapshot: SavedSnapshot) {
        saved.removeAll { $0.id == snapshot.id }
        recentlyRemoved = snapshot
        saveState()
    }

    func undoRemove() {
        guard let snapshot = recentlyRemoved, !isSaved(snapshot.id) else { recentlyRemoved = nil; return }
        saved.insert(snapshot, at: 0)
        saved.sort { ($0.savedAt ?? .distantPast) > ($1.savedAt ?? .distantPast) }
        recentlyRemoved = nil
        saveState()
    }

    func dismissUndo() { recentlyRemoved = nil }

    // MARK: Brief resolution

    /// Current feed version first, then the saved snapshot. Independent of Today's filters.
    func currentBrief(_ id: String) -> ResearchBrief? { items.first { $0.id == id } }

    func briefsFor(symbol: String) -> [ResearchBrief] {
        var seen = Set<String>()
        return (items + saved.map(\.brief)).filter { $0.symbol == symbol && seen.insert($0.id).inserted }
            .sorted { (ResearchDate.parse($0.publishedAt) ?? .distantPast) > (ResearchDate.parse($1.publishedAt) ?? .distantPast) }
    }

    // MARK: Read state

    func isRead(_ id: String) -> Bool { reads[id] != nil }
    func anchor(for id: String) -> String? { reads[id]?.anchor }

    func markOpened(_ id: String) {
        var record = reads[id] ?? ReadRecord(firstOpenedAt: .now, lastOpenedAt: .now)
        record.lastOpenedAt = .now
        reads[id] = record
        scheduleSave()
    }

    func setAnchor(_ anchor: String?, for id: String) {
        guard var record = reads[id], record.anchor != anchor else { return }
        record.anchor = anchor
        reads[id] = record
        scheduleSave()
    }

    func markEvidenceViewed(_ evidenceID: String, in briefID: String) {
        guard var record = reads[briefID], !record.viewedEvidence.contains(evidenceID) else { return }
        record.viewedEvidence.append(evidenceID)
        reads[briefID] = record
        scheduleSave()
    }

    func viewedEvidence(_ briefID: String) -> Set<String> { Set(reads[briefID]?.viewedEvidence ?? []) }

    func setTodayAnchor(_ anchor: String?) {
        guard todayAnchor != anchor else { return }
        todayAnchor = anchor
        scheduleSave()
    }

    // MARK: Feed

    /// Exact follow-set matching is deliberate: free-text server notes cannot safely be
    /// attributed to a subset of the original requested companies. A later success replaces
    /// this snapshot, including clearing it when that response has no notes.
    var previousResponseNotes: ResponseNotes? {
        guard mode == .live, !symbols.isEmpty, let notes = lastResponseNotes, notes.requestedSymbols == symbols else { return nil }
        if case .failed = phase { return notes }
        return retained?.reason == .savedCopy ? notes : nil
    }

    func refresh() {
        request?.cancel()
        let currentID = UUID()
        requestID = currentID
        guard let mode else { phase = .idle; return }
        guard !symbols.isEmpty else {
            items = []; warnings = []; generatedAt = nil; retained = nil; lastResponseNotes = nil
            phase = .loaded
            return
        }
        if mode == .demo {
            items = ResearchSamples.feed(symbols: symbols)
            warnings = []
            generatedAt = nil
            retained = nil
            lastResponseNotes = nil
            phase = .loaded
            return
        }
        let requestedSymbols = Array(symbols)
        let address = server
        if lastResponseNotes?.requestedSymbols != symbols { lastResponseNotes = nil }
        warnings = []
        // Keep only earlier connected items for still-followed companies; they are labeled
        // as retained if this refresh fails, and replaced on success.
        items = items.filter { symbols.contains($0.symbol) && !$0.isDemo }
        phase = .loading
        loadDirectory()
        let loadFeed = loaders.feed
        request = Task { [weak self] in
            do {
                let response = try await loadFeed(address, requestedSymbols)
                try Task.checkCancellation()
                try ResearchFeedValidator.validate(response, requestedMode: .live, requestedSymbols: Set(requestedSymbols))
                guard let self, self.requestID == currentID else { return }
                let fetchedAt = Date.now
                self.lastResponseNotes = response.warnings.isEmpty ? nil
                    : ResponseNotes(notes: response.warnings, fetchedAt: fetchedAt, requestedSymbols: Set(requestedSymbols))
                self.items = response.items
                self.warnings = response.warnings
                self.generatedAt = response.generatedAt
                self.lastSuccessAt = fetchedAt
                self.retained = nil
                self.phase = .loaded
                if !self.cachePersistenceBlocked {
                    try? self.files.save(ResearchFeedCache(server: address, symbols: requestedSymbols.sorted(), response: response, fetchedAt: fetchedAt), to: Self.cacheFile)
                }
            } catch is CancellationError {
                guard let self, self.requestID == currentID else { return }
                self.phase = self.items.isEmpty ? .idle : .loaded
            } catch {
                guard let self, self.requestID == currentID else { return }
                self.warnings = []
                self.phase = .failed(error.localizedDescription)
                if !self.items.isEmpty {
                    self.retained = RetainedFeed(fetchedAt: self.lastSuccessAt ?? self.retained?.fetchedAt ?? .now, reason: .refreshFailed)
                }
            }
        }
    }

    /// For pull-to-refresh: resolves when this refresh (or a newer one) finishes.
    func refreshAndWait() async {
        refresh()
        await request?.value
    }

    var isLoading: Bool { phase == .loading }

    func loadDirectory() {
        guard mode == .live else { return }
        directoryRequest?.cancel()
        let currentID = UUID()
        directoryRequestID = currentID
        let address = server
        directoryState = .loading
        let loadCompanies = loaders.companies
        directoryRequest = Task { [weak self] in
            do {
                let available = try await loadCompanies(address)
                try Task.checkCancellation()
                try ResearchCompanyValidator.validate(available)
                guard let self, self.directoryRequestID == currentID, self.server == address, self.mode == .live else { return }
                if !available.isEmpty { self.companies = available }
                self.directoryState = .loaded(.now)
            } catch is CancellationError {
            } catch {
                guard let self, self.directoryRequestID == currentID, self.server == address, self.mode == .live else { return }
                self.directoryState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Persistence

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveState()
        }
    }

    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        saveState()
    }

    private var currentReadingState: ResearchLocalState {
        var state = ResearchLocalState()
        state.symbols = symbols.sorted()
        state.saved = saved
        state.mode = mode
        state.server = server
        state.reads = reads
        state.onboardingComplete = onboardingComplete
        state.todayAnchor = todayAnchor
        return state
    }

    private func saveState() {
        guard !persistenceBlocked else { return }
        do {
            try files.save(currentReadingState, to: Self.stateFile)
            if persistenceWarning?.hasPrefix("Changes are available") == true { persistenceWarning = nil }
        } catch {
            persistenceWarning = "Changes are available in this session, but could not be saved on this device."
        }
    }
}

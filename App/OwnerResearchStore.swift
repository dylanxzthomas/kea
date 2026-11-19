import Foundation
import Combine

struct OwnerResearchLoaders {
    var companies: () async throws -> [ResearchCompany]
    var drafts: (String) async throws -> OwnerDraftListResponse
    var draft: (String, String) async throws -> OwnerDraft

    init(client: OwnerResearchAPIClient) {
        companies = { try await client.companies() }
        drafts = { try await client.drafts(symbol: $0) }
        draft = { try await client.draft(symbol: $0, versionID: $1) }
    }

    init(companies: @escaping () async throws -> [ResearchCompany],
         drafts: @escaping (String) async throws -> OwnerDraftListResponse,
         draft: @escaping (String, String) async throws -> OwnerDraft) {
        self.companies = companies; self.drafts = drafts; self.draft = draft
    }
}

/// Independent owner workspace. Connecting, opening and refreshing only read
/// retained drafts; this store has no generation or publication capability.
@MainActor
final class OwnerResearchStore: ObservableObject {
    enum Connection: Equatable { case disconnected, connecting, connected, failed(String) }
    enum DetailPhase: Equatable { case idle, loading, loaded, failed(String) }

    static let prioritySymbols = ["NVDA", "ANT", "AAPL", "TSM", "GOOG"]
    @Published private(set) var connection = Connection.disconnected
    @Published private(set) var server = "http://127.0.0.1:8788"
    @Published private(set) var companies = ResearchCompany.initial
    @Published private(set) var listings: [String: OwnerDraftListResponse] = [:]
    @Published private(set) var loadingSymbols: Set<String> = []
    @Published private(set) var listErrors: [String: String] = [:]
    @Published private(set) var selectedDraft: OwnerDraft?
    @Published private(set) var detailPhase = DetailPhase.idle
    @Published private(set) var requestedDraftID: String?
    @Published private(set) var saved: [OwnerSavedSnapshot] = []
    @Published private(set) var persistenceWarning: String?
    /// Presentation can bind a pinned unsaved draft to the exact connection
    /// session, including reconnects to the same address with another token.
    @Published private(set) var sessionID = UUID()
    @Published private(set) var readAccessRevision = 0

    private let files: ResearchFileStore
    private let factory: (String, String) throws -> OwnerResearchLoaders
    private let now: () -> Date
    private var loaders: OwnerResearchLoaders?
    private var directoryTask: Task<Void, Never>?
    private var listTasks: [String: Task<Void, Never>] = [:]
    private var listIDs: [String: UUID] = [:]
    private var detailTask: Task<Void, Never>?
    private var accessTask: Task<Void, Never>?
    private var detailID = UUID()
    private var savingBlocked = false
    private static let stateFile = "owner-saved.json"

    init(files: ResearchFileStore = .privateOwner, now: @escaping () -> Date = Date.init,
         factory: @escaping (String, String) throws -> OwnerResearchLoaders = {
             OwnerResearchLoaders(client: try OwnerResearchAPIClient(address: $0, sessionToken: $1))
         }) {
        self.files = files; self.factory = factory; self.now = now
        switch files.load(OwnerLocalState.self, from: Self.stateFile) {
        case .missing: break
        case .loaded(let state): saved = state.saved
        case .unreadable(let preserved):
            savingBlocked = preserved == nil
            persistenceWarning = preserved == nil
                ? "Private saved research could not be opened or moved aside. It will not be overwritten."
                : "Private saved research could not be verified. A recovery copy was kept on this device."
        }
        refreshAccess()
    }

    var isConnected: Bool { connection == .connected }
    var priorityCompanies: [ResearchCompany] {
        Self.prioritySymbols.compactMap { symbol in companies.first { $0.symbol == symbol } }
    }

    /// Token is retained only by the memory-only client, never by local state.
    func connect(address: String, sessionToken: String) throws {
        let proposed = try factory(address, sessionToken)
        disconnect()
        server = address
        loaders = proposed
        connection = .connecting
        let currentSession = sessionID
        directoryTask = Task { [weak self] in
            do {
                let values = try await proposed.companies()
                try ResearchCompanyValidator.validate(values)
                guard let self, !Task.isCancelled, self.sessionID == currentSession else { return }
                self.companies = values
                self.connection = .connected
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession else { return }
                self.connection = .failed(Self.message(error))
            }
        }
    }

    /// Import a user-selected local session file without displaying, saving or
    /// exporting its token. This is never a provider API credential format.
    func connect(bootstrapData: Data) throws {
        guard !bootstrapData.isEmpty, bootstrapData.count <= 4_096,
              let value = try? JSONSerialization.jsonObject(with: bootstrapData) as? [String: Any],
              Set(value.keys) == ["schema", "address", "session_token"],
              value["schema"] as? String == "private-owner-session-v1",
              let address = value["address"] as? String,
              let token = value["session_token"] as? String else {
            throw OwnerResearchError.invalidConnection
        }
        try connect(address: address, sessionToken: token)
    }

    func disconnect() {
        sessionID = UUID()
        directoryTask?.cancel(); directoryTask = nil
        listTasks.values.forEach { $0.cancel() }; listTasks = [:]; listIDs = [:]
        detailTask?.cancel(); detailTask = nil; detailID = UUID()
        loaders = nil
        listings = [:]; listErrors = [:]; loadingSymbols = []
        selectedDraft = nil; requestedDraftID = nil; detailPhase = .idle
        companies = ResearchCompany.initial
        connection = .disconnected
        refreshAccess()
    }

    func loadDrafts(symbol: String) {
        guard isConnected, let loaders, companies.contains(where: { $0.symbol == symbol }) else { return }
        listTasks[symbol]?.cancel()
        let identifier = UUID(), currentSession = sessionID
        listIDs[symbol] = identifier
        loadingSymbols.insert(symbol); listErrors[symbol] = nil
        listTasks[symbol] = Task { [weak self] in
            do {
                let response = try await loaders.drafts(symbol)
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.listIDs[symbol] == identifier else { return }
                try OwnerResearchValidator.validate(response, expectedSymbol: symbol, now: self.now())
                self.listings[symbol] = response
                self.loadingSymbols.remove(symbol); self.listTasks[symbol] = nil
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.listIDs[symbol] == identifier else { return }
                // An existing response keeps its original inspection clock.
                self.listErrors[symbol] = Self.message(error)
                self.loadingSymbols.remove(symbol); self.listTasks[symbol] = nil
            }
        }
    }

    func loadDraft(symbol: String, versionID: String) {
        guard isConnected, let loaders else { return }
        detailTask?.cancel()
        let identifier = UUID(), currentSession = sessionID
        detailID = identifier; requestedDraftID = versionID
        selectedDraft = nil; detailPhase = .loading
        detailTask = Task { [weak self] in
            do {
                let response = try await loaders.draft(symbol, versionID)
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.detailID == identifier else { return }
                try OwnerResearchValidator.validate(response, expectedSymbol: symbol, expectedVersionID: versionID, now: self.now())
                self.selectedDraft = response; self.detailPhase = .loaded
                self.refreshAccess()
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.detailID == identifier else { return }
                self.detailPhase = .failed(Self.message(error))
            }
        }
    }

    func isSaved(_ versionID: String) -> Bool { saved.contains { $0.id == versionID } }
    func savedSnapshot(_ versionID: String) -> OwnerSavedSnapshot? { saved.first { $0.id == versionID } }
    func availableSavedDraft(_ versionID: String) -> OwnerDraft? {
        availableDraft(savedSnapshot(versionID)?.draft)
    }

    /// Use for every loaded, pinned, hero and evidence view as well as saves.
    func availableDraft(_ candidate: OwnerDraft?) -> OwnerDraft? {
        guard let draft = candidate,
              (try? OwnerResearchValidator.validate(draft, now: now())) != nil else { return nil }
        return draft
    }

    /// A single local expiry wake-up; no source fetch, model call or monitoring.
    /// Call again on foreground to handle a suspended app or a changed clock.
    func refreshAccess() {
        accessTask?.cancel(); accessTask = nil
        readAccessRevision &+= 1
        let current = now()
        let candidates = saved.map(\.draft) + (selectedDraft.map { [$0] } ?? [])
        let deadlines = candidates.flatMap(\.sources).compactMap { source -> Date? in
            guard let raw = source.permissions.expiresAt else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        }.filter { $0 > current }
        guard let deadline = deadlines.min() else { return }
        // Bound conversion for very distant valid dates. A long-lived session
        // checks at most daily until the exact deadline is within reach.
        let delay = max(0.001, min(deadline.timeIntervalSince(current), 86_400))
        accessTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshAccess()
        }
    }

    func save(_ draft: OwnerDraft) throws {
        try OwnerResearchValidator.validate(draft, now: now())
        guard !isSaved(draft.versionId) else { return }
        guard saved.count < 20 else { throw OwnerLocalError.savedLimit }
        try persist([OwnerSavedSnapshot(draft: draft, savedAt: now(), anchor: nil)] + saved)
    }

    func removeSaved(_ versionID: String) throws {
        try persist(saved.filter { $0.id != versionID })
    }

    func setAnchor(_ anchor: String?, for versionID: String) throws {
        guard anchor.map({ $0.utf8.count <= 300 }) ?? true,
              let index = saved.firstIndex(where: { $0.id == versionID }) else { return }
        var updated = saved
        updated[index].anchor = anchor
        try persist(updated)
    }

    private func persist(_ snapshots: [OwnerSavedSnapshot]) throws {
        guard !savingBlocked else { throw OwnerLocalError.preservedFile }
        do {
            try files.save(OwnerLocalState(saved: snapshots), to: Self.stateFile)
            saved = snapshots
            persistenceWarning = nil
            refreshAccess()
        } catch {
            persistenceWarning = "Private saved research could not be updated. The previous saved state was kept."
            throw OwnerLocalError.writeFailed
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? OwnerResearchError)?.errorDescription ?? "Private research could not be loaded. Retry or open the company's original sources."
    }
}

enum OwnerLocalError: LocalizedError {
    case savedLimit, preservedFile, writeFailed
    var errorDescription: String? {
        switch self {
        case .savedLimit: "This private workspace keeps up to 20 saved drafts. Remove one before saving another."
        case .preservedFile: "The original private saved file is protected because it could not be opened or moved aside."
        case .writeFailed: "Private research was not saved. The previous saved state was kept."
        }
    }
}

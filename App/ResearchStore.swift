import Foundation
import Combine

private struct ResearchLocalState: Codable {
    var symbols = ["NVDA", "MSFT"]
    var saved: [ResearchBrief] = []
    var mode: FeedMode?
    var server = "http://127.0.0.1:8787"
}

@MainActor
final class ResearchStore: ObservableObject {
    @Published private(set) var companies = ResearchCompany.initial
    @Published private(set) var symbols: Set<String> = ["NVDA", "MSFT"]
    @Published private(set) var saved: [ResearchBrief] = []
    @Published private(set) var items: [ResearchBrief] = []
    @Published private(set) var mode: FeedMode?
    @Published private(set) var server = "http://127.0.0.1:8787"
    @Published private(set) var warnings: [String] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var persistenceWarning: String?
    @Published private(set) var isLoading = false
    @Published private(set) var generatedAt: String?

    private var request: Task<Void, Never>?
    private var requestID = UUID()
    private let fileURL: URL

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Research", isDirectory: true)
        fileURL = directory.appendingPathComponent("reading-state.json")
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let state = try JSONDecoder().decode(ResearchLocalState.self, from: Data(contentsOf: fileURL))
                symbols = Set(state.symbols)
                saved = state.saved
                mode = state.mode
                server = state.server
            }
        } catch {
            persistenceWarning = "Your previous reading list could not be opened. New changes will be saved on this device."
        }
    }

    func bootstrap() { if mode != nil { refresh() } }

    func configure(address: String, mode newMode: FeedMode) throws {
        if newMode == .live { _ = try ResearchAPI(address: address) }
        request?.cancel()
        requestID = UUID()
        server = address.trimmingCharacters(in: .whitespacesAndNewlines)
        mode = newMode
        items = []
        generatedAt = nil
        errorMessage = nil
        warnings = []
        saveState()
        refresh()
    }

    func exploreSamples() {
        try? configure(address: server, mode: .demo)
    }

    func toggleCompany(_ company: ResearchCompany) {
        if symbols.contains(company.symbol) { symbols.remove(company.symbol) }
        else { symbols.insert(company.symbol) }
        saveState()
        if mode != nil { refresh() }
    }

    func isSaved(_ brief: ResearchBrief) -> Bool { saved.contains { $0.id == brief.id } }

    func toggleSaved(_ brief: ResearchBrief) {
        if isSaved(brief) { saved.removeAll { $0.id == brief.id } }
        else { saved.insert(brief, at: 0) }
        saveState()
    }

    func refresh() {
        request?.cancel()
        let currentID = UUID()
        requestID = currentID
        errorMessage = nil
        guard let mode else { return }
        guard !symbols.isEmpty else {
            items = []; warnings = []; generatedAt = nil; isLoading = false
            return
        }
        if mode == .demo {
            items = ResearchSamples.feed(symbols: symbols)
            warnings = ["Sample mode uses fictional scenarios. No live company information or prices are shown."]
            generatedAt = nil
            isLoading = false
            return
        }
        let requestedSymbols = Array(symbols)
        let address = server
        isLoading = true
        // Clear old results so failure cannot pass stale or sample content off as a fresh feed.
        items = []; warnings = []; generatedAt = nil
        request = Task { [weak self] in
            guard let self else { return }
            do {
                let api = try ResearchAPI(address: address)
                let response = try await api.feed(symbols: requestedSymbols, mode: .live)
                try Task.checkCancellation()
                guard self.requestID == currentID else { return }
                self.items = response.items
                self.warnings = response.warnings
                self.generatedAt = response.generatedAt
                self.isLoading = false
                // Discovery is optional; a successful feed remains useful if discovery fails.
                if let available = try? await api.companies(), self.requestID == currentID, !available.isEmpty {
                    self.companies = available
                }
            } catch is CancellationError {
                if self.requestID == currentID { self.isLoading = false }
            } catch {
                guard self.requestID == currentID else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func saveState() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let state = ResearchLocalState(symbols: symbols.sorted(), saved: saved, mode: mode, server: server)
            try JSONEncoder().encode(state).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            persistenceWarning = nil
        } catch {
            persistenceWarning = "Changes are available in this session, but could not be saved on this device."
        }
    }
}

import Foundation

@MainActor private final class RefreshReader {
    var pending: [(String, CheckedContinuation<OwnerDraftListResponse, Error>)] = []
    var cancelledReads: [Bool] = []
    let companies: [ResearchCompany]
    init(_ companies: [ResearchCompany]) { self.companies = companies }
    var loaders: OwnerResearchLoaders {
        OwnerResearchLoaders(companies: {self.companies}, drafts: { symbol in
            defer { self.cancelledReads.append(Task.isCancelled) }
            return try await withCheckedThrowingContinuation {self.pending.append((symbol, $0))}
        }, draft: {_,_ in throw OwnerResearchError.invalidResponse})
    }
}

@main struct OwnerRefreshCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let listing = try ResearchJSON.decoder.decode(OwnerDraftListResponse.self, from: Data(contentsOf: input.appendingPathComponent("drafts.json")))
        let catalog = try ResearchJSON.decoder.decode(OwnerCompaniesResponse.self, from: Data(contentsOf: input.appendingPathComponent("companies.json")))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-refresh-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at: root)}
        let reader = RefreshReader(catalog.companies.map(\.researchCompany))
        let owner = OwnerResearchStore(files: ResearchFileStore(directory: root), factory: {_,_ in reader.loaders})
        var checks = 0
        func check(_ value: Bool, _ label: String) {precondition(value, label); checks += 1}
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<1600 {if condition() {return}; try await Task.sleep(for: .milliseconds(5))}
            preconditionFailure("Refresh transition exceeded eight seconds")
        }
        func response(_ symbol: String) throws -> OwnerDraftListResponse {
            var value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(listing)) as! [String: Any]
            value["symbol"] = symbol
            return try JSONDecoder().decode(OwnerDraftListResponse.self, from: JSONSerialization.data(withJSONObject: value))
        }
        func connect() async throws {
            try owner.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "c", count: 64))
            try await waitFor {owner.isConnected}
        }
        try await connect()
        // Reproduce the old UI closure: returning from loadDrafts is not a
        // completion signal and cannot drive a pull-to-refresh spinner.
        var oldReturned = false
        await Task {owner.loadDrafts(symbol: "NVDA"); oldReturned = true}.value
        try await waitFor {reader.pending.count == 1}
        check(oldReturned && owner.loadingSymbols == ["NVDA"], "Fire-and-forget refresh returned while read remains pending")

        var firstDone = false, secondDone = false
        let first = Task {await owner.refreshDrafts(symbols: ["NVDA", "AAPL", "NVDA", "UNKNOWN"]); firstDone = true}
        try await waitFor {reader.pending.count == 2}
        let second = Task {await owner.refreshDrafts(symbols: ["NVDA"]); secondDone = true}
        try await Task.sleep(for: .milliseconds(15))
        check(reader.pending.map(\.0) == ["NVDA", "AAPL"], "Refresh joins active list, deduplicates and ignores unknown symbols")
        check(!firstDone && !secondDone, "Both refresh callers wait for actual response")
        reader.pending[1].1.resume(returning: try response("AAPL"))
        try await waitFor {owner.listings["AAPL"] != nil}
        check(!firstDone && !secondDone && owner.loadingSymbols == ["NVDA"], "One completed symbol cannot finish a multi-list refresh")
        reader.pending[0].1.resume(returning: listing)
        await first.value; await second.value
        check(firstDone && secondDone && owner.loadingSymbols.isEmpty && reader.pending.count == 2, "Shared completion finishes both callers without duplicate reads")
        check(reader.cancelledReads.allSatisfy {!$0}, "Coalesced reads are never canceled")

        var failureDone = false
        let failure = Task {await owner.refreshDrafts(symbols: ["NVDA"]); failureDone = true}
        try await waitFor {reader.pending.count == 3}
        reader.pending[2].1.resume(throwing: OwnerResearchError.offline)
        await failure.value
        check(failureDone && owner.listErrors["NVDA"] != nil && owner.loadingSymbols.isEmpty, "Failed read completes spinner and exposes list error")
        check(owner.listings["NVDA"] == listing, "Refresh failure preserves prior list, items and inspection clock")

        var cancelledDone = false, sharedDone = false
        let cancelled = Task {await owner.refreshDrafts(symbols: ["NVDA"]); cancelledDone = true}
        try await waitFor {reader.pending.count == 4}
        let shared = Task {await owner.refreshDrafts(symbols: ["NVDA"]); sharedDone = true}
        try await Task.sleep(for: .milliseconds(15))
        cancelled.cancel()
        try await waitFor {cancelledDone}
        check(!sharedDone && owner.loadingSymbols == ["NVDA"] && reader.pending.count == 4, "Canceled waiter detaches promptly without canceling shared read")
        reader.pending[3].1.resume(returning: listing)
        await shared.value
        check(sharedDone && reader.cancelledReads.last == false, "Remaining waiter receives uncanceled shared completion")

        // Deliberate legacy loadDrafts supersession is preserved. A waiter for
        // the canceled old operation completes, rather than hanging on a loader
        // that ignores cancellation or silently waiting for an unrelated read.
        var supersededDone = false
        let superseded = Task {await owner.refreshDrafts(symbols: ["NVDA"]); supersededDone = true}
        try await waitFor {reader.pending.count == 5}
        owner.loadDrafts(symbol: "NVDA")
        try await waitFor {reader.pending.count == 6 && supersededDone}
        check(owner.loadingSymbols == ["NVDA"], "Legacy explicit supersession releases old waiter but keeps replacement loading")
        reader.pending[4].1.resume(throwing: OwnerResearchError.offline)
        try await Task.sleep(for: .milliseconds(15))
        check(owner.listErrors["NVDA"] == nil && owner.loadingSymbols == ["NVDA"], "Late superseded failure cannot finish or corrupt replacement")
        reader.pending[5].1.resume(returning: listing)
        try await waitFor {owner.loadingSymbols.isEmpty}
        await superseded.value

        var staleDone = false
        let stale = Task {await owner.refreshDrafts(symbols: ["NVDA", "AAPL"]); staleDone = true}
        try await waitFor {reader.pending.count == 8}
        owner.disconnect()
        try await waitFor {staleDone}
        check(owner.listings.isEmpty && owner.loadingSymbols.isEmpty, "Disconnect releases refresh before ignored-cancellation loaders finish")
        try await connect()
        var freshDone = false
        let fresh = Task {await owner.refreshDrafts(symbols: ["NVDA"]); freshDone = true}
        try await waitFor {reader.pending.count == 9}
        reader.pending[6].1.resume(returning: listing); reader.pending[7].1.resume(throwing: OwnerResearchError.offline)
        try await Task.sleep(for: .milliseconds(15))
        check(!freshDone && owner.listings.isEmpty && owner.listErrors.isEmpty && owner.loadingSymbols == ["NVDA"], "Late old-session success/error cannot complete new-session refresh")
        reader.pending[8].1.resume(returning: listing)
        await fresh.value; await stale.value
        check(freshDone && owner.listings["NVDA"] == listing, "New session completes only its own operation")

        let noCalls = reader.pending.count
        await owner.refreshDrafts(symbols: ["UNKNOWN", "nvda", "", " "])
        await owner.refreshDrafts(symbols: [])
        check(reader.pending.count == noCalls, "Empty/unknown lists start no reads")
        let preCancelled = Task {withUnsafeCurrentTask {$0?.cancel()}; await owner.refreshDrafts(symbols: ["AAPL"])}
        await preCancelled.value
        check(reader.pending.count == noCalls, "Already-canceled refresh starts no read")
        owner.disconnect()
        await owner.refreshDrafts(symbols: ["NVDA"])
        check(reader.pending.count == noCalls, "Disconnected refresh starts no read")

        // Bound waiting UI callers independently of shared per-symbol reads.
        try await connect()
        var finished = Set<Int>(), waiters: [Task<Void, Never>] = []
        for index in 0..<32 {
            waiters.append(Task {await owner.refreshDrafts(symbols: ["NVDA"]); finished.insert(index)})
            try await Task.sleep(for: .milliseconds(2))
        }
        try await waitFor {reader.pending.count == noCalls + 1}
        check(finished.isEmpty, "Thirty-two legitimate waiters stay attached to one pending read")
        var excessDone = false
        let excess = Task {await owner.refreshDrafts(symbols: ["AAPL"]); excessDone = true}
        try await waitFor {excessDone}
        check(reader.pending.count == noCalls + 1 && !owner.loadingSymbols.contains("AAPL"), "Excess waiter returns without new requests or registry growth")
        waiters[0].cancel()
        try await waitFor {finished.contains(0)}
        var replacementDone = false
        let replacement = Task {await owner.refreshDrafts(symbols: ["NVDA"]); replacementDone = true}
        try await Task.sleep(for: .milliseconds(15))
        check(!replacementDone && reader.pending.count == noCalls + 1, "Cancellation frees a slot without restarting the shared read")
        reader.pending[noCalls].1.resume(returning: listing)
        for waiter in waiters {await waiter.value}
        await replacement.value; await excess.value
        check(finished.count == 32 && replacementDone, "All bounded waiters complete exactly once")
        owner.disconnect()
        print("PASS: \(checks) awaited owner refresh/coalescing/cancellation/session checks; no network.")
    }
}

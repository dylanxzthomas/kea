import Foundation

// Company-page private entry: the pure choice for each path, and the exact-version read's
// session binding against the backend's authored fictional draft fixture. No network or model.
@main struct CompanyBriefEntryCheck {
    @MainActor static func main() async throws {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        typealias C = OwnerCompanyBriefChoice
        let now = ISO8601DateFormatter().date(from: "2026-11-22T18:00:00Z")!
        let latest = C.Latest(versionID: "research:new", generatedAt: "2026-11-22T12:00:00Z", redacted: false, title: nil, savedHere: false, readFailed: false)
        let saved = C.Saved(versionID: "research:old", title: "Older saved brief", savedAt: now.addingTimeInterval(-86_400 * 3))

        // Loading: the exact version opens immediately; no title is invented.
        let loading = C.resolve(connected: true, coverage: .listed, latest: latest, saved: saved, now: now)
        check(loading.target == .version("research:new", preferSaved: false) && loading.title == nil, "loading: exact latest version, no title yet")
        check(loading.status.hasPrefix("Open latest brief"), "loading: immediate action stated")
        // Loaded: the verified title.
        let loaded = C.resolve(connected: true, coverage: .listed,
                               latest: .init(versionID: "research:new", generatedAt: latest.generatedAt, redacted: false, title: "Verified title", savedHere: false, readFailed: false),
                               saved: saved, now: now)
        check(loaded.title == "Verified title" && loaded.target == .version("research:new", preferSaved: false), "loaded: exact title and version")
        // Saved copy of the latest itself opens the saved copy.
        let savedLatest = C.resolve(connected: true, coverage: .listed,
                                    latest: .init(versionID: "research:new", generatedAt: latest.generatedAt, redacted: false, title: "Saved latest", savedHere: true, readFailed: false),
                                    saved: nil, now: now)
        check(savedLatest.target == .version("research:new", preferSaved: true), "latest saved here: opens the saved copy")
        // Missing: read failed or access redacted → previous saved research, else sources.
        let failed = C.Latest(versionID: "research:new", generatedAt: latest.generatedAt, redacted: false, title: nil, savedHere: false, readFailed: true)
        check(C.resolve(connected: true, coverage: .listed, latest: failed, saved: saved, now: now).target == .version("research:old", preferSaved: true), "unreadable latest: previous saved version")
        let redacted = C.Latest(versionID: "research:new", generatedAt: latest.generatedAt, redacted: true, title: nil, savedHere: false, readFailed: false)
        let sources = C.resolve(connected: true, coverage: .listed, latest: redacted, saved: nil, now: now)
        check(sources.target == .company && sources.title == nil && sources.status.contains("sources"), "redacted latest, nothing saved: company sources")
        check(C.resolve(connected: true, coverage: .empty, latest: nil, saved: nil, now: now).status.hasPrefix("No brief yet"), "no brief: sources")
        check(C.resolve(connected: true, coverage: .checking, latest: nil, saved: nil, now: now).status.hasPrefix("Checking"), "list still loading")
        check(C.resolve(connected: true, coverage: .failed, latest: nil, saved: nil, now: now).target == .company, "list failed: company sources")
        // Disconnected: latest data never shown; a permitted saved version still is.
        check(C.resolve(connected: false, coverage: .notConnected, latest: latest, saved: saved, now: now).target == .version("research:old", preferSaved: true), "disconnected: only the saved version")
        let none = C.resolve(connected: false, coverage: .notConnected, latest: nil, saved: nil, now: now)
        check(none.title == nil && none.status == "Open private desk to connect", "disconnected, nothing saved: connect")

        // Brief history rows: a listing title is not an input, so it can never be shown.
        let untitled = C.historyRow(redacted: false, savedTitle: nil, detailTitle: nil)
        check(untitled.title == C.untitledHistoryRow && untitled.readable && !untitled.saved, "listed, nothing readable held: neutral row that still opens its exact version")
        check(C.untitledHistoryRow == "Private brief", "the neutral row carries no brief text")
        let detailed = C.historyRow(redacted: false, savedTitle: nil, detailTitle: "Exact detail title")
        check(detailed.title == "Exact detail title" && detailed.readable && !detailed.saved, "a still-readable exact detail names the row")
        let savedRow = C.historyRow(redacted: false, savedTitle: "Exact saved title", detailTitle: "Exact detail title")
        check(savedRow.title == "Exact saved title" && savedRow.saved && savedRow.readable, "an exact readable save names the row and opens the saved copy")
        let redactedRow = C.historyRow(redacted: true, savedTitle: nil, detailTitle: "Exact detail title")
        check(redactedRow.title == "Brief unavailable" && !redactedRow.readable && !redactedRow.saved, "a redacted entry is never named or opened from the listing")
        let redactedSaved = C.historyRow(redacted: true, savedTitle: "Exact saved title", detailTitle: nil)
        check(redactedSaved.title == "Exact saved title" && redactedSaved.saved && redactedSaved.readable, "a still-readable exact save stays readable when the listing redacts")

        // Which rows may be read for a title: bounded, listing order, never redacted or already named by a save.
        func candidate(_ id: String, redacted: Bool = false, saved: Bool = false) -> C.HistoryCandidate { .init(versionID: id, redacted: redacted, namedBySave: saved) }
        let listed = [candidate("v6"), candidate("v5", redacted: true), candidate("v4", saved: true), candidate("v3"), candidate("v2"), candidate("v1"), candidate("v0")]
        check(C.historyPrefetch(listed, excluding: ["v6"]) == ["v3", "v2", "v1"], "prefetch skips the entry's version, redacted and saved rows, and stops at the limit")
        check(C.historyPrefetchLimit == 3 && C.historyPrefetch(listed, excluding: []).count == 3, "prefetch is bounded")
        check(C.historyPrefetch([candidate("v5", redacted: true)], excluding: []).isEmpty, "a redacted entry is never requested")
        check(C.historyPrefetch([], excluding: []).isEmpty, "nothing listed: nothing requested")

        // Session binding of the exact-version read.
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
        let wire = try Data(contentsOf: fixtures.appendingPathComponent("draft.json"))
        let draft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: wire)
        var delay: Duration = .zero
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = OwnerResearchStore(files: ResearchFileStore(directory: directory), factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in try await Task.sleep(for: delay); return try ResearchJSON.decoder.decode(OwnerDraft.self, from: wire) })
        })
        func connect() async throws {
            try owner.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64))
            for _ in 0..<200 where !owner.isConnected { try await Task.sleep(for: .milliseconds(5)) }
            precondition(owner.isConnected)
        }
        try await connect()
        let read = try await owner.readDraftForDesk(symbol: draft.company.symbol, versionID: draft.versionId)
        check(read.versionId == draft.versionId && read.draft.title == draft.draft.title, "exact version read and validated")
        delay = .milliseconds(150)
        let slow = Task { try await owner.readDraftForDesk(symbol: draft.company.symbol, versionID: draft.versionId) }
        try await Task.sleep(for: .milliseconds(20))
        try await connect()
        do { _ = try await slow.value; check(false, "late reply shown in a new session") } catch is CancellationError { check(true, "late reply after reconnect dropped") }
        let beforeDisconnect = Task { try await owner.readDraftForDesk(symbol: draft.company.symbol, versionID: draft.versionId) }
        try await Task.sleep(for: .milliseconds(20))
        owner.disconnect()
        do { _ = try await beforeDisconnect.value; check(false, "reply shown after disconnect") } catch is CancellationError { check(true, "late reply after disconnect dropped") }
        do { _ = try await owner.readDraftForDesk(symbol: draft.company.symbol, versionID: draft.versionId); check(false, "read while disconnected") }
        catch is CancellationError { check(true, "no read while disconnected") }

        // History title reads: one connected session at a time, bounded, emptied with the session.
        delay = .zero
        let held = OwnerHistoryTitleReads()
        try await connect()
        held.bind(to: owner)
        let firstSession = owner.sessionID, key = "\(draft.company.symbol)|\(draft.company.cik)|\(draft.versionId)"
        check(!held.attempted(key) && held.draft(key, in: owner) == nil, "nothing held before a read")
        held.record(draft, for: key, session: firstSession)
        held.record(nil, for: "failed", session: firstSession)
        check(held.attempted(key) && held.draft(key, in: owner)?.versionId == draft.versionId, "an exact read is held for its session")
        check(held.attempted("failed") && held.draft("failed", in: owner) == nil, "a failed read is remembered and names nothing")
        try await connect()
        check(!held.attempted(key) && held.count == 0, "a new session reuses nothing")
        held.record(draft, for: key, session: firstSession)
        check(!held.attempted(key), "a late result from the earlier session is not recorded")
        held.record(draft, for: key, session: owner.sessionID)
        check(held.draft(key, in: owner) != nil, "the new session holds its own read")
        owner.disconnect()
        check(!held.attempted(key) && held.count == 0, "disconnecting empties it")
        held.record(draft, for: key, session: owner.sessionID)
        check(held.count == 0, "nothing is recorded while disconnected")
        try await connect()
        for index in 0..<(OwnerHistoryTitleReads.limit + 3) { held.record(draft, for: "k\(index)", session: owner.sessionID) }
        check(held.count == OwnerHistoryTitleReads.limit && !held.attempted("k0") && held.attempted("k\(OwnerHistoryTitleReads.limit + 2)"), "bounded: the oldest reads are dropped")
        let other = OwnerResearchStore(files: ResearchFileStore(directory: directory.appendingPathComponent("other")), factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline }, draft: { _, _ in throw OwnerResearchError.offline })
        })
        check(held.draft("k5", in: other) == nil, "another store is never served")
        owner.disconnect()

        print("Company brief entry checks: \(passed) passed. Authored fixtures only.")
    }
}

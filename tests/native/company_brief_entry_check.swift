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

        print("Company brief entry checks: \(passed) passed. Authored fixtures only.")
    }
}

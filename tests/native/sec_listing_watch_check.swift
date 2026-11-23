import Foundation

/// Fixture tests for following SEC listings (CLAUDE-82): receipt validation and the store's session,
/// identity and ordering rules. Authored receipts and fake loaders only; no network.
@main enum SECListingWatchCheck {
    static let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
    static let amd = SECListing(symbol: "AMD", name: "ADVANCED MICRO DEVICES INC", cik: "0000002488", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-24T12:00:00Z")!

    static func filing(_ accession: String = "0001321655-26-000064", form: String = "8-K", filed: String = "2026-11-23",
                       notice: String? = "earnings_release", issuer: String = "1321655", folder: String? = nil) -> [String: Any] {
        var row: [String: Any] = ["form": form, "accession": accession, "filed_at": filed,
                                  "document_url": "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(folder ?? accession.replacingOccurrences(of: "-", with: ""))/example.htm"]
        if let notice { row["notice_kind"] = notice }
        return row
    }

    static func entry(_ listing: SECListing = pltr, followed: String = "2026-11-23T20:00:00Z", retrieved: Any = "2026-11-23T20:02:00Z",
                      status: String = "watching", filings: [[String: Any]] = [filing()]) -> [String: Any] {
        ["listing": ["symbol": listing.symbol, "cik": listing.cik, "exchange": listing.exchange, "name": listing.name],
         "followed_at": followed, "filings_retrieved_at": retrieved, "status": status, "filings": filings]
    }

    static func receipt(_ results: [[String: Any]], schema: String = "sec-listing-watch-v1") throws -> SECListingWatchReceipt {
        try ResearchJSON.decoder.decode(SECListingWatchReceipt.self, from: JSONSerialization.data(withJSONObject: ["schema_version": schema, "results": results]))
    }

    static func valid(_ results: [[String: Any]], schema: String = "sec-listing-watch-v1") -> Bool {
        guard let decoded = try? receipt(results, schema: schema) else { return false }
        return (try? decoded.validate(now: now)) != nil
    }

    @MainActor static func main() async throws {
        // Good receipt (the contract example).
        let good = try receipt([entry()])
        try good.validate(now: now)
        precondition(good.isFollowing(pltr) && !good.isFollowing(amd) && good.entry(for: pltr)?.filings.first?.noticeKind == .earningsRelease)
        precondition(SECListingWatchText.label(good.results[0].filings[0]) == "Earnings release")
        precondition(SECListingWatchText.status(good.results[0], clock: { $0 }) == "Checked 2026-11-23T20:02:00Z.")
        // A date-only filing on the follow day isn't claimed to be after the follow; earlier and later days are.
        precondition(SECListingWatchText.relation(filedAt: "2026-11-23", followedAt: "2026-11-23T20:00:00Z") == .sameDay)
        precondition(SECListingWatchText.relation(filedAt: "2026-11-20", followedAt: "2026-11-23T20:00:00Z") == .before)
        precondition(SECListingWatchText.relation(filedAt: "2026-11-24", followedAt: "2026-11-23T20:00:00Z") == .after)

        // Pending, failed and stale states: prior results remain dated, never called current.
        precondition(valid([entry(retrieved: NSNull(), status: "starting", filings: [])]))
        precondition(valid([entry(retrieved: NSNull(), status: "unavailable", filings: [])]))
        let stale = try receipt([entry(status: "unavailable")])
        try stale.validate(now: now)
        precondition(SECListingWatchText.status(stale.results[0], clock: { $0 }) == "The latest filing check couldn’t be verified. Showing the check from 2026-11-23T20:02:00Z.")
        let unconfirmed = try receipt([entry(status: "unconfirmed")])
        try unconfirmed.validate(now: now)
        precondition(SECListingWatchText.status(unconfirmed.results[0], clock: { $0 }).contains("couldn’t be confirmed") && unconfirmed.results[0].filings.count == 1)
        let failedFirst = try receipt([entry(retrieved: NSNull(), status: "unconfirmed", filings: [])])
        precondition(SECListingWatchText.status(failedFirst.results[0], clock: { $0 }).hasSuffix("No earlier result is available."))

        // Invalid receipts.
        let invalid: [(String, [[String: Any]], String)] = [
            ("wrong issuer URL", [entry(filings: [filing(issuer: "2488")])], "sec-listing-watch-v1"),
            ("accession folder mismatch", [entry(filings: [filing(folder: "000132165526000099")])], "sec-listing-watch-v1"),
            ("duplicate listing", [entry(), entry()], "sec-listing-watch-v1"),
            ("schema", [entry()], "sec-listing-watch-v2"),
            ("watching without a check", [entry(retrieved: NSNull(), status: "watching", filings: [])], "sec-listing-watch-v1"),
            ("starting with a result", [entry(status: "starting")], "sec-listing-watch-v1"),
            ("filings without a check", [entry(retrieved: NSNull(), status: "unavailable")], "sec-listing-watch-v1"),
            ("checked before following", [entry(followed: "2026-11-23T21:00:00Z")], "sec-listing-watch-v1"),
            ("future check", [entry(retrieved: "2026-12-01T00:00:00Z")], "sec-listing-watch-v1"),
            ("future follow", [entry(followed: "2026-12-01T00:00:00Z", retrieved: NSNull(), status: "starting", filings: [])], "sec-listing-watch-v1"),
            ("filed after the check", [entry(filings: [filing(filed: "2026-11-24")])], "sec-listing-watch-v1"),
            ("unsupported form", [entry(filings: [filing(form: "S-1", notice: nil)])], "sec-listing-watch-v1"),
            ("notice on a 10-Q", [entry(filings: [filing(form: "10-Q")])], "sec-listing-watch-v1"),
            ("duplicate accession", [entry(filings: [filing(), filing()])], "sec-listing-watch-v1"),
            ("too many filings", [entry(filings: (0..<13).map { filing("0001321655-26-0000\(String(format: "%02d", $0))", notice: nil) })], "sec-listing-watch-v1"),
            ("too many listings", (0..<21).map { index in
                entry(SECListing(symbol: "T\(index)", name: "Test \(index)", cik: String(format: "%010d", 1000 + index), exchange: "NYSE"),
                      retrieved: NSNull(), status: "starting", filings: []) }, "sec-listing-watch-v1"),
            ("invalid listing", [entry(SECListing(symbol: "x y", name: "Bad", cik: "1", exchange: "OTC"))], "sec-listing-watch-v1"),
        ]
        for (name, results, schema) in invalid { precondition(!valid(results, schema: schema), "rejected: \(name)") }

        // Store: old server, session binding, exact identity and ordering.
        var watchReceipt = try receipt([])
        var toggleResult: SECListingWatchReceipt? = try receipt([entry()])
        var readDelay: Duration = .zero
        var oldServer = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: directory), now: { now }, factory: { _, _ in
                OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                     drafts: { _ in throw OwnerResearchError.offline },
                                     draft: { _, _ in throw OwnerResearchError.offline },
                                     listingWatch: {
                                         let snapshot = watchReceipt
                                         try await Task.sleep(for: readDelay)
                                         return oldServer ? nil : snapshot
                                     },
                                     setListingWatch: { _, _ in toggleResult })
            })
        func connect() async throws {
            try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
            for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        }
        try await connect()

        // Old server: no claim of monitoring.
        oldServer = true
        let none = try await store.readListingWatch()
        precondition(none == nil)
        precondition(store.listingWatchUnsupported && store.currentListingWatch == nil)
        oldServer = false
        _ = try await store.readListingWatch()
        precondition(!store.listingWatchUnsupported && store.currentListingWatch?.results.isEmpty == true)

        // Follow: the receipt must contain exactly the requested listing.
        _ = try await store.setListingFollowed(pltr, followed: true)
        precondition(store.currentListingWatch?.isFollowing(pltr) == true)
        // Row identity mismatch: a receipt that doesn't contain the requested listing changes nothing.
        toggleResult = try receipt([entry()])
        do { _ = try await store.setListingFollowed(amd, followed: true); preconditionFailure("mismatch must throw") }
        catch SECListingWatchError.mismatch {}
        precondition(store.currentListingWatch?.isFollowing(amd) == false)
        // Unfollow must remove it.
        do { _ = try await store.setListingFollowed(pltr, followed: false); preconditionFailure("still listed") }
        catch SECListingWatchError.mismatch {}
        toggleResult = try receipt([])
        _ = try await store.setListingFollowed(pltr, followed: false)
        precondition(store.currentListingWatch?.isFollowing(pltr) == false)
        // Old server on toggle: unsupported, nothing claimed.
        toggleResult = nil
        do { _ = try await store.setListingFollowed(pltr, followed: true); preconditionFailure("unsupported") }
        catch SECListingWatchError.unsupported {}

        // A slow read that started before a completed toggle never reverses it.
        watchReceipt = try receipt([])
        toggleResult = try receipt([entry()])
        readDelay = .milliseconds(150)
        let slowRead = Task { try await store.readListingWatch() }
        try await Task.sleep(for: .milliseconds(30))
        _ = try await store.setListingFollowed(pltr, followed: true)
        _ = try await slowRead.value
        precondition(store.currentListingWatch?.isFollowing(pltr) == true, "stale read didn't reverse the follow")
        readDelay = .zero

        // A read from another session never shows here.
        watchReceipt = try receipt([entry(amd, filings: [])])
        readDelay = .milliseconds(150)
        let crossing = Task { try await store.readListingWatch() }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        _ = try? await crossing.value
        precondition(store.currentListingWatch == nil, "nothing shown while disconnected")
        readDelay = .zero
        try await connect()
        precondition(store.currentListingWatch == nil, "the old session's receipt isn't revealed to the new one")

        print("SEC listing watch: good receipt, pending/failed/stale states dated, 17 invalid receipts (issuer URL, duplicate listing, identity, time order, forms, caps), old server, exact follow/unfollow identity, stale reads and session isolation passed.")
    }
}

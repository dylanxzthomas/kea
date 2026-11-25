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

        // Earnings exhibit (CLAUDE-85): a direct link only for an original 8-K earnings notice, bound to
        // this issuer and accession, HTML, and neither the primary document nor the index.
        let root = "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000064/"
        func exhibit(_ value: Any?, form: String = "8-K", notice: String? = "earnings_release",
                     accession: String = "0001321655-26-000064") throws -> URL? {
            var row = filing(accession, form: form, notice: notice)
            if let value { row["earnings_exhibit_url"] = value }
            let decoded = try receipt([entry(filings: [row])])
            try decoded.validate(now: now)   // optional enrichment never fails the receipt
            precondition(decoded.results[0].listing.originalURL(decoded.results[0].filings[0].documentUrl,
                                                                accession: decoded.results[0].filings[0].accession) != nil,
                         "the original filing link remains")
            return decoded.results[0].listing.earningsExhibitURL(for: decoded.results[0].filings[0])
        }
        let exhibitURL = try exhibit(root + "official-release.htm")
        precondition(exhibitURL?.absoluteString == root + "official-release.htm", "success")
        let htmlExhibit = try exhibit(root + "ex99-1.HTML")
        precondition(htmlExhibit != nil, "an .html exhibit")
        let rejectedExhibits: [(String, Any?, String, String?)] = [
            ("absent (older server or pending check)", nil, "8-K", "earnings_release"),
            ("null", NSNull(), "8-K", "earnings_release"),
            ("malformed type", 42, "8-K", "earnings_release"),
            ("empty", "", "8-K", "earnings_release"),
            ("wrong CIK folder", "https://www.sec.gov/Archives/edgar/data/2488/000132165526000064/official-release.htm", "8-K", "earnings_release"),
            ("wrong accession folder", root.replacingOccurrences(of: "000132165526000064", with: "000132165526000099") + "official-release.htm", "8-K", "earnings_release"),
            ("foreign host", "https://example.com/Archives/edgar/data/1321655/000132165526000064/official-release.htm", "8-K", "earnings_release"),
            ("not HTTPS", "http://www.sec.gov/Archives/edgar/data/1321655/000132165526000064/official-release.htm", "8-K", "earnings_release"),
            ("query string", root + "official-release.htm?x=1", "8-K", "earnings_release"),
            ("nested path", root + "a/official-release.htm", "8-K", "earnings_release"),
            ("non-HTML PDF", root + "official-release.pdf", "8-K", "earnings_release"),
            ("non-HTML text submission", root + "0001321655-26-000064.txt", "8-K", "earnings_release"),
            ("primary document", root + "example.htm", "8-K", "earnings_release"),
            ("filing index", root + "0001321655-26-000064-index.htm", "8-K", "earnings_release"),
            ("folder index", root + "index.html", "8-K", "earnings_release"),
            ("amendment", root + "official-release.htm", "8-K/A", "earnings_release"),
            ("other notice", root + "official-release.htm", "8-K", "director_or_officer_notice"),
            ("no notice", root + "official-release.htm", "8-K", nil),
            ("foreign issuer report", root + "official-release.htm", "6-K", nil),
            ("statement", root + "official-release.htm", "10-Q", nil),
        ]
        for (name, value, form, notice) in rejectedExhibits {
            let shown = try exhibit(value, form: form, notice: notice)
            precondition(shown == nil, "showed an earnings exhibit link: \(name)")
        }
        // Equality used by exact report comparison ignores the optional enrichment.
        let plain = SECListingDetailReceipt.Filing(form: "8-K", accession: "0001321655-26-000064", filedAt: "2026-11-23",
                                                   documentUrl: root + "example.htm", noticeKind: .earningsRelease)
        var enriched = plain
        enriched.earningsExhibitUrl = .init(root + "official-release.htm")
        precondition(plain == enriched && pltr.earningsExhibitURL(for: plain) == nil && pltr.earningsExhibitURL(for: enriched) != nil)
        precondition(plain != SECListingDetailReceipt.Filing(form: "8-K", accession: "0001321655-26-000065", filedAt: "2026-11-23",
                                                             documentUrl: root + "example.htm", noticeKind: .earningsRelease))
        // A listing whose issuer differs never binds this exhibit, even with the same accession folder.
        precondition(amd.earningsExhibitURL(for: enriched) == nil)

        // The followed issuer opens its exact company: the group binds the receipt's listing unchanged.
        let routed = try receipt([entry(filings: [filing()]), entry(SECListing(symbol: "BRK-B", name: "BERKSHIRE HATHAWAY INC", cik: "0001067983", exchange: "NYSE"), filings: [])])
        try routed.validate(now: now)
        precondition(routed.results[0].listing == pltr && Array(routed.results[0].listing.id.utf8) == Array("0001321655:PLTR:Nasdaq".utf8))
        precondition(Array(routed.results[1].listing.id.utf8) == Array("0001067983:BRK-B:NYSE".utf8), "class ticker kept exactly, not BRK.B")

        // Store: old server, session binding, exact identity and ordering.
        var watchReceipt = try receipt([])
        var toggleResult: SECListingWatchReceipt? = try receipt([entry()])
        var readDelay: Duration = .zero
        var oldServer = false
        var detailReads: [String: Int] = [:]
        var detailDelay: Duration = .milliseconds(25)
        var partialDetail = false
        var storeNow = now
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: directory), now: { storeNow }, factory: { _, _ in
                OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                     drafts: { _ in throw OwnerResearchError.offline },
                                     draft: { _, _ in throw OwnerResearchError.offline },
                                     secListingDetail: { listing in
                                         detailReads[listing.id, default: 0] += 1
                                         try await Task.sleep(for: detailDelay)
                                         let request: [String: Any] = ["schema_version": "sec-listing-detail-v1",
                                             "listing": ["symbol": listing.symbol, "cik": listing.cik, "name": listing.name, "exchange": listing.exchange],
                                             "filings_retrieved_at": "2026-11-23T20:02:00Z",
                                             "financials_retrieved_at": partialDetail ? NSNull() : "2026-11-23T20:02:00Z" as Any,
                                             "filings": [], "annual_metrics": []]
                                         return try ResearchJSON.decoder.decode(SECListingDetailReceipt.self,
                                             from: JSONSerialization.data(withJSONObject: request))
                                     },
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

        async let firstDetail = store.readSECListing(pltr)
        async let secondDetail = store.readSECListing(pltr)
        let simultaneous = try await [firstDetail, secondDetail]
        precondition(simultaneous.allSatisfy { $0?.listing == pltr } && detailReads[pltr.id] == 1,
                     "parallel views share one exact listing response")
        _ = try await store.readSECListing(pltr)
        precondition(detailReads[pltr.id] == 1, "reopening briefly uses the validated listing")
        let otherVenue = SECListing(symbol: pltr.symbol, name: pltr.name, cik: pltr.cik, exchange: "NYSE")
        let separate = try await store.readSECListing(otherVenue)
        precondition(separate?.listing == otherVenue && detailReads[otherVenue.id] == 1, "venue isolates the listing cache")
        storeNow = now.addingTimeInterval(46)
        partialDetail = true
        _ = try await store.readSECListing(pltr)
        _ = try await store.readSECListing(pltr)
        precondition(detailReads[pltr.id] == 3, "an expired cache is reread and partial responses are not retained")
        partialDetail = false
        detailDelay = .seconds(1)
        let crossingDetail = Task { try await store.readSECListing(pltr) }
        for _ in 0..<200 where detailReads[pltr.id, default: 0] < 4 { try await Task.sleep(for: .milliseconds(5)) }
        precondition(detailReads[pltr.id] == 4)
        store.disconnect()
        do {
            _ = try await crossingDetail.value
            preconditionFailure("a listing read cannot return after disconnect")
        } catch is CancellationError { }
        detailDelay = .zero
        try await connect()
        _ = try await store.readSECListing(otherVenue)
        precondition(detailReads[otherVenue.id] == 2, "a new session starts with an empty listing cache")

        print("SEC listing watch: good receipt, pending/failed/stale states dated, 17 invalid receipts (issuer URL, duplicate listing, identity, time order, forms, caps), earnings exhibit success plus 20 rejections (absent, malformed, wrong CIK/accession, non-HTML, primary, index, unrelated forms), comparison equality, exact route binding, old server, exact follow/unfollow identity, stale reads and session isolation passed.")
        print("Company listing reads: shared in-flight request, exact exchange isolation, cache expiry, partial receipts and disconnect cancellation passed.")
    }
}

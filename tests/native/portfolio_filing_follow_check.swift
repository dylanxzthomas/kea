import Foundation

/// Follow portfolio filings (CLAUDE-102): curated companies by exact symbol and known CIK, wider holdings by their own
/// available listing and expected issuer, exact ticker+CIK+venue deduplication, already-followed rows, remaining room
/// against the whole watch, coverage text, and failure states. Authored receipts only; no network.
@main enum PortfolioFilingFollowCheck {
    typealias Follow = PortfolioFilingFollow

    static func listing(_ symbol: String, _ cik: String, _ exchange: String = "Nasdaq", name: String? = nil) -> [String: Any] {
        ["symbol": symbol, "name": name ?? "\(symbol) Inc.", "cik": cik, "exchange": exchange]
    }

    static func decode<T: Decodable>(_ type: T.Type, _ body: [String: Any]) -> T {
        try! ResearchJSON.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: body))
    }

    static func search(_ listings: [[String: Any]], status: String = "available") -> SECListingSearchReceipt {
        decode(SECListingSearchReceipt.self, ["schema_version": "sec-listing-search-v1", "status": status,
                                              "retrieved_at": status == "available" ? "2026-11-23T12:00:00Z" : NSNull(), "listings": listings])
    }

    static func held(_ results: [(String, String, String, [String: Any]?)]) -> HeldSECFilingReceipt {
        decode(HeldSECFilingReceipt.self, ["schema_version": "sec-holdings-filings-v1", "results": results.map { symbol, exchange, status, listing in
            ["requested_symbol": symbol, "exchange": exchange, "status": status, "listing": listing ?? NSNull(),
             "filings_retrieved_at": listing == nil ? NSNull() : "2026-11-23T12:00:00Z", "filings": []] as [String: Any]
        }])
    }

    static func watch(_ listings: [[String: Any]]) -> SECListingWatchReceipt {
        decode(SECListingWatchReceipt.self, ["schema_version": "sec-listing-watch-v1", "results": listings.map {
            ["listing": $0, "followed_at": "2026-11-01T12:00:00Z", "filings_retrieved_at": NSNull(), "status": "starting", "filings": []]
        }])
    }

    static func main() {
        let nvidia = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
        let alphabet = ResearchCompany(symbol: "GOOGL", name: "Alphabet", cik: "0001652044")

        // Curated: exact symbol and known CIK, exactly one venue.
        guard case .identified(let nvda) = Follow.curated(nvidia, search: search([listing("NVDA", "0001045810"), listing("NVDL", "0001424958")])) else { fatalError("exact curated") }
        precondition(nvda.symbol == "NVDA" && nvda.cik == "0001045810" && nvda.exchange == "Nasdaq")
        guard case .identified(let googl) = Follow.curated(alphabet, search: search([listing("GOOG", "0001652044"), listing("GOOGL", "0001652044")])) else { fatalError("share class") }
        precondition(googl.symbol == "GOOGL", "the exact share class, not GOOG")
        precondition(Follow.curated(nvidia, search: search([listing("NVDA", "0001045810"), listing("NVDA", "0001045810")])) == .identified(nvda), "an identical duplicate is one identity")
        precondition(Follow.curated(nvidia, search: search([listing("NVDA", "0009999999")])) == .unidentified, "a different CIK isn't the company")
        precondition(Follow.curated(nvidia, search: search([listing("NVDA", "0001045810"), listing("NVDA", "0001045810", "NYSE")])) == .unidentified, "two venues are ambiguous")
        precondition(Follow.curated(nvidia, search: search([])) == .unidentified)
        precondition(Follow.curated(nvidia, search: search([], status: "unavailable")) == .unchecked)
        precondition(Follow.curated(nvidia, search: nil) == .unsupported, "older service")

        // Wider holdings: their own available listing, and the issuer the holding carried when known.
        let acme = HeldSECListing(symbol: "ACME", exchange: "NYSE"), brk = HeldSECListing(symbol: "BRK.B", exchange: "NYSE")
        let receipt = held([("ACME", "NYSE", "available", listing("ACME", "0000000101", "NYSE")),
                            ("BRK.B", "NYSE", "available", listing("BRK.B", "0001067983", "NYSE"))])
        guard case .identified(let acmeListing) = Follow.listed(acme, receipt: receipt, expectedIssuer: nil) else { fatalError("no expected issuer") }
        precondition(Follow.listed(acme, receipt: receipt, expectedIssuer: "0000000101") == .identified(acmeListing))
        precondition(Follow.listed(acme, receipt: receipt, expectedIssuer: "0000000999") == .unidentified, "expected issuer mismatch")
        guard case .identified = Follow.listed(brk, receipt: receipt, expectedIssuer: "0001067983") else { fatalError("dotted symbol") }
        precondition(Follow.listed(HeldSECListing(symbol: "ZZZ", exchange: "NYSE"), receipt: receipt, expectedIssuer: nil) == .unchecked, "missing from the batch")
        precondition(Follow.listed(acme, receipt: held([("ACME", "NYSE", "unconfirmed", nil)]), expectedIssuer: nil) == .unidentified)
        precondition(Follow.listed(acme, receipt: held([("ACME", "NYSE", "unavailable", nil)]), expectedIssuer: nil) == .unchecked)
        precondition(Follow.listed(acme, receipt: nil, expectedIssuer: nil) == .unsupported, "older service")

        // Plan: one row per exact identity, followed rows marked, room against the whole watch.
        let lookups: [Follow.Lookup] = [.identified(nvda), .identified(googl), .identified(acmeListing), .identified(nvda),
                                        .unidentified, .unsupported, .unchecked]
        let other = (1...17).map { listing("X\($0)", String(format: "%010d", 500 + $0)) }
        let current = watch([listing("NVDA", "0001045810")] + other)
        let plan = Follow.plan(lookups, holdings: 9, watch: current)
        precondition(plan.rows.map(\.listing.symbol) == ["ACME", "GOOGL", "NVDA"], "deduplicated and ordered")
        precondition(plan.rows.map(\.followed) == [false, false, true] && plan.followable.count == 2)
        precondition(plan.rows.last?.check == .starting)
        let checkDay = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
        func check(_ status: SECListingWatchReceipt.Status, elapsed: TimeInterval) -> Follow.Check {
            let entry = SECListingWatchReceipt.Entry(listing: nvda, followedAt: "2026-11-01T12:00:00Z",
                                                      filingsRetrievedAt: "2026-11-23T12:00:00Z", status: status, filings: [])
            return .init(entry, now: checkDay.addingTimeInterval(elapsed))
        }
        precondition(check(.watching, elapsed: 45 * 60) == .current(checkDay))
        precondition(check(.watching, elapsed: 45 * 60 + 1) == .due(checkDay))
        precondition(check(.watching, elapsed: -1) == .due(nil))
        precondition(check(.unavailable, elapsed: 100) == .unavailable(checkDay))
        precondition(check(.unconfirmed, elapsed: 100) == .unconfirmed(checkDay))
        precondition(!check(.watching, elapsed: 10).needsCheck && check(.unavailable, elapsed: 10).needsCheck)
        precondition(plan.holdings == 9 && plan.identified == 4 && plan.unidentified == 1 && plan.unsupported == 1 && plan.unchecked == 1)
        precondition(plan.watched == 18 && plan.room == 2)
        // The same symbol on another venue or with another CIK is a separate identity.
        let venues = Follow.plan([.identified(nvda), .identified(decode(SECListing.self, listing("NVDA", "0001045810", "NYSE")))], holdings: 2, watch: watch([]))
        precondition(venues.rows.count == 2)

        // Submission: explicit, unfollowed rows only, within the room.
        precondition(Follow.submission([], plan: plan) == nil)
        precondition(Follow.submission([nvda.id], plan: plan) == nil, "already followed needs no submission")
        precondition(Follow.submission([nvda.id, googl.id], plan: plan) == [googl])
        precondition(Follow.submission([googl.id, acmeListing.id], plan: plan) == [acmeListing, googl])
        precondition(Follow.selectAll(in: plan) == Set([googl.id, acmeListing.id]))
        let full = Follow.plan([.identified(googl), .identified(acmeListing)], holdings: 2, watch: watch([listing("NVDA", "0001045810")] + other + [listing("Y1", "0000000901")]))
        precondition(full.room == 1 && Follow.submission([googl.id, acmeListing.id], plan: full) == nil, "beyond the room")
        precondition(Follow.submission([googl.id], plan: full) == [googl])
        precondition(Follow.selectAll(in: full) == nil)
        let none = Follow.plan([.identified(googl)], holdings: 1, watch: watch((1...20).map { listing("Z\($0)", String(format: "%010d", 800 + $0)) }))
        precondition(none.room == 0 && Follow.submission([googl.id], plan: none) == nil)
        precondition(Follow.room(none) == "The desk already follows the most companies it allows (20).")
        precondition(Follow.room(plan) == "Room for 2 more · 18 of 20 followed")

        // Coverage: how much could be identified, and why the rest isn't included.
        precondition(Follow.coverage(plan) == [
            "Identified 4 of 9 holdings as exact SEC listings.",
            "3 holdings couldn’t be matched to one exact listing, so they aren’t included.",
            "1 holding can’t be identified on this private desk yet.",
            "1 holding couldn’t be checked right now. Try again to include it.",
        ], "\(Follow.coverage(plan))")
        let all = Follow.plan([.identified(nvda)], holdings: 1, watch: watch([]))
        precondition(Follow.coverage(all) == ["Identified 1 of 1 holding as exact SEC listings."])
        precondition(Follow.selectAll(in: all) == nil)

        let followed = watch([listing("NVDA", "0001045810"), listing("GOOG", "0001652044"),
                              listing("ACME", "0000000101", "NYSE"), listing("ACME", "0000000102", "Nasdaq"),
                              listing("BRK-B", "0001067983", "NYSE")])
        let curatedPositions = [nvidia, alphabet]
        let widerPositions = [HeldSECListing(symbol: "NVDA", exchange: "Nasdaq"), acme, brk]
        let covered = Follow.followedHoldings(companies: curatedPositions, listings: widerPositions,
                                               expectedIssuers: [acme.id: "0000000999"], watch: followed)
        precondition(covered.map(\.listing.symbol) == ["NVDA", "BRK-B"],
                     "bind share class and issuer, and count one listing despite two matching inputs")
        let ambiguous = watch([listing("ACME", "0000000101", "NYSE"), listing("ACME", "0000000102", "NYSE")])
        precondition(Follow.followedHoldings(companies: [], listings: [acme], expectedIssuers: [:], watch: ambiguous).isEmpty)
        precondition(Follow.followedHoldings(companies: [], listings: [acme], expectedIssuers: [acme.id: "0000000101"],
                                             watch: ambiguous).map(\.listing.cik) == ["0000000101"])
        precondition(Follow.existingFollow(acme, expectedIssuer: "0000000101", watch: ambiguous)?.listing == acmeListing)
        precondition(Follow.existingFollow(acme, expectedIssuer: nil, watch: followed) == nil)
        precondition(Follow.existingFollow(acme, expectedIssuer: "0000000102", watch: followed) == nil, "a followed ticker on another venue cannot stand in for this holding")
        precondition(Follow.existingFollow(HeldSECListing(symbol: "GOOGL", exchange: "Nasdaq"), expectedIssuer: "0001652044", watch: followed) == nil)
        precondition(Follow.existingFollow(brk, expectedIssuer: "0001067983", watch: followed)?.listing.symbol == "BRK-B")

        let googs = ResearchCompany(symbol: "GOOG", name: "Alphabet", cik: alphabet.cik)
        let now = ISO8601DateFormatter().date(from: "2026-11-23T12:10:00Z")!
        let issuerWatch = decode(OwnerFilingWatch.self, [
            "schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": "2026-11-23T12:00:00Z",
            "issuers": [["cik": nvidia.cik, "symbols": ["NVDA"], "state": "quiet", "checked_at": "2026-11-23T12:00:00Z"],
                        ["cik": alphabet.cik, "symbols": ["GOOG"], "state": "unverified_observation", "checked_at": NSNull()]],
            "items": [],
        ])
        precondition(Follow.issuerCoverage(companies: [googs, alphabet], watch: issuerWatch, now: now) == .init(scheduled: 1, current: 0),
                     "both classes share one issuer while an unrelated monitor is excluded")
        precondition(Follow.issuerCoverage(companies: [nvidia], watch: issuerWatch, now: now) == .init(scheduled: 1, current: 1))
        precondition(Follow.issuerCoverage(companies: [nvidia], watch: issuerWatch, now: now.addingTimeInterval(46 * 60)) == .init(scheduled: 1, current: 0),
                     "a missed check stays scheduled without being labeled current")
        let mixedCoverage = Follow.plan([.identified(nvda), .identified(googl), .identified(acmeListing)], holdings: 3, watch: watch([]))
        precondition(Follow.selectUnmonitored(in: mixedCoverage, issuerWatch: issuerWatch) == [acmeListing.id],
                     "the shortcut skips both current and overdue issuer checks, including another share class")
        precondition(Follow.selectUnmonitored(in: mixedCoverage, issuerWatch: nil) == nil, "unknown issuer coverage stays unknown")
        let fullWatch = Follow.plan([.identified(nvda), .identified(acmeListing)], holdings: 2,
                                    watch: watch((1...20).map { listing("Z\($0)", String(format: "%010d", 800 + $0)) }))
        precondition(Follow.selectUnmonitored(in: fullWatch, issuerWatch: issuerWatch) == nil, "the remaining watch capacity still applies")

        // Failures: older service, capacity, retry and mismatch stay distinct.
        precondition(Follow.failure(SECListingWatchError.unsupported) == .olderService)
        precondition(Follow.failure(SECListingWatchError.limitReached) == .capacity)
        precondition(Follow.failure(SECListingWatchError.unavailable) == .retry && Follow.failure(URLError(.timedOut)) == .retry)
        precondition(Follow.failure(SECListingWatchError.mismatch) == .mismatch)
        precondition(Set([Follow.Failure.olderService, .capacity, .retry, .mismatch].map(\.message)).count == 4)

        print("Portfolio filing follow: exact holding coverage, share class and venue identity, expected issuers, older service, deduplication, already-followed rows, capacity-aware select all, explicit submission and failure states passed.")
    }
}

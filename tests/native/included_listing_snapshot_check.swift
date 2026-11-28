
/// Included listing snapshot (CLAUDE-126): the exact-listing screens read one snapshot prepared off the main thread
/// instead of rescanning the bundled archives and revalidating the filed receipt on every render. The snapshot must
/// equal the per-render calls it replaced for every bundled listing and keep exact ticker, venue and issuer identity.
@main enum IncludedListingSnapshotCheck {
    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

    typealias Fact = IncludedReportedScreens.ListingFact
    static func key(_ fact: Fact?) -> String? { fact.map { "\($0.metric.rawValue)|\($0.result.listing.id)|\($0.result.accession)|\($0.result.periodEnd)" } }
    static func key(_ event: EarningsCalendarEvent?) -> String? {
        event.map { "\($0.id)|\($0.periodEnd ?? "")|\($0.fiscalPeriod ?? "")|\($0.source?.absoluteString ?? "")" }
    }

    /// The included reader's per-render preparation before this change, kept verbatim for comparison and timing.
    struct Previous {
        let available: [ReportedScreenPeriod]
        let facts: [ReportedScreenPeriod: [String?]]
        let latest: [ReportedScreenPeriod: String?]
        let release: String?
        let interim: String?
        let preview: String?
        let history: String?
        let comparable: Bool
        let routeAvailable: Bool

        init(_ listing: SECListing, now: Date) {
            let quarterly = IncludedReportedScreens.latestFact(for: listing, period: .quarterly)
            let release = IncludedListedEarnings.newest(for: listing, after: quarterly?.result.periodEnd, now: now)
            let interim = SECListingDetailReceipt.reportedInterimListingIDs.contains(listing.id)
                ? EarningsCalendarEvent.includedFiledResult(for: listing, now: now) : nil
            available = ReportedScreenPeriod.allCases.filter {
                ($0 == .quarterly && (release != nil || interim?.fiscalPeriod == "Fiscal quarter"))
                    || !IncludedReportedScreens.facts(for: listing, period: $0).isEmpty
            }
            facts = Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map { ($0, IncludedReportedScreens.facts(for: listing, period: $0).map(key)) })
            latest = Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map { ($0, key(IncludedReportedScreens.latestFact(for: listing, period: $0))) })
            self.release = release.map { "\($0.item.eventId)|\($0.revenue.current.periodEnd)" }
            self.interim = key(interim)
            let history = IncludedListedFinancialHistory.history(for: listing)
            preview = history != nil && !IncludedListedEarnings.supports(listing) ? key(EarningsCalendarEvent.includedFiledResult(for: listing, now: now)) : nil
            self.history = history?.listing.id
            comparable = ReportedScreenPeriod.allCases.contains { IncludedReportedScreens.hasFigures(listing, period: $0) }
            routeAvailable = ReportedScreenPeriod.allCases.contains { !IncludedReportedScreens.facts(for: listing, period: $0).isEmpty } || history != nil
        }
    }

    static func check(_ listing: SECListing, now: Date) -> IncludedListingSnapshot {
        let before = Previous(listing, now: now)
        let snapshot = IncludedListingSnapshot.prepare(listing, now: now)
        precondition(snapshot.listing == listing)
        precondition(snapshot.availablePeriods == before.available, "\(listing.id) periods")
        for period in ReportedScreenPeriod.allCases {
            precondition(snapshot.facts(period).map(key) == before.facts[period]!, "\(listing.id) facts")
            precondition(key(snapshot.latestFact(period)) == before.latest[period]!, "\(listing.id) latest fact")
        }
        precondition(snapshot.release.map { "\($0.item.eventId)|\($0.revenue.current.periodEnd)" } == before.release, "\(listing.id) release")
        precondition(key(snapshot.interim) == before.interim, "\(listing.id) interim")
        precondition(key(snapshot.connectedPreview) == before.preview, "\(listing.id) connected preview")
        precondition(snapshot.history?.listing.id == before.history && snapshot.hasComparableFigures == before.comparable
                     && snapshot.isAvailable == before.routeAvailable, "\(listing.id) history and availability")
        return snapshot
    }

    static func main() {
        let clock = ContinuousClock()
        let now = Date.now
        let cold = clock.measure { _ = IncludedListingSnapshot.prepare(IncludedListedFinancialHistory.listings[0], now: now) }
        let listings = IncludedListedFinancialHistory.listings
        precondition(listings.count >= 60, "bundled histories present")

        // MARK: Equal to the replaced per-render calls for every bundled history listing, and for screen-only listings.
        var covered = 0, interims = 0, previews = 0, releases = 0
        for listing in listings {
            let snapshot = check(listing, now: now)
            covered += 1
            if snapshot.interim != nil { interims += 1 }
            if snapshot.connectedPreview != nil { previews += 1 }
            if snapshot.release != nil { releases += 1 }
        }
        let screenOnly = IncludedReportedScreens.listings(matching: "A").filter { !IncludedListedFinancialHistory.contains($0) }.prefix(12)
        for listing in screenOnly { _ = check(listing, now: now); covered += 1 }
        precondition(interims == 2 && previews > 10 && releases > 5, "interim \(interims), preview \(previews), releases \(releases)")

        // MARK: Exact identity: another venue or issuer under the same ticker gets nothing from this listing's receipts.
        let asml = listings.first { $0.symbol == "ASML" }!
        let spot = listings.first { $0.symbol == "SPOT" }!
        precondition(IncludedListingSnapshot.prepare(asml, now: now).interim?.fiscalPeriod == "Fiscal quarter")
        for impostor in [SECListing(symbol: asml.symbol, name: asml.name, cik: asml.cik, exchange: "NYSE"),
                         SECListing(symbol: asml.symbol, name: asml.name, cik: "0000000001", exchange: asml.exchange),
                         SECListing(symbol: spot.symbol, name: spot.name, cik: spot.cik, exchange: "Nasdaq")] {
            let other = check(impostor, now: now)
            precondition(!other.isAvailable && other.history == nil && other.interim == nil && other.release == nil
                         && other.availablePeriods.isEmpty, "\(impostor.id) borrowed another listing's figures")
        }

        // MARK: Timing on the same bundled input: per render before, per render after, and the one-off preparation.
        var report: [String] = []
        for symbol in ["ADI", "ASML", "SPOT", "MRVL", "CRWD"] {
            guard let listing = listings.first(where: { $0.symbol == symbol }) else { continue }
            let runs = 40
            let before = ms(clock.measure { for _ in 0..<runs { _ = Previous(listing, now: now) } }) / Double(runs)
            let snapshot = IncludedListingSnapshot.prepare(listing, now: now)
            let after = ms(clock.measure {
                for _ in 0..<runs {
                    let period = snapshot.availablePeriods.first ?? .quarterly
                    _ = (snapshot.release, snapshot.interim, snapshot.facts(period), snapshot.latestFact(period),
                         snapshot.connectedPreview, snapshot.hasComparableFigures)
                }
            }) / Double(runs)
            let prepare = ms(clock.measure { _ = IncludedListingSnapshot.prepare(listing, now: now) })
            report.append(String(format: "%@ before %.3f ms/render, after %.4f ms/render, prepared off main in %.3f ms", symbol, before, after, prepare))
        }
        report.forEach { print($0) }
        print(String(format: "First preparation including cold archives: %.1f ms (off the main thread).", ms(cold)))
        print("Included listing snapshot matched the replaced calls for \(covered) listings and kept exact venue and issuer identity.")
    }
}

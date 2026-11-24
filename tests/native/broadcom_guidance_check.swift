import Foundation

/// Broadcom results against management guidance (CLAUDE-101): an earlier point counts only for the same exact USD
/// quarter end, from a different, earlier release published before that quarter ended. Conflicting copies of one
/// release drop only the guidance. The selected release's own forward point stays separate and dated.
/// Needs root's read-only capture path; nothing from it is committed.
@main enum BroadcomGuidanceCheck {
    static let broadcom = ResearchCompany(symbol: "AVGO", name: "Broadcom", cik: "0001730168")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T16:00:00Z")!
    static let posix = Locale(identifier: "en_US_POSIX")
    static func d(_ value: String) -> Decimal { Decimal(string: value, locale: posix)! }

    static func watch(_ items: [[String: Any]]) throws -> OwnerFilingWatch {
        let body: [String: Any] = ["schema_version": "sec-filing-watch-v1", "status": "active", "issuers": [], "items": items]
        return try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: body))
    }

    static func releases(_ items: [[String: Any]]) throws -> [IssuerEarningsRelease] {
        let value = try watch(items)
        return IssuerEarningsRelease.recent(for: broadcom, history: nil, watch: value, now: now)
    }

    static func release(_ list: [IssuerEarningsRelease], _ periodEnd: String) -> IssuerEarningsRelease? {
        list.first { $0.revenue.current.periodEnd == periodEnd }
    }

    /// Non-throwing, for use inside `precondition`.
    static func pick(_ items: [[String: Any]], _ periodEnd: String) -> IssuerEarningsRelease? { release(try! releases(items), periodEnd) }

    static func item(_ raw: [String: Any]) throws -> OwnerFilingWatch.Item {
        try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    /// A copy of a capture item with one `reported_guidance` field replaced.
    static func guidance(_ raw: [String: Any], _ key: String, _ value: Any) -> [String: Any] {
        var copy = raw
        var wire = copy["reported_guidance"] as! [String: Any]
        wire[key] = value
        copy["reported_guidance"] = wire
        return copy
    }

    static func main() throws {
        try checkAMD()
        checkCrowdStrike()
        guard CommandLine.arguments.count > 1 else { fatalError("Pass root's read-only capture path.") }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let raw = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        let q3Raw = raw.first { ($0["event_id"] as? String) == "sec:0001730168:0001730168-26-000076" }!
        let q2Raw = raw.first { ($0["event_id"] as? String) == "sec:0001730168:0001730168-26-000051" }!

        // Exact match: Q3 FY2026 actual USD 29.591B against the June release's approximate USD 29.4B.
        let list = try releases(raw)
        precondition(list.count == 2, "both releases kept")
        let q3 = release(list, "2026-08-02")!, q2 = release(list, "2026-05-03")!
        let comparison = q3.priorGuidance!
        precondition(comparison.actualMillions == 29_591 && comparison.guidedMillions == 29_400 && comparison.differenceMillions == 191)
        precondition(comparison.periodEnd == "2026-08-02" && comparison.guidancePublishedAt == "2026-06-03T20:21:35.000Z")
        precondition(comparison.guidanceExhibit.absoluteString.hasSuffix("/000173016826000051/avgo-05032026x8kxex99.htm"), "the earlier document")
        precondition(q3.revenue.exhibit.absoluteString.hasSuffix("/000173016826000076/avgo-08022026x8kxex99.htm"), "this quarter's document")
        precondition(q2.priorGuidance == nil, "no earlier point for Q2 in this capture")

        // The selected release's own forward point: Q4 FY2026, about USD 34.8B, about 66% non-GAAP operating margin.
        let outlook = q3.guidance!
        precondition(outlook.fiscalYear == 2026 && outlook.fiscalQuarter == 4 && outlook.targetPeriodEnd == "2026-11-01")
        precondition(outlook.approximateRevenueMillions == 34_800 && outlook.nonGAAPOperatingMargin == 66)
        precondition(outlook.publishedAt == "2026-09-02T20:26:04.000Z", "dated by its release")
        // Expired forecasts stay dated; one still ahead isn't marked.
        let early = OwnerFilingCheckValidator.timestamp("2026-10-15T12:00:00Z")!
        precondition(!IssuerEarningsRelease.expired(outlook, now: early) && IssuerEarningsRelease.expired(outlook, now: now))
        precondition(IssuerEarningsRelease.expired(q2.guidance!, now: now) && q2.guidance!.approximateRevenueMillions == 29_400)

        // Target period end differs by a day: no comparison, the guidance itself still verifies.
        let shifted = try releases([q3Raw, guidance(q2Raw, "target_period_end", "2026-08-03")])
        precondition(release(shifted, "2026-08-02")!.priorGuidance == nil && release(shifted, "2026-05-03")!.guidance != nil, "exact quarter end only")

        // The same release can't be its own earlier point.
        var own = q3
        own.guidance = q2.guidance
        precondition(IssuerEarningsRelease.comparison(for: q3, among: [own]) == nil, "different release only")

        // Published once the quarter had ended: rejected by the comparison and by the verifier.
        var lateRaw = q2Raw
        lateRaw["published_at"] = "2026-08-05T20:00:00.000Z"
        let late = IssuerEarningsRelease(item: try item(lateRaw), revenue: q2.revenue, eps: nil, outlook: nil, guidance: q2.guidance)
        precondition(IssuerEarningsRelease.comparison(for: q3, among: [late]) == nil, "issued before the quarter ended")
        let lateItem = try item(lateRaw)
        precondition(lateItem.verifiedBroadcomGuidance(now: now) == nil)
        // Published after the selected release: not earlier.
        var afterRaw = q2Raw
        afterRaw["published_at"] = "2026-09-03T20:00:00.000Z"
        let after = IssuerEarningsRelease(item: try item(afterRaw), revenue: q2.revenue, eps: nil, outlook: nil, guidance: q2.guidance)
        precondition(IssuerEarningsRelease.comparison(for: q3, among: [after]) == nil, "an earlier release only")

        // Two different earlier points for one quarter: no single point to compare against.
        var otherRaw = q2Raw
        otherRaw["event_id"] = "sec:0001730168:0001730168-26-000060"
        let otherPoint = OwnerFilingWatch.VerifiedBroadcomGuidance(fiscalYear: 2026, fiscalQuarter: 3, targetPeriodEnd: "2026-08-02",
                                                                   approximateRevenueMillions: 29_500, nonGAAPOperatingMargin: nil,
                                                                   publishedAt: q2.item.publishedAt, exhibit: q2.revenue.exhibit)
        let other = IssuerEarningsRelease(item: try item(otherRaw), revenue: q2.revenue, eps: nil, outlook: nil, guidance: otherPoint)
        precondition(IssuerEarningsRelease.comparison(for: q3, among: [q2, other]) == nil, "conflicting earlier points")
        precondition(IssuerEarningsRelease.comparison(for: q3, among: [q2, q3]) == comparison, "agreeing points compare")

        // Archive and monitor copies of the June release disagree: guidance dropped, reported earnings kept.
        let conflict = try releases([q3Raw, q2Raw, guidance(q2Raw, "approximate_revenue_millions", "29500.0")])
        let keptQ2 = release(conflict, "2026-05-03")!
        precondition(keptQ2.guidance == nil && keptQ2.revenue == q2.revenue && keptQ2.eps == q2.eps, "earnings kept")
        precondition(release(conflict, "2026-08-02")!.priorGuidance == nil && release(conflict, "2026-08-02")!.guidance == outlook)
        // A conflicting field that fails verification still counts as a conflict, in either order.
        let unverified = guidance(q2Raw, "non_gaap_operating_margin", "abc")
        precondition(pick([unverified, q2Raw, q3Raw], "2026-05-03")!.guidance == nil)
        precondition(pick([q2Raw, unverified, q3Raw], "2026-05-03")!.guidance == nil)
        precondition(pick([q2Raw, guidance(q2Raw, "target_period_end", "2026-08-03"), q3Raw], "2026-05-03")!.guidance == nil)
        // A third agreeing copy can't restore guidance once conflicted.
        precondition(pick([q2Raw, guidance(q2Raw, "fiscal_quarter", 2), q2Raw, q3Raw], "2026-05-03")!.guidance == nil)
        // Copies that differ only in retrieval keep the comparison; "29400" equals "29400.0".
        let refetched = guidance(guidance(q2Raw, "retrieved_at", "2026-11-23T14:40:00Z"), "approximate_revenue_millions", "29400")
        precondition(pick([q2Raw, refetched, q3Raw], "2026-08-02")!.priorGuidance == comparison, "same point")
        // One copy without guidance doesn't conflict.
        var bare = q2Raw
        bare.removeValue(forKey: "reported_guidance")
        precondition(pick([bare, q2Raw, q3Raw], "2026-08-02")!.priorGuidance == comparison)
        precondition(pick([bare, q2Raw, unverified, q3Raw], "2026-05-03")!.guidance == nil)
        precondition(pick([q2Raw, guidance(q2Raw, "approximate_revenue_millions", "29400invalid"), q3Raw], "2026-05-03")!.guidance == nil)
        precondition(pick([q2Raw, guidance(q2Raw, "schema_version", "different-guidance"), q3Raw], "2026-05-03")!.guidance == nil)

        // Non-USD guidance never verifies, so there's nothing to compare.
        let euro = try releases([q3Raw, guidance(q2Raw, "currency", "EUR")])
        precondition(release(euro, "2026-05-03")!.guidance == nil && release(euro, "2026-08-02")!.priorGuidance == nil, "USD only")
        // No earlier release: the reported quarter stands alone.
        let alone = try releases([q3Raw])
        precondition(alone.count == 1 && alone[0].priorGuidance == nil && alone[0].guidance == outlook)
        // Another company sees none of it.
        let whole = try watch(raw)
        precondition(IssuerEarningsRelease.recent(for: ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810"),
                                                  history: nil, watch: whole, now: now).isEmpty)

        // Formatting.
        precondition(IssuerEarningsRelease.usd(29_591, locale: posix) == "USD 29.591B" && IssuerEarningsRelease.usd(29_400, locale: posix) == "USD 29.4B")
        precondition(IssuerEarningsRelease.usd(191, signed: true, locale: posix) == "+USD 191M" && IssuerEarningsRelease.usd(d("-191"), signed: true, locale: posix) == "-USD 191M")
        precondition(IssuerEarningsRelease.usd(34_800, locale: posix) == "USD 34.8B")

        print("Broadcom guidance: Q3 FY2026 USD 29.591B vs about USD 29.4B (+USD 191M) with both documents, separate dated Q4 outlook (about USD 34.8B, about 66% non-GAAP), exact quarter end, different and earlier release, issued before quarter end, conflicting points and copies, USD only, other companies and formatting passed.")
    }

    private static func checkAMD() throws {
        let amd = ResearchCompany(symbol: "AMD", name: "AMD", cik: "0000002488")
        let history = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: Data(contentsOf:
            URL(fileURLWithPath: "App/IncludedFinancials/AMD.json")))
        let checked = OwnerFilingCheckValidator.timestamp("2026-11-24T15:00:00Z")!
        let results = IssuerEarningsRelease.recent(for: amd, history: history, watch: nil, now: checked)
        let q3 = release(results, "2026-09-26")!, q2 = release(results, "2026-06-27")!
        let September = AMDPublishedOutlook.comparison(for: q3)!
        precondition(September.actualMillions == 13_377 && September.forecastMillions == 12_700...13_300 && September.differenceFromRange == 77)
        precondition(September.exhibit.absoluteString.hasSuffix("/000000248826000121/q22026991.htm"))
        let June = AMDPublishedOutlook.comparison(for: q2)!
        precondition(June.actualMillions == 11_536 && June.forecastMillions == 10_900...11_500 && June.differenceFromRange == 36)
        precondition(June.exhibit.absoluteString.hasSuffix("/000000248826000072/q12026991.htm"))
        let forward = AMDPublishedOutlook.next(for: q3)!
        precondition(forward.targetQuarter == 4 && forward.revenueMillions == 16_490...17_510 && forward.nonGAAPGrossMargin == 55)
        let displaced = IssuerEarningsRelease(item: q2.item, revenue: q3.revenue, eps: nil, outlook: nil)
        precondition(AMDPublishedOutlook.next(for: displaced) == nil && AMDPublishedOutlook.comparison(for: displaced) == nil)
        print("AMD matched published ranges to the exact quarter and exhibit for its two included actuals.")
    }

    private static func checkCrowdStrike() {
        let listing = SECListing(symbol: "CRWD", name: "CrowdStrike Holdings, Inc.", cik: "0001535527", exchange: "Nasdaq")
        let prior = CrowdStrikeRevenueOutlook.comparison(for: listing, periodEnd: "2026-10-31", filedAt: "2026-11-23",
                                                         actualRevenueUSD: 1_583_419_000)
        precondition(prior?.actualMillions == d("1583.419") && prior?.differenceFromRange == d("54.219"))
        precondition(prior?.forecastMillions == d("1523.2")...d("1529.2") && prior?.issuedAt == "2026-08-26")
        precondition(prior?.exhibit.lastPathComponent == "crwd-20260826xex991.htm")
        let future = CrowdStrikeRevenueOutlook.recorded(for: listing, on: "2026-11-23")
        precondition(future?.targetEnd == "2027-01-31" && future?.revenueMillions == d("1638.1")...d("1644.1"))
        precondition(future?.exhibit.lastPathComponent == "crwd-20261123xex991.htm")
        precondition(CrowdStrikeRevenueOutlook.comparison(for: listing, periodEnd: "2026-07-31", filedAt: "2026-08-27",
                                                         actualRevenueUSD: 1_470_897_000) == nil)
        let wrongVenue = SECListing(symbol: listing.symbol, name: listing.name, cik: listing.cik, exchange: "NYSE")
        precondition(CrowdStrikeRevenueOutlook.recorded(for: wrongVenue, on: "2026-11-23") == nil)
        let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
        let periods = IssuerEarningsPeriod.forCompany(company)
        precondition(periods.map(\.reportedEnd) == ["2026-10-31", "2026-07-31"])
        precondition(periods[0].documents.last?.url.path == "/Archives/edgar/data/1535527/000110465926131045/tm2630454d4_425.htm")
        print("CrowdStrike management ranges, exact fiscal ends, both originals and the filed transcript passed.")
    }
}

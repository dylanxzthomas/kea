import Foundation

/// Revenue breakdown choices (CLAUDE-124), built from the receipts bundled with the app: each dimension appears
/// only with a report of its own kind for that period, a chosen dimension carries across compatible periods,
/// a missing one names the period that has it, and a report never fills the other cadence. Offline.
@main enum CompanyRevenueBreakdownCheck {
    typealias Plan = CompanyRevenueBreakdown
    typealias Mix = OwnerFinancialHistory.RevenueMix

    static let english = Locale(identifier: "en_US")
    static func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    static func file(_ name: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/\(name).json")) }
    static func history(_ name: String) throws -> OwnerFinancialHistory { try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: file(name)) }
    static func bundled(_ reports: Mix?...) -> [(report: Mix, included: Bool)] { reports.compactMap { $0.map { ($0, true) } } }

    static func main() throws {
        // MARK: Every bundled kind sits in the dimension its table actually is.
        let expected: [(Mix.Kind, Plan.Dimension)] = [
            (.products, .products), (.amazonCategories, .products), (.microsoftProducts, .products), (.autodeskProductFamilies, .products),
            (.businesses, .segments), (.metaSegments, .segments), (.microsoftFY2026, .segments), (.microsoftFY2027, .segments),
            (.micronSegments, .segments), (.palantirSegments, .segments), (.hpeSegments, .segments), (.spotifySegments, .segments),
            (.celesticaSegments, .segments),
            (.endMarkets, .markets), (.marketPlatforms, .markets), (.salesPlatforms, .markets), (.analogDevicesMarkets, .markets),
            (.marvellEndMarkets, .markets),
            (.crowdStrikeServices, .sources), (.workdayServices, .sources), (.irenAnnual, .sources), (.irenQuarterly, .sources),
            (.asmlNetSales, .sources), (.lamResearchRevenue, .sources), (.aristaRevenue, .sources), (.armRevenueSources, .sources),
            (.appleGeography, .geography),
        ]
        for (kind, dimension) in expected { precondition(Plan.Dimension.of(kind) == dimension, "\(kind.rawValue) is \(dimension.rawValue)") }
        precondition(Plan.Dimension.allCases.map(\.title) == ["Products", "Segments", "Markets", "Revenue sources", "Regions"])

        // MARK: Apple: products and regions in both periods, from the same filed exhibit or 10-K.
        let apple = try history("AAPL")
        let regions = try ResearchJSON.decoder.decode(IncludedListedRevenueMix.Reports.self, from: file("AAPL-geography"))
        let regionalReadAt = date("2026-11-25T20:00:00Z")
        let appleQuarter = apple.quarterlyRevenueMix!, appleYear = apple.annualRevenueMix!
        let quarterRegions = IncludedFinancialHistory.verifiedAppleGeography(regions.quarterly!, matching: appleQuarter, now: regionalReadAt)
        let yearRegions = IncludedFinancialHistory.verifiedAppleGeography(regions.annual!, matching: appleYear, now: regionalReadAt)
        precondition(quarterRegions != nil && yearRegions != nil, "Apple regional receipts verify against their product reports")
        let applePlan = Plan(annual: bundled(appleYear, yearRegions), quarterly: bundled(appleQuarter, quarterRegions))
        precondition(applePlan.periods == [.annual, .quarterly] && applePlan.defaultPeriod == .quarterly)
        precondition(applePlan.dimensions(at: .quarterly) == [.products, .geography] && applePlan.dimensions(at: .annual) == [.products, .geography])
        let appleDefault = applePlan.selection(period: nil, dimension: nil)!
        precondition(appleDefault.shown.dimension == .products && appleDefault.shown.period == .quarterly && appleDefault.elsewhere == nil)
        precondition(appleDefault.shown.report.kind == .products && appleDefault.shown.report.fiscalQuarter == 4)
        // Regions carry across to the annual report, with that report's own period, unit and source.
        let quarterGeo = applePlan.selection(period: .quarterly, dimension: .geography)!.shown
        let yearGeo = applePlan.selection(period: .annual, dimension: .geography)!
        precondition(quarterGeo.report.kind == .appleGeography && quarterGeo.report.sourceUrl == appleQuarter.sourceUrl
                     && quarterGeo.report.accession == appleQuarter.accession && quarterGeo.report.unit == "USD")
        precondition(yearGeo.shown.dimension == .geography && yearGeo.elsewhere == nil && yearGeo.shown.report.fiscalQuarter == nil
                     && yearGeo.shown.report.sourceUrl == appleYear.sourceUrl && yearGeo.shown.report.accession == appleYear.accession)
        precondition(quarterGeo.report.sourceUrl != yearGeo.shown.report.sourceUrl, "quarter and year cite their own filings")
        precondition(Plan.reportingPeriod(quarterGeo.report, locale: english) == "Q4 FY2026 · quarter ended Sep 26, 2026")
        precondition(Plan.reportingPeriod(yearGeo.shown.report, locale: english) == "FY2026 · fiscal year ended Sep 26, 2026")
        precondition(quarterGeo.report.sourceTitle == "Original earnings exhibit" && yearGeo.shown.report.sourceTitle == "Original 10-K revenue breakdown")

        // MARK: Microsoft: products only in the Q1 FY2027 10-Q; segments in both, under the right label.
        let microsoft = try history("MSFT")
        let products = try ResearchJSON.decoder.decode(Mix.self, from: file("MSFT-quarter-products"))
        try products.validateMicrosoftProducts(now: date("2026-11-24T00:00:00Z"))
        let msQuarter = microsoft.quarterlyRevenueMix!, msYear = microsoft.annualRevenueMix!
        precondition(products.accession == msQuarter.accession)
        let msPlan = Plan(annual: bundled(msYear), quarterly: bundled(msQuarter, products))
        precondition(msPlan.dimensions(at: .quarterly) == [.products, .segments] && msPlan.dimensions(at: .annual) == [.segments])
        let msSegments = msPlan.selection(period: .quarterly, dimension: .segments)!.shown
        precondition(msSegments.report.kind == .microsoftFY2027 && msSegments.dimension.title == "Segments",
                     "the filed segment table is never labelled Products or Regions")
        let msProducts = msPlan.selection(period: nil, dimension: nil)!.shown
        precondition(msProducts.dimension == .products && msProducts.report.kind == .microsoftProducts)
        // Products chosen, then Annual: the annual segments show and the quarter that has products is named.
        let msAnnual = msPlan.selection(period: .annual, dimension: .products)!
        precondition(msAnnual.shown.period == .annual && msAnnual.shown.dimension == .segments && msAnnual.shown.report.kind == .microsoftFY2026)
        precondition(msAnnual.elsewhere?.period == .quarterly && msAnnual.elsewhere?.report.kind == .microsoftProducts)
        let note = Plan.elsewhereNote(msAnnual.elsewhere!, missingFrom: .annual, locale: english)
        precondition(note == "Products aren’t in the annual report Kea has. They’re reported for Q1 FY2027 · quarter ended Sep 30, 2026.", note)
        // The preference survives the detour: back to Quarterly shows products again.
        precondition(msPlan.selection(period: .quarterly, dimension: .products)!.shown.report.kind == .microsoftProducts)
        // Segments chosen carries across both periods with nothing to point elsewhere.
        precondition(msPlan.selection(period: .annual, dimension: .segments)!.elsewhere == nil)

        // MARK: Evidence belongs to its issuer only.
        let msftCompany = ResearchCompany(symbol: "MSFT", name: "Microsoft", cik: "0000789019")
        let appleCompany = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
        precondition(IncludedFinancialHistory.geographicRevenue(for: msftCompany, matching: msQuarter) == nil)
        precondition(IncludedFinancialHistory.productRevenue(for: appleCompany, matching: appleQuarter) == nil)
        precondition(IncludedFinancialHistory.verifiedAppleGeography(regions.quarterly!, matching: appleYear, now: regionalReadAt) == nil,
                     "a quarterly regional table can't attach to the annual report")

        // MARK: A real issuer with segments in both periods: one dimension, so no chips.
        let meta = try history("META")
        let metaPlan = Plan(annual: bundled(meta.annualRevenueMix), quarterly: bundled(meta.quarterlyRevenueMix))
        precondition(metaPlan.dimensions(at: .annual) == [.segments] && metaPlan.dimensions(at: .quarterly) == [.segments])
        precondition(metaPlan.selection(period: .annual, dimension: .products)?.shown.report.kind == .metaSegments)
        precondition(metaPlan.selection(period: .annual, dimension: .products)?.elsewhere == nil, "nothing to offer when no period has products")

        // MARK: Limited coverage: one cadence only, named instead of silently substituted.
        let listed = try file("Listed-revenue-mix")
        let readAt = date("2026-11-24T21:00:00Z")
        let spotify = IncludedListedRevenueMix.verified(listed, for: SECListing(symbol: "SPOT", name: "Spotify", cik: "0001639920", exchange: "NYSE"), now: readAt)!
        let spotifyPlan = Plan(annual: bundled(spotify.annual), quarterly: bundled(spotify.quarterly))
        precondition(spotify.annual == nil && spotifyPlan.periods == [.quarterly])
        let spotifyShown = spotifyPlan.selection(period: .annual, dimension: nil)!.shown
        precondition(spotifyShown.period == .quarterly && spotifyShown.report.fiscalQuarter == 3 && spotifyShown.report.unit == "EUR")
        precondition(Plan.singlePeriodNote(spotifyShown.period) == "Kea has this breakdown for the quarterly report only.")
        let micron = IncludedListedRevenueMix.verified(listed, for: SECListing(symbol: "MU", name: "Micron Technology", cik: "0000723125", exchange: "Nasdaq"), now: readAt)!
        let micronPlan = Plan(annual: bundled(micron.annual), quarterly: bundled(micron.quarterly))
        precondition(micron.quarterly == nil && micronPlan.periods == [.annual] && micronPlan.defaultPeriod == .annual)
        let micronShown = micronPlan.selection(period: .quarterly, dimension: .segments)!
        precondition(micronShown.shown.period == .annual && micronShown.shown.report.fiscalQuarter == nil && micronShown.elsewhere == nil)

        // MARK: No cross-cadence fallback: a report in the wrong slot is dropped, not relabelled.
        precondition(Plan(annual: [], quarterly: bundled(msYear)).isEmpty, "an annual report can't stand in for the quarter")
        precondition(Plan(annual: bundled(msQuarter, products), quarterly: []).isEmpty, "a quarterly report can't stand in for the year")
        let crossed = Plan(annual: bundled(msYear, products), quarterly: bundled(msQuarter))
        precondition(crossed.dimensions(at: .annual) == [.segments] && crossed.dimensions(at: .quarterly) == [.segments])
        precondition(Plan(annual: [], quarterly: []).selection(period: .quarterly, dimension: .products) == nil)
        // The first report of a dimension wins; a later one of the same dimension can't replace it.
        let duplicate = Plan(annual: [], quarterly: bundled(msQuarter, msQuarter))
        precondition(duplicate.options.count == 1)

        // MARK: Bundled and connected reports stay marked as such.
        let mixed = Plan(annual: [(msYear, false)], quarterly: [(msQuarter, false), (products, true)])
        precondition(mixed.option(.segments, at: .annual)?.included == false && mixed.option(.products, at: .quarterly)?.included == true)

        // MARK: TSMC keeps its own reader.
        precondition(TSMCRevenueShares.supports(ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0001046179")))
        precondition(!TSMCRevenueShares.supports(appleCompany) && !TSMCRevenueShares.supports(ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0000000001")))

        print("Revenue breakdown choices passed Apple products and regions, Microsoft products and segments, Meta segments, single-period coverage and cadence isolation.")
    }
}

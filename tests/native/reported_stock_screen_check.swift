import Foundation

@main enum ReportedStockScreenCheck {
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T21:50:00Z")!
    static let pltr = ["symbol": "PLTR", "name": "Authored Palantir", "cik": "0001321655", "exchange": "Nasdaq"]
    static let accession = "0001321655-26-000049"
    static let filing = "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000049/\(accession)-index.html"

    static func snapshot(metric: ReportedScreenMetric, change: [String: Any] = [:], rowChange: [String: Any] = [:]) -> Data {
        let row: [String: Any] = [
            "listing": pltr, "basis": "US GAAP", "unit": "USD", "percent": metric == .revenueGrowth ? "50.000000" : "25.000000",
            "revenue": "1800000000", "operating_income": metric == .operatingMargin ? "450000000" : NSNull(),
            "previous_revenue": metric == .revenueGrowth ? "1200000000" : NSNull(),
            "previous_start": metric == .revenueGrowth ? "2025-07-01" : NSNull(),
            "previous_end": metric == .revenueGrowth ? "2025-09-30" : NSNull(),
            "period_start": "2026-07-01", "period_end": "2026-09-30", "form": "10-Q", "accession": accession,
            "filed_at": "2026-11-04", "source_url": filing, "observed_at": "2026-11-22T15:00:00Z",
        ]
        let envelope: [String: Any] = [
            "schema_version": "sec-reported-screen-v1", "metric": metric.rawValue, "period": "quarterly",
            "catalog_retrieved_at": "2026-11-22T15:00:00Z", "as_of": "2026-11-23T21:49:00Z", "oldest_period_end": "2026-05-22",
            "archived_issuers": 50, "considered_issuers": 50, "evaluated_listed": 47, "matched": 1,
            "results": [row.merging(rowChange) { _, after in after }],
        ]
        return try! JSONSerialization.data(withJSONObject: envelope.merging(change) { _, after in after })
    }

    static func read(_ data: Data, metric: ReportedScreenMetric, period: ReportedScreenPeriod = .quarterly,
                     criteria: ReportedScreenCriteria? = nil) throws -> ReportedStockScreenReceipt {
        let receipt = try ResearchJSON.decoder.decode(ReportedStockScreenReceipt.self, from: data)
        try receipt.validate(metric: metric, period: period, now: now, criteria: criteria)
        return receipt
    }

    static func main() throws {
        let growth = try read(snapshot(metric: .revenueGrowth), metric: .revenueGrowth)
        precondition(growth.results[0].signedRate == 50 && growth.results[0].priorRevenue == 1_200_000_000)
        precondition(growth.results[0].filing?.absoluteString == filing && growth.results[0].id == "0001321655:PLTR:Nasdaq")
        let margin = try read(snapshot(metric: .operatingMargin), metric: .operatingMargin)
        precondition(margin.results[0].signedRate == 25 && margin.results[0].reportedOperatingIncome == 450_000_000)
        let negative = try read(snapshot(metric: .operatingMargin, rowChange: ["operating_income": "-90000000", "percent": "-5.000000"]), metric: .operatingMargin)
        precondition(negative.results[0].signedRate == -5)

        let revised = ["schema_version": "sec-reported-screen-v5"]
        let whenCompared: [String: Any] = ["operating_income": "450000000", "previous_operating_income": "-120000000",
                                           "previous_revenue": "1200000000", "previous_start": "2025-07-01",
                                           "previous_end": "2025-09-30", "percent": "35.000000"]
        let change = try read(snapshot(metric: .operatingMarginChange, change: revised, rowChange: whenCompared), metric: .operatingMarginChange)
        precondition(change.results[0].signedRate == 35 && change.results[0].priorOperatingIncome == -120_000_000)
        precondition((try? read(snapshot(metric: .operatingMarginChange, rowChange: whenCompared), metric: .operatingMarginChange)) == nil)
        precondition((try? read(snapshot(metric: .operatingMargin, change: revised), metric: .operatingMargin)) == nil)
        for mutation in [["previous_operating_income": NSNull()], ["previous_revenue": "0"], ["percent": "350.000000"],
                         ["previous_end": "2025-06-30"], ["operating_cash_flow": "0"]] as [[String: Any]] {
            let invalid = snapshot(metric: .operatingMarginChange, change: revised,
                                   rowChange: whenCompared.merging(mutation) { _, newer in newer })
            precondition((try? read(invalid, metric: .operatingMarginChange)) == nil)
        }

        let balanceSheet = ["schema_version": "sec-reported-screen-v6"]
        let balance: [String: Any] = ["reported_assets": "1000000000", "reported_liabilities": "1100000000",
                                      "percent": "110.000000"]
        let ratio = try read(snapshot(metric: .liabilitiesToAssets, change: balanceSheet, rowChange: balance), metric: .liabilitiesToAssets)
        precondition(ratio.results[0].totalAssets == 1_000_000_000 && ratio.results[0].totalLiabilities == 1_100_000_000)
        for mutation in [["reported_assets": "0"], ["reported_liabilities": "-1"], ["percent": "100.000000"],
                         ["reported_assets": NSNull()], ["operating_income": "100"]] as [[String: Any]] {
            let invalid = snapshot(metric: .liabilitiesToAssets, change: balanceSheet,
                                   rowChange: balance.merging(mutation) { _, newer in newer })
            precondition((try? read(invalid, metric: .liabilitiesToAssets)) == nil)
        }

        let annual: [String: Any] = ["schema_version": "sec-reported-screen-v2", "period": "annual",
                                     "oldest_period_end": "2025-06-01", "archived_issuers": 390, "considered_issuers": 350]
        let cash: [String: Any] = ["period_start": "2025-01-01", "period_end": "2025-12-31", "form": "10-K",
                                    "filed_at": "2026-02-28", "operating_cash_flow": "450000000", "percent": "25.000000"]
        let operatingCash = try read(snapshot(metric: .cashFlowMargin, change: annual, rowChange: cash), metric: .cashFlowMargin, period: .annual)
        precondition(operatingCash.results[0].reportedOperatingCashFlow == 450_000_000 && operatingCash.consideredIssuers == 350)
        let freeRow = cash.merging(["capital_expenditure": "180000000", "free_cash_flow": "270000000", "percent": "15.000000"]) { _, new in new }
        let free = try read(snapshot(metric: .freeCashFlowMargin, change: annual, rowChange: freeRow), metric: .freeCashFlowMargin, period: .annual)
        precondition(free.results[0].reportedFreeCashFlow == 270_000_000 && free.results[0].signedRate == 15)
        for changed in [["free_cash_flow": "200000000"], ["capital_expenditure": "-1"], ["operating_income": "1000"], ["percent": "0.0"]] {
            let malformed = snapshot(metric: .freeCashFlowMargin, change: annual, rowChange: freeRow.merging(changed) { _, new in new })
            precondition((try? read(malformed, metric: .freeCashFlowMargin, period: .annual)) == nil)
        }
        let oldAnnual = annual.merging(["schema_version": "sec-reported-screen-v1", "considered_issuers": 150]) { _, new in new }
        precondition((try? read(snapshot(metric: .cashFlowMargin, change: oldAnnual, rowChange: cash), metric: .cashFlowMargin, period: .annual)) == nil)

        let criteria = ReportedScreenCriteria(minimumGrowth: 50, minimumMargin: 25)
        let filtered: [String: Any] = ["schema_version": "sec-reported-screen-v3",
                                       "criteria": ["minimum_growth": 50, "minimum_margin": 25]]
        let operands: [String: Any] = ["operating_income": "450000000", "revenue_growth_percent": "50.000000",
                                       "operating_margin_percent": "25.000000"]
        let both = snapshot(metric: .revenueGrowth, change: filtered, rowChange: operands)
        let accepted = try read(both, metric: .revenueGrowth, criteria: criteria)
        precondition(accepted.results[0].growthRate == 50 && accepted.results[0].operatingMarginRate == 25)
        precondition((try? read(both, metric: .revenueGrowth)) == nil)
        precondition((try? read(both, metric: .revenueGrowth, criteria: .init(minimumGrowth: 25, minimumMargin: 25))) == nil)
        for mutation in [["operating_income": "449999999"], ["operating_margin_percent": "24.5"],
                         ["previous_revenue": "1300000000"], ["percent": "25.000000"]] {
            let bogus = snapshot(metric: .revenueGrowth, change: filtered, rowChange: operands.merging(mutation) { _, after in after })
            precondition((try? read(bogus, metric: .revenueGrowth, criteria: criteria)) == nil)
        }

        for changed in [
            ["percent": "98.000000"], ["priorRevenue": NSNull(), "previous_revenue": "0"],
            ["previous_start": "2025-01-01"], ["unit": "USD/shares"], ["form": "8-K"], ["operating_income": "1000"],
            ["filed_at": "2026-09-01"], ["observed_at": "2026-11-24T11:00:00Z"], ["revenue": "0"],
            ["source_url": filing.replacingOccurrences(of: "/1321655/", with: "/1045810/")],
            ["source_url": filing.replacingOccurrences(of: "-index.html", with: ".htm")],
        ] as [[String: Any]] {
            precondition((try? read(snapshot(metric: .revenueGrowth, rowChange: changed), metric: .revenueGrowth)) == nil)
        }
        for changed in [["matched": 2], ["archived_issuers": 2], ["period": "annual"], ["schema_version": "other"],
                        ["oldest_period_end": "2026-10-01"], ["as_of": "2026-11-24T00:00:00Z"]] as [[String: Any]] {
            precondition((try? read(snapshot(metric: .revenueGrowth, change: changed), metric: .revenueGrowth)) == nil)
        }
        precondition((try? read(snapshot(metric: .revenueGrowth), metric: .operatingMargin)) == nil)
        let empty = try read(snapshot(metric: .revenueGrowth, change: ["matched": 0, "results": []]), metric: .revenueGrowth)
        precondition(empty.results.isEmpty && empty.evaluatedListed == 47)

        let includedData = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Stock-screens.json"))
        let included = IncludedReportedScreens.validatedArchive(includedData, now: .now)
        precondition(included.count == 18)
        let directory = URL(filePath: "App/IncludedFinancials", directoryHint: .isDirectory)
        let histories = try Data(contentsOf: directory.appendingPathComponent("Listed-histories.json"))
        let indexBytes = try Data(contentsOf: directory.appendingPathComponent("Listing-directory.json"))
        let index = IncludedArchiveDirectory.verified(indexBytes, screens: includedData, histories: histories, now: .now)!
        let historyListings = IncludedListedFinancialHistory.decode(histories).values.map(\.listing).sorted { $0.id < $1.id }
        precondition(index.historyListings == historyListings)
        precondition(index.listings == IncludedArchiveDirectory.identities(included, historyListings: historyListings))
        let ranges = index.historyRanges!
        let archived = try JSONSerialization.jsonObject(with: histories) as! [String: Any]
        for listing in historyListings {
            let location = ranges[listing.id]!
            let bytes = location.range(in: histories)!
            let row = try JSONSerialization.jsonObject(with: histories[bytes]) as! NSDictionary
            precondition(row.isEqual(archived[listing.id]))
            precondition(IncludedListedFinancialHistory.decode(histories, range: location, for: listing)?.listing == listing)
        }
        let sample = historyListings[0], other = historyListings[1]
        precondition(IncludedListedFinancialHistory.decode(histories, range: ranges[sample.id]!, for: other) == nil)
        precondition(IncludedListedFinancialHistory.decode(histories, range: .init(offset: Int.max, length: 2), for: sample) == nil)
        var olderIndex = try JSONSerialization.jsonObject(with: indexBytes) as! [String: Any]
        olderIndex.removeValue(forKey: "historyRanges")
        olderIndex.removeValue(forKey: "rankedArchive")
        let olderIndexBytes = try JSONSerialization.data(withJSONObject: olderIndex)
        precondition(IncludedArchiveDirectory.verified(olderIndexBytes, screens: includedData, histories: histories, now: .now)?.historyListings == historyListings)
        var displaced = ranges
        displaced[other.id] = ranges[sample.id]
        olderIndex["historyRanges"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(displaced))
        let overlappingIndex = try JSONSerialization.data(withJSONObject: olderIndex)
        precondition(IncludedArchiveDirectory.verified(overlappingIndex, screens: includedData, histories: histories, now: .now) == nil)
        let screenDates = included.compactMap { OwnerFilingCheckValidator.timestamp($0.asOf) }
        let rankedIndex = index.rankedArchive!
        let screenRanges = rankedIndex.ranges!
        let listingCoverage = rankedIndex.listingCoverage!
        precondition(rankedIndex.earliestReport == screenDates.min() && Set(rankedIndex.issuers) == Set(included.flatMap(\.results).map(\.listing.cik)))
        precondition(screenRanges.count == included.count)
        for full in included {
            let hasThresholds = full.criteria != nil
            let key = IncludedReportedScreens.indexedKey(metric: full.metric, period: full.period, thresholds: hasThresholds)
            let range = screenRanges[key]!
            let sliced = IncludedReportedScreens.decode(includedData, range: range, metric: full.metric, period: full.period,
                                                        thresholds: hasThresholds, now: .now)!
            precondition(sliced.asOf == full.asOf && sliced.matched == full.matched && sliced.results.map(\.id) == full.results.map(\.id))
            precondition(sliced.results.map(\.reportedRevenue) == full.results.map(\.reportedRevenue))
            let indexedListings = listingCoverage[key]?.map { index.listings[$0].id }.sorted()
            precondition(indexedListings == (hasThresholds ? nil : full.results.map(\.listing.id).sorted()))
            precondition(IncludedReportedScreens.decode(includedData, range: range, metric: full.metric, period: full.period,
                                                       thresholds: !hasThresholds, now: .now) == nil)
        }
        var invalidIndex = try JSONSerialization.jsonObject(with: indexBytes) as! [String: Any]
        var invalidRanked = invalidIndex["rankedArchive"] as! [String: Any]
        var invalidCoverage = listingCoverage
        let metricKey = listingCoverage.keys.sorted()[0]
        invalidCoverage[metricKey] = [index.listings.count]
        invalidRanked["listingCoverage"] = invalidCoverage
        invalidIndex["rankedArchive"] = invalidRanked
        let invalidCoverageBytes = try JSONSerialization.data(withJSONObject: invalidIndex)
        precondition(IncludedArchiveDirectory.verified(invalidCoverageBytes, screens: includedData, histories: histories, now: .now) == nil)
        precondition(index.latestScreen == screenDates.max())
        let firstScreen = screenDates.min()!
        precondition(IncludedArchiveDirectory.verified(indexBytes, screens: includedData, histories: histories,
                                                       now: firstScreen.addingTimeInterval(-301)) == nil)
        precondition(IncludedArchiveDirectory.verified(indexBytes, screens: includedData + Data([0x0A]),
                                                       histories: histories, now: .now) == nil)
        precondition(IncludedArchiveDirectory.verified(indexBytes, screens: includedData,
                                                       histories: histories + Data([0x0A]), now: .now) == nil)
        for period in ReportedScreenPeriod.allCases {
            let screen = IncludedReportedScreens.screen(metric: .liabilitiesToAssets, period: period, criteria: nil, in: included)!
            try screen.validate(metric: .liabilitiesToAssets, period: period, now: .now)
            precondition(screen.results.count == 50 && screen.matched > 50)
        }
        let fallback = included.first { $0.metric == .revenueGrowth && $0.period == .quarterly && $0.criteria != nil }!
        precondition(fallback.results.count == fallback.matched && fallback.results.count > 50)
        precondition((try? fallback.validate(metric: .revenueGrowth, period: .quarterly, now: .now, criteria: fallback.criteria)) == nil)
        let bothFloors = ReportedScreenCriteria(minimumGrowth: 10, minimumMargin: 10)
        let ranked = IncludedReportedScreens.screen(metric: .revenueGrowth, period: .quarterly, criteria: bothFloors, in: included)!
        let matches = fallback.results.filter { row in
            let current = row.reportedRevenue!, prior = row.priorRevenue!, income = row.reportedOperatingIncome!
            return current >= prior * Decimal(string: "1.1")! && income >= current / 10
        }
        precondition(ranked.matched == matches.count && ranked.results.map(\.id) == matches.prefix(50).map(\.id))
        try ranked.validate(metric: .revenueGrowth, period: .quarterly, now: .now, criteria: bothFloors)
        let quarter = included.first { $0.metric == .revenueGrowth && $0.period == .quarterly && $0.criteria == nil }!
        let net = quarter.results.first { $0.listing.symbol == "SOFI" }!
        precondition(net.revenueConcept == .netOfInterest && net.reportedRevenue == 1_385_099_000)
        let cloud = quarter.results.first { $0.listing.symbol == "CRWD" }!
        precondition(cloud.revenueConcept == .includingAssessedTax && cloud.reportedRevenue == 1_583_419_000)
        let iren = quarter.results.first { $0.listing.symbol == "IREN" }!
        precondition(iren.revenueConcept == .consolidatedTotal && iren.reportedRevenue == 228_000_000
                     && iren.priorRevenue == 240_000_000 && iren.signedRate == -5)
        let disclosure = IncludedReportedScreens.ListingFact(metric: .revenueGrowth, result: iren, checkedAt: quarter.asOf)
        let wrongDisclosure = IncludedReportedScreens.ListingFact(metric: .revenueGrowth, result: cloud, checkedAt: quarter.asOf)
        precondition(disclosure.sameRevenue(as: disclosure) && !disclosure.sameRevenue(as: wrongDisclosure))
        let earlier = included.first { $0.metric == .revenueGrowth && $0.period == .annual && $0.criteria == nil }!
        let annualIREN = earlier.results.first { $0.listing.id == iren.listing.id }!
        precondition(!disclosure.sameRevenue(as: .init(metric: .revenueGrowth, result: annualIREN, checkedAt: earlier.asOf)))
        var old = net
        old.revenueConcept = nil
        let from = OwnerFilingCheckValidator.timestamp(quarter.oldestPeriodEnd, dateAllowed: true)!
        let checkedAt = OwnerFilingCheckValidator.timestamp(quarter.asOf)!
        precondition(!old.validate(metric: quarter.metric, period: quarter.period, minimumDay: from, asOf: checkedAt, criteria: nil))

        let insurerMargins = included.first { $0.metric == .operatingMarginChange && $0.period == .quarterly }!
        let oscar = insurerMargins.results.first { $0.listing.symbol == "OSCR" }!
        precondition(oscar.revenueConcept == .consolidatedTotal && oscar.reportedRevenue == 5_139_298_000
                     && oscar.priorRevenue == 2_985_984_000 && oscar.signedRate == Decimal(string: "7.792415"))
        let bankCash = included.first { $0.metric == .freeCashFlowMargin && $0.period == .annual }!
        let capitalOne = bankCash.results.first { $0.listing.symbol == "COF" }!
        precondition(capitalOne.revenueLabel == "Net revenue" && capitalOne.reportedRevenue == 53_434_000_000
                     && capitalOne.signedRate == Decimal(string: "48.920163"))
        var mislabeled = capitalOne
        mislabeled.revenueNetOfInterest = nil
        let cashAsOf = OwnerFilingCheckValidator.timestamp(bankCash.asOf)!
        let cashFrom = OwnerFilingCheckValidator.timestamp(bankCash.oldestPeriodEnd, dateAllowed: true)!
        precondition(!mislabeled.validate(metric: bankCash.metric, period: bankCash.period, minimumDay: cashFrom, asOf: cashAsOf, criteria: nil))

        let gross = included.first { $0.metric == .grossMargin && $0.period == .quarterly }!
        let astera = gross.results.first { $0.listing.symbol == "ALAB" }!
        precondition(gross.schemaVersion == "sec-reported-screen-v7" && astera.grossProfit == 422_752_000
                     && astera.reportedRevenue == 584_899_000 && astera.accession == "0001736297-26-000045")
        let profit = included.first { $0.metric == .netMargin && $0.period == .quarterly }!
        let irenLoss = profit.results.first { $0.listing.id == iren.listing.id }!
        precondition(irenLoss.netIncome == -263_000_000 && irenLoss.reportedRevenue == 228_000_000
                     && irenLoss.signedRate == Decimal(string: "-115.350877"))
        var wrongMetric = irenLoss
        wrongMetric.reportedGrossProfit = "-263000000"
        let recent = OwnerFilingCheckValidator.timestamp(profit.oldestPeriodEnd, dateAllowed: true)!
        let asOf = OwnerFilingCheckValidator.timestamp(profit.asOf)!
        precondition(!wrongMetric.validate(metric: .netMargin, period: .quarterly, minimumDay: recent, asOf: asOf, criteria: nil))

        let industryData = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Stock-industries.json"))
        let industries = IncludedReportedScreens.validatedIndustries(industryData, in: included)!
        let semiconductors = industries.options.first { $0.code == "3674" }!
        precondition(industries.options.count >= 80 && semiconductors.archivedListings >= 15)
        for base in included {
            let criteria = base.criteria.map { _ in bothFloors }
            let scope = IncludedReportedScreens.screen(metric: base.metric, period: base.period, criteria: criteria,
                                                       industry: semiconductors.code, industries: industries, in: included)!
            try scope.validate(metric: base.metric, period: base.period, now: .now, criteria: criteria, industry: semiconductors.code)
            let expected = base.results.filter { industries.assignments[$0.listing.cik]?.code == semiconductors.code && (criteria.map($0.meets) ?? true) }
            precondition(scope.results.map(\.id) == expected.prefix(50).map(\.id) && scope.matched == expected.count)
        }
        let chips = IncludedReportedScreens.screen(metric: .revenueGrowth, period: .quarterly, criteria: nil,
                                                  industry: "3674", industries: industries, in: included)!
        precondition(chips.results.first?.listing.symbol == "MU" && chips.results.contains { $0.listing.symbol == "NVDA" }
                     && !chips.results.contains { $0.listing.symbol == "PLTR" })
        let micron = chips.results.first!.listing
        let peers = IncludedReportedScreens.industryPeers(for: micron, industries: industries, in: included)!
        precondition(peers.classification?.code == "3674" && peers.candidates.contains { $0.listing.symbol == "AMD" }
                     && peers.candidates.allSatisfy { $0.listing.cik != micron.cik && $0.assignment.code == "3674" })
        let wrongVenue = SECListing(symbol: micron.symbol, name: micron.name, cik: micron.cik, exchange: "NYSE")
        precondition(IncludedReportedScreens.industryPeers(for: wrongVenue, industries: industries, in: included) == nil)
        precondition(IncludedReportedScreens.screen(metric: .revenueGrowth, period: .quarterly, criteria: nil,
                                                   industry: "0000", industries: industries, in: included) == nil)
        var amended = try JSONSerialization.jsonObject(with: industryData) as! [String: Any]
        var assignments = amended["assignments"] as! [String: [String: String]]
        assignments["0000002488"]?["source_url"] = "https://data.sec.gov/submissions/CIK0001045810.json"
        amended["assignments"] = assignments
        let checked = IncludedReportedScreens.validatedIndustries(try JSONSerialization.data(withJSONObject: amended), in: included)!
        precondition(checked.assignments["0000002488"] == nil && checked.assignments["0001045810"]?.code == "3674")

        if CommandLine.arguments.count > 1, CommandLine.arguments[1].hasSuffix(".json") {
            let captured = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let rows = try ResearchJSON.decoder.decode([ReportedStockScreenReceipt].self, from: captured)
            for row in rows {
                try row.validate(metric: row.metric, period: row.period, now: Date(), criteria: row.criteria, industry: row.industryCode)
                print("\(row.metric.rawValue) \(row.period.rawValue) \(row.matched) original SEC issuer receipts")
            }
        }
        print("Reported stock screen checks passed for exact formulas, fiscal intervals, issuer sources, losses, coverage and units.")
    }
}

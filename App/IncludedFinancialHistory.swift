import Foundation

/// A dated collection of public SEC figures included with the app, available before connecting.
enum IncludedFinancialHistory {
    private static let symbols: Set<String> = ["AAPL", "GOOG", "GOOGL", "MSFT", "NVDA", "TSM"]

    private static let histories: [String: OwnerFinancialHistory] = {
        let entries = ResearchCompany.initial.filter { symbols.contains($0.symbol) }.compactMap { company in
            validatedHistory(for: company, data: resource(company.symbol)).map { (company.symbol, $0) }
        }
        return Dictionary(uniqueKeysWithValues: entries)
    }()

    static func recent(for company: ResearchCompany) -> OwnerFinancialHistory? {
        guard let history = histories[company.symbol], history.cik == company.cik else { return nil }
        return history
    }

    static let tsmQuarter: OwnerTSMQuarterReport? = {
        guard let report: OwnerTSMQuarterReport = decode(resource("TSM-quarter-report")),
              (try? report.validate()) != nil, report.status == .available else { return nil }
        return report
    }()

    static let antQuarter: OwnerProspectusFinancials? = {
        guard let report: OwnerProspectusFinancials = decode(resource("ANT-prospectus-financials")),
              (try? report.validate()) != nil, report.status == .available else { return nil }
        return report
    }()

    private static let valuationReferences: [String: SECValuationReference.Report] = {
        guard let receipts: [SECValuationReference] = decode(resource("Valuation-references")),
              receipts.count <= SECValuationReference.issuers.count else { return [:] }
        var reports: [String: SECValuationReference.Report] = [:]
        for receipt in receipts {
            guard let company = ResearchCompany.initial.first(where: { $0.symbol == receipt.symbol }),
                  (try? receipt.validate(company: company, now: .now)) != nil,
                  let report = receipt.report else { continue }
            reports[receipt.symbol] = report
        }
        return reports
    }()

    static func valuationReference(for company: ResearchCompany) -> SECValuationReference.Report? {
        guard SECValuationReference.issuers[company.symbol] == company.cik else { return nil }
        return valuationReferences[company.symbol]
    }

    static func validatedHistory(for company: ResearchCompany, data: Data?, now: Date = Date()) -> OwnerFinancialHistory? {
        guard let history: OwnerFinancialHistory = decode(data),
              (try? history.validate(for: company, now: now, depth: .extended)) != nil, history.status == .available else { return nil }
        return history
    }

    private static func resource(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "IncludedFinancials") else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func decode<T: Decodable>(_ data: Data?) -> T? {
        guard let data, !data.isEmpty, data.count <= 256_000 else { return nil }
        return try? ResearchJSON.decoder.decode(T.self, from: data)
    }
}

/// A dated SEC archive extract. The stored rows extend past the first 50 so filters
/// rank all covered issuers before applying the same display limit as the connected screen.
enum IncludedReportedScreens {
    struct ListingFact: Identifiable {
        let metric: ReportedScreenMetric
        let result: ReportedStockScreenReceipt.Result
        let checkedAt: String
        var id: ReportedScreenMetric { metric }
    }

    private static let baseline = ReportedScreenCriteria(minimumGrowth: ReportedScreenCriteria.growthRange.lowerBound,
                                                         minimumMargin: ReportedScreenCriteria.marginRange.lowerBound)
    private static let archive: [ReportedStockScreenReceipt] = {
        guard let url = Bundle.main.url(forResource: "Stock-screens", withExtension: "json", subdirectory: "IncludedFinancials"),
              let data = try? Data(contentsOf: url) else { return [] }
        return validatedArchive(data, now: .now)
    }()
    private static let listings: [SECListing] = {
        var seen = Set<String>()
        return archive.flatMap(\.results).map(\.listing).filter { seen.insert($0.id).inserted }
    }()

    static func validatedArchive(_ data: Data, now: Date) -> [ReportedStockScreenReceipt] {
        guard data.count <= 2_400_000,
              let receipts = try? ResearchJSON.decoder.decode([ReportedStockScreenReceipt].self, from: data),
              receipts.count <= 14 else { return [] }
        return receipts.filter { receipt in
            (receipt.criteria == nil || receipt.criteria == baseline)
                && (try? receipt.validate(metric: receipt.metric, period: receipt.period, now: now,
                                           criteria: receipt.criteria, includesAllResults: true)) != nil
        }
    }

    static func screen(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                       criteria: ReportedScreenCriteria?) -> ReportedStockScreenReceipt? {
        screen(metric: metric, period: period, criteria: criteria, in: archive)
    }

    static func screen(metric: ReportedScreenMetric, period: ReportedScreenPeriod, criteria: ReportedScreenCriteria?,
                       in archive: [ReportedStockScreenReceipt]) -> ReportedStockScreenReceipt? {
        guard criteria?.valid ?? true,
              let stored = archive.first(where: {
                  $0.metric == metric && $0.period == period && $0.criteria == (criteria == nil ? nil : baseline)
              }) else { return nil }
        let rows = criteria.map { floor in stored.results.filter { $0.meets(floor) } } ?? stored.results
        return .init(schemaVersion: stored.schemaVersion, metric: metric, period: period,
                     catalogRetrievedAt: stored.catalogRetrievedAt, asOf: stored.asOf, oldestPeriodEnd: stored.oldestPeriodEnd,
                     archivedIssuers: stored.archivedIssuers, consideredIssuers: stored.consideredIssuers,
                     evaluatedListed: stored.evaluatedListed, matched: rows.count, results: Array(rows.prefix(50)), criteria: criteria)
    }

    static func listings(matching query: String) -> [SECListing] {
        guard SECListing.validQuery(query) else { return [] }
        let ticker = query.uppercased()
        let matches = listings.compactMap { listing -> (Int, SECListing)? in
            if listing.symbol == ticker { return (0, listing) }
            if listing.symbol.hasPrefix(ticker) { return (1, listing) }
            if listing.name.localizedCaseInsensitiveContains(query) { return (2, listing) }
            return nil
        }
        return matches.sorted { ($0.0, $0.1.symbol, $0.1.id) < ($1.0, $1.1.symbol, $1.1.id) }.prefix(12).map(\.1)
    }

    static func exactListings(symbol: String) -> [SECListing] {
        listings.filter { $0.symbol == symbol }
    }

    static func listing(id: String) -> SECListing? {
        listings.first { $0.id == id }
    }

    static func latestFact(for listing: SECListing, period: ReportedScreenPeriod) -> ListingFact? {
        facts(for: listing, period: period).max {
            ($0.result.periodEnd, $0.result.filedAt, $0.result.accession) < ($1.result.periodEnd, $1.result.filedAt, $1.result.accession)
        }
    }

    static func facts(for listing: SECListing, period: ReportedScreenPeriod) -> [ListingFact] {
        archive.compactMap { receipt in
            guard receipt.period == period, receipt.criteria == nil,
                  let result = receipt.results.first(where: { $0.listing.id == listing.id }) else { return nil }
            return .init(metric: receipt.metric, result: result, checkedAt: receipt.asOf)
        }
    }

    static func annualMetrics(for listing: SECListing) -> [SECListingDetailReceipt.Metric] {
        let annual = facts(for: listing, period: .annual)
        let revenue = annual.map(\.result).max {
            ($0.periodEnd, $0.filedAt, $0.accession) < ($1.periodEnd, $1.filedAt, $1.accession)
        }
        let operating = annual.first { $0.metric == .operatingMargin }?.result
        let cash = annual.first { $0.metric == .cashFlowMargin }?.result
        let selections: [(OwnerFinancialHistory.Metric.ID, ReportedStockScreenReceipt.Result?, String?)] = [
            (.revenue, revenue, revenue?.revenue),
            (.operatingIncome, operating, operating?.operatingIncome),
            (.cashFlow, cash, cash?.operatingCashFlow),
        ]
        return selections.compactMap { metric, row, amount in
            guard let row, let amount else { return nil }
            let point = OwnerFinancialHistory.Point(value: amount, periodStart: row.periodStart, periodEnd: row.periodEnd,
                                                    form: row.form, filedAt: row.filedAt, accession: row.accession, filingUrl: row.sourceUrl)
            return .init(id: metric.rawValue, label: metric.label, unit: row.unit, accountingBasis: row.basis, points: [point])
        }
    }
}

/// Device-only bookmarks for exact SEC listings covered by the bundled archive.
enum IncludedListingWatchlist {
    static let storageKey = "kea.today.includedListings.v1"

    static func listings(from data: Data) -> [SECListing] {
        guard data.count <= 65_536, let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        var seen = Set<String>()
        return ids.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return IncludedReportedScreens.listing(id: id)
        }
    }

    static func setting(_ listing: SECListing, followed: Bool, in data: Data) -> Data? {
        guard IncludedReportedScreens.listing(id: listing.id) != nil else { return nil }
        var ids = listings(from: data).map(\.id)
        if followed {
            if !ids.contains(listing.id) { ids.append(listing.id) }
        } else {
            ids.removeAll { $0 == listing.id }
        }
        return try? JSONEncoder().encode(ids)
    }
}

//
//  IncludedFinancialHistory.swift
//  Kea
//
//  Public SEC data bundled with the app in `IncludedFinancials/`, so company and listing pages work
//  before a server is connected. `IncludedArchiveDirectory` indexes the listing directory and
//  byte ranges into the large archives (checked by SHA-256); `IncludedFinancialHistory`,
//  `IncludedListedFinancialHistory`, `IncludedListedEarnings`, `IncludedListedRevenueMix` and
//  `IncludedReportedScreens` decode and validate individual receipts on demand, caching each
//  result in `IncludedReceiptChecks`.
//  Design: docs/design/company-research.md
//

import Foundation
import CryptoKit

/// Listing identity only. The original receipts still supply every displayed financial figure.
struct IncludedArchiveDirectory: Codable {
    struct ReceiptRange: Codable {
        let offset: Int
        let length: Int

        /// The byte range inside `archive`, or nil if it falls outside the data.
        func range(in archive: Data) -> Range<Data.Index>? {
            guard offset >= 0, length > 0, offset <= archive.count, length <= archive.count - offset else { return nil }
            let start = archive.startIndex + offset
            return start..<(start + length)
        }
    }

    struct RankedArchive: Codable {
        let earliestReport: Date
        let issuers: [String]
        var ranges: [String: ReceiptRange]? = nil
        /// Positions in the directory’s exact listing array, grouped by ranked receipt.
        var listingCoverage: [String: [Int]]? = nil
    }

    let screenHash: String
    let historyHash: String
    let latestScreen: Date?
    let listings: [SECListing]
    let historyListings: [SECListing]
    var historyRanges: [String: ReceiptRange]? = nil
    var rankedArchive: RankedArchive? = nil

    static let resource = "Listing-directory"
    static let screens = "Stock-screens"
    static let histories = "Listed-histories"

    /// The bundled directory, verified once on first use.
    static let bundled: Self? = {
        guard let index = read(resource), let screens = read(screens), let histories = read(histories) else { return nil }
        return verified(index, screens: screens, histories: histories, now: .now)
    }()

    static func read(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "IncludedFinancials") else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Builds a directory from the two archives (used by the exporter and checks).
    static func derive(screens: Data, histories: Data) -> Self {
        let archive = IncludedReportedScreens.validatedArchive(screens, now: .distantFuture)
        let historyListings = IncludedListedFinancialHistory.decode(histories).values.map(\.listing).sorted { $0.id < $1.id }
        let dates = archive.compactMap { OwnerFilingCheckValidator.timestamp($0.asOf) }
        let listings = identities(archive, historyListings: historyListings)
        let listingOffsets = Dictionary(uniqueKeysWithValues: listings.enumerated().map { ($0.element.id, $0.offset) })
        let coverage = Dictionary(archive.filter { $0.criteria == nil }.map { receipt in
            (IncludedReportedScreens.indexedKey(metric: receipt.metric, period: receipt.period, thresholds: false),
             receipt.results.compactMap { listingOffsets[$0.listing.id] }.sorted())
        }, uniquingKeysWith: { first, _ in first })
        let rankedArchive = dates.min().map {
            RankedArchive(earliestReport: $0, issuers: Set(archive.flatMap(\.results).map(\.listing.cik)).sorted(), listingCoverage: coverage)
        }
        return Self(screenHash: hash(screens), historyHash: hash(histories),
                    latestScreen: dates.max(), listings: listings,
                    historyListings: historyListings, rankedArchive: rankedArchive)
    }

    static func identities(_ archive: [ReportedStockScreenReceipt], historyListings: [SECListing]) -> [SECListing] {
        var seen = Set<String>()
        let ranked = archive.flatMap(\.results).map(\.listing)
        return (ranked + historyListings).filter { $0.valid && seen.insert($0.id).inserted }
    }

    /// Checks the directory against the archives: matching SHA-256 hashes, unique valid listings,
    /// non-overlapping byte ranges and consistent ranked-archive coverage. Nil on any mismatch.
    static func verified(_ data: Data, screens: Data, histories: Data, now: Date) -> Self? {
        guard data.count <= 128_000,
              let index = try? JSONDecoder().decode(Self.self, from: data),
              index.latestScreen.map({ $0 <= now.addingTimeInterval(300) }) ?? true,
              index.screenHash == hash(screens), index.historyHash == hash(histories),
              Set(index.listings.map(\.id)).count == index.listings.count,
              Set(index.historyListings.map(\.id)).count == index.historyListings.count,
              index.listings.allSatisfy(\.valid), index.historyListings.allSatisfy(\.valid) else { return nil }
        if let indexed = index.historyRanges {
            guard indexed.count <= IncludedListedFinancialHistory.listingLimit,
                  Set(indexed.keys) == Set(index.historyListings.map(\.id)),
                  validRanges(indexed, in: histories) else { return nil }
        }
        if let ranked = index.rankedArchive {
            guard index.latestScreen.map({ ranked.earliestReport <= $0 }) == true,
                  ranked.issuers.count == Set(ranked.issuers).count,
                  Set(ranked.issuers).isSubset(of: Set(index.listings.map(\.cik))) else { return nil }
            if let rankedRanges = ranked.ranges {
                guard rankedRanges.count <= IncludedReportedScreens.archiveReceiptLimit,
                      validRanges(rankedRanges, in: screens) else { return nil }
            }
            if let coverage = ranked.listingCoverage {
                guard let ranges = ranked.ranges else { return nil }
                let expected = Set(ranges.keys.filter { $0.hasSuffix(":ranked") })
                guard Set(coverage.keys) == expected, coverage.allSatisfy({ key, positions in
                    let parts = key.split(separator: ":")
                    return parts.count == 3 && ReportedScreenMetric(rawValue: String(parts[0])) != nil
                        && ReportedScreenPeriod(rawValue: String(parts[1])) != nil
                        && positions.allSatisfy(index.listings.indices.contains)
                        && zip(positions, positions.dropFirst()).allSatisfy { $0 < $1 }
                }) else { return nil }
            }
        }
        return index
    }

    private static func validRanges(_ entries: [String: ReceiptRange], in archive: Data) -> Bool {
        let ranges = entries.values.compactMap { $0.range(in: archive) }.sorted { $0.lowerBound < $1.lowerBound }
        return ranges.count == entries.count && zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Cache the outcome of each bundled receipt check, including unavailable receipts. A company’s
/// first archive read does not block checks for other companies already in use by the interface.
final class IncludedReceiptChecks<Value> {
    private final class Check {
        let lock = NSLock()
        var value: Value?
    }

    private let lock = NSLock()
    private var checks: [String: Check] = [:]

    func value(for id: String, load: () -> Value) -> Value {
        let check = lock.withLock {
            if let existing = checks[id] { return existing }
            let created = Check()
            checks[id] = created
            return created
        }
        return check.lock.withLock {
            if let value = check.value { return value }
            let value = load()
            check.value = .some(value)
            return value
        }
    }
}

/// A dated collection of public SEC figures included with the app, available before connecting.
enum IncludedFinancialHistory {
    private static let histories = IncludedReceiptChecks<OwnerFinancialHistory?>()

    static func recent(for company: ResearchCompany) -> OwnerFinancialHistory? {
        guard ResearchCompany.initial.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        return histories.value(for: company.symbol) {
            validatedHistory(for: company, data: resource(company.symbol))
        }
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

    private static let microsoftProducts: OwnerFinancialHistory.RevenueMix? = {
        guard let report: OwnerFinancialHistory.RevenueMix = decode(resource("MSFT-quarter-products")),
              (try? report.validateMicrosoftProducts(now: .now)) != nil else { return nil }
        return report
    }()

    static func productRevenue(for company: ResearchCompany, matching quarterlyMix: OwnerFinancialHistory.RevenueMix?) -> OwnerFinancialHistory.RevenueMix? {
        guard company.symbol == "MSFT", company.cik == "0000789019", let report = microsoftProducts,
              report.accession == quarterlyMix?.accession else { return nil }
        return report
    }

    private static let appleGeography: IncludedListedRevenueMix.Reports? = decode(resource("AAPL-geography"))

    static func geographicRevenue(for company: ResearchCompany, matching mix: OwnerFinancialHistory.RevenueMix?) -> OwnerFinancialHistory.RevenueMix? {
        guard company.symbol == "AAPL", company.cik == "0000320193", let mix, mix.kind == .products else { return nil }
        let quarterly = mix.fiscalQuarter != nil
        guard let report = quarterly ? appleGeography?.quarterly : appleGeography?.annual else { return nil }
        return verifiedAppleGeography(report, matching: mix, now: .now)
    }

    static func verifiedAppleGeography(_ report: OwnerFinancialHistory.RevenueMix, matching mix: OwnerFinancialHistory.RevenueMix,
                                       now: Date) -> OwnerFinancialHistory.RevenueMix? {
        guard mix.kind == .products, report.accession == mix.accession, report.periods.count == mix.periods.count,
              zip(report.periods, mix.periods).allSatisfy({ $0.periodEnd == $1.periodEnd && $0.total == $1.total }),
              (try? report.validateAppleGeography(quarterly: mix.fiscalQuarter != nil, now: now)) != nil else { return nil }
        return report
    }

    private struct AppleProfitabilityArchive: Decodable {
        let annual: AppleProfitability
        let quarterly: AppleProfitability
    }

    private static let appleProfit: AppleProfitabilityArchive? = decode(resource("AAPL-profitability"))

    static func appleProfitability(for company: ResearchCompany, matching mix: OwnerFinancialHistory.RevenueMix?) -> [AppleProfitability.Period] {
        guard let mix, let geography = geographicRevenue(for: company, matching: mix), let archive = appleProfit else { return [] }
        let report = mix.fiscalQuarter == nil ? archive.annual : archive.quarterly
        return report.verified(productMix: mix, sourceReport: geography) ?? []
    }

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

/// Extended SEC financial histories for up to 72 wider listings, from `Listed-histories.json`.
/// Each listing's receipt is decoded from its byte range and validated once.
enum IncludedListedFinancialHistory {
    static let listingLimit = 72
    private static let archiveByteLimit = 4_000_000
    private static let validatedListings = IncludedReceiptChecks<SECListingDetailReceipt?>()
    private static let archive = IncludedArchiveDirectory.read(IncludedArchiveDirectory.histories)
    private static let available = archive.map(decode) ?? [:]

    static func decode(_ data: Data) -> [String: SECListingDetailReceipt] {
        // Match the listed-history exporter’s caps before decoding the bundled receipts.
        guard data.count <= archiveByteLimit,
              let entries = try? ResearchJSON.decoder.decode([String: SECListingDetailReceipt].self, from: data),
              entries.count <= listingLimit else { return [:] }
        return entries.filter { $0.key == $0.value.listing.id }
    }

    static func contains(_ listing: SECListing) -> Bool {
        listingsByID[listing.id] == listing
    }

    static let listings = IncludedArchiveDirectory.bundled?.historyListings ?? available.values.map(\.listing).sorted { $0.id < $1.id }
    private static let listingsByID = Dictionary(uniqueKeysWithValues: listings.map { ($0.id, $0) })

    /// The validated bundled history for an exact listing, or nil.
    static func history(for listing: SECListing) -> SECListingDetailReceipt? {
        guard listingsByID[listing.id] == listing else { return nil }
        return validatedListings.value(for: listing.id) {
            let index = IncludedArchiveDirectory.bundled?.historyRanges?[listing.id]
            let indexed = archive.flatMap { data in index.flatMap { decode(data, range: $0, for: listing) } }
            guard let receipt = indexed ?? available[listing.id], receipt.listing == listing,
                  valid(receipt, for: listing, now: .now) else { return nil }
            return receipt
        }
    }

    static func decode(_ archive: Data, range: IncludedArchiveDirectory.ReceiptRange, for listing: SECListing) -> SECListingDetailReceipt? {
        guard archive.count <= archiveByteLimit, let bytes = range.range(in: archive),
              let receipt = try? ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: archive[bytes]),
              receipt.listing == listing else { return nil }
        return receipt
    }

    static func exactComparison(for listing: SECListing, filing: SECListingDetailReceipt.Filing,
                                now: Date) -> SECListingDetailReceipt.ReportedChanges.Report? {
        guard let archivedListing = listingsByID[listing.id] else { return nil }
        return history(for: archivedListing)?.archivedReportedChange(for: filing, now: now)
    }

    static func valid(_ receipt: SECListingDetailReceipt, for listing: SECListing, now: Date) -> Bool {
        guard receipt.financialsDepth == .extended, (try? receipt.validate(expected: listing, now: now)) != nil else { return false }
        let checked = receipt.validatedQuarterlyMetrics(now: now)
        return checked.count == receipt.quarterlyMetrics?.value?.count
            && (!receipt.annualMetrics.isEmpty || !checked.isEmpty)
    }
}

/// Bundled earnings-release receipts for a fixed set of listings (`Listed-earnings.json` and
/// `Listed-earnings-history.json`), verified before use.
enum IncludedListedEarnings {
    private static let listings: Set<String> = ["0000006281:ADI:Nasdaq", "0000769397:ADSK:Nasdaq", "0001736297:ALAB:Nasdaq", "0000006951:AMAT:Nasdaq", "0001596532:ANET:NYSE", "0001030894:CLS:NYSE",
                                                "0001535527:CRWD:Nasdaq", "0001571996:DELL:NYSE", "0001645590:HPE:NYSE", "0000707549:LRCX:Nasdaq",
                                                "0001321655:PLTR:Nasdaq", "0001819994:RKLB:Nasdaq", "0001327811:WDAY:Nasdaq", "0001713683:ZS:Nasdaq"]
    private static let entries = load("Listed-earnings")
    private static let historyEntries = load("Listed-earnings-history")
    private static let curatedHistoryListings: Set<String> = [
        "0000320193:AAPL:Nasdaq", "0001045810:NVDA:Nasdaq", "0001652044:GOOG:Nasdaq",
    ]
    static let recentLimit = 4
    static let historyLimit = 16

    private static func load(_ name: String) -> [String: [OwnerFilingWatch.Item]] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "IncludedFinancials"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return decode(data)
    }

    static func decode(_ data: Data) -> [String: [OwnerFilingWatch.Item]] {
        guard data.count <= 130_000,
              let receipts = try? ResearchJSON.decoder.decode([String: [OwnerFilingWatch.Item]].self, from: data),
              receipts.count <= 20 else { return [:] }
        return receipts
    }

    static func forListing(_ listing: SECListing, checked: OwnerFilingWatch.Item? = nil,
                           retained: [OwnerFilingWatch.Item] = [], now: Date) -> [OwnerFilingWatch.Item] {
        let bundled = verified(entries[listing.id] ?? [], for: listing, now: now)
        let bundledIDs = Set(bundled.map(\.eventId))
        let reports = bundled + verified(retained, for: listing, now: now).filter { !bundledIDs.contains($0.eventId) }
        guard let checked, !verified([checked], for: listing, now: now).isEmpty else { return reports }
        return [checked] + reports.filter { $0.eventId != checked.eventId }
    }

    static func newest(for listing: SECListing, after periodEnd: String?, checked: OwnerFilingWatch.Item? = nil,
                       retained: [OwnerFilingWatch.Item] = [], now: Date)
        -> (item: OwnerFilingWatch.Item, revenue: OwnerFilingWatch.VerifiedRevenue)? {
        forListing(listing, checked: checked, retained: retained, now: now).compactMap { item -> (OwnerFilingWatch.Item, OwnerFilingWatch.VerifiedRevenue)? in
            guard let revenue = item.verifiedRevenue(now: now), revenue.current.periodEnd > (periodEnd ?? "") else { return nil }
            return (item, revenue)
        }.max { ($0.1.current.periodEnd, $0.0.publishedAt) < ($1.1.current.periodEnd, $1.0.publishedAt) }
    }

    static func supports(_ listing: SECListing) -> Bool { listings.contains(listing.id) }

    static func history(for listing: SECListing, now: Date) -> [OwnerFilingWatch.Item] {
        verifiedHistory(historyEntries[historyListing(listing).id] ?? [], for: listing, now: now)
    }

    static func history(for company: ResearchCompany, now: Date) -> [OwnerFilingWatch.Item] {
        let listing = SECListing(symbol: company.symbol, name: company.displayName, cik: company.cik, exchange: "Nasdaq")
        guard curatedHistoryListings.contains(historyListing(listing).id) else { return [] }
        return history(for: listing, now: now)
    }

    // Alphabet's reported operating figures are issuer-level. The archive's original receipts
    // keep their canonical ticker while either independently bound share class can read them.
    private static func historyListing(_ listing: SECListing) -> SECListing {
        guard listing.id == "0001652044:GOOGL:Nasdaq" else { return listing }
        return SECListing(symbol: "GOOG", name: listing.name, cik: listing.cik, exchange: listing.exchange)
    }

    static func verifiedHistory(_ items: [OwnerFilingWatch.Item], for requested: SECListing, now: Date) -> [OwnerFilingWatch.Item] {
        guard requested.valid else { return [] }
        let listing = historyListing(requested)
        guard supports(listing) || curatedHistoryListings.contains(listing.id) else { return [] }
        let releases = verified(items, for: listing, now: now, limit: historyLimit)
        let dates = releases.compactMap { $0.verifiedRevenue(now: now)?.current.periodEnd }
        guard releases.count == items.count, dates.count == releases.count,
              zip(dates, dates.dropFirst()).allSatisfy({ $0.0 > $0.1 }) else { return [] }
        return releases
    }

    static func verified(_ items: [OwnerFilingWatch.Item], for listing: SECListing, now: Date) -> [OwnerFilingWatch.Item] {
        guard supports(listing) else { return [] }
        return verified(items, for: listing, now: now, limit: recentLimit)
    }

    private static func verified(_ items: [OwnerFilingWatch.Item], for listing: SECListing, now: Date,
                                 limit: Int) -> [OwnerFilingWatch.Item] {
        guard listing.valid, (1...limit).contains(items.count),
              Set(items.map(\.eventId)).count == items.count else { return [] }
        return items.filter { item in
            let accession = String(item.eventId.suffix(20))
            guard let revenue = item.verifiedRevenue(now: now) else { return false }
            return item.symbol == listing.symbol && item.eventId == "sec:\(listing.cik):\(accession)"
                && item.status == .filingAvailable && item.versionId == nil && item.noticeKind == .earningsRelease
                && listing.originalURL(item.sourceUrl, accession: accession) != nil
                && revenue.exhibit.absoluteString != item.sourceUrl
        }
    }
}

/// The server's retained listed earnings (sec-listed-earnings-v1), verified with the same rules
/// as the bundled copy.
struct ListedEarningsArchiveReceipt: Decodable {
    let schemaVersion: String
    let releases: [String: SECListingDetailReceipt.LossyStatements<[OwnerFilingWatch.Item]>]

    func validate() throws {
        guard schemaVersion == "sec-listed-earnings-v1", releases.count <= 20 else {
            throw OwnerResearchError.invalidResponse
        }
    }

    func releases(for listing: SECListing, now: Date) -> [OwnerFilingWatch.Item] {
        IncludedListedEarnings.verified(releases[listing.id]?.value ?? [], for: listing, now: now)
    }
}

/// Bundled annual and quarterly revenue mix for a few listings (`Listed-revenue-mix.json`).
/// Decoded and validated on each call.
enum IncludedListedRevenueMix {
    struct Reports: Decodable {
        var annual: OwnerFinancialHistory.RevenueMix? = nil
        var quarterly: OwnerFinancialHistory.RevenueMix? = nil
        var isEmpty: Bool { annual == nil && quarterly == nil }
    }

    private static let data: Data? = {
        guard let url = Bundle.main.url(forResource: "Listed-revenue-mix", withExtension: "json", subdirectory: "IncludedFinancials") else { return nil }
        return try? Data(contentsOf: url)
    }()

    static func reports(for listing: SECListing) -> Reports? {
        data.flatMap { verified($0, for: listing, now: .now) }
    }

    static func verified(_ data: Data, for listing: SECListing, now: Date) -> Reports? {
        guard listing.valid, data.count <= 32_768,
              let entries = try? ResearchJSON.decoder.decode([String: Reports].self, from: data), entries.count <= 16,
              let entry = entries[listing.id] else { return nil }
        func checked(_ report: OwnerFinancialHistory.RevenueMix?, quarterly: Bool) -> OwnerFinancialHistory.RevenueMix? {
            guard let report, (try? report.validate(cik: listing.cik, quarterly: quarterly, now: now)) != nil else { return nil }
            return report
        }
        let result = Reports(annual: checked(entry.annual, quarterly: false), quarterly: checked(entry.quarterly, quarterly: true))
        return result.isEmpty ? nil : result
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
        var filingPeriod: String {
            "\(result.periodEnd):\(result.periodStart):\(result.accession):\(result.basis):\(result.unit)"
        }

        func sameRevenue(as other: Self) -> Bool {
            result.listing.id == other.result.listing.id && filingPeriod == other.filingPeriod
                && result.revenueConcept == other.result.revenueConcept
                && result.revenueNetOfInterest == other.result.revenueNetOfInterest
                && result.reportedRevenue == other.result.reportedRevenue
        }
    }

    struct Industries: Decodable {
        let schemaVersion: String
        let asOf: String
        let sourceUrl: String
        let assignments: [String: SECIndustryPeers.Assignment]

        var options: [ReportedScreenIndustries.Option] {
            let groups = Dictionary(grouping: assignments.values, by: \.code)
            return groups.compactMap { code, members -> ReportedScreenIndustries.Option? in
                members.max { ($0.checkedAt, $0.name) < ($1.checkedAt, $1.name) }.map { latest in
                    .init(code: code, name: latest.name, archivedListings: members.count)
                }
            }.sorted { ($0.name.lowercased(), $0.code) < ($1.name.lowercased(), $1.code) }
        }
    }

    private static let baseline = ReportedScreenCriteria(minimumGrowth: ReportedScreenCriteria.growthRange.lowerBound,
                                                         minimumMargin: ReportedScreenCriteria.marginRange.lowerBound)
    static let archiveReceiptLimit = 18
    private static let archiveByteLimit = 2_400_000
    private static let archiveData = IncludedArchiveDirectory.read(IncludedArchiveDirectory.screens)
    private static let archive = archiveData.map { validatedArchive($0, now: .now) } ?? []
    private static let checkedScreen = IncludedReceiptChecks<ReportedStockScreenReceipt?>()
    private static let listings = IncludedArchiveDirectory.bundled?.listings
        ?? IncludedArchiveDirectory.identities(archive, historyListings: IncludedListedFinancialHistory.listings)
    private static let listingsBySymbol = Dictionary(grouping: listings, by: \.symbol)
    private static let listingsByID = Dictionary(uniqueKeysWithValues: listings.map { ($0.id, $0) })
    private static let listedByPeriod = Dictionary(grouping: archive.filter { $0.criteria == nil }, by: \.period)
        .mapValues { Set($0.flatMap(\.results).map(\.listing.id)) }
    private static let indexedCoverage: [ReportedScreenPeriod: [(metric: ReportedScreenMetric, listings: Set<String>)]]? = {
        guard let directory = IncludedArchiveDirectory.bundled, let ranked = directory.rankedArchive,
              let ranges = ranked.ranges, let coverage = ranked.listingCoverage else { return nil }
        return Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map { period in
            let entries = ReportedScreenMetric.allCases.compactMap { metric -> (metric: ReportedScreenMetric, listings: Set<String>, offset: Int)? in
                let key = indexedKey(metric: metric, period: period, thresholds: false)
                guard let members = coverage[key], let offset = ranges[key]?.offset else { return nil }
                return (metric, Set(members.map { directory.listings[$0].id }), offset)
            }.sorted { $0.offset < $1.offset }
            return (period, entries.map { ($0.metric, $0.listings) })
        })
    }()
    private static let industries: Industries? = {
        guard let url = Bundle.main.url(forResource: "Stock-industries", withExtension: "json", subdirectory: "IncludedFinancials"),
              let data = try? Data(contentsOf: url) else { return nil }
        if let ranked = IncludedArchiveDirectory.bundled?.rankedArchive {
            return validatedIndustries(data, earliest: ranked.earliestReport, covered: Set(ranked.issuers))
        }
        return validatedIndustries(data, in: archive)
    }()
    static let industryOptions = industries?.options ?? []

    static func validatedIndustries(_ data: Data, in archive: [ReportedStockScreenReceipt]) -> Industries? {
        guard let first = archive.compactMap({ OwnerFilingCheckValidator.timestamp($0.asOf) }).min() else { return nil }
        return validatedIndustries(data, earliest: first, covered: Set(archive.flatMap(\.results).map(\.listing.cik)))
    }

    private static func validatedIndustries(_ data: Data, earliest: Date, covered: Set<String>) -> Industries? {
        guard data.count <= 125_000,
              let index = try? ResearchJSON.decoder.decode(Industries.self, from: data),
              index.schemaVersion == "sec-included-screen-industries-v1",
              index.sourceUrl == SECIndustryPeers.source.absoluteString,
              let checked = OwnerFilingCheckValidator.timestamp(index.asOf),
              checked <= earliest, index.assignments.count <= 350 else { return nil }
        let assignments = index.assignments.filter { issuer, assignment in
            covered.contains(issuer) && assignment.valid(issuer: issuer, now: checked)
                && OwnerFilingCheckValidator.timestamp(assignment.checkedAt).map { $0 <= checked } == true
        }
        return .init(schemaVersion: index.schemaVersion, asOf: index.asOf, sourceUrl: index.sourceUrl, assignments: assignments)
    }

    static func validatedArchive(_ data: Data, now: Date) -> [ReportedStockScreenReceipt] {
        guard data.count <= archiveByteLimit,
              let receipts = try? ResearchJSON.decoder.decode([ReportedStockScreenReceipt].self, from: data),
              receipts.count <= archiveReceiptLimit else { return [] }
        return receipts.filter { receipt in
            (receipt.criteria == nil || receipt.criteria == baseline)
                && (try? receipt.validate(metric: receipt.metric, period: receipt.period, now: now,
                                           criteria: receipt.criteria, includesAllResults: true)) != nil
        }
    }

    static func screen(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                       criteria: ReportedScreenCriteria?, industry: String? = nil) -> ReportedStockScreenReceipt? {
        guard criteria?.valid ?? true else { return nil }
        let indexed = indexedReceipt(metric: metric, period: period, thresholds: criteria != nil)
        let needsBaseline = industry != nil && criteria != nil
        let unfiltered = needsBaseline ? indexedReceipt(metric: metric, period: period, thresholds: false) : nil
        let options = industry == nil ? nil : industries
        if let indexed, !needsBaseline || unfiltered != nil {
            return screen(metric: metric, period: period, criteria: criteria, industry: industry, industries: options,
                          in: [indexed] + (unfiltered.map { [$0] } ?? []))
        }
        return screen(metric: metric, period: period, criteria: criteria, industry: industry, industries: options, in: archive)
    }

    static func indexedKey(metric: ReportedScreenMetric, period: ReportedScreenPeriod, thresholds: Bool) -> String {
        "\(metric.rawValue):\(period.rawValue):\(thresholds ? "thresholds" : "ranked")"
    }

    private static func indexedReceipt(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                                       thresholds: Bool) -> ReportedStockScreenReceipt? {
        let key = indexedKey(metric: metric, period: period, thresholds: thresholds)
        return checkedScreen.value(for: key) {
            guard let data = archiveData,
                  let range = IncludedArchiveDirectory.bundled?.rankedArchive?.ranges?[key] else { return nil }
            return decode(data, range: range, metric: metric, period: period, thresholds: thresholds, now: .now)
        }
    }

    static func decode(_ data: Data, range: IncludedArchiveDirectory.ReceiptRange, metric: ReportedScreenMetric,
                       period: ReportedScreenPeriod, thresholds: Bool, now: Date) -> ReportedStockScreenReceipt? {
        let criteria = thresholds ? baseline : nil
        guard data.count <= archiveByteLimit, let bytes = range.range(in: data),
              let receipt = try? ResearchJSON.decoder.decode(ReportedStockScreenReceipt.self, from: data[bytes]),
              receipt.criteria == criteria,
              (try? receipt.validate(metric: metric, period: period, now: now, criteria: criteria, includesAllResults: true)) != nil else { return nil }
        return receipt
    }

    static func screen(metric: ReportedScreenMetric, period: ReportedScreenPeriod, criteria: ReportedScreenCriteria?,
                       industry: String? = nil, industries: Industries? = nil,
                       in archive: [ReportedStockScreenReceipt]) -> ReportedStockScreenReceipt? {
        guard criteria?.valid ?? true,
              let stored = archive.first(where: {
                  $0.metric == metric && $0.period == period && $0.criteria == (criteria == nil ? nil : baseline)
              }) else { return nil }
        let ranked = criteria.map { floor in stored.results.filter { $0.meets(floor) } } ?? stored.results
        let rows: [ReportedStockScreenReceipt.Result]
        let archived: Int
        let considered: Int
        let evaluated: Int
        let schema: String
        if let industry {
            guard let industries, let checked = OwnerFilingCheckValidator.timestamp(stored.asOf) else { return nil }
            let members = industries.assignments.filter { $0.value.code == industry && $0.value.valid(issuer: $0.key, now: checked) }
            guard !members.isEmpty else { return nil }
            rows = ranked.compactMap { row in
                guard let assignment = members[row.listing.cik] else { return nil }
                var scoped = row
                scoped.industryAssignment = assignment
                return scoped
            }
            let unfiltered = archive.first { $0.metric == metric && $0.period == period && $0.criteria == nil }
            archived = members.count
            considered = members.count
            evaluated = unfiltered?.results.filter { members[$0.listing.cik] != nil }.count ?? rows.count
            schema = metric.screenVersion == nil ? "sec-reported-screen-v4" : stored.schemaVersion
        } else {
            rows = ranked
            archived = stored.archivedIssuers
            considered = stored.consideredIssuers
            evaluated = stored.evaluatedListed
            schema = stored.schemaVersion
        }
        return .init(schemaVersion: schema, metric: metric, period: period,
                     catalogRetrievedAt: stored.catalogRetrievedAt, asOf: stored.asOf, oldestPeriodEnd: stored.oldestPeriodEnd,
                     archivedIssuers: archived, consideredIssuers: considered, evaluatedListed: evaluated,
                     matched: rows.count, results: Array(rows.prefix(50)), criteria: criteria, industryCode: industry)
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
        let matches = listingsBySymbol[symbol, default: []]
        let known = Set(matches.map(\.id))
        return matches + FundResearch.listings.filter { $0.symbol == symbol && !known.contains($0.id) }
    }

    static func listing(id: String) -> SECListing? {
        listingsByID[id] ?? FundResearch.listings.first { $0.id == id }
    }

    /// Current SEC directory identities checked November 25, 2026. These companies have
    /// included issuer history even when this exact share class doesn't enter the screener.
    private static let comparisonListings = [
        SECListing(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357", exchange: "Nasdaq"),
        SECListing(symbol: "GOOG", name: "Alphabet Class C", cik: "0001652044", exchange: "Nasdaq"),
        SECListing(symbol: "TSM", name: "Taiwan Semiconductor Manufacturing", cik: "0001046179", exchange: "NYSE"),
    ]

    static func comparisonListing(symbol: String, cik: String? = nil, exchange: String? = nil) -> SECListing? {
        guard cik != nil || exchange != nil else { return nil }
        var seen = Set<String>()
        let matches = (exactListings(symbol: symbol) + comparisonListings).filter { listing in
            listing.symbol == symbol && (cik == nil || listing.cik == cik) && (exchange == nil || listing.exchange == exchange)
                && seen.insert(listing.id).inserted
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func hasFigures(_ listing: SECListing, period: ReportedScreenPeriod) -> Bool {
        if let indexedCoverage { return indexedCoverage[period]?.contains { $0.listings.contains(listing.id) } == true }
        return listedByPeriod[period]?.contains(listing.id) == true
    }

    static func industryPeers(for listing: SECListing) -> SECIndustryPeers? {
        industryPeers(for: listing, industries: industries, in: archive)
    }

    static func industryPeers(for listing: SECListing, industries: Industries?,
                              in archive: [ReportedStockScreenReceipt]) -> SECIndustryPeers? {
        guard listing.valid, let industries, let assignment = industries.assignments[listing.cik],
              let checked = OwnerFilingCheckValidator.timestamp(industries.asOf) else { return nil }
        let annualListings = archive.filter { $0.period == .annual && $0.criteria == nil }.flatMap(\.results).map(\.listing)
        guard annualListings.contains(where: { $0.id == listing.id }) else { return nil }
        var seen: Set<String> = [listing.cik]
        let candidates = annualListings.compactMap { peer -> SECIndustryPeers.Candidate? in
            guard let member = industries.assignments[peer.cik], member.code == assignment.code,
                  seen.insert(peer.cik).inserted else { return nil }
            return .init(listing: peer, assignment: member)
        }.sorted {
            ($0.listing.name.lowercased(), $0.listing.symbol, $0.listing.exchange) <
            ($1.listing.name.lowercased(), $1.listing.symbol, $1.listing.exchange)
        }
        let result = SECIndustryPeers(schemaVersion: "sec-industry-peers-v1", listing: listing, status: .available,
                                      classification: assignment, classificationSourceUrl: industries.sourceUrl,
                                      candidates: Array(candidates.prefix(6)))
        return (try? result.validate(expected: listing, now: checked)) == nil ? nil : result
    }

    static func latestFact(for listing: SECListing, period: ReportedScreenPeriod) -> ListingFact? {
        facts(for: listing, period: period).max {
            ($0.result.periodEnd, $0.result.filedAt, $0.result.accession) < ($1.result.periodEnd, $1.result.filedAt, $1.result.accession)
        }
    }

    static func facts(for listing: SECListing, period: ReportedScreenPeriod) -> [ListingFact] {
        if let candidates = indexedCoverage?[period] {
            let covering = candidates.filter { $0.listings.contains(listing.id) }
            let receipts = covering.compactMap { indexedReceipt(metric: $0.metric, period: period, thresholds: false) }
            let prepared = listingFacts(for: listing, in: receipts)
            if prepared.count == covering.count { return prepared }
        }
        return listingFacts(for: listing, in: archive.filter { $0.period == period && $0.criteria == nil })
    }

    private static func listingFacts(for listing: SECListing, in receipts: [ReportedStockScreenReceipt]) -> [ListingFact] {
        receipts.compactMap { receipt in
            guard let result = receipt.results.first(where: { $0.listing.id == listing.id }) else { return nil }
            return .init(metric: receipt.metric, result: result, checkedAt: receipt.asOf)
        }
    }

    static func comparisonMetrics(for listing: SECListing, period: ReportedScreenPeriod) -> [SECListingDetailReceipt.Metric] {
        let available = facts(for: listing, period: period)
        let revenue = available.map(\.result).max {
            ($0.periodEnd, $0.filedAt, $0.accession) < ($1.periodEnd, $1.filedAt, $1.accession)
        }
        let operating = available.first { $0.metric == .operatingMargin }?.result
        let cash = available.first { $0.metric == .cashFlowMargin }?.result
        let selections: [(OwnerFinancialHistory.Metric.ID, ReportedStockScreenReceipt.Result?, String?)] = [
            (.revenue, revenue, revenue?.revenue),
            (.operatingIncome, operating, operating?.operatingIncome),
            (.cashFlow, cash, cash?.operatingCashFlow),
        ]
        return selections.compactMap { metric, row, amount in
            guard let row, let amount else { return nil }
            let point = OwnerFinancialHistory.Point(value: amount, periodStart: row.periodStart, periodEnd: row.periodEnd,
                                                    form: row.form, filedAt: row.filedAt, accession: row.accession, filingUrl: row.sourceUrl)
            return .init(id: metric.rawValue, label: metric.label, unit: row.unit, accountingBasis: row.basis,
                         points: [point], revenueConcept: metric == .revenue ? row.revenueConcept : nil,
                         revenueNetOfInterest: metric == .revenue ? row.revenueNetOfInterest : nil)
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

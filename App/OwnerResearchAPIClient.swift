//
//  OwnerResearchAPIClient.swift
//  Kea
//
//  The HTTP client for the owner's private research server. One method per `owner/v1/...`,
//  `assistant/v1/...` route (companies, drafts, filings, financials, SEC listings, brokerage, calendar,
//  market data, assistant jobs, analyst desk/memo/chat). Requests carry a bearer session token over an
//  ephemeral URLSession with no cookies, cache or redirects; responses must be JSON, at most 2 MB, and
//  decode with `ResearchJSON.decoder`. Owned by OwnerResearchStore for the life of one connection.
//  Design: docs/design/ios-app.md
//

import Foundation

/// Errors from owner-server calls, mapped from HTTP status (401 auth, 404 unavailable) and URLError.
enum OwnerResearchError: LocalizedError, Equatable {
    case invalidConnection, authenticationRequired, draftUnavailable, invalidResponse, offline, timedOut, serverStatus(Int)
    var errorDescription: String? {
        switch self {
        case .invalidConnection: "Use a loopback owner server or review an imported HTTPS server, with its separate session token."
        case .authenticationRequired: "Reconnect the private owner workspace with its session token."
        case .draftUnavailable: "This brief is unavailable. Open the company's original sources."
        case .invalidResponse: "Kea couldn't verify the response."
        case .offline: "The private owner server is unavailable. Saved research remains separate."
        case .timedOut: "The private owner server did not respond in time."
        case .serverStatus(let status): "The private owner server returned an error (\(status))."
        }
    }
}

extension OwnerResearchAPIClient {
    /// The monitor runs on the server. Reading its receipt does not check SEC or start research.
    func filingWatch() async throws -> OwnerFilingWatch? {
        do {
            return try await get(path: "owner/v1/filing-watch")
        } catch OwnerResearchError.draftUnavailable {
            return nil
        }
    }
}

/// No cookies, shared credentials, HTTP cache or redirects. A server redirect
/// must never forward the private bearer token to another path or authority.
final class OwnerResearchTransport: NSObject, URLSessionTaskDelegate {
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: OwnerResearchTransport(), delegateQueue: nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Memory-only session capability: not Codable, not a cache or persistence key.
/// Drop the client on disconnect. Tokens never enter URL/query/DTO/error output.
final class OwnerResearchAPIClient {
    private let baseURL: URL
    private let sessionToken: String
    private let session: URLSession

    init(address: String, sessionToken: String, session: URLSession? = nil, allowedHTTPSOrigins: [String] = []) throws {
        guard sessionToken.range(of: #"\A[0-9a-fA-F]{64}\z"#, options: .regularExpression) != nil,
              let url = try? OwnerConnectionPolicy.baseURL(address: address, allowedHTTPSOrigins: allowedHTTPSOrigins) else {
            throw OwnerResearchError.invalidConnection
        }
        self.baseURL = url
        self.sessionToken = sessionToken
        self.session = session ?? OwnerResearchTransport.makeSession()
    }

    deinit { session.invalidateAndCancel() }

    // MARK: Companies, drafts and filings
    func companies() async throws -> [ResearchCompany] {
        let response: OwnerCompaniesResponse = try await get(path: "owner/v1/companies")
        try OwnerResearchValidator.validate(response)
        return response.companies.map(\.researchCompany)
    }

    func drafts(symbol: String) async throws -> OwnerDraftListResponse {
        guard ResearchCompanyValidator.validSymbol(symbol) else { throw OwnerResearchError.invalidResponse }
        let response: OwnerDraftListResponse = try await get(path: "owner/v1/drafts", query: [.init(name: "symbol", value: symbol)])
        try OwnerResearchValidator.validate(response, expectedSymbol: symbol)
        return response
    }

    func draft(symbol: String, versionID: String) async throws -> OwnerDraft {
        guard ResearchCompanyValidator.validSymbol(symbol), OwnerResearchValidator.versionID(versionID) else { throw OwnerResearchError.invalidResponse }
        let response: OwnerDraft = try await get(path: "owner/v1/draft", query: [.init(name: "symbol", value: symbol), .init(name: "version_id", value: versionID)])
        try OwnerResearchValidator.validate(response, expectedSymbol: symbol, expectedVersionID: versionID)
        return response
    }

    func filingCheck(symbols: [String], companies: [ResearchCompany]) async throws -> OwnerFilingCheckReceipt {
        _ = try OwnerFilingCheckValidator.groups(symbols: symbols, companies: companies)
        let response: OwnerFilingCheckReceipt = try await get(path: "owner/v1/filings", query: [.init(name: "symbols", value: symbols.joined(separator: ","))])
        try OwnerFilingCheckValidator.validate(response, symbols: symbols, companies: companies)
        return response
    }

    /// Financials capabilities. `Kea-Revenue-Breakdown: 2` stays for older servers; `Kea-Company-Revenue-Mix: 3`
    /// also accepts the Amazon, Meta and Microsoft breakdowns, which this app validates by exact filing.
    static let financialsHeaders = ["Kea-Earnings-Archive": "2", "Kea-Microsoft-Earnings": "1", "Kea-Revenue-Breakdown": "2",
                                    "Kea-Company-Revenue-Mix": "3", "Kea-Financial-History": "2"]

    func financialHistory(company: ResearchCompany, depth: FinancialHistoryDepth = .recent) async throws -> OwnerFinancialHistory {
        guard ResearchCompanyValidator.validSymbol(company.symbol) else { throw OwnerResearchError.invalidResponse }
        var query = [URLQueryItem(name: "symbol", value: company.symbol)]
        if depth == .extended { query.append(.init(name: "history", value: depth.rawValue)) }
        let value: OwnerFinancialHistory = try await get(path: "owner/v1/financials", query: query,
                                                         headers: OwnerResearchAPIClient.financialsHeaders)
        try value.validate(for: company, depth: depth)
        return value
    }

    func issuerHeadlines(symbols: Set<String>) async throws -> IssuerHeadlineReceipt? {
        guard !symbols.isEmpty, symbols.isSubset(of: IssuerHeadlineReceipt.supportedSymbols) else {
            throw OwnerResearchError.invalidResponse
        }
        let candidates = [symbols] + IssuerHeadlineReceipt.earlierPublisherSets.map(symbols.intersection)
        var attempted = Set<Set<String>>()
        for requested in candidates where attempted.insert(requested).inserted {
            if requested.isEmpty {
                let empty = IssuerHeadlineReceipt(schemaVersion: "issuer-news-v1", sources: [], items: [])
                return empty.includingUnavailableSources(symbols)
            }
            do {
                return try await requestHeadlines(requested)?.includingUnavailableSources(symbols)
            } catch OwnerResearchError.serverStatus(400) where !requested.isSubset(of: IssuerHeadlineReceipt.originalSymbols) {
                continue
            }
        }
        throw OwnerResearchError.invalidResponse
    }

    private func requestHeadlines(_ symbols: Set<String>) async throws -> IssuerHeadlineReceipt? {
        do {
            let receipt: IssuerHeadlineReceipt = try await get(path: "owner/v1/issuer-news", query: [
                .init(name: "symbols", value: symbols.sorted().joined(separator: ",")),
            ])
            try receipt.validate(requested: symbols, now: Date())
            return receipt
        } catch OwnerResearchError.draftUnavailable {
            return nil
        }
    }

    // MARK: SEC listings, watch and company references
    func searchSECListings(query: String) async throws -> SECListingSearchReceipt? {
        guard SECListing.validQuery(query) else { throw OwnerResearchError.invalidResponse }
        let receipt: SECListingSearchReceipt? = try await optionalOwnerRead(path: "owner/v1/listings", query: [.init(name: "q", value: query)])
        try receipt?.validate(now: Date())
        return receipt
    }

    private static let revenueHeader = "Kea-Revenue-Concepts"
    private static let listingNoticeHeaders = ["Kea-Listing-Notice-Kinds": "2", revenueHeader: "2"]

    func secListingDetail(_ listing: SECListing) async throws -> SECListingDetailReceipt? {
        guard listing.valid else { throw OwnerResearchError.invalidResponse }
        var headers = Self.listingNoticeHeaders
        headers["Kea-Listing-History"] = "2"
        headers["Kea-Listing-Currency"] = "2"
        let receipt: SECListingDetailReceipt? = try await optionalOwnerRead(path: "owner/v1/listing", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik), .init(name: "exchange", value: listing.exchange)
        ], headers: headers)
        try receipt?.validate(expected: listing, now: Date())
        return receipt
    }

    func listedEarningsArchive() async throws -> ListedEarningsArchiveReceipt? {
        let receipt: ListedEarningsArchiveReceipt? = try await optionalOwnerRead(path: "owner/v1/listed-earnings", query: [])
        try receipt?.validate()
        return receipt
    }

    /// Followed SEC listings and their last checked filings; nil from an older server.
    func listingWatch() async throws -> SECListingWatchReceipt? {
        let receipt: SECListingWatchReceipt? = try await optionalOwnerRead(path: "owner/v1/listing-watch", query: [], headers: Self.listingNoticeHeaders)
        try receipt?.validate(now: Date())
        return receipt
    }

    func listingStatement(_ listing: SECListing, filing: SECListingDetailReceipt.Filing) async throws -> SECListingStatementReceipt? {
        guard listing.valid, SECListingStatementReceipt.comparisonPeriod(filing.form) != nil,
              listing.originalURL(filing.documentUrl, accession: filing.accession) != nil else { throw OwnerResearchError.invalidResponse }
        let receipt: SECListingStatementReceipt? = try await optionalOwnerRead(path: "owner/v1/listing-report", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik),
            .init(name: "exchange", value: listing.exchange), .init(name: "accession", value: filing.accession)
        ], headers: ["Kea-Listing-Currency": "2", Self.revenueHeader: "2"])
        try receipt?.validate(listing: listing, filing: filing, now: Date())
        return receipt
    }

    /// Follows or unfollows one exact listing (idempotent) and returns the whole updated receipt.
    /// nil when the server doesn't support following or can't find the listing (404).
    func setListingWatch(_ listing: SECListing, followed: Bool) async throws -> SECListingWatchReceipt? {
        guard listing.valid else { throw OwnerResearchError.invalidResponse }
        struct Body: Encodable { let symbol: String; let cik: String; let exchange: String; let followed: Bool }
        let body = try JSONEncoder().encode(Body(symbol: listing.symbol, cik: listing.cik, exchange: listing.exchange, followed: followed))
        do {
            let receipt: SECListingWatchReceipt = try await send(method: "POST", path: "owner/v1/listing-watch",
                                                               headers: Self.listingNoticeHeaders, body: body, accepted: [200])
            try receipt.validate(now: Date())
            return receipt
        }
        catch OwnerResearchError.draftUnavailable { return nil }
        catch OwnerQuestionError.conflict { throw SECListingWatchError.limitReached }
        catch OwnerResearchError.serverStatus(let status) where status == 405 || status == 501 { return nil }
        catch OwnerResearchError.serverStatus(503) { throw SECListingWatchError.unavailable }
    }

    func followSECListings(_ listings: [SECListing]) async throws -> SECListingWatchReceipt? {
        guard (1...SECListingWatchReceipt.listingLimit).contains(listings.count), listings.allSatisfy(\.valid),
              Set(listings.map(\.id)).count == listings.count else { throw OwnerResearchError.invalidResponse }
        struct Body: Encodable {
            struct Identity: Encodable { let symbol: String; let cik: String; let exchange: String }
            let listings: [Identity]
        }
        let body = try JSONEncoder().encode(Body(listings: listings.map { .init(symbol: $0.symbol, cik: $0.cik, exchange: $0.exchange) }))
        do {
            let receipt: SECListingWatchReceipt = try await send(method: "POST", path: "owner/v1/listing-watch/batch",
                                                               headers: Self.listingNoticeHeaders, body: body, accepted: [200])
            try receipt.validate(now: .now)
            return receipt
        } catch OwnerResearchError.draftUnavailable { return nil }
        catch OwnerQuestionError.conflict { throw SECListingWatchError.limitReached }
        catch OwnerResearchError.serverStatus(let status) where [400, 405, 501].contains(status) { return nil }
        catch OwnerResearchError.serverStatus(503) { throw SECListingWatchError.unavailable }
    }

    func analystSnapshot(for company: ResearchCompany) async throws -> AnalystWireSnapshot? {
        let receipt: AnalystWireSnapshot? = try await optionalOwnerRead(path: "owner/v1/analyst", query: [.init(name: "symbol", value: company.symbol)])
        try receipt?.validate(expected: company, now: Date())
        return receipt
    }

    func valuationReference(for company: ResearchCompany) async throws -> SECValuationReference? {
        guard SECValuationReference.issuers[company.symbol] == company.cik else { return nil }
        let receipt: SECValuationReference? = try await optionalOwnerRead(path: "owner/v1/valuation-reference", query: [
            .init(name: "symbol", value: company.symbol), .init(name: "cik", value: company.cik),
        ], headers: company.symbol == "TSM" ? ["Kea-Valuation-Reference": "2"] : [:])
        try receipt?.validate(company: company, now: Date())
        return receipt
    }

    func issuerDividends(for company: ResearchCompany) async throws -> IssuerDividendSchedule? {
        guard company.symbol == "TSM", company.cik == "0001046179" else { return nil }
        let receipt: IssuerDividendSchedule? = try await optionalOwnerRead(path: "owner/v1/dividend-schedule", query: [
            .init(name: "symbol", value: company.symbol), .init(name: "cik", value: company.cik),
        ])
        try receipt?.validate(company: company, now: Date())
        return receipt
    }

    func treasuryReference() async throws -> TreasuryReference? {
        try await optionalOwnerRead(path: "owner/v1/treasury-reference", query: [])
    }

    func trailingFinancials(for company: ResearchCompany, listing: SECListing?) async throws -> SECTrailingFinancials? {
        var query = [URLQueryItem(name: "symbol", value: company.symbol), .init(name: "cik", value: company.cik)]
        if let listing {
            guard listing.valid, listing.symbol == company.symbol, listing.cik == company.cik else {
                throw OwnerResearchError.invalidResponse
            }
            query.append(.init(name: "exchange", value: listing.exchange))
        }
        let receipt: SECTrailingFinancials? = try await optionalOwnerRead(path: "owner/v1/trailing-financials", query: query,
                                                                           headers: [Self.revenueHeader: "2"])
        try receipt?.validate(company: company, now: Date())
        return receipt
    }

    /// A wider SEC listing's attributed analyst snapshot, by its exact ticker, issuer and venue. Nil from
    /// an older server (or a 404 for this identity); 503 is a failure.
    /// An exact listing's as-filed Form 4 purchases and sales. Nil when this desk has no ownership history
    /// (an older server, no configured source, or a 404 for this identity); 503 is a failure.
    func listingInsider(_ listing: SECListing) async throws -> SECInsiderHistory? {
        guard listing.valid else { throw OwnerResearchError.invalidResponse }
        let history: SECInsiderHistory? = try await optionalOwnerRead(path: "owner/v1/listing-insider", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik), .init(name: "exchange", value: listing.exchange),
        ])
        try history?.validate(expected: listing, now: Date())
        return history
    }

    func listingAnalyst(_ listing: SECListing) async throws -> SECListingAnalystReceipt? {
        guard listing.valid else { throw OwnerResearchError.invalidResponse }
        let receipt: SECListingAnalystReceipt? = try await optionalOwnerRead(path: "owner/v1/listing-analyst", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik), .init(name: "exchange", value: listing.exchange),
        ])
        _ = try receipt?.snapshot(expected: listing, now: Date())
        return receipt
    }

    func reportedStockScreen(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                             criteria: ReportedScreenCriteria? = nil, industry: String? = nil) async throws -> ReportedStockScreenReceipt? {
        guard !metric.annualOnly || period == .annual else { throw OwnerResearchError.invalidResponse }
        var query = [URLQueryItem(name: "metric", value: metric.rawValue), .init(name: "period", value: period.rawValue)]
        if let criteria {
            guard metric.supportsGrowthAndMargin, criteria.valid else { throw OwnerResearchError.invalidResponse }
            query.append(.init(name: "minimum_growth", value: String(criteria.minimumGrowth)))
            query.append(.init(name: "minimum_margin", value: String(criteria.minimumMargin)))
        }
        if let industry {
            guard SECIndustryPeers.validCode(industry) else { throw OwnerResearchError.invalidResponse }
            query.append(.init(name: "industry", value: industry))
        }
        do {
            let schema = metric.screenVersion ?? (industry == nil ? (criteria == nil ? "2" : "3") : "4")
            let receipt: ReportedStockScreenReceipt? = try await optionalOwnerRead(path: "owner/v1/stock-screen", query: query,
                                                                                   headers: ["Kea-Stock-Screen": schema, Self.revenueHeader: "2"])
            try receipt?.validate(metric: metric, period: period, now: Date(), criteria: criteria, industry: industry)
            return receipt
        } catch OwnerResearchError.serverStatus(400) where metric.annualOnly || metric.screenVersion != nil
            || criteria != nil || industry != nil {
            return nil
        }
    }

    func stockScreenIndustries() async throws -> ReportedScreenIndustries? {
        let receipt: ReportedScreenIndustries? = try await optionalOwnerRead(path: "owner/v1/screen-industries", query: [])
        try receipt?.validate(now: .now)
        return receipt
    }

    func heldSECFilings(_ listings: [HeldSECListing]) async throws -> HeldSECFilingReceipt? {
        guard (1...10).contains(listings.count), Set(listings.map(\.id)).count == listings.count,
              listings.allSatisfy(\.valid) else { throw OwnerResearchError.invalidResponse }
        let query = listings.map { URLQueryItem(name: "listing", value: $0.symbol + "@" + $0.exchange) }
        let receipt: HeldSECFilingReceipt? = try await optionalOwnerRead(path: "owner/v1/holdings-filings", query: query, headers: Self.listingNoticeHeaders)
        try receipt?.validate(expected: listings, now: Date())
        return receipt
    }

    /// For routes an older server may not have: 404, 405 and 501 return nil instead of throwing.
    private func optionalOwnerRead<T: Decodable>(path: String, query: [URLQueryItem], headers: [String: String] = [:]) async throws -> T? {
        do { let receipt: T = try await get(path: path, query: query, headers: headers); return receipt }
        catch OwnerResearchError.draftUnavailable { return nil }
        catch OwnerResearchError.serverStatus(let status) where status == 405 || status == 501 { return nil }
    }

    // MARK: Brokerage
    func brokerageOptions() async throws -> BrokerageConnectionOptions? {
        try await optionalOwnerRead(path: "owner/v1/brokerage-options", query: [])
    }

    func industryPeers(_ listing: SECListing) async throws -> SECIndustryPeers? {
        guard listing.valid else { return nil }
        let receipt: SECIndustryPeers? = try await optionalOwnerRead(path: "owner/v1/industry-peers", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik), .init(name: "exchange", value: listing.exchange)
        ])
        try receipt?.validate(expected: listing, now: .now)
        return receipt
    }

    /// Starts a private, read-only portal after an explicit connection choice. The nil option opens the provider's list.
    func brokerageConnect(broker: BrokerageConnectionOptions.Broker? = nil,
                          reconnectingAccount: String? = nil) async throws -> BrokerageConnectReceipt? {
        let selection: [String: String]
        if let reconnectingAccount {
            guard broker == nil, BrokerageValueHistory.validAccount(reconnectingAccount) else {
                throw OwnerResearchError.invalidResponse
            }
            selection = ["account": reconnectingAccount]
        } else {
            selection = broker.map { ["broker": $0.rawValue] } ?? [:]
        }
        do {
            let receipt: BrokerageConnectReceipt = try await send(method: "POST", path: "owner/v1/brokerage-connect",
                                                                  body: JSONEncoder().encode(selection), accepted: [200])
            _ = try receipt.portal()
            return receipt
        } catch OwnerResearchError.draftUnavailable { return nil }
        catch OwnerResearchError.serverStatus(let code) where code == 405 || code == 501 { return nil }
    }

    func brokeragePortfolio() async throws -> BrokeragePortfolioReceipt? {
        do {
            let receipt: BrokeragePortfolioReceipt = try await get(path: "owner/v1/brokerage")
            try receipt.validate(now: Date())
            return receipt
        } catch OwnerResearchError.draftUnavailable { return nil }
        catch OwnerResearchError.serverStatus(let code) where code == 405 || code == 501 { return nil }
    }

    func brokerageHistory(account: String) async throws -> BrokerageValueHistory? {
        guard BrokerageValueHistory.validAccount(account) else { throw OwnerResearchError.invalidResponse }
        let receipt: BrokerageValueHistory? = try await optionalOwnerRead(path: "owner/v1/brokerage-history", query: [
            .init(name: "account", value: account)
        ])
        try receipt?.validate(account: account, now: Date())
        return receipt
    }

    func brokerageActivity(account: String, window: BrokerageActivity.Window = .latest) async throws -> BrokerageActivity? {
        guard BrokerageValueHistory.validAccount(account) else { throw OwnerResearchError.invalidResponse }
        var query = [URLQueryItem(name: "account", value: account)]
        if let through = window.through {
            query.append(.init(name: "through", value: through))
            query.append(.init(name: "offset", value: String(window.offset)))
        }
        let receipt: BrokerageActivity? = try await optionalOwnerRead(path: "owner/v1/brokerage-activity", query: query)
        try receipt?.validate(account: account, now: Date(), window: window)
        return receipt
    }

    // MARK: Reporting calendar and market data
    func reportingCalendar(symbols: Set<String>) async throws -> IssuerCalendarReceipt? {
        guard !symbols.isEmpty, symbols.isSubset(of: Set(IssuerCalendarReceipt.sourcesBySymbol.keys)) else {
            throw OwnerResearchError.invalidResponse
        }
        let optional = symbols.intersection(["NVDA", "MSFT"] + IssuerCalendarReceipt.listedIssuers.map(\.symbol))
        let reports = symbols.subtracting(optional)
        if optional.isEmpty { return try await issuerSchedule(reports) }

        // Each added source is optional so an older server can still return the schedules it supports.
        async let reportSchedule = issuerSchedule(reports)
        async let optionalSchedules = withTaskGroup(of: IssuerCalendarReceipt?.self) { group in
            for symbol in optional {
                group.addTask { try? await self.issuerSchedule([symbol]) }
            }
            return await group.reduce(into: [IssuerCalendarReceipt]()) { receipts, receipt in
                if let receipt { receipts.append(receipt) }
            }
        }
        let receipts = try await [reportSchedule].compactMap { $0 } + optionalSchedules
        try Task.checkCancellation()
        return combinedSchedule(receipts, requested: symbols)
    }

    private func combinedSchedule(_ receipts: [IssuerCalendarReceipt], requested symbols: Set<String>) -> IssuerCalendarReceipt? {
        guard !receipts.isEmpty else { return nil }
        let sources = receipts.flatMap(\.sources)
        let missing = symbols.subtracting(sources.map(\.symbol)).sorted().compactMap { symbol in
            IssuerCalendarReceipt.sourcesBySymbol[symbol].map {
                IssuerCalendarReceipt.Source(symbol: symbol, sourceUrl: $0, status: .unavailable, checkedAt: nil)
            }
        }
        let events = receipts.flatMap(\.events).sorted {
            ($0.startsAt, $0.id) < ($1.startsAt, $1.id)
        }
        return IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1",
                                     sources: (sources + missing).sorted { $0.symbol < $1.symbol }, events: events)
    }

    private func issuerSchedule(_ symbols: Set<String>) async throws -> IssuerCalendarReceipt? {
        guard !symbols.isEmpty else { return nil }
        do {
            let receipt: IssuerCalendarReceipt = try await get(path: "owner/v1/reporting-calendar", query: [
                .init(name: "symbols", value: symbols.sorted().joined(separator: ",")),
            ])
            try receipt.validate(requested: symbols, now: Date())
            return receipt
        } catch OwnerResearchError.draftUnavailable { return nil }
    }

    /// Private market read (docs/PRIVATE-MARKET-DATA.md): one ticker and range, validated
    /// against exactly what was asked. Same session, authority and byte bound as Financials.
    func market(symbol: String, range: MarketRange) async throws -> MarketSnapshot {
        guard ResearchCompanyValidator.validSymbol(symbol) else { throw OwnerResearchError.invalidResponse }
        let wire: MarketWire = try await get(path: "owner/v1/market/\(symbol)", query: [.init(name: "range", value: range.rawValue)])
        do { return try MarketSnapshotValidator.validate(wire, symbol: symbol, range: range) }
        catch { throw OwnerResearchError.invalidResponse }
    }

    func marketQuotes(symbols: [String]) async throws -> [MarketSnapshot]? {
        guard (1...ResearchCompany.initial.count).contains(symbols.count), Set(symbols).count == symbols.count,
              symbols.allSatisfy(ResearchCompanyValidator.validSymbol) else { throw OwnerResearchError.invalidResponse }
        let batch: MarketQuoteBatch? = try await optionalOwnerRead(path: "owner/v1/quotes", query: [
            .init(name: "symbols", value: symbols.joined(separator: ","))
        ])
        do { return try batch?.snapshots(for: symbols, now: Date()) }
        catch { throw OwnerResearchError.invalidResponse }
    }

    func marketBenchmark(range: MarketRange, fund: MarketBenchmark.Fund = .spy) async throws -> MarketSnapshot? {
        // Default requests still work with desks that shipped only SPY.
        var query = [URLQueryItem(name: "range", value: range.rawValue)]
        if fund != .spy { query.append(.init(name: "symbol", value: fund.rawValue)) }
        let wire: MarketWire? = try await optionalOwnerRead(path: "owner/v1/market-benchmark", query: query)
        guard let wire else { return nil }
        do { return try MarketSnapshotValidator.validate(wire, symbol: fund.rawValue, range: range) }
        catch { throw OwnerResearchError.invalidResponse }
    }

    /// A wider SEC listing's price for one range, by its exact ticker, issuer and venue. Nil when
    /// this private desk can't serve one (an older server, or a 404 for this identity).
    func listingMarket(_ listing: SECListing, range: MarketRange) async throws -> SECListingMarketReceipt? {
        guard listing.valid else { throw OwnerResearchError.invalidResponse }
        let receipt: SECListingMarketReceipt? = try await optionalOwnerRead(path: "owner/v1/listing-market", query: [
            .init(name: "symbol", value: listing.symbol), .init(name: "cik", value: listing.cik),
            .init(name: "exchange", value: listing.exchange), .init(name: "range", value: range.rawValue),
        ])
        _ = try receipt?.snapshot(expected: listing, range: range, now: Date())
        return receipt
    }

    /// Latest trades for up to ten held tickers and venues. Nothing about the account, quantity or
    /// cost is sent. Nil on an older server.
    func listingQuotes(_ listings: [HeldSECListing]) async throws -> SECListingQuoteReceipt? {
        guard (1...SECListingQuoteReceipt.limit).contains(listings.count), Set(listings.map(\.id)).count == listings.count,
              listings.allSatisfy(\.valid) else { throw OwnerResearchError.invalidResponse }
        let query = listings.map { URLQueryItem(name: "listing", value: $0.symbol + "@" + $0.exchange) }
        let receipt: SECListingQuoteReceipt? = try await optionalOwnerRead(path: "owner/v1/listing-quotes", query: query)
        _ = try receipt?.quotes(expected: listings, now: Date())
        return receipt
    }

    // MARK: Issuer-specific reports
    func tsmQuarterReport() async throws -> OwnerTSMQuarterReport {
        let value: OwnerTSMQuarterReport = try await get(path: "owner/v1/quarter-report", query: [.init(name: "symbol", value: "TSM")])
        try value.validate()
        return value
    }

    func antAnnualReport() async throws -> OwnerANTAnnualReport {
        let value: OwnerANTAnnualReport = try await get(path: "owner/v1/annual-report", query: [.init(name: "symbol", value: "ANT")])
        try value.validate()
        return value
    }

    func antQuarterlyProspectus() async throws -> OwnerProspectusFinancials? {
        let value: OwnerProspectusFinancials? = try await optionalOwnerRead(
            path: "owner/v1/prospectus-financials", query: [.init(name: "symbol", value: "ANT")])
        try value?.validate()
        return value
    }

    // MARK: Optional private assistant (docs/PRIVATE-ASSISTANT-API.md)
    //
    // Same memory-only session, authority, no-redirect transport and byte bound as the reads.
    // Nothing here is called by connecting, opening or reloading; only by explicit actions.

    /// A server without the assistant capability answers 404: read and source paths only.
    func assistantCapabilities() async throws -> OwnerAssistantCapabilities {
        do {
            let value: OwnerAssistantCapabilities = try await get(path: "assistant/v1/capabilities")
            try OwnerQuestionValidator.capabilities(value)
            return value
        } catch OwnerResearchError.draftUnavailable {
            return .absent
        }
    }

    func submitQuestion(_ submission: OwnerQuestionSubmission) async throws -> OwnerAssistantJob {
        guard OwnerQuestionValidator.lowercaseUUID(submission.requestId), ResearchCompanyValidator.validSymbol(submission.symbol),
              OwnerResearchValidator.versionID(submission.versionId), OwnerQuestionValidator.question(submission.question) == submission.question else {
            throw OwnerQuestionError.invalidQuestion
        }
        return try await post(path: "assistant/v1/questions", body: submission)
    }

    func submitResearch(_ submission: OwnerResearchSubmission) async throws -> OwnerAssistantJob {
        guard OwnerQuestionValidator.lowercaseUUID(submission.requestId), ResearchCompanyValidator.validSymbol(submission.symbol),
              !submission.filingId.isEmpty, submission.filingId.utf8.count <= 200,
              submission.previousVersionId.map(OwnerResearchValidator.versionID) ?? true else {
            throw OwnerResearchError.invalidResponse
        }
        return try await post(path: "assistant/v1/research", body: submission)
    }

    func assistantJob(id: String) async throws -> OwnerAssistantJob {
        guard OwnerQuestionValidator.lowercaseUUID(id) else { throw OwnerResearchError.invalidResponse }
        return try await get(path: "assistant/v1/jobs", query: [.init(name: "job_id", value: id)])
    }

    // MARK: Analyst (analyst-desk-v1)

    func analystDesk() async throws -> AnalystDesk? {
        try await optionalOwnerRead(path: "owner/v1/analyst-desk", query: [])
    }

    func analystMemo(ticker: String) async throws -> AnalystMemo? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        return try await optionalOwnerRead(path: "owner/v1/analyst-memo", query: [.init(name: "ticker", value: ticker)])
    }

    func startAnalystRun(ticker: String, cik: String?) async throws -> AnalystRun? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        struct Body: Encodable { let ticker: String; let cik: String? }
        let body = try JSONEncoder().encode(Body(ticker: ticker, cik: cik))
        let envelope: AnalystRunEnvelope = try await send(method: "POST", path: "owner/v1/analyst-runs", body: body, accepted: [200, 202])
        return envelope.run
    }

    func analystRun(ticker: String) async throws -> AnalystRun? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        let envelope: AnalystRunEnvelope? = try await optionalOwnerRead(path: "owner/v1/analyst-runs", query: [.init(name: "ticker", value: ticker)])
        return envelope?.run
    }

    func analystChat(messages: [AnalystChatTurn], focus: String?) async throws -> AnalystChatReply? {
        struct Body: Encodable { let messages: [AnalystChatTurn]; let ticker: String? }
        // The server accepts request bodies up to 4,096 bytes: keep the latest turns, trim Kea's own.
        var turns = messages.suffix(6).map { turn in
            turn.role == "assistant" && turn.text.count > 350 ? AnalystChatTurn(role: turn.role, text: String(turn.text.prefix(350))) : turn
        }
        var body = try JSONEncoder().encode(Body(messages: turns, ticker: focus))
        while body.count > 3_900, turns.count > 1 {
            turns.removeFirst()
            body = try JSONEncoder().encode(Body(messages: turns, ticker: focus))
        }
        guard body.count <= 4_096 else { throw OwnerResearchError.invalidResponse }
        let envelope: AnalystChatEnvelope = try await send(method: "POST", path: "owner/v1/analyst-chat", body: body, accepted: [200])
        let reply = envelope.reply
        return envelope.status == "offline" && reply.status == nil
            ? AnalystChatReply(text: reply.text, actions: reply.actions, suggestions: reply.suggestions, status: "offline") : reply
    }

    func analystTrace(ticker: String) async throws -> AnalystTrace? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        return try await optionalOwnerRead(path: "owner/v1/analyst-trace", query: [.init(name: "ticker", value: ticker)])
    }

    func analystNews(ticker: String) async throws -> AnalystNewsScan? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        return try await optionalOwnerRead(path: "owner/v1/analyst-news", query: [.init(name: "ticker", value: ticker)])
    }

    func startAnalystNews(ticker: String, cik: String?) async throws -> AnalystNewsScan? {
        guard Self.validTicker(ticker) else { throw OwnerResearchError.invalidResponse }
        struct Body: Encodable { let ticker: String; let cik: String? }
        let body = try JSONEncoder().encode(Body(ticker: ticker, cik: cik))
        do {
            let scan: AnalystNewsScan = try await send(method: "POST", path: "owner/v1/analyst-news", body: body, accepted: [200, 202])
            return scan
        } catch OwnerResearchError.serverStatus(let status) where status == 405 || status == 501 { return nil }
    }

    func analystLenses() async throws -> AnalystLenses? {
        try await optionalOwnerRead(path: "owner/v1/analyst-lenses", query: [])
    }

    // MARK: HTTP
    private static func validTicker(_ ticker: String) -> Bool {
        (1...10).contains(ticker.count) && ticker.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }

    private func post<Body: Encodable, T: Decodable>(path: String, body: Body) async throws -> T {
        let encoded = try JSONEncoder().encode(body)
        guard encoded.count <= 8_192 else { throw OwnerResearchError.invalidResponse }
        do {
            return try await send(method: "POST", path: path, body: encoded, accepted: [200, 202])
        } catch OwnerResearchError.draftUnavailable {
            throw OwnerQuestionError.unavailable
        }
    }

    private func get<T: Decodable>(path: String, query: [URLQueryItem] = [], headers: [String: String] = [:]) async throws -> T {
        try await send(method: "GET", path: path, query: query, headers: headers, accepted: [200])
    }

    /// The single request path. Adds the bearer token, enforces status, JSON MIME type and a 2 MB body cap
    /// while streaming, rejects a response whose URL differs from the request, and maps URLError to
    /// `offline`/`timedOut`. A POST 409 becomes `OwnerQuestionError.conflict`. Analyst chat gets 60 s, others 15 s.
    private func send<T: Decodable>(method: String, path: String, query: [URLQueryItem] = [],
                                     headers: [String: String] = [:], body: Data? = nil, accepted: Set<Int>) async throws -> T {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { throw OwnerResearchError.invalidConnection }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw OwnerResearchError.invalidConnection }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: path.hasSuffix("analyst-chat") ? 60 : 15)
        request.httpMethod = method
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + sessionToken, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.url == url else { throw OwnerResearchError.invalidResponse }
            switch http.statusCode {
            case let status where accepted.contains(status): break
            case 401: throw OwnerResearchError.authenticationRequired
            case 404: throw OwnerResearchError.draftUnavailable
            case 409 where method == "POST": throw OwnerQuestionError.conflict
            default: throw OwnerResearchError.serverStatus(http.statusCode)
            }
            guard http.mimeType?.lowercased() == "application/json", response.expectedContentLength <= 2_000_000 else { throw OwnerResearchError.invalidResponse }
            var bounded = Data()
            for try await byte in bytes {
                guard bounded.count < 2_000_000 else { throw OwnerResearchError.invalidResponse }
                bounded.append(byte)
            }
            data = bounded
        }
        catch is CancellationError { throw CancellationError() }
        catch let error as OwnerResearchError { throw error }
        catch let error as OwnerQuestionError { throw error }
        catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw OwnerResearchError.timedOut
            default: throw OwnerResearchError.offline
            }
        } catch { throw OwnerResearchError.invalidResponse }
        do { return try ResearchJSON.decoder.decode(T.self, from: data) }
        catch { throw OwnerResearchError.invalidResponse }
    }
}

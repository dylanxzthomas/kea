//
//  OwnerResearchStore.swift
//  Kea
//
//  The app's connection to the owner's private research server (or, for signed-in members, the public
//  analyst route). `OwnerResearchStore` owns the connection and session id, the company registry, brief
//  lists and the selected brief, saved briefs on disk (OwnerResearchPersistence), and one `read...` method
//  per server read with validation, session checks, de-duplicated in-flight reads and short caches.
//  `OwnerResearchLoaders` is the injectable set of calls, built from `OwnerResearchAPIClient` in the app
//  and from fakes in tests. Created once in KeaApp and injected as an environment object.
//  Design: docs/design/ios-app.md
//

import Foundation
import Combine

/// Every server call the store can make, as closures. Optional members are features an older or
/// member-only server may lack; a nil loader makes the matching `read...` return nil or throw unavailable.
struct OwnerResearchLoaders {
    var companies: () async throws -> [ResearchCompany]
    var drafts: (String) async throws -> OwnerDraftListResponse
    var draft: (String, String) async throws -> OwnerDraft
    var filings: (([String], [ResearchCompany]) async throws -> OwnerFilingCheckReceipt)?
    var filingWatch: (() async throws -> OwnerFilingWatch?)?
    var financialHistory: ((ResearchCompany) async throws -> OwnerFinancialHistory)?
    var extendedFinancialHistory: ((ResearchCompany) async throws -> OwnerFinancialHistory)?
    var valuationReference: ((ResearchCompany) async throws -> SECValuationReference?)?
    var issuerDividends: ((ResearchCompany) async throws -> IssuerDividendSchedule?)?
    var treasuryReference: (() async throws -> TreasuryReference?)?
    var trailingFinancials: ((ResearchCompany, SECListing?) async throws -> SECTrailingFinancials?)?
    var tsmQuarterReport: (() async throws -> OwnerTSMQuarterReport)?
    var antAnnualReport: (() async throws -> OwnerANTAnnualReport)?
    var antQuarterlyProspectus: (() async throws -> OwnerProspectusFinancials?)?
    var market: ((String, MarketRange) async throws -> MarketSnapshot)?
    var marketBenchmark: ((MarketRange, MarketBenchmark.Fund) async throws -> MarketSnapshot?)?
    var marketQuotes: (([String]) async throws -> [MarketSnapshot]?)?
    var listingMarket: ((SECListing, MarketRange) async throws -> SECListingMarketReceipt?)?
    var listingQuotes: (([HeldSECListing]) async throws -> SECListingQuoteReceipt?)?
    var secListingSearch: ((String) async throws -> SECListingSearchReceipt?)?
    var secListingDetail: ((SECListing) async throws -> SECListingDetailReceipt?)?
    var listedEarningsArchive: (() async throws -> ListedEarningsArchiveReceipt?)?
    var industryPeers: ((SECListing) async throws -> SECIndustryPeers?)?
    var listingWatch: (() async throws -> SECListingWatchReceipt?)?
    var listingStatement: ((SECListing, SECListingDetailReceipt.Filing) async throws -> SECListingStatementReceipt?)?
    var setListingWatch: ((SECListing, Bool) async throws -> SECListingWatchReceipt?)?
    var followSECListings: (([SECListing]) async throws -> SECListingWatchReceipt?)?
    var analystSnapshot: ((ResearchCompany) async throws -> AnalystWireSnapshot?)?
    var listingAnalyst: ((SECListing) async throws -> SECListingAnalystReceipt?)?
    var listingInsider: ((SECListing) async throws -> SECInsiderHistory?)?
    var reportedStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod) async throws -> ReportedStockScreenReceipt?)?
    var filteredStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod, ReportedScreenCriteria) async throws -> ReportedStockScreenReceipt?)?
    var industryStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod, ReportedScreenCriteria?, String) async throws -> ReportedStockScreenReceipt?)?
    var stockScreenIndustries: (() async throws -> ReportedScreenIndustries?)?
    var heldSECFilings: (([HeldSECListing]) async throws -> HeldSECFilingReceipt?)?
    var brokeragePortfolio: (() async throws -> BrokeragePortfolioReceipt?)?
    var brokerageHistory: ((String) async throws -> BrokerageValueHistory?)?
    var brokerageActivity: ((String, BrokerageActivity.Window) async throws -> BrokerageActivity?)?
    var brokerageConnect: (() async throws -> BrokerageConnectReceipt?)?
    var brokerageOptions: (() async throws -> BrokerageConnectionOptions?)?
    var brokerageConnectFor: ((BrokerageConnectionOptions.Broker) async throws -> BrokerageConnectReceipt?)?
    var brokerageReconnect: ((String) async throws -> BrokerageConnectReceipt?)?
    var issuerHeadlines: ((Set<String>) async throws -> IssuerHeadlineReceipt?)?
    var reportingCalendar: ((Set<String>) async throws -> IssuerCalendarReceipt?)?
    /// Optional private assistant. Only explicit question and research actions use it.
    var assistant: OwnerAssistantTransport?
    /// The researched analyst: published calls, new analyses and conversation.
    var analyst: OwnerAnalystTransport?

    init(client: OwnerResearchAPIClient) {
        companies = { try await client.companies() }
        drafts = { try await client.drafts(symbol: $0) }
        draft = { try await client.draft(symbol: $0, versionID: $1) }
        filings = { try await client.filingCheck(symbols: $0, companies: $1) }
        filingWatch = { try await client.filingWatch() }
        financialHistory = { try await client.financialHistory(company: $0) }
        extendedFinancialHistory = { try await client.financialHistory(company: $0, depth: .extended) }
        valuationReference = { try await client.valuationReference(for: $0) }
        issuerDividends = { try await client.issuerDividends(for: $0) }
        treasuryReference = { try await client.treasuryReference() }
        trailingFinancials = { try await client.trailingFinancials(for: $0, listing: $1) }
        tsmQuarterReport = { try await client.tsmQuarterReport() }
        antAnnualReport = { try await client.antAnnualReport() }
        antQuarterlyProspectus = { try await client.antQuarterlyProspectus() }
        market = { try await client.market(symbol: $0, range: $1) }
        marketBenchmark = { try await client.marketBenchmark(range: $0, fund: $1) }
        marketQuotes = { try await client.marketQuotes(symbols: $0) }
        listingMarket = { try await client.listingMarket($0, range: $1) }
        listingQuotes = { try await client.listingQuotes($0) }
        secListingSearch = { try await client.searchSECListings(query: $0) }
        secListingDetail = { try await client.secListingDetail($0) }
        listedEarningsArchive = { try await client.listedEarningsArchive() }
        industryPeers = { try await client.industryPeers($0) }
        listingWatch = { try await client.listingWatch() }
        listingStatement = { try await client.listingStatement($0, filing: $1) }
        setListingWatch = { try await client.setListingWatch($0, followed: $1) }
        followSECListings = { try await client.followSECListings($0) }
        analystSnapshot = { try await client.analystSnapshot(for: $0) }
        listingAnalyst = { try await client.listingAnalyst($0) }
        listingInsider = { try await client.listingInsider($0) }
        reportedStockScreen = { try await client.reportedStockScreen(metric: $0, period: $1) }
        filteredStockScreen = { try await client.reportedStockScreen(metric: $0, period: $1, criteria: $2) }
        industryStockScreen = { try await client.reportedStockScreen(metric: $0, period: $1, criteria: $2, industry: $3) }
        stockScreenIndustries = { try await client.stockScreenIndustries() }
        heldSECFilings = { try await client.heldSECFilings($0) }
        brokeragePortfolio = { try await client.brokeragePortfolio() }
        brokerageHistory = { try await client.brokerageHistory(account: $0) }
        brokerageActivity = { try await client.brokerageActivity(account: $0, window: $1) }
        brokerageConnect = { try await client.brokerageConnect() }
        brokerageOptions = { try await client.brokerageOptions() }
        brokerageConnectFor = { try await client.brokerageConnect(broker: $0) }
        brokerageReconnect = { try await client.brokerageConnect(reconnectingAccount: $0) }
        issuerHeadlines = { try await client.issuerHeadlines(symbols: $0) }
        reportingCalendar = { try await client.reportingCalendar(symbols: $0) }
        assistant = OwnerAssistantTransport(
            capabilities: { try await client.assistantCapabilities() },
            submitQuestion: { try await client.submitQuestion($0) },
            submitResearch: { try await client.submitResearch($0) },
            job: { try await client.assistantJob(id: $0) })
        analyst = OwnerAnalystTransport(
            desk: { try await client.analystDesk() },
            memo: { try await client.analystMemo(ticker: $0) },
            startRun: { try await client.startAnalystRun(ticker: $0, cik: $1) },
            run: { try await client.analystRun(ticker: $0) },
            chat: { try await client.analystChat(messages: $0, focus: $1) },
            trace: { try await client.analystTrace(ticker: $0) },
            news: { try await client.analystNews(ticker: $0) },
            startNews: { try await client.startAnalystNews(ticker: $0, cik: $1) },
            lenses: { try await client.analystLenses() })
    }

    init(companies: @escaping () async throws -> [ResearchCompany],
         drafts: @escaping (String) async throws -> OwnerDraftListResponse,
         draft: @escaping (String, String) async throws -> OwnerDraft,
         filings: (([String], [ResearchCompany]) async throws -> OwnerFilingCheckReceipt)? = nil,
         financialHistory: ((ResearchCompany) async throws -> OwnerFinancialHistory)? = nil,
         extendedFinancialHistory: ((ResearchCompany) async throws -> OwnerFinancialHistory)? = nil,
         valuationReference: ((ResearchCompany) async throws -> SECValuationReference?)? = nil,
         issuerDividends: ((ResearchCompany) async throws -> IssuerDividendSchedule?)? = nil,
         treasuryReference: (() async throws -> TreasuryReference?)? = nil,
         trailingFinancials: ((ResearchCompany, SECListing?) async throws -> SECTrailingFinancials?)? = nil,
         tsmQuarterReport: (() async throws -> OwnerTSMQuarterReport)? = nil,
         antAnnualReport: (() async throws -> OwnerANTAnnualReport)? = nil,
         antQuarterlyProspectus: (() async throws -> OwnerProspectusFinancials?)? = nil,
         filingWatch: (() async throws -> OwnerFilingWatch?)? = nil,
         market: ((String, MarketRange) async throws -> MarketSnapshot)? = nil,
         marketBenchmark: ((MarketRange, MarketBenchmark.Fund) async throws -> MarketSnapshot?)? = nil,
         marketQuotes: (([String]) async throws -> [MarketSnapshot]?)? = nil,
         listingMarket: ((SECListing, MarketRange) async throws -> SECListingMarketReceipt?)? = nil,
         listingQuotes: (([HeldSECListing]) async throws -> SECListingQuoteReceipt?)? = nil,
         secListingSearch: ((String) async throws -> SECListingSearchReceipt?)? = nil,
         secListingDetail: ((SECListing) async throws -> SECListingDetailReceipt?)? = nil,
         listedEarningsArchive: (() async throws -> ListedEarningsArchiveReceipt?)? = nil,
         industryPeers: ((SECListing) async throws -> SECIndustryPeers?)? = nil,
         listingWatch: (() async throws -> SECListingWatchReceipt?)? = nil,
         listingStatement: ((SECListing, SECListingDetailReceipt.Filing) async throws -> SECListingStatementReceipt?)? = nil,
         setListingWatch: ((SECListing, Bool) async throws -> SECListingWatchReceipt?)? = nil,
         followSECListings: (([SECListing]) async throws -> SECListingWatchReceipt?)? = nil,
         analystSnapshot: ((ResearchCompany) async throws -> AnalystWireSnapshot?)? = nil,
         listingAnalyst: ((SECListing) async throws -> SECListingAnalystReceipt?)? = nil,
         listingInsider: ((SECListing) async throws -> SECInsiderHistory?)? = nil,
         reportedStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod) async throws -> ReportedStockScreenReceipt?)? = nil,
         filteredStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod, ReportedScreenCriteria) async throws -> ReportedStockScreenReceipt?)? = nil,
         industryStockScreen: ((ReportedScreenMetric, ReportedScreenPeriod, ReportedScreenCriteria?, String) async throws -> ReportedStockScreenReceipt?)? = nil,
         stockScreenIndustries: (() async throws -> ReportedScreenIndustries?)? = nil,
         heldSECFilings: (([HeldSECListing]) async throws -> HeldSECFilingReceipt?)? = nil,
         brokeragePortfolio: (() async throws -> BrokeragePortfolioReceipt?)? = nil,
         brokerageHistory: ((String) async throws -> BrokerageValueHistory?)? = nil,
         brokerageActivity: ((String, BrokerageActivity.Window) async throws -> BrokerageActivity?)? = nil,
         brokerageConnect: (() async throws -> BrokerageConnectReceipt?)? = nil,
         brokerageOptions: (() async throws -> BrokerageConnectionOptions?)? = nil,
         brokerageConnectFor: ((BrokerageConnectionOptions.Broker) async throws -> BrokerageConnectReceipt?)? = nil,
         brokerageReconnect: ((String) async throws -> BrokerageConnectReceipt?)? = nil,
         issuerHeadlines: ((Set<String>) async throws -> IssuerHeadlineReceipt?)? = nil,
         reportingCalendar: ((Set<String>) async throws -> IssuerCalendarReceipt?)? = nil,
         assistant: OwnerAssistantTransport? = nil) {
        self.market = market
        self.marketBenchmark = marketBenchmark
        self.marketQuotes = marketQuotes
        self.listingMarket = listingMarket
        self.listingQuotes = listingQuotes
        self.secListingSearch = secListingSearch
        self.secListingDetail = secListingDetail
        self.listedEarningsArchive = listedEarningsArchive
        self.industryPeers = industryPeers
        self.listingWatch = listingWatch
        self.listingStatement = listingStatement
        self.setListingWatch = setListingWatch
        self.followSECListings = followSECListings
        self.analystSnapshot = analystSnapshot
        self.listingAnalyst = listingAnalyst
        self.listingInsider = listingInsider
        self.reportedStockScreen = reportedStockScreen
        self.filteredStockScreen = filteredStockScreen
        self.industryStockScreen = industryStockScreen
        self.stockScreenIndustries = stockScreenIndustries
        self.heldSECFilings = heldSECFilings
        self.brokeragePortfolio = brokeragePortfolio
        self.brokerageHistory = brokerageHistory
        self.brokerageActivity = brokerageActivity
        self.brokerageConnect = brokerageConnect
        self.brokerageOptions = brokerageOptions
        self.brokerageConnectFor = brokerageConnectFor
        self.brokerageReconnect = brokerageReconnect
        self.issuerHeadlines = issuerHeadlines
        self.reportingCalendar = reportingCalendar
        self.companies = companies; self.drafts = drafts; self.draft = draft; self.filings = filings; self.assistant = assistant
        self.financialHistory = financialHistory
        self.extendedFinancialHistory = extendedFinancialHistory
        self.valuationReference = valuationReference
        self.issuerDividends = issuerDividends
        self.treasuryReference = treasuryReference
        self.trailingFinancials = trailingFinancials
        self.tsmQuarterReport = tsmQuarterReport
        self.antAnnualReport = antAnnualReport
        self.antQuarterlyProspectus = antQuarterlyProspectus
        self.filingWatch = filingWatch
    }
}

/// Independent owner workspace. Connecting, opening and refreshing only read
/// retained drafts. Separate assistant stores require an explicit user action;
/// none of the connection, reload or reading paths submits generation.
@MainActor
final class OwnerResearchStore: ObservableObject {
    enum Connection: Equatable { case disconnected, connecting, connected, failed(String) }
    enum DetailPhase: Equatable { case idle, loading, loaded, failed(String) }

    static let prioritySymbols = ["NVDA", "ANT", "AAPL", "TSM", "GOOG"]
    @Published private(set) var connection = Connection.disconnected
    @Published private(set) var server = "http://127.0.0.1:8788"
    @Published private(set) var companies = ResearchCompany.initial
    @Published private(set) var listings: [String: OwnerDraftListResponse] = [:]
    @Published private(set) var loadingSymbols: Set<String> = []
    @Published private(set) var listErrors: [String: String] = [:]
    @Published private(set) var selectedDraft: OwnerDraft?
    @Published private(set) var detailPhase = DetailPhase.idle
    @Published private(set) var requestedDraftID: String?
    /// A version is issuer-level; aliases still require their own unchanged company wrapper.
    @Published private(set) var requestedDraftSymbol: String?
    @Published private(set) var saved: [OwnerSavedSnapshot] = []
    @Published private(set) var persistenceWarning: String?
    /// Presentation can bind a pinned unsaved draft to the exact connection
    /// session, including reconnects to the same address with another token.
    @Published private(set) var sessionID = UUID()
    @Published private(set) var readAccessRevision = 0
    /// Memory-only checks survive workspace presentation changes, never owner sessions.
    let filingChecks: OwnerFilingCheckStore
    /// Memory-only questions about exact versions; cleared with the owner session.
    let questions: OwnerQuestionStore
    /// Explicit filing requests retain their exact identities across workspace closes.
    let researchJobs: OwnerResearchJobStore
    /// Local metadata only, separate from immutable saves and public reading data.
    let returnLedger: OwnerReturnLedger
    @Published private(set) var returnOrigin: String?
    /// Metadata only. Credential bytes never enter published state, defaults or reading files.
    @Published private(set) var rememberedConnectionOrigin: String?
    @Published private(set) var rememberedConnectionWarning: String?
    /// Receives validated monitor reads for the active private session.
    var didReadFilingWatch: ((OwnerFilingWatch, UUID) -> Void)?
    var didReadListingWatch: ((SECListingWatchReceipt, UUID, Int) -> Void)?
    @Published private(set) var currentFilingWatch: OwnerFilingWatch?
    var didReadMarketQuote: ((MarketSnapshot, SECListing?, UUID) -> Void)?

    private let files: ResearchFileStore
    private let connectionVault: OwnerConnectionVault
    private let factory: (String, String) throws -> OwnerResearchLoaders
    private let remoteFactory: (String, String, String) throws -> OwnerResearchLoaders
    private let now: () -> Date
    private var loaders: OwnerResearchLoaders?
    private struct FinancialHistoryCacheKey: Hashable {
        let company: ResearchCompany
        let depth: FinancialHistoryDepth
    }
    private var financialHistoryCache: [FinancialHistoryCacheKey: (history: OwnerFinancialHistory, expiresAt: Date)] = [:]
    private var financialHistoryReads: [FinancialHistoryCacheKey: Task<OwnerFinancialHistory, Error>] = [:]
    private var listingDetailCache: [String: (receipt: SECListingDetailReceipt, expiresAt: Date)] = [:]
    private var listingDetailReads: [String: Task<SECListingDetailReceipt?, Error>] = [:]
    private var listedEarningsRead: Task<ListedEarningsArchiveReceipt?, Error>?
    private(set) var currentListedEarningsArchive: ListedEarningsArchiveReceipt?
    private struct FilingWatchRead {
        let id = UUID()
        var task: Task<OwnerFilingWatch?, Error>?
        var observed = false
    }
    private var filingWatchRead: FilingWatchRead?
    private var heldFilingReads: [String: HeldSECFilingReceipt.Entry] = [:]
    private var heldFilingRequests: [String: UUID] = [:]
    private var brokeragePortfolioRead: (epoch: Int, task: Task<BrokeragePortfolioReceipt?, Error>)?
    private var lastBrokerageRead: Date?
    @Published private var brokerageAccountIDs: Set<String>?
    @Published private(set) var recentBrokeragePortfolio: BrokeragePortfolioReceipt?
    @Published private(set) var brokerageAccessRejected = false
    private var brokerageAccessEpoch = 0
    private(set) var lastReportedBrokerageDetails = LinkedPortfolioLastReported()
    private var recentBrokerageHistories: [String: BrokerageValueHistory] = [:]
    private var brokerageHistoryReads: [String: (id: UUID, epoch: Int, task: Task<BrokerageValueHistory?, Error>)] = [:]
    @Published private var reviewedBrokerageFunding = BrokerageActivity.ReviewedFunding()
    private var lastForegroundFilingAlertRead: (enablement: UUID, at: Date)?
    /// Minimum spacing for foreground filing-alert reads and for linked brokerage portfolio reads (seconds).
    static let filingAlertRefreshInterval: TimeInterval = 120
    static let brokerageRefreshInterval: TimeInterval = 120
    private let brokerageReceipts = PassthroughSubject<(session: UUID, receipt: BrokeragePortfolioReceipt), Never>()
    var brokeragePortfolioUpdates: AnyPublisher<(session: UUID, receipt: BrokeragePortfolioReceipt), Never> {
        brokerageReceipts.eraseToAnyPublisher()
    }
    private var recordedBrokerageBalances: RecordedBrokerageBalances {
        .recordings(in: files)
    }
    private var directoryTask: Task<Void, Never>?
    private var listTasks: [String: Task<Void, Never>] = [:]
    private var listIDs: [String: UUID] = [:]
    private struct ListRefreshWaiter {
        var operations: [String: UUID]
        let continuation: CheckedContinuation<Void, Never>
    }
    private var listRefreshWaiters: [UUID: ListRefreshWaiter] = [:]
    private var detailTask: Task<Void, Never>?
    private var accessTask: Task<Void, Never>?
    /// A desk owns returned text in its own state. Retain only its next access
    /// deadline here, never another draft/token or the foreground detail task.
    private var deskExpiries: [Date] = []
    private var validationCache = OwnerDraftValidationCache()
    private var detailID = UUID()
    private var savingBlocked = false
    private var pendingRemembering: OwnerConnectionRememberingIntent?
    private var forgetRememberedOnSuccess = false
    private var rememberedLookup: Task<Void, Never>?
    private var rememberedLookupID = UUID()
    @Published private var rememberedReconnectID: UUID?
    private static let stateFile = "owner-saved.json"

    init(files: ResearchFileStore = .privateOwner, now: @escaping () -> Date = Date.init,
         factory: @escaping (String, String) throws -> OwnerResearchLoaders = {
             OwnerResearchLoaders(client: try OwnerResearchAPIClient(address: $0, sessionToken: $1))
         }, remoteFactory: @escaping (String, String, String) throws -> OwnerResearchLoaders = {
             OwnerResearchLoaders(client: try OwnerResearchAPIClient(address: $0, sessionToken: $1, allowedHTTPSOrigins: [$2]))
         }, connectionVault: OwnerConnectionVault? = nil) {
        self.files = files; self.factory = factory; self.remoteFactory = remoteFactory; self.now = now
        self.connectionVault = connectionVault ?? .unavailable
        self.filingChecks = OwnerFilingCheckStore(now: now)
        self.questions = OwnerQuestionStore(now: now)
        self.researchJobs = OwnerResearchJobStore(now: now)
        self.returnLedger = OwnerReturnLedger(files: files, now: now)
        switch files.load(OwnerLocalState.self, from: Self.stateFile) {
        case .missing: break
        case .loaded(let state): saved = state.saved
        case .unreadable(let preserved):
            savingBlocked = preserved == nil
            persistenceWarning = preserved == nil
                ? "Private saved research could not be opened or moved aside. It will not be overwritten."
                : "Private saved research could not be verified. A recovery copy was kept on this device."
        }
        refreshAccess()
    }

    // MARK: Connection
    var isConnected: Bool { connection == .connected }
    /// The analyst on the connected private server, if this session has one.
    var analystTransport: OwnerAnalystTransport? { isConnected ? loaders?.analyst : nil }
    var priorityCompanies: [ResearchCompany] {
        Self.prioritySymbols.compactMap { symbol in companies.first { $0.symbol == symbol } }
    }

    /// Default remains memory-only. Explicit opt-in is stored only after verified directory access.
    func connect(address: String, sessionToken: String, remember: Bool = false) throws {
        if remember && !canRememberConnection { throw OwnerConnectionVaultError.unavailable }
        var intent: OwnerConnectionRememberingIntent?
        if remember {
            let data = try JSONSerialization.data(withJSONObject: ["schema": "private-owner-session-v1", "address": address, "session_token": sessionToken])
            let choice = try OwnerConnectionImport(data: data)
            defer { choice.discard() }
            guard !choice.requiresReview else { throw OwnerResearchError.invalidConnection }
            intent = try choice.rememberingIntent()
        }
        let proposed = try factory(address, sessionToken)
        beginConnect(proposed, address: address, remembering: intent, forgetRememberedOnSuccess: !remember)
    }

    /// True when this session is a signed-in Kea member on the public analyst route (not the owner).
    @Published private(set) var isMemberConnection = false

    /// A signed-in member reaches the public Kea route with their Supabase access token. The server
    /// allows members only the analyst and public-data routes; brokerage stays the owner's.
    func connectMember(analystURL: URL, accessToken: String) throws {
        guard analystURL.scheme == "https", let host = analystURL.host(), !accessToken.isEmpty else {
            throw OwnerResearchError.invalidConnection
        }
        let origin = "https://" + host + (analystURL.port.map { ":\($0)" } ?? "")
        let proposed = try remoteFactory(analystURL.absoluteString, accessToken, origin)
        beginConnect(proposed, address: analystURL.absoluteString)
        isMemberConnection = true
    }

    /// Internal connection seam used only by the ephemeral import capability.
    func importedConnectionLoaders(address: String, sessionToken: String, approvedHTTPSOrigin: String?) throws -> OwnerResearchLoaders {
        if let origin = approvedHTTPSOrigin { return try remoteFactory(address, sessionToken, origin) }
        return try factory(address, sessionToken)
    }

    func beginConnect(_ proposed: OwnerResearchLoaders, address: String,
                      remembering: OwnerConnectionRememberingIntent? = nil, forgetRememberedOnSuccess: Bool = false) {
        clearSession()
        pendingRemembering = remembering
        self.forgetRememberedOnSuccess = forgetRememberedOnSuccess
        server = address
        loaders = proposed
        connection = .connecting
        let currentSession = sessionID
        directoryTask = Task { [weak self] in
            do {
                let values = try await proposed.companies()
                try ResearchCompanyValidator.validate(values)
                guard let self, !Task.isCancelled, self.sessionID == currentSession else { return }
                self.companies = values
                self.returnOrigin = OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: address)
                self.finishConnectionRetention()
                self.connection = .connected
                self.questions.adopt(sessionID: currentSession, transport: proposed.assistant)
                self.researchJobs.adopt(sessionID: currentSession, transport: proposed.assistant)
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession else { return }
                self.clearPendingRemembering()
                self.connection = .failed(Self.message(error))
            }
        }
    }

    /// Import a user-selected local session file without displaying, saving or
    /// exporting its token. This is never a provider API credential format.
    func connect(bootstrapData: Data) throws {
        let choice = try OwnerConnectionImport(data: bootstrapData)
        defer { choice.discard() }
        try connect(imported: choice)
    }

    func disconnect() {
        isMemberConnection = false
        clearSession()
        forgetRememberedConnection()
    }

    /// Internal replacement cancels transient work without deleting a stored connection.
    /// A failed/cancelled candidate must not erase the previous remembered credential.
    private func clearSession() {
        clearPendingRemembering()
        rememberedReconnectID = nil
        sessionID = UUID()
        filingChecks.adopt(sessionID: sessionID, companies: ResearchCompany.initial, checker: nil)
        questions.adopt(sessionID: sessionID, transport: nil)
        researchJobs.adopt(sessionID: sessionID, transport: nil)
        returnOrigin = nil
        directoryTask?.cancel(); directoryTask = nil
        listTasks.values.forEach { $0.cancel() }; listTasks = [:]; listIDs = [:]
        let waiting = listRefreshWaiters.values
        listRefreshWaiters = [:]
        waiting.forEach { $0.continuation.resume() }
        detailTask?.cancel(); detailTask = nil; detailID = UUID()
        loaders = nil
        financialHistoryCache.removeAll()
        financialHistoryReads.values.forEach { $0.cancel() }
        financialHistoryReads.removeAll()
        listingDetailCache.removeAll()
        listingDetailReads.values.forEach { $0.cancel() }
        listingDetailReads.removeAll()
        listedEarningsRead?.cancel(); listedEarningsRead = nil
        currentListedEarningsArchive = nil
        filingWatchRead?.task?.cancel(); filingWatchRead = nil
        heldFilingReads.removeAll()
        heldFilingRequests.removeAll()
        brokeragePortfolioRead?.task.cancel(); brokeragePortfolioRead = nil
        brokerageHistoryReads.values.forEach { $0.task.cancel() }
        brokerageHistoryReads = [:]
        lastBrokerageRead = nil
        brokerageAccountIDs = nil
        recentBrokeragePortfolio = nil
        brokerageAccessRejected = false
        brokerageAccessEpoch = 0
        lastReportedBrokerageDetails = .init()
        recentBrokerageHistories = [:]
        reviewedBrokerageFunding = .init()
        lastForegroundFilingAlertRead = nil
        currentFilingWatch = nil
        listings = [:]; listErrors = [:]; loadingSymbols = []
        selectedDraft = nil; requestedDraftID = nil; requestedDraftSymbol = nil; detailPhase = .idle
        deskExpiries = []
        validationCache.removeAll()
        companies = ResearchCompany.initial
        connection = .disconnected
        refreshAccess()
    }

    var canRememberConnection: Bool { connectionVault.isAvailable }

    /// Closing the form revokes only a pending storage opt-in. A new Remember-off
    /// connection still forgets the previous item if its directory check succeeds.
    func cancelPendingConnectionRemembering() {
        pendingRemembering?.discard()
        pendingRemembering = nil
    }

    /// Kea can check saved connection details while keeping Portfolio and Connection responsive.
    /// This reads the local vault and never starts a network session.
    func loadRememberedConnection() async {
        guard canRememberConnection else { return }
        if let rememberedLookup { await rememberedLookup.value; return }
        let id = UUID()
        rememberedLookupID = id
        let task = Task { [weak self] in
            guard let self else { return }
            await self.readRememberedConnection(id: id)
        }
        rememberedLookup = task
        await task.value
    }

    private func readRememberedConnection(id: UUID) async {
        defer { if rememberedLookupID == id { rememberedLookup = nil } }
        do {
            var bytes = try await connectionVault.readDeferred()
            defer { if let length = bytes?.count { bytes?.resetBytes(in: 0..<length) } }
            guard rememberedLookupID == id, !Task.isCancelled else { return }
            let origin = try bytes.map { data in
                let choice = try OwnerConnectionImport(data: data)
                defer { choice.discard() }
                return choice.displayOrigin
            }
            if rememberedConnectionOrigin != origin { rememberedConnectionOrigin = origin }
            if rememberedConnectionWarning != nil { rememberedConnectionWarning = nil }
        } catch {
            guard rememberedLookupID == id, !Task.isCancelled else { return }
            if rememberedConnectionOrigin != nil { rememberedConnectionOrigin = nil }
            rememberedConnectionWarning = "The remembered connection could not be read. Unlock this iPhone, choose a current session file, or forget the remembered connection."
        }
    }

    private func invalidateRememberedLookup() {
        rememberedLookupID = UUID()
        rememberedLookup?.cancel()
        rememberedLookup = nil
    }

    var isReadingRememberedConnection: Bool { rememberedReconnectID != nil }

    /// Explicit tap approves only the exact origin displayed. Re-read in case the item changed.
    func reconnectRemembered(expectedOrigin: String) async throws {
        guard rememberedReconnectID == nil else { throw CancellationError() }
        guard canRememberConnection else { throw OwnerConnectionVaultError.unavailable }
        invalidateRememberedLookup()
        let id = UUID()
        rememberedReconnectID = id
        defer { if rememberedReconnectID == id { rememberedReconnectID = nil } }
        var bytes: Data
        do {
            guard let stored = try await connectionVault.readDeferred() else { throw OwnerConnectionVaultError.unavailable }
            bytes = stored
        } catch {
            guard rememberedReconnectID == id, !Task.isCancelled else { throw CancellationError() }
            throw error
        }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        guard rememberedReconnectID == id, !Task.isCancelled else { throw CancellationError() }
        let choice = try OwnerConnectionImport(data: bytes)
        defer { choice.discard() }
        guard Data(expectedOrigin.utf8) == Data(choice.displayOrigin.utf8) else {
            rememberedConnectionOrigin = choice.displayOrigin
            throw OwnerResearchError.invalidConnection
        }
        let proposed = try choice.loaders(in: self, remoteApproved: choice.requiresReview)
        beginConnect(proposed, address: choice.address) // Preserve the already opted-in item; GET directory only.
    }

    /// Deletes only this app's remembered credential, never private research or read markers.
    /// A live memory session is unchanged; Disconnect separately clears that session as well.
    func forgetRememberedConnection() {
        invalidateRememberedLookup()
        rememberedReconnectID = nil
        clearPendingRemembering()
        guard canRememberConnection else { return }
        do {
            try connectionVault.remove()
            rememberedConnectionOrigin = nil
            rememberedConnectionWarning = nil
        } catch {
            rememberedConnectionWarning = "The remembered connection could not be removed and may remain on this iPhone. Try Forget again when this iPhone is unlocked."
        }
    }

    private func clearPendingRemembering() {
        pendingRemembering?.discard()
        pendingRemembering = nil
        forgetRememberedOnSuccess = false
    }

    private func finishConnectionRetention() {
        defer { clearPendingRemembering() }
        if let intent = pendingRemembering {
            invalidateRememberedLookup()
            do {
                try intent.store(in: connectionVault)
                rememberedConnectionOrigin = intent.origin
                rememberedConnectionWarning = nil
            } catch {
                rememberedConnectionWarning = "Connected for this session, but remembering this connection could not be confirmed. Unlock this iPhone and check that a device passcode is set. Check the remembered connection before reconnecting."
            }
        } else if forgetRememberedOnSuccess && canRememberConnection {
            invalidateRememberedLookup()
            do {
                try connectionVault.remove()
                rememberedConnectionOrigin = nil
                rememberedConnectionWarning = nil
            } catch {
                rememberedConnectionWarning = "Connected for this session, but the previous remembered connection could not be removed and may remain. Use Forget to try again."
            }
        }
    }

    // MARK: Brief lists and briefs
    func loadDrafts(symbol: String) {
        guard isConnected, let loaders, companies.contains(where: { $0.symbol == symbol }) else { return }
        listTasks[symbol]?.cancel()
        if let previous = listIDs[symbol] { completeListWaiters(symbol, identifier: previous) }
        let identifier = UUID(), currentSession = sessionID
        listIDs[symbol] = identifier
        loadingSymbols.insert(symbol); listErrors[symbol] = nil
        listTasks[symbol] = Task { [weak self] in
            do {
                let response = try await loaders.drafts(symbol)
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.listIDs[symbol] == identifier else { return }
                try OwnerResearchValidator.validate(response, expectedSymbol: symbol, now: self.now())
                self.listings[symbol] = response
                self.loadingSymbols.remove(symbol); self.listTasks[symbol] = nil
                self.listIDs[symbol] = nil
                self.completeListWaiters(symbol, identifier: identifier)
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.listIDs[symbol] == identifier else { return }
                // An existing response keeps its original inspection clock.
                self.listErrors[symbol] = Self.message(error)
                self.loadingSymbols.remove(symbol); self.listTasks[symbol] = nil
                self.listIDs[symbol] = nil
                self.completeListWaiters(symbol, identifier: identifier)
            }
        }
    }

    /// Await the exact list operations started/joined by this refresh. Unknown
    /// symbols are ignored; duplicates and overlapping refresh calls share reads.
    /// Cancellation detaches only this caller, never another view's shared read.
    func refreshDrafts(symbols: [String]) async {
        guard !Task.isCancelled, isConnected else { return }
        let known = Set(companies.map(\.symbol))
        var seen: Set<String> = []
        let requested = symbols.filter { known.contains($0) && seen.insert($0).inserted }
        guard !requested.isEmpty else { return }
        let waiterID = UUID(), capturedSession = sessionID
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, isConnected, sessionID == capturedSession,
                      listRefreshWaiters.count < 32 else { continuation.resume(); return }
                var operations: [String: UUID] = [:]
                for symbol in requested {
                    if listTasks[symbol] == nil { loadDrafts(symbol: symbol) }
                    if let identifier = listIDs[symbol] { operations[symbol] = identifier }
                }
                guard !operations.isEmpty else { continuation.resume(); return }
                listRefreshWaiters[waiterID] = ListRefreshWaiter(operations: operations, continuation: continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishListRefresh(waiterID) }
        }
    }

    private func finishListRefresh(_ identifier: UUID) {
        listRefreshWaiters.removeValue(forKey: identifier)?.continuation.resume()
    }

    private func completeListWaiters(_ symbol: String, identifier: UUID) {
        for key in Array(listRefreshWaiters.keys) {
            guard var waiter = listRefreshWaiters[key], waiter.operations[symbol] == identifier else { continue }
            waiter.operations[symbol] = nil
            if waiter.operations.isEmpty { finishListRefresh(key) }
            else { listRefreshWaiters[key] = waiter }
        }
    }

    func loadDraft(symbol: String, versionID: String) {
        guard isConnected, let loaders else { return }
        detailTask?.cancel()
        let identifier = UUID(), currentSession = sessionID
        detailID = identifier; requestedDraftSymbol = symbol; requestedDraftID = versionID
        selectedDraft = nil; detailPhase = .loading
        detailTask = Task { [weak self] in
            do {
                let response = try await loaders.draft(symbol, versionID)
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.detailID == identifier else { return }
                try OwnerResearchValidator.validate(response, expectedSymbol: symbol, expectedVersionID: versionID, now: self.now())
                self.selectedDraft = response; self.detailPhase = .loaded
                self.refreshAccess()
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == currentSession, self.detailID == identifier else { return }
                self.detailPhase = .failed(Self.message(error))
            }
        }
    }

    /// An existing filing request keeps its original baseline on reload/reopen.
    /// Otherwise only this connected service's validated listing supplies a baseline;
    /// an offline saved version is never attributed to the newly connected server.
    func researchSelection(symbol: String, filingID: String) -> OwnerResearchJobStore.SourceKey? {
        guard isConnected, let company = companies.first(where: { $0.symbol == symbol }) else { return nil }
        let retained = researchJobs.entries.filter { $0.key.symbol == symbol && $0.key.filingID == filingID }
            .sorted { left, right in
                let leftPending = !left.value.current.phase.isKnownTerminal
                let rightPending = !right.value.current.phase.isKnownTerminal
                if leftPending != rightPending { return leftPending }
                if left.value.current.askedAt != right.value.current.askedAt { return left.value.current.askedAt < right.value.current.askedAt }
                return left.value.current.id < right.value.current.id
            }.first?.key
        if let retained { return retained }
        return OwnerResearchJobStore.key(company: company, filingID: filingID, previousVersionID: listings[symbol]?.items.first?.versionId)
    }

    /// Independent read capability for desk figures. It cannot cancel, replace
    /// or complete a foreground reader's single selected-detail operation.
    func readDraftForDesk(symbol: String, versionID: String) async throws -> OwnerDraft {
        try Task.checkCancellation()
        guard isConnected, let captured = loaders else { throw CancellationError() }
        let capturedSession = sessionID
        let response: OwnerDraft
        do {
            response = try await captured.draft(symbol, versionID)
        } catch {
            try Task.checkCancellation()
            guard isConnected, sessionID == capturedSession else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == capturedSession else { throw CancellationError() }
        let current = now()
        try OwnerResearchValidator.validate(response, expectedSymbol: symbol, expectedVersionID: versionID, now: current)
        let sourceDeadlines = try response.sources.compactMap { source -> Date? in
            guard let raw = source.permissions.expiresAt else { return nil }
            guard let deadline = Self.sourceDeadline(raw) else { throw OwnerResearchError.invalidResponse }
            return deadline
        }
        if let deadline = sourceDeadlines.min() {
            deskExpiries.removeAll { $0 <= current }
            if !deskExpiries.contains(deadline) {
                guard deskExpiries.count < 32 else { throw OwnerResearchError.invalidResponse }
                deskExpiries.append(deadline)
                refreshAccess()
            }
        }
        return response
    }

    // MARK: Issuer reports, filing checks and filing watch
    func readTSMQuarterReport() async throws -> OwnerTSMQuarterReport {
        try Task.checkCancellation()
        guard isConnected, companies.contains(where: { $0.symbol == "TSM" && $0.cik == "0001046179" }),
              let read = loaders?.tsmQuarterReport else { throw OwnerFilingCheckError.unavailable }
        let capturedSession = sessionID
        let response = try await read()
        try Task.checkCancellation()
        guard isConnected, sessionID == capturedSession else { throw CancellationError() }
        try response.validate(now: now())
        return response
    }

    func readANTAnnualReport() async throws -> OwnerANTAnnualReport {
        try Task.checkCancellation()
        guard isConnected, companies.contains(where: { $0.symbol == "ANT" && $0.cik == "0002130357" }),
              let read = loaders?.antAnnualReport else { throw OwnerFilingCheckError.unavailable }
        let capturedSession = sessionID
        let response = try await read()
        try Task.checkCancellation()
        guard isConnected, sessionID == capturedSession else { throw CancellationError() }
        try response.validate(now: now())
        return response
    }

    func readANTQuarterlyProspectus() async throws -> OwnerProspectusFinancials? {
        try Task.checkCancellation()
        guard isConnected, companies.contains(where: { $0.symbol == "ANT" && $0.cik == "0002130357" }),
              let read = loaders?.antQuarterlyProspectus else { return nil }
        let session = sessionID
        let response = try await read()
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        try response?.validate(now: now())
        return response
    }

    /// Explicit metadata action. Never changes foreground detail, lists, saves or research.
    func checkFilings(symbols: [String]) async throws -> OwnerFilingCheckReceipt {
        try Task.checkCancellation()
        guard isConnected, let check = loaders?.filings else { throw OwnerFilingCheckError.unavailable }
        let capturedSession = sessionID, registry = companies
        _ = try OwnerFilingCheckValidator.groups(symbols: symbols, companies: registry)
        let response: OwnerFilingCheckReceipt
        do { response = try await check(symbols, registry) }
        catch {
            try Task.checkCancellation()
            guard isConnected, sessionID == capturedSession else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == capturedSession else { throw CancellationError() }
        try OwnerFilingCheckValidator.validate(response, symbols: symbols, companies: registry, now: now())
        return response
    }

    /// Read the server's stored monitoring receipt. Readers of the same private session share an in-flight check.
    /// Validation runs off the main actor. Each shared read updates `currentFilingWatch` and fires
    /// `didReadFilingWatch` (filing alerts) once, however many callers awaited it.
    func readFilingWatch() async throws -> OwnerFilingWatch? {
        try Task.checkCancellation()
        guard isConnected else { throw CancellationError() }
        guard let read = loaders?.filingWatch else { return nil }
        let session = sessionID
        let id: UUID, task: Task<OwnerFilingWatch?, Error>
        if let pending = filingWatchRead, let active = pending.task {
            id = pending.id
            task = active
        } else {
            let registry = companies
            task = Task { [weak self] in
                let response = try await read()
                try Task.checkCancellation()
                guard let self, self.isConnected, self.sessionID == session else { throw CancellationError() }
                let checked = self.now()
                try await Task.detached { try response?.validate(companies: registry, now: checked) }.value
                return response
            }
            let pending = FilingWatchRead(task: task)
            filingWatchRead = pending
            id = pending.id
        }
        defer { if filingWatchRead?.id == id { filingWatchRead?.task = nil } }
        let response: OwnerFilingWatch?
        do { response = try await task.value }
        catch {
            try Task.checkCancellation()
            guard isConnected, session == sessionID else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        if let response, filingWatchRead?.id == id, filingWatchRead?.observed == false {
            filingWatchRead?.observed = true
            if currentFilingWatch != response { currentFilingWatch = response }
            didReadFilingWatch?(response, session)
        }
        return response
    }

    /// Check both retained watches on a bounded foreground cadence, independent of the selected tab.
    /// The existing observers keep notification scope and validation at the receipt boundary.
    func refreshForegroundFilingAlerts(session: UUID, enablement: UUID) async -> TimeInterval? {
        guard !Task.isCancelled, isConnected, session == sessionID else { return nil }
        let started = now()
        let interval = Self.filingAlertRefreshInterval
        if let last = lastForegroundFilingAlertRead, last.enablement == enablement {
            let elapsed = started.timeIntervalSince(last.at)
            if elapsed >= 0 && elapsed < interval { return interval - elapsed }
        }
        lastForegroundFilingAlertRead = (enablement, started)
        async let monitored = try? readFilingWatch()
        async let listed = try? readListingWatch()
        _ = await (monitored, listed)
        guard !Task.isCancelled, isConnected, session == sessionID else { return nil }
        let elapsed = max(0, now().timeIntervalSince(started))
        return max(1, interval - elapsed)
    }

    /// Financials use the current session for a separate read. They never generate a brief.
    func readValuationReference(for company: ResearchCompany) async throws -> SECValuationReference? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.valuationReference,
              SECValuationReference.issuers[company.symbol] == company.cik else { return nil }
        let session = sessionID
        let result = try await loader(company)
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        try result?.validate(company: company, now: now())
        return result
    }

    func readIssuerDividends(for company: ResearchCompany) async throws -> IssuerDividendSchedule? {
        try Task.checkCancellation()
        guard isConnected, let load = loaders?.issuerDividends, company.symbol == "TSM", company.cik == "0001046179",
              companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        let session = sessionID
        let result = try await load(company)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try result?.validate(company: company, now: now())
        return result
    }

    func readTreasuryReference() async throws -> TreasuryReference? {
        try Task.checkCancellation()
        guard isConnected, let load = loaders?.treasuryReference else { return nil }
        let session = sessionID
        let receipt = try await load()
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        try receipt?.validate(now: now())
        return receipt
    }

    func readTrailingFinancials(for company: ResearchCompany, listing: SECListing?) async throws -> SECTrailingFinancials? {
        try Task.checkCancellation()
        guard isConnected, let load = loaders?.trailingFinancials else { return nil }
        if let listing {
            guard listing.valid, listing.symbol == company.symbol, listing.cik == company.cik else { return nil }
        } else {
            guard companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        }
        let session = sessionID
        let receipt = try await load(company, listing)
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        try receipt?.validate(company: company, now: now())
        return receipt
    }

    /// Financial history for a registered company. One in-flight read per company and depth; a validated
    /// result is cached until 5 minutes after its `retrievedAt`. Throws if the session changes mid-read.
    func readFinancialHistory(for company: ResearchCompany, depth: FinancialHistoryDepth = .recent) async throws -> OwnerFinancialHistory {
        try Task.checkCancellation()
        guard isConnected, let registered = companies.first(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else {
            throw OwnerFilingCheckError.unavailable
        }
        let selected = depth == .extended ? loaders?.extendedFinancialHistory : loaders?.financialHistory
        guard let read = selected else {
            if depth == .extended { throw OwnerResearchError.draftUnavailable }
            throw OwnerFilingCheckError.unavailable
        }
        let key = FinancialHistoryCacheKey(company: registered, depth: depth)
        if let cached = financialHistoryCache[key], cached.expiresAt > now() {
            return cached.history
        }
        let capturedSession = sessionID
        // Overview, About and Financials can appear together. Keep one read for this identity and depth.
        let sharedRead = financialHistoryReads[key] ?? startFinancialHistoryRead(key, session: capturedSession, read: read)
        let response = await sharedRead.result
        try Task.checkCancellation()
        guard isConnected, sessionID == capturedSession else { throw CancellationError() }
        return try response.get()
    }

    private func startFinancialHistoryRead(_ key: FinancialHistoryCacheKey, session: UUID,
                                           read: @escaping (ResearchCompany) async throws -> OwnerFinancialHistory)
        -> Task<OwnerFinancialHistory, Error> {
        let task = Task { [weak self] in
            defer {
                if self?.sessionID == session { self?.financialHistoryReads[key] = nil }
            }
            let response = try await read(key.company)
            try Task.checkCancellation()
            guard let self, isConnected, sessionID == session else { throw CancellationError() }
            let checkedAt = now()
            try await Task.detached(priority: .userInitiated) {
                try response.validate(for: key.company, now: checkedAt, depth: key.depth)
            }.value
            try Task.checkCancellation()
            guard isConnected, sessionID == session else { throw CancellationError() }
            if let retrieved = response.retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }) {
                let expiresAt = min(retrieved, checkedAt).addingTimeInterval(5 * 60)
                if expiresAt > checkedAt { financialHistoryCache[key] = (response, expiresAt) }
            }
            return response
        }
        financialHistoryReads[key] = task
        return task
    }

    // MARK: Market data and SEC listings
    var canReadMarket: Bool { loaders?.market != nil }

    func readMarketQuotes(_ symbols: [String]) async throws -> [MarketSnapshot]? {
        try Task.checkCancellation()
        guard isConnected, Set(symbols).isSubset(of: Set(companies.map(\.symbol))), let loader = loaders?.marketQuotes else { return nil }
        let session = sessionID
        let values = try await loader(symbols)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        if let values, values.map(\.ticker) != symbols { throw OwnerResearchError.invalidResponse }
        for quote in values ?? [] { didReadMarketQuote?(quote, nil, session) }
        return values
    }

    func searchSECListings(_ query: String) async throws -> SECListingSearchReceipt? {
        try Task.checkCancellation()
        guard SECListing.validQuery(query), isConnected, let loader = loaders?.secListingSearch else { return nil }
        let session = sessionID
        let result = try await loader(query)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try result?.validate(now: now())
        return result
    }

    // MARK: Followed SEC listings

    /// The latest validated follow receipt, tagged with the session that read it and a revision that
    /// advances only when a follow change completes.
    struct ListingWatchState {
        let session: UUID
        let receipt: SECListingWatchReceipt
        let revision: Int
        let readID = UUID()
    }
    @Published private(set) var listingWatchState: ListingWatchState?
    /// false once this session's server said it doesn't support following; nil until known.
    @Published private(set) var listingWatchSupported: (session: UUID, supported: Bool)?
    /// The session in which the desk answered that it has no listing-quotes route.
    private var listingQuotesAbsent: UUID?
    private var listingWatchRevision = 0

    /// This session's follow receipt only; another session's is never shown.
    var currentListingWatch: SECListingWatchReceipt? {
        guard isConnected, let state = listingWatchState, state.session == sessionID else { return nil }
        return state.receipt
    }

    var listingWatchUnsupported: Bool {
        listingWatchSupported.map { $0.session == sessionID && !$0.supported } ?? false
    }

    /// Reads followed listings. A read that started before a follow change finished never replaces that change.
    @discardableResult
    func readListingWatch() async throws -> SECListingWatchReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.listingWatch else { return nil }
        let session = sessionID, revision = listingWatchRevision
        let result = try await loader()
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        guard let result else {
            listingWatchSupported = (session, false)
            return nil
        }
        try result.validate(now: now())
        listingWatchSupported = (session, true)
        if revision == listingWatchRevision {
            listingWatchState = .init(session: session, receipt: result, revision: revision)
            didReadListingWatch?(result, session, revision)
        }
        return result
    }

    /// Follows or unfollows exactly `listing`. The returned receipt must add or remove exactly that
    /// listing for this unchanged session; otherwise nothing changes here.
    func setListingFollowed(_ listing: SECListing, followed: Bool) async throws -> SECListingWatchReceipt {
        try Task.checkCancellation()
        guard listing.valid, isConnected, let loader = loaders?.setListingWatch else { throw SECListingWatchError.unsupported }
        let session = sessionID
        let result = try await loader(listing, followed)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        guard let result else {
            listingWatchSupported = (session, false)
            throw SECListingWatchError.unsupported
        }
        try result.validate(now: now())
        guard result.isFollowing(listing) == followed,
              !followed || result.entry(for: listing)?.listing == listing else { throw SECListingWatchError.mismatch }
        listingWatchSupported = (session, true)
        listingWatchRevision += 1
        listingWatchState = .init(session: session, receipt: result, revision: listingWatchRevision)
        return result
    }

    func followSECListings(_ listings: [SECListing]) async throws -> SECListingWatchReceipt {
        try Task.checkCancellation()
        guard isConnected, let follow = loaders?.followSECListings else { throw SECListingWatchError.unsupported }
        guard (1...SECListingWatchReceipt.listingLimit).contains(listings.count), listings.allSatisfy(\.valid),
              Set(listings.map(\.id)).count == listings.count else { throw SECListingWatchError.mismatch }
        let session = sessionID
        let revision = listingWatchRevision
        let result = try await follow(listings)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        guard let result else { throw SECListingWatchError.unsupported }
        try result.validate(now: now())
        if revision == listingWatchRevision {
            guard listings.allSatisfy({ result.isFollowing($0) }) else { throw SECListingWatchError.mismatch }
            listingWatchSupported = (session, true)
            listingWatchRevision += 1
            listingWatchState = .init(session: session, receipt: result, revision: listingWatchRevision)
            return result
        }
        guard let latest = try await readListingWatch(), listings.allSatisfy({ latest.isFollowing($0) }) else { throw SECListingWatchError.mismatch }
        return latest
    }

    /// Listing detail, cached per listing for 45 seconds and shared across concurrent callers.
    func readSECListing(_ listing: SECListing) async throws -> SECListingDetailReceipt? {
        try Task.checkCancellation()
        guard listing.valid, isConnected, let loader = loaders?.secListingDetail else { return nil }
        if let cached = listingDetailCache[listing.id], cached.expiresAt > now() { return cached.receipt }
        let session = sessionID
        let sharedRead = listingDetailReads[listing.id] ?? startListingDetailRead(listing, session: session, read: loader)
        let result = await sharedRead.result
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        return try result.get()
    }

    private func startListingDetailRead(_ listing: SECListing, session: UUID,
                                        read: @escaping (SECListing) async throws -> SECListingDetailReceipt?)
        -> Task<SECListingDetailReceipt?, Error> {
        let key = listing.id
        let task = Task { [weak self] () throws -> SECListingDetailReceipt? in
            defer { if self?.sessionID == session { self?.listingDetailReads[key] = nil } }
            let receipt = try await read(listing)
            try Task.checkCancellation()
            guard let self, isConnected, sessionID == session else { throw CancellationError() }
            let checkedAt = now()
            try receipt?.validate(expected: listing, now: checkedAt)
            if let receipt, receipt.filingsRetrievedAt != nil, receipt.financialsRetrievedAt != nil {
                listingDetailCache = listingDetailCache.filter { $0.value.expiresAt > checkedAt }
                if listingDetailCache.count >= 12, let oldest = listingDetailCache.min(by: { $0.value.expiresAt < $1.value.expiresAt }) {
                    listingDetailCache[oldest.key] = nil
                }
                listingDetailCache[key] = (receipt, checkedAt.addingTimeInterval(45))
            }
            return receipt
        }
        listingDetailReads[key] = task
        return task
    }

    func readListedEarningsArchive() async throws -> ListedEarningsArchiveReceipt? {
        try Task.checkCancellation()
        guard isConnected, let load = loaders?.listedEarningsArchive else { return nil }
        let session = sessionID
        let task: Task<ListedEarningsArchiveReceipt?, Error>
        if let listedEarningsRead {
            task = listedEarningsRead
        } else {
            task = Task { [weak self] in
                guard let self else { throw CancellationError() }
                defer { if self.sessionID == session { self.listedEarningsRead = nil } }
                let result = try await load()
                try Task.checkCancellation()
                guard self.isConnected, self.sessionID == session else { throw CancellationError() }
                try result?.validate()
                if let result { self.currentListedEarningsArchive = result }
                return result
            }
            listedEarningsRead = task
        }
        let result = try await task.value
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        return result
    }

    func readListingStatement(_ listing: SECListing, filing: SECListingDetailReceipt.Filing) async throws -> SECListingStatementReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.listingStatement else { return nil }
        let session = sessionID
        let receipt = try await loader(listing, filing)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try receipt?.validate(listing: listing, filing: filing, now: now())
        return receipt
    }

    /// A wider SEC listing's analyst snapshot for the current session only. Nil when the desk has no
    /// such route. A reply that arrives after a disconnect or a new session is dropped.
    /// One exact listing's insider transactions for the current session only, read when the screen opens.
    /// Nil when this desk has no ownership history; a reply after a disconnect or session switch is dropped.
    func readListingInsider(_ listing: SECListing) async throws -> SECInsiderHistory? {
        try Task.checkCancellation()
        guard isConnected, listing.valid, let loader = loaders?.listingInsider else { return nil }
        let session = sessionID
        let history: SECInsiderHistory?
        do { history = try await loader(listing) }
        catch {
            try Task.checkCancellation()
            guard isConnected, session == sessionID else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try history?.validate(expected: listing, now: now())
        return history
    }

    /// The exact SEC listing for a curated company: the directory entry whose ticker and CIK both match. Nil when
    /// the SEC search can't confirm exactly one, so another share class or issuer is never read in its place.
    func exactListing(for company: ResearchCompany) async throws -> SECListing? {
        guard !company.cik.isEmpty, let receipt = try await searchSECListings(company.symbol), receipt.status == .available else { return nil }
        let matches = receipt.listings.filter { $0.symbol == company.symbol && $0.cik == company.cik && $0.valid }
        return matches.count == 1 ? matches[0] : nil
    }

    func readListingAnalyst(_ listing: SECListing) async throws -> AnalystWireSnapshot? {
        try Task.checkCancellation()
        guard isConnected, listing.valid, let loader = loaders?.listingAnalyst else { return nil }
        let session = sessionID
        let receipt: SECListingAnalystReceipt?
        do { receipt = try await loader(listing) }
        catch {
            try Task.checkCancellation()
            guard isConnected, session == sessionID else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        return try receipt?.snapshot(expected: listing, now: now())
    }

    func readAnalystSnapshot(for company: ResearchCompany) async throws -> AnalystWireSnapshot? {
        try Task.checkCancellation()
        guard isConnected, companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }),
              let loader = loaders?.analystSnapshot else { return nil }
        let session = sessionID
        let result = try await loader(company)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try result?.validate(expected: company, now: now())
        return result
    }

    func readReportedStockScreen(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                                 criteria: ReportedScreenCriteria? = nil, industry: String? = nil) async throws -> ReportedStockScreenReceipt? {
        try Task.checkCancellation()
        guard isConnected else { return nil }
        let session = sessionID
        let receipt: ReportedStockScreenReceipt?
        if let industry {
            guard SECIndustryPeers.validCode(industry), let loader = loaders?.industryStockScreen else { return nil }
            receipt = try await loader(metric, period, criteria, industry)
        } else if let criteria {
            guard let loader = loaders?.filteredStockScreen else { return nil }
            receipt = try await loader(metric, period, criteria)
        } else {
            guard let loader = loaders?.reportedStockScreen else { return nil }
            receipt = try await loader(metric, period)
        }
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try receipt?.validate(metric: metric, period: period, now: now(), criteria: criteria, industry: industry)
        return receipt
    }

    func readStockScreenIndustries() async throws -> ReportedScreenIndustries? {
        try Task.checkCancellation()
        guard isConnected, let load = loaders?.stockScreenIndustries else { return nil }
        let session = sessionID
        let receipt = try await load()
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try receipt?.validate(now: now())
        return receipt
    }

    // MARK: Holdings filings and brokerage
    func readHeldSECFilings(_ listings: [HeldSECListing]) async throws -> HeldSECFilingReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.heldSECFilings else { return nil }
        let session = sessionID
        let request = UUID()
        for listing in listings { heldFilingRequests[listing.id] = request }
        defer {
            for listing in listings where heldFilingRequests[listing.id] == request {
                heldFilingRequests[listing.id] = nil
            }
        }
        let result = try await loader(listings)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try result?.validate(expected: listings, now: now())
        for entry in result?.results ?? [] where heldFilingRequests[entry.id] == request {
            switch entry.status {
            case .available, .unconfirmed: heldFilingReads[entry.id] = entry
            case .unavailable: break
            }
        }
        return result
    }

    /// An earlier source read may be reused only for a holding with a known exact SEC issuer.
    func retainedHeldSECFilings(for listings: [HeldSECListing], expectedIssuers: [String: String]) -> [HeldSECFilingReceipt.Entry] {
        guard isConnected else { return [] }
        let at = now()
        return listings.compactMap { listing in
            guard let issuer = expectedIssuers[listing.id], let entry = heldFilingReads[listing.id],
                  entry.listing?.cik == issuer,
                  let checked = entry.filingsRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  checked <= at else { return nil }
            return entry
        }
    }

    /// A failed refresh cannot restore a holding whose latest usable check rejected its identity.
    func rejectedHeldSECFilings(for listings: [HeldSECListing], expectedIssuers: [String: String]) -> [HeldSECFilingReceipt.Entry] {
        guard isConnected else { return [] }
        return listings.compactMap { listing in
            guard let entry = heldFilingReads[listing.id] else { return nil }
            return entry.rejectsIssuer(expectedIssuers[listing.id]) ? entry : nil
        }
    }

    /// Coalesce reads. Keep only the current session's last verified account read in memory.
    func readBrokeragePortfolio() async throws -> BrokeragePortfolioReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.brokeragePortfolio else { return nil }
        let session = sessionID
        let epoch = brokerageAccessEpoch
        let task: Task<BrokeragePortfolioReceipt?, Error>
        if let brokeragePortfolioRead, brokeragePortfolioRead.epoch == epoch {
            task = brokeragePortfolioRead.task
        } else {
            lastBrokerageRead = now()
            task = Task { [weak self] in
                guard let self else { throw CancellationError() }
                defer {
                    if session == self.sessionID, self.brokeragePortfolioRead?.epoch == epoch { self.brokeragePortfolioRead = nil }
                }
                guard self.sessionID == session, self.brokerageAccessEpoch == epoch else { throw CancellationError() }
                let receipt = try await self.loadBrokerageData(session: session, loader)
                try Task.checkCancellation()
                guard self.isConnected, session == self.sessionID, self.brokerageAccessEpoch == epoch else { throw CancellationError() }
                let checked = self.now()
                if let receipt {
                    try await Task.detached(priority: .userInitiated) { try receipt.validate(now: checked) }.value
                    try Task.checkCancellation()
                    guard self.isConnected, session == self.sessionID, self.brokerageAccessEpoch == epoch else { throw CancellationError() }
                }
                if receipt?.status != .unavailable {
                    self.retainBrokeragePortfolio(receipt?.status == .available ? receipt : nil)
                    if self.brokerageAccessRejected { self.brokerageAccessRejected = false }
                }
                if let receipt, receipt.status != .unavailable {
                    if receipt.status == .available, let origin = self.returnOrigin,
                       self.recordedBrokerageBalances.record(receipt.accounts, origin: origin, now: checked) {
                        NotificationCenter.default.post(name: RecordedBrokerageBalances.recordingsChanged, object: nil)
                    }
                    self.brokerageReceipts.send((session, receipt))
                }
                return receipt
            }
            brokeragePortfolioRead = (epoch, task)
        }
        let receipt = try await task.value
        try Task.checkCancellation()
        guard isConnected, session == sessionID, epoch == brokerageAccessEpoch else { throw CancellationError() }
        return receipt
    }

    /// Seconds until the next brokerage portfolio read is allowed (120 s after the last one).
    var brokeragePortfolioReadDelay: TimeInterval {
        guard let lastBrokerageRead else { return 0 }
        let elapsed = now().timeIntervalSince(lastBrokerageRead)
        return elapsed < 0 ? 0 : max(0, Self.brokerageRefreshInterval - elapsed)
    }

    var brokeragePortfolioReadIsDue: Bool { brokeragePortfolioReadDelay == 0 }

    private func retainBrokeragePortfolio(_ receipt: BrokeragePortfolioReceipt?) {
        let accounts = receipt?.accounts ?? []
        if recentBrokeragePortfolio != receipt {
            lastReportedBrokerageDetails.update(accounts)
            recentBrokeragePortfolio = receipt
        }
        let ids = Set(accounts.map(\.id))
        guard brokerageAccountIDs != ids else { return }
        brokerageAccountIDs = ids
        recentBrokerageHistories = recentBrokerageHistories.filter { ids.contains($0.key) }
        for id in brokerageHistoryReads.keys.filter({ !ids.contains($0) }) {
            brokerageHistoryReads.removeValue(forKey: id)?.task.cancel()
        }
        reviewedBrokerageFunding.retainAccounts(ids)
    }

    private func loadBrokerageData<Receipt>(session: UUID, _ load: () async throws -> Receipt) async throws -> Receipt {
        let epoch = brokerageAccessEpoch
        do {
            let receipt = try await load()
            guard isConnected, session == sessionID, epoch == brokerageAccessEpoch else { throw CancellationError() }
            return receipt
        }
        catch let error as OwnerResearchError where error == .authenticationRequired || error == .serverStatus(403) {
            try Task.checkCancellation()
            guard isConnected, session == sessionID, epoch == brokerageAccessEpoch else { throw CancellationError() }
            brokerageAccessEpoch &+= 1
            brokerageAccessRejected = true
            retainBrokeragePortfolio(nil)
            throw error
        }
    }

    /// The app calls this on a live foreground transition. It never starts a connection.
    func refreshRecordedBrokerageBalances() async {
        guard !Task.isCancelled, isConnected, let origin = returnOrigin,
              recordedBalanceRefreshIsDue else { return }
        let session = sessionID
        let recordings = recordedBrokerageBalances
        let enabled = await Task.detached(priority: .utility) { recordings.hasRecordings(for: origin) }.value
        guard enabled, !Task.isCancelled, isConnected, session == sessionID, recordedBalanceRefreshIsDue else { return }
        _ = try? await readBrokeragePortfolio()
    }

    private var recordedBalanceRefreshIsDue: Bool {
        lastBrokerageRead.map { now().timeIntervalSince($0) >= 30 * 60 } ?? true
    }

    /// The session with a Connect request in flight, so a second tap can't open a second portal.
    private var brokerageConnectSession: UUID?

    func readBrokerageOptions() async throws -> BrokerageConnectionOptions? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.brokerageOptions else { return nil }
        let session = sessionID
        let result = try await loader()
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try result?.validate()
        return result
    }

    func readIndustryPeers(_ listing: SECListing) async throws -> SECIndustryPeers? {
        try Task.checkCancellation()
        guard listing.valid, isConnected, let loader = loaders?.industryPeers else { return nil }
        let session = sessionID
        let peers = try await loader(listing)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try peers?.validate(expected: listing, now: now())
        return peers
    }

    /// Starts SnapTrade's read-only Connection Portal for the current session, only from an explicit tap.
    /// Reading or refreshing Portfolio never calls this. A completion that crosses a disconnect, a session
    /// switch or cancellation is discarded. The returned link is held only in memory by the caller.
    func openBrokerageConnection(broker: BrokerageConnectionOptions.Broker? = nil,
                                 reconnectingAccount: String? = nil) async throws -> BrokerageConnectOutcome {
        try Task.checkCancellation()
        guard isConnected else { throw CancellationError() }
        guard let loaders else { return .unsupported }
        let load: () async throws -> BrokerageConnectReceipt?
        if let reconnectingAccount {
            guard broker == nil, BrokerageValueHistory.validAccount(reconnectingAccount) else { throw OwnerResearchError.invalidResponse }
            guard let reconnect = loaders.brokerageReconnect else { return .unsupported }
            load = { try await reconnect(reconnectingAccount) }
        } else if let broker {
            guard let direct = loaders.brokerageConnectFor else { return .unsupported }
            load = { try await direct(broker) }
        } else {
            guard let standard = loaders.brokerageConnect else { return .unsupported }
            load = standard
        }
        let session = sessionID
        guard brokerageConnectSession != session else { return .inProgress }
        brokerageConnectSession = session
        defer { if brokerageConnectSession == session { brokerageConnectSession = nil } }
        let receipt: BrokerageConnectReceipt?
        do { receipt = try await load() }
        catch {
            try Task.checkCancellation()
            guard isConnected, session == sessionID else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        guard let receipt else { return .unsupported }
        let portal = try receipt.portal()
        switch receipt.status {
        case .available:
            guard let portal else { throw OwnerResearchError.invalidResponse }
            return .portal(portal)
        case .notConfigured: return .notConfigured
        case .tryAgain: return .tryAgain
        case .unavailable: return .unavailable
        }
    }

    func readBrokerageHistory(account: String) async throws -> BrokerageValueHistory? {
        try Task.checkCancellation()
        guard BrokerageValueHistory.validAccount(account), isConnected, let loader = loaders?.brokerageHistory else { return nil }
        let session = sessionID
        let epoch = brokerageAccessEpoch
        let task: Task<BrokerageValueHistory?, Error>
        if let read = brokerageHistoryReads[account], read.epoch == epoch {
            task = read.task
        } else {
            brokerageHistoryReads[account]?.task.cancel()
            let id = UUID()
            task = Task { [weak self] in
                guard let self else { throw CancellationError() }
                defer {
                    if self.brokerageHistoryReads[account]?.id == id { self.brokerageHistoryReads[account] = nil }
                }
                let receipt = try await self.loadBrokerageData(session: session) { try await loader(account) }
                try Task.checkCancellation()
                guard self.isConnected, session == self.sessionID, self.brokerageAccessEpoch == epoch else { throw CancellationError() }
                if let receipt {
                    let checked = self.now()
                    try await Task.detached(priority: .userInitiated) { try receipt.validate(account: account, now: checked) }.value
                    try Task.checkCancellation()
                    guard self.isConnected, session == self.sessionID, self.brokerageAccessEpoch == epoch else { throw CancellationError() }
                }
                if self.brokerageAccountIDs?.contains(account) == true, receipt?.status != .unavailable {
                    self.recentBrokerageHistories[account] = receipt?.status == .available ? receipt : nil
                }
                return receipt
            }
            brokerageHistoryReads[account] = (id, epoch, task)
        }
        let receipt = try await task.value
        try Task.checkCancellation()
        guard isConnected, session == sessionID, epoch == brokerageAccessEpoch else { throw CancellationError() }
        return receipt
    }

    func hasBrokerageAccounts(_ ids: [String]) -> Bool {
        guard isConnected else { return false }
        return brokerageAccountIDs.map { Set(ids).isSubset(of: $0) } ?? true
    }

    func recentBrokerageHistoryOutcomes(for ids: [String]) -> [String: CombinedBrokerageHistory.Outcome]? {
        guard hasBrokerageAccounts(ids) else { return nil }
        return recentBrokerageHistories.filter { ids.contains($0.key) }.mapValues(CombinedBrokerageHistory.Outcome.receipt)
    }

    func recentBrokerageHistory(for accounts: [CombinedBrokerageHistory.Account]) -> CombinedBrokerageHistory? {
        guard let outcomes = recentBrokerageHistoryOutcomes(for: accounts.map(\.id)) else { return nil }
        return CombinedBrokerageHistory.combine(accounts, outcomes: outcomes, now: now())
    }

    func readBrokerageActivity(account: String, window: BrokerageActivity.Window = .latest) async throws -> BrokerageActivity? {
        try Task.checkCancellation()
        guard BrokerageValueHistory.validAccount(account), isConnected, let loader = loaders?.brokerageActivity else { return nil }
        guard hasBrokerageAccounts([account]) else { throw CancellationError() }
        let session = sessionID
        let receipt = try await loadBrokerageData(session: session) { try await loader(account, window) }
        try Task.checkCancellation()
        guard session == sessionID, hasBrokerageAccounts([account]) else { throw CancellationError() }
        try receipt?.validate(account: account, now: now(), window: window)
        return receipt
    }

    func recordBrokerageFunding(_ outcomes: [String: BrokerageActivity.BalanceFundingReview.Outcome],
                                interval: BrokerageActivity.BalanceInterval, currency: String, session: UUID) {
        guard isConnected, session == sessionID, !outcomes.isEmpty else { return }
        let eligible = brokerageAccountIDs.map { accounts in outcomes.filter { accounts.contains($0.key) } } ?? outcomes
        if !eligible.isEmpty { reviewedBrokerageFunding.record(eligible, interval: interval, currency: currency) }
    }

    func brokerageFunding(accounts: [String], interval: BrokerageActivity.BalanceInterval,
                          currency: String) -> BrokerageActivity.BalanceFundingReview? {
        guard isConnected else { return nil }
        return reviewedBrokerageFunding.funding(accounts: accounts, interval: interval, currency: currency)
    }

    // MARK: Headlines, calendar and quotes
    func readIssuerHeadlines(for company: ResearchCompany? = nil, issuers: Set<String>? = nil) async throws -> IssuerHeadlineReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.issuerHeadlines else { return nil }
        let session = sessionID
        let symbols: Set<String>
        if let company {
            guard let publisher = IssuerHeadlineReceipt.publisherSymbol(for: company, in: companies) else { return nil }
            symbols = [publisher]
        } else {
            let directory = IssuerHeadlineReceipt.publisherDirectory(companies)
            let scoped = issuers.map { selected in directory.filter { selected.contains($0.cik) } } ?? directory
            symbols = IssuerHeadlineReceipt.supportedSymbols.intersection(scoped.map(\.symbol))
        }
        guard !symbols.isEmpty else { return nil }
        let receipt = try await loader(symbols)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try receipt?.validate(requested: symbols, now: now())
        return receipt
    }

    func readReportingCalendar(for issuers: [ResearchCompany], listed: [SECListing] = []) async throws -> IssuerCalendarReceipt? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.reportingCalendar else { return nil }
        let session = sessionID
        let prioritySymbols = Set(issuers.compactMap { company -> String? in
            guard IssuerCalendarReceipt.issuersBySymbol[company.symbol] == company.cik,
                  companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
            return company.symbol
        })
        let symbols = prioritySymbols.union(listed.filter(IssuerCalendarReceipt.supports).map(\.symbol))
        guard !symbols.isEmpty else { return nil }
        let receipt = try await loader(symbols)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        try receipt?.validate(requested: symbols, now: now())
        return receipt
    }

    /// Company price read for the session that asked. Nothing is cached here: the server keeps
    /// prices briefly in memory, and a reply that arrives after a disconnect or a new session is
    /// dropped rather than shown. Only catalog tickers are asked for.
    func readMarket(symbol: String, range: MarketRange, session: UUID) async throws -> MarketSnapshot {
        try Task.checkCancellation()
        guard isConnected, sessionID == session, companies.contains(where: { $0.symbol == symbol }),
              let read = loaders?.market else {
            throw OwnerFilingCheckError.unavailable
        }
        let response: MarketSnapshot
        do { response = try await read(symbol, range) }
        catch {
            // Neither a price nor an error from a session that has ended reaches the screen.
            try Task.checkCancellation()
            guard isConnected, sessionID == session else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        guard response.ticker == symbol, response.range == range else { throw OwnerResearchError.invalidResponse }
        didReadMarketQuote?(response, nil, session)
        return response
    }

    var canReadMarketBenchmark: Bool { loaders?.marketBenchmark != nil }

    func readMarketBenchmark(range: MarketRange, fund: MarketBenchmark.Fund, session: UUID) async throws -> MarketSnapshot? {
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        guard let read = loaders?.marketBenchmark else { return nil }
        let response: MarketSnapshot?
        do { response = try await read(range, fund) }
        catch {
            try Task.checkCancellation()
            guard isConnected, sessionID == session else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        guard let snapshot = response else { return nil }
        guard snapshot.ticker == fund.rawValue, snapshot.range == range else {
            throw OwnerResearchError.invalidResponse
        }
        return snapshot
    }

    var canReadListingMarket: Bool { loaders?.listingMarket != nil }

    /// A wider SEC listing's price for the session that asked, validated against the exact listing
    /// and range. Nothing is cached. A desk without the route answers with the compact no-price state.
    func readListingMarket(_ listing: SECListing, range: MarketRange, session: UUID) async throws -> MarketSnapshot {
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        guard listing.valid, let read = loaders?.listingMarket else { throw MarketPathUnavailable() }
        let receipt: SECListingMarketReceipt?
        do { receipt = try await read(listing, range) }
        catch {
            try Task.checkCancellation()
            guard isConnected, sessionID == session else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard isConnected, sessionID == session else { throw CancellationError() }
        guard let receipt else { throw MarketPathUnavailable() }
        let snapshot = try receipt.snapshot(expected: listing, range: range, now: now())
        didReadMarketQuote?(snapshot, listing, session)
        return snapshot
    }

    /// Latest trades for held listings outside the directory, for the current session only. Nil when the
    /// desk has no such route; after one such answer this session stops asking.
    func readListingQuotes(_ listings: [HeldSECListing]) async throws -> [String: SECListingQuoteReceipt.Quote]? {
        try Task.checkCancellation()
        guard isConnected, let loader = loaders?.listingQuotes else { return nil }
        let session = sessionID
        guard listingQuotesAbsent != session else { return nil }
        guard (1...SECListingQuoteReceipt.limit).contains(listings.count), Set(listings.map(\.id)).count == listings.count,
              listings.allSatisfy(\.valid) else { throw OwnerResearchError.invalidResponse }
        let receipt = try await loader(listings)
        try Task.checkCancellation()
        guard isConnected, session == sessionID else { throw CancellationError() }
        guard let receipt else {
            listingQuotesAbsent = session
            return nil
        }
        let quotes = try receipt.quotes(expected: listings, now: now())
        for quote in quotes.values { didReadMarketQuote?(quote.snapshot, quote.listing, session) }
        return quotes
    }

    // MARK: Saved briefs and source access
    func isSaved(_ versionID: String) -> Bool { saved.contains { $0.id == versionID } }
    func savedSnapshot(_ versionID: String) -> OwnerSavedSnapshot? { saved.first { $0.id == versionID } }
    func availableSavedDraft(_ versionID: String) -> OwnerDraft? {
        availableDraft(savedSnapshot(versionID)?.draft)
    }

    /// Use for every loaded, pinned, hero and evidence view as well as saves.
    func availableDraft(_ candidate: OwnerDraft?) -> OwnerDraft? {
        guard let draft = candidate, validationCache.permits(draft, now: now()) else { return nil }
        return draft
    }

    /// Reader-only call. Saved wrappers carry no origin, so an offline/foreign
    /// saved read cannot be attributed to whichever service connects next.
    func markReturnRead(_ draft: OwnerDraft) {
        guard isConnected, let origin = returnOrigin, availableDraft(draft) != nil else { return }
        let listed = listings[draft.company.symbol]?.items.contains {
            $0.versionId == draft.versionId && $0.eventId == draft.eventId && $0.generatedAt == draft.provenance.completedAt
        } ?? false
        let foreground = requestedDraftSymbol == draft.company.symbol && requestedDraftID == draft.versionId &&
            selectedDraft?.versionId == draft.versionId && selectedDraft?.eventId == draft.eventId &&
            selectedDraft?.provenance.completedAt == draft.provenance.completedAt && detailPhase == .loaded
        guard listed || foreground else { return }
        returnLedger.markRead(draft, origin: origin)
    }

    /// A single local expiry wake-up; no source fetch, model call or monitoring.
    /// Call again on foreground to handle a suspended app or a changed clock.
    func refreshAccess() {
        accessTask?.cancel(); accessTask = nil
        readAccessRevision &+= 1
        let current = now()
        deskExpiries.removeAll { $0 <= current }
        let candidates = saved.map(\.draft) + (selectedDraft.map { [$0] } ?? [])
        let deadlines = candidates.flatMap(\.sources).compactMap { Self.sourceDeadline($0.permissions.expiresAt) }
            .filter { $0 > current } + deskExpiries
        guard let deadline = deadlines.min() else { return }
        // Bound conversion for very distant valid dates. A long-lived session
        // checks at most daily until the exact deadline is within reach.
        let delay = max(0.001, min(deadline.timeIntervalSince(current), 86_400))
        accessTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshAccess()
        }
    }

    private static func sourceDeadline(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return OwnerReadClock.instant(raw)
    }

    /// Newest readable save, including a version positioned at the top. An anchor
    /// changing to nil must not switch Continue to an older company's save.
    var resumable: OwnerSavedSnapshot? {
        saved.first { availableSavedDraft($0.id) != nil }
    }

    func save(_ draft: OwnerDraft) throws {
        try OwnerResearchValidator.validate(draft, now: now())
        guard !isSaved(draft.versionId) else { return }
        guard saved.count < 20 else { throw OwnerLocalError.savedLimit }
        try persist([OwnerSavedSnapshot(draft: draft, savedAt: now(), anchor: nil)] + saved)
    }

    func removeSaved(_ versionID: String) throws {
        try persist(saved.filter { $0.id != versionID })
        validationCache.removeAll()
    }

    func setAnchor(_ anchor: String?, for versionID: String) throws {
        guard anchor.map({ $0.utf8.count <= 300 }) ?? true,
              let index = saved.firstIndex(where: { $0.id == versionID }) else { return }
        var updated = saved
        updated[index].anchor = anchor
        try persist(updated)
    }

    private func persist(_ snapshots: [OwnerSavedSnapshot]) throws {
        guard !savingBlocked else { throw OwnerLocalError.preservedFile }
        do {
            try files.save(OwnerLocalState(saved: snapshots), to: Self.stateFile)
            saved = snapshots
            persistenceWarning = nil
            refreshAccess()
        } catch {
            persistenceWarning = "Private saved research could not be updated. The previous saved state was kept."
            throw OwnerLocalError.writeFailed
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? OwnerResearchError)?.errorDescription ?? "Private research could not be loaded. Retry or open the company's original sources."
    }
}

/// Positive immutable proofs only. Exact encoded bytes are part of the key:
/// Swift String/OwnerDraft equality treats NFC and NFD as equivalent, whereas
/// source quotes require literal byte identity. No proof grants session access.
struct OwnerDraftValidationCache {
    private struct Proof {
        let inspectedAt: Date
        let earliestExpiry: Date?
        func permits(_ now: Date) -> Bool {
            inspectedAt <= now && (earliestExpiry.map { now < $0 } ?? true)
        }
    }
    private var entries: [Data: Proof] = [:]
    private var recency: [Data] = []
    private let validate: (OwnerDraft, Date) throws -> Void
    private(set) var retainedKeyBytes = 0
    var entryCount: Int { entries.count }
    static let maximumEntries = 32
    static let maximumKeyBytes = 2_000_000

    init(validate: @escaping (OwnerDraft, Date) throws -> Void = {
        try OwnerResearchValidator.validate($0, now: $1)
    }) { self.validate = validate }

    mutating func permits(_ draft: OwnerDraft, now: Date) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let key = try? encoder.encode(draft) else { return false }
        if let proof = entries[key] {
            touch(key)
            return proof.permits(now)
        }
        guard let inspected = OwnerReadClock.instant(draft.inspectedAt) else { return false }
        // Validation at inspection checks the complete immutable structure and
        // the original expiry grant. Current clock eligibility is never cached.
        do { try validate(draft, inspected) } catch { return false }
        var expiry: Date?
        for source in draft.sources {
            if let raw = source.permissions.expiresAt {
                guard let deadline = OwnerReadClock.instant(raw) else { return false }
                expiry = expiry.map { min($0, deadline) } ?? deadline
            }
        }
        let proof = Proof(inspectedAt: inspected, earliestExpiry: expiry)
        if key.count <= Self.maximumKeyBytes {
            while entries.count >= Self.maximumEntries || retainedKeyBytes + key.count > Self.maximumKeyBytes {
                let oldest = recency.removeFirst()
                entries.removeValue(forKey: oldest)
                retainedKeyBytes -= oldest.count
            }
            entries[key] = proof
            retainedKeyBytes += key.count
            recency.append(key)
        }
        return proof.permits(now)
    }

    mutating func removeAll() {
        entries.removeAll(); recency.removeAll(); retainedKeyBytes = 0
    }

    private mutating func touch(_ key: Data) {
        guard let index = recency.firstIndex(of: key) else { return }
        // Keep the stored Data value (shared with the dictionary key), rather
        // than retaining a second freshly encoded backing buffer after a hit.
        let stored = recency.remove(at: index)
        recency.append(stored)
    }
}

/// Same UTC/fraction arithmetic as the unchanged owner validator. Avoid the
/// millisecond truncation of ISO8601DateFormatter for a supported expiry clock.
private enum OwnerReadClock {
    static func instant(_ value: String) -> Date? {
        guard value.utf8.count <= 40,
              value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+\-][0-9]{2}:[0-9]{2})\z"#, options: .regularExpression) != nil else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let pieces = value.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3, pieces[0] >= 1,
              let day = calendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2])) else { return nil }
        let checked = calendar.dateComponents([.year,.month,.day], from: day)
        guard checked.year == pieces[0], checked.month == pieces[1], checked.day == pieces[2] else { return nil }
        let time = value.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard time.count == 3, time[0] < 24, time[1] < 60, time[2] < 60 else { return nil }
        let suffix = value.dropFirst(19)
        let fraction = suffix.prefix(while: { $0 != "Z" && $0 != "+" && $0 != "-" })
        let seconds = fraction.isEmpty ? 0 : (Double("0"+String(fraction.prefix(17))) ?? 0)
        var offset = 0
        if !value.hasSuffix("Z") {
            let zone = value.suffix(6)
            let hours = Int(zone.dropFirst().prefix(2))!, minutes = Int(zone.suffix(2))!
            guard hours < 24, minutes < 60 else { return nil }
            offset = (hours*3600 + minutes*60)*(zone.first == "+" ? 1 : -1)
        }
        return day.addingTimeInterval(Double(time[0]*3600 + time[1]*60 + time[2]-offset)+seconds)
    }
}

/// Failures saving private briefs to disk. At most 20 saved briefs are kept.
enum OwnerLocalError: LocalizedError {
    case savedLimit, preservedFile, writeFailed
    var errorDescription: String? {
        switch self {
        case .savedLimit: "This private workspace keeps up to 20 saved drafts. Remove one before saving another."
        case .preservedFile: "The original private saved file is protected because it could not be opened or moved aside."
        case .writeFailed: "Private research was not saved. The previous saved state was kept."
        }
    }
}

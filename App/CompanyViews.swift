//
//  CompanyViews.swift
//  Kea
//
//  Company screens. Sections: the Companies directory with SEC listing search and bundled peer
//  suggestions; SEC listing pages (live through `owner/v1/listing*` when connected, otherwise the
//  bundled snapshot); listed statements and peer comparison; the company hub (`CompanyView`,
//  `CompanyHub`: Overview, Research, Financials, Sources); shared figure and metric rows; the
//  screener and comparison desk (with saved comparisons and CSV export); insider transactions.
//  Several `// BEGIN FOUNDATION` blocks hold pure logic checked by off-device scripts.
//  Design: docs/ui/company.md
//  Design: docs/design/company-research.md
//

import SwiftUI
import Charts
import UniformTypeIdentifiers

// MARK: - Directory

/// The Companies directory: search across covered companies and SEC listings, the user's
/// follows and portfolio, and entry to the screener.
struct CompaniesView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var search = ""
    @State private var showsPortfolio = false
    @State private var selectedHolding: String?
    @Environment(\.scenePhase) private var scenePhase
    /// Today's moves for followed companies, from one quote read per visit; bound to the session and symbols.
    @State private var quoteRead: (key: QuoteKey, map: WatchlistHeatmap.Map)?

    private var watchlist = CompanyFollowing()

    private struct QuoteKey: Equatable {
        let session: UUID
        let symbols: [String]
    }

    /// Only the connected private desk prices followed companies, and only while the app is active.
    private var quoteKey: QuoteKey? {
        guard watchlist.usesPrivateDesk, owner.isConnected, scenePhase == .active else { return nil }
        let followed = watchlist.followedSymbols
        let symbols = watchlist.directory.filter { followed.contains($0.symbol) }.map(\.symbol).sorted()
        return symbols.isEmpty ? nil : QuoteKey(session: owner.sessionID, symbols: symbols)
    }

    /// Same-market-day moves only (`WatchlistHeatmap.map`), keyed by symbol.
    private func moves(for key: QuoteKey?) -> [String: WatchlistHeatmap.Tile] {
        guard let quoteRead, quoteRead.key == key else { return [:] }
        return Dictionary(quoteRead.map.tiles.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @MainActor private func readQuotes(_ key: QuoteKey?) async {
        guard let key else { return }
        guard let quotes = try? await owner.readMarketQuotes(key.symbols), !Task.isCancelled, key == quoteKey else { return }
        let names = watchlist.directory.filter { key.symbols.contains($0.symbol) }.map { (symbol: $0.symbol, name: $0.displayName) }
        quoteRead = (key, WatchlistHeatmap.map(quotes: quotes, companies: names))
    }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = watchlist.directory
        let privateAccess = watchlist.usesPrivateDesk
        let exactStatement = store.mode == .demo ? nil : FinancialHistorySelection.Statement.search(query, companies: directory)
        // A company name such as Realty Income is also a normal listing query.
        let wantedStatement = store.mode == .demo ? nil : FinancialHistorySelection.Statement.parseSearch(query, allowBareIncome: false)
        let searchesSEC = !query.isEmpty && store.mode != .demo && exactStatement == nil
        let selected = watchlist.followedSymbols
        let matches = exactStatement?.companies ?? directory.filter { $0.matchesDirectoryQuery(search) }
        let exactMatch = matches.first { $0.symbol.caseInsensitiveCompare(query) == .orderedSame }
        let following = matches.filter { selected.contains($0.symbol) }
        let others = matches.filter { !selected.contains($0.symbol) }
        let quote = quoteKey
        let movesBySymbol = moves(for: quote)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                KeaSearchField(text: $search, prompt: "Search ticker or company name")
                    .padding(.top, 4).padding(.bottom, 12)
                if !privateAccess { directoryStatus.padding(.bottom, 6) }
                if search.isEmpty {
                    // Explore: the screener, comparison and portfolio as compact cards, not stacked buttons.
                    KeaGlanceRail {
                        KeaGlanceCard(title: "Stock screener", detail: "Rank by reported growth and margins", symbol: "line.3.horizontal.decrease") {
                            router.push(.reportedStockScreen, in: .companies)
                        }
                        .accessibilityIdentifier("companies.stockScreen")
                        KeaGlanceCard(title: "Compare stocks", detail: "Reported figures side by side", symbol: "square.split.2x1",
                                      action: presentComparison)
                        .accessibilityIdentifier("companies.compare")
                        KeaGlanceCard(title: "Kea's calls", detail: "Every rating, price and date", symbol: "kea.bird") {
                            router.analyst = [.analystCalls]
                            router.show(.analyst)
                        }
                        .accessibilityIdentifier("companies.analystCalls")
                    }
                    .padding(.top, 8)
                    // Named screens with their criteria and top included results (Robinhood B1, A5).
                    if store.mode != .demo { ScreenPresetsRail().padding(.top, 18) }
                }

                if following.isEmpty && others.isEmpty && !searchesSEC {
                    TodayEmptyState(symbol: "magnifyingglass", title: "No supported match for “\(search)”",
                                    message: "Search Kea's covered companies by ticker or name.",
                                    primary: ("Clear search", { search = "" }))
                }
                if let exactStatement {
                    ForEach(exactStatement.companies) { company in
                        shortcutButton("\(company.symbol) \(exactStatement.statement.rawValue)",
                                       identifier: exactStatement.companies.count == 1
                                        ? "companies.search.statement" : "companies.search.statement.\(company.symbol)") {
                            openStatement(exactStatement.statement, for: company)
                        }
                    }
                } else if let exactMatch {
                    sectionShortcuts(for: exactMatch)
                }
                // Keep one row identity while a company moves across the two headings.
                // Two cards, Following and the rest, styled like Settings' sections. Rows keep one
                // identity inside each card while a company moves between them.
                if !following.isEmpty {
                    listHeader("Following", count: following.count)
                    companyCard(following, moves: movesBySymbol)
                }
                if !others.isEmpty {
                    listHeader(following.isEmpty ? "Supported companies" : "More to research", count: others.count)
                    companyCard(others, moves: movesBySymbol)
                }
                if searchesSEC {
                    SECListingSearchSection(query: wantedStatement?.company ?? query, curated: directory,
                                            included: !privateAccess, requestedStatement: wantedStatement?.statement)
                        .id(SECListingSearchSection.Key(session: owner.sessionID, query: query))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .canvasBackground()
        .sheet(isPresented: $showsPortfolio, onDismiss: {
            if let selectedHolding { router.push(.company(selectedHolding), in: .companies) }
            selectedHolding = nil
        }) {
            PortfolioPositionsView { ticker in
                selectedHolding = ticker
                showsPortfolio = false
            }
        }
        .task(id: quote) { await readQuotes(quote) }
        .task(id: store.mode == .demo) {
            guard store.mode != .demo else { return }
            await IncludedListingSearch.prepareDirectory()
        }
        .keaTabTitle("Companies")
        .trackScreen("companies")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
    }

    private func sectionShortcuts(for company: ResearchCompany) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { shortcutLinks(for: company) }
            VStack(alignment: .leading, spacing: 0) { shortcutLinks(for: company) }
        }
        .padding(.top, 8)
    }

    private func presentComparison() {
        let navigation = router
        navigation.presentComparison { [weak navigation] symbol, period in
            navigation?.push(.companyFinancials(symbol: symbol, selection: .init(period: period, metric: .revenue)), in: .companies)
        }
    }

    @ViewBuilder private func shortcutLinks(for company: ResearchCompany) -> some View {
        shortcutButton("\(company.symbol) Financials", identifier: "companies.search.financials") {
            router.push(.companyFinancials(symbol: company.symbol, selection: .init()), in: .companies)
        }
        shortcutButton("\(company.symbol) Research", identifier: "companies.search.research") {
            router.push(.companySection(symbol: company.symbol, section: .research), in: .companies)
        }
        if store.mode != .demo && !company.cik.isEmpty {
            Menu("Statements") {
                ForEach(FinancialHistorySelection.Statement.allCases) { statement in
                    Button(statement.rawValue) { openStatement(statement, for: company) }
                }
            }
            .font(.kea(.footnote, weight: .semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier("companies.search.statements")
        }
    }

    private func openStatement(_ statement: FinancialHistorySelection.Statement, for company: ResearchCompany) {
        router.push(.companyFinancials(symbol: company.symbol, selection: .init(statement: statement)), in: .companies)
    }

    private func shortcutButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kea(.subheadline, weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .accessibilityIdentifier(identifier)
    }

    private func companyCard(_ companies: [ResearchCompany], moves: [String: WatchlistHeatmap.Tile]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(companies) { company in
                CompanyRow(company: company, move: moves[company.symbol])
                if company.id != companies.last?.id { Hairline() }
            }
        }
        .padding(.horizontal, 16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline.opacity(0.6), lineWidth: 1))
    }

    private func listHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title.uppercased()).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Spacer()
            Text("\(count)").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 4)
        .padding(.top, 22).padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var directoryStatus: some View {
        switch store.directoryState {
        case .bundled, .loaded:
            EmptyView()
        case .loading:
            Label("Updating the supported list…", systemImage: "arrow.triangle.2.circlepath").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                NoticeView(text: "Showing the built-in list. \(message)", symbol: "exclamationmark.triangle", tone: .caution)
                Button("Retry") { store.loadDirectory() }.font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}

// BEGIN FOUNDATION INCLUDED LISTING SEARCH
/// Included listing search (CLAUDE-127). The first query reads and verifies the bundled listing directory,
/// which takes tens of milliseconds, so that read happens once off the main thread. Matches still come from
/// `IncludedReportedScreens.listings(matching:)`, so ticker, venue and issuer identity is unchanged.
enum IncludedListingSearch {
    /// Included matches for exactly one query.
    struct Prepared: Equatable {
        let query: String
        let listings: [SECListing]
    }

    /// `.preparing` while the directory is still being read; `.ready([])` is a verified empty result.
    enum Phase: Equatable {
        case preparing
        case ready([SECListing])
    }

    private static let lock = NSLock()
    private static var directoryReady = false

    static var isDirectoryReady: Bool { lock.withLock { directoryReady } }

    /// The phase for `query` without reading the directory on the calling thread. A result prepared for another
    /// query is never reused.
    static func phase(for query: String, prepared: Prepared?) -> Phase {
        if let prepared, prepared.query == query { return .ready(prepared.listings) }
        guard isDirectoryReady else { return .preparing }
        return .ready(IncludedReportedScreens.listings(matching: query))
    }

    /// Whether a section that rendered `rendered` for `query` must store prepared matches. This depends on the
    /// rendered phase, not on readiness now: if the directory warmup finished after a `.preparing` render, the
    /// section still stores a result so it renders again instead of keeping its searching row.
    static func needsPreparedResult(query: String, rendered: Phase?, prepared: Prepared?) -> Bool {
        SECListing.validQuery(query) && rendered == .preparing && prepared?.query != query
    }

    /// Matches for `query`, reading the bundled directory off the calling thread if this is the first use.
    static func prepare(_ query: String) async -> Prepared {
        await Task.detached(priority: .userInitiated) { matchesMarkingReady(query) }.value
    }

    /// Reads the directory once, before the first keystroke, when the search screen appears.
    static func prepareDirectory() async {
        guard !isDirectoryReady else { return }
        // Any valid query initializes the directory; its result is discarded.
        _ = await prepare("A")
    }

    private static func matchesMarkingReady(_ query: String) -> Prepared {
        // `listings(matching:)` returns early for an invalid query without reading the directory.
        guard SECListing.validQuery(query) else { return Prepared(query: query, listings: []) }
        let listings = IncludedReportedScreens.listings(matching: query)
        // A valid query has initialized the directory once `listings(matching:)` returns, so later reads are quick.
        lock.withLock { directoryReady = true }
        return Prepared(query: query, listings: listings)
    }
}
// END FOUNDATION INCLUDED LISTING SEARCH

// BEGIN FOUNDATION INCLUDED PEER SUGGESTIONS
/// Included peer suggestions (CLAUDE-128). The empty peer search derives suggestions from
/// `IncludedListedFinancialHistory.listings`, whose first use reads and hashes the bundled directory. Until that
/// read has happened, the suggestions are prepared off the main thread; the derivation itself is unchanged.
enum IncludedPeerSuggestions {
    typealias Suggestions = (title: String, listings: [SECListing])

    /// Suggestions for exactly one first stock; `suggestions == nil` is a verified "no suggested group".
    struct Prepared {
        let listing: SECListing
        let suggestions: Suggestions?
    }

    enum Phase {
        case preparing
        case ready(Suggestions?)
        var isPreparing: Bool { if case .preparing = self { true } else { false } }
    }

    /// The phase for `listing` without reading the directory on the calling thread. Suggestions prepared for
    /// another first stock are never returned.
    static func phase(for listing: SECListing, prepared: Prepared?) -> Phase {
        if let prepared, prepared.listing == listing { return .ready(prepared.suggestions) }
        guard IncludedListingSearch.isDirectoryReady else { return .preparing }
        return .ready(SECPeerComparison.suggestedPeers(for: listing, in: IncludedListedFinancialHistory.listings))
    }

    /// Reads the directory once (so a typed query matches in place afterwards), then derives the suggestions,
    /// both off the calling thread.
    static func prepare(_ listing: SECListing) async -> Prepared {
        await IncludedListingSearch.prepareDirectory()
        return await Task.detached(priority: .userInitiated) {
            Prepared(listing: listing, suggestions: SECPeerComparison.suggestedPeers(for: listing, in: IncludedListedFinancialHistory.listings))
        }.value
    }
}
// END FOUNDATION INCLUDED PEER SUGGESTIONS

// MARK: - SEC listing search

/// Search results from the server's SEC listing directory for the typed query, bound to the
/// session and query that asked for them.
private struct SECListingSearchSection: View {
    struct Key: Hashable { let session: UUID; let query: String }
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    let query: String
    let curated: [ResearchCompany]
    let included: Bool
    var excluding: String? = nil
    var choose: ((SECListing) -> Void)? = nil
    var requestedStatement: FinancialHistorySelection.Statement? = nil
    @State private var state: SearchState = .searching
    @State private var attempt = 0
    /// Included matches read off the main thread when the bundled directory wasn't ready yet.
    @State private var prepared: IncludedListingSearch.Prepared?

    private enum SearchState { case searching, unsupported, unavailable, found([SECListing]) }

    private var connectedMatches: [SECListing] {
        guard !included, case .found(let results) = state else { return [] }
        return results
    }

    var body: some View {
        // The phase this render shows; the preparation task is keyed on it.
        let phase: IncludedListingSearch.Phase? = SECListing.validQuery(query) ? IncludedListingSearch.phase(for: query, prepared: prepared) : nil
        VStack(alignment: .leading, spacing: 8) {
            if let phase {
                let funds = requestedStatement == nil ? FundResearch.localMatches(query).filter { $0.id != excluding } : []
                let archived: [SECListing] = if case .ready(let found) = phase { found } else { [] }
                let listings = visibleListings(archived: archived, funds: funds)
                let hasMatch = !listings.isEmpty || !funds.isEmpty || curated.contains { $0.matchesDirectoryQuery(query) }
                if !funds.isEmpty {
                    SectionHeader(title: "Funds")
                    ForEach(funds) { fund in
                        ListingNavigationRow(listing: fund, venue: "\(fund.exchange) · ETF") { open(fund) }
                            .accessibilityIdentifier("companies.fund." + fund.id)
                    }
                }
                if !listings.isEmpty {
                    SectionHeader(title: requestedStatement?.rawValue ?? (included ? "Included SEC listings" : "SEC listings"))
                    ForEach(listings) { listing in
                        ListingNavigationRow(listing: listing) { open(listing) }
                            .accessibilityIdentifier((requestedStatement == nil ? "companies.sec." : "companies.sec.statement.") + listing.id)
                        Hairline()
                    }
                }
                listingStatus(hasMatch: hasMatch, preparing: phase == .preparing)
            } else {
                Text("Search by ticker or company name using up to 96 characters.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .task(id: phase == .preparing) {
            // A render that showed preparing always gets a stored result, read off the main thread, even when the
            // directory warmup finished in between; later queries match in place.
            guard IncludedListingSearch.needsPreparedResult(query: query, rendered: phase, prepared: prepared) else { return }
            let requested = query
            let result = await IncludedListingSearch.prepare(requested)
            guard !Task.isCancelled, result.query == query else { return }
            prepared = result
        }
        .task(id: included ? nil : attempt) {
            guard !included, SECListing.validQuery(query) else { return }
            state = .searching
            do {
                try await Task.sleep(for: .milliseconds(350))
                let result = try await owner.searchSECListings(query)
                try Task.checkCancellation()
                if let result {
                    state = result.status == .available ? .found(result.listings) : .unavailable
                } else { state = .unsupported }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { state = .unavailable } }
        }
    }

    private func visibleListings(archived: [SECListing], funds: [SECListing]) -> [SECListing] {
        // Keep already rendered rows stable while the connected directory adds new matches.
        var seen = Set(funds.map(\.id))
        let combined = (archived + connectedMatches).filter { listing in
            listing.id != excluding
                && (requestedStatement == nil || FundResearch.matches(listing) == nil)
                && !curated.contains { $0.symbol == listing.symbol && $0.cik == listing.cik && $0.matchesDirectoryQuery(query) }
                && seen.insert(listing.id).inserted
        }
        let exact = query.uppercased()
        return combined.filter { $0.symbol == exact } + combined.filter { $0.symbol != exact }
    }

    private func open(_ listing: SECListing) {
        if let choose {
            choose(listing)
        } else if let requestedStatement {
            router.push(.listingFinancialStatement(listing, statement: requestedStatement), in: .companies)
        } else if FundResearch.matches(listing) != nil {
            router.push(.includedSECListing(listing), in: .companies)
        } else if let local = curated.first(where: { $0.symbol == listing.symbol && $0.cik == listing.cik }) {
            // The official legal name may match a search when the display name does not.
            router.push(.company(local.symbol), in: .companies)
        } else {
            router.push(.secListing(listing), in: .companies)
        }
    }

    @ViewBuilder private func listingStatus(hasMatch: Bool, preparing: Bool) -> some View {
        // Until the included directory is read, an empty list isn't a verified "no match".
        switch preparing && !hasMatch ? SearchState.searching : included ? .found([]) : state {
        case .searching:
            ProgressView(hasMatch ? "Checking for more SEC listings" : included ? "Searching included SEC listings" : "Searching SEC listings")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        case .unsupported:
            Text(hasMatch ? "Showing included results." : "No included match. The connected SEC directory is unavailable.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        case .unavailable:
            Text(hasMatch ? "Couldn’t check for more listings." : "Couldn’t search the SEC directory.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            Button("Retry SEC search") { attempt += 1 }.frame(minHeight: 44)
        case .found where !hasMatch:
            Text(included ? "No included SEC listings match “\(query)”."
                 : "No SEC listings match “\(query)”. Try another ticker or company name.")
        case .found:
            EmptyView()
        }
    }
}

/// One SEC listing result row (name, ticker, venue).
private struct ListingNavigationRow: View {
    let listing: SECListing
    var venue: String? = nil
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(listing.symbol).font(.mono(.headline, weight: .semibold))
                    Text(listing.name).font(.kea(.subheadline))
                    Text(venue ?? listing.exchange).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

// BEGIN FOUNDATION SEC PEER COMPARISON
/// Two SEC listings' figures side by side. Each company keeps its own fiscal dates; their amounts
/// are compared only when both periods close within a week of each
/// other, last about as long, and share unit and accounting basis. Otherwise the pair is shown with its
/// actual dates and the reason, and nothing is computed across the two.
enum SECPeerComparison {
    /// Product groups from the issuers’ business descriptions. The filings can use different SEC industry codes.
    private static let groups = [
        (title: "Equipment makers", ids: ["0000707549:LRCX:Nasdaq", "0000006951:AMAT:Nasdaq",
                                          "0000319201:KLAC:Nasdaq", "0000937966:ASML:Nasdaq"]),
        (title: "AI data-center connectivity", ids: ["0001736297:ALAB:Nasdaq", "0001596532:ANET:NYSE",
                                                    "0001807794:CRDO:Nasdaq", "0001835632:MRVL:Nasdaq"]),
    ]

    static func suggestedPeers(for listing: SECListing, in directory: [SECListing]) -> (title: String, listings: [SECListing])? {
        guard listing.valid, let group = groups.first(where: { $0.ids.contains(listing.id) }) else { return nil }
        let peers = group.ids.compactMap { id in
            directory.first { $0.id == id && rejection(first: listing, candidate: $0) == nil }
        }
        return peers.isEmpty ? nil : (group.title, peers)
    }

    enum Rejection: Equatable {
        case invalid, sameListing
        /// Another share class or listing of the same SEC issuer.
        case sameIssuer
        var message: String {
            switch self {
            case .invalid: "This listing can't be compared."
            case .sameListing: "This is the stock you're reading."
            case .sameIssuer: "Same SEC issuer (another share class or listing), so it isn't a peer."
            }
        }
    }

    enum Status: Equatable {
        /// `difference` is first minus second, in the shared unit; `higher` is nil when equal.
        case comparable(difference: Decimal, higher: SECListing?)
        case differentClose
        case differentLength
        case differentBasis
        case differentRevenue
        case differentUnit
        case onlyFirst
        case onlySecond
    }

    struct Row: Identifiable {
        let first: OwnerFinancialHistory.Point?
        let second: OwnerFinancialHistory.Point?
        let status: Status
        var periodEnd: String { max(first?.periodEnd ?? "", second?.periodEnd ?? "") }
        var id: String { (first?.periodEnd ?? "-") + "|" + (second?.periodEnd ?? "-") }
    }

    /// Only the first issuer's exact fiscal end can satisfy the quarter opened from its earnings exhibit.
    static func valueForOpenedQuarter<Value>(_ end: String?, in values: [Value], firstEnd: (Value) -> String?) -> Value? {
        guard let end else { return nil }
        return values.first { firstEnd($0) == end }
    }

    static func selectedRow(in rows: [Row], near target: Date?) -> Row? {
        guard let target else { return rows.first }
        func distance(_ row: Row) -> TimeInterval {
            [row.first, row.second].compactMap { $0.flatMap { day($0.periodEnd) } }
                .map { abs($0.timeIntervalSince(target)) }.min() ?? .infinity
        }
        return rows.min { distance($0) < distance($1) }
    }

    /// Fiscal dates can align even when the currencies or accounting bases differ.
    static func latestAlignedRow(in rows: [Row], period: ReportedScreenPeriod, asOf: Bool = false) -> Row? {
        rows.first { row in
            guard let first = row.first, let second = row.second,
                  let start = day(first.periodStart), let end = day(first.periodEnd),
                  let otherEnd = day(second.periodEnd), abs(end.timeIntervalSince(otherEnd)) <= 7 * 86_400 else { return false }
            return asOf || matchingPeriods(start: start, end: end, other: second, period: period)
        }
    }

    /// A separate view of the newest fiscal report for each listing, even when their dates differ.
    static func latestReportedRow(first: SECListingDetailReceipt.Metric, second: SECListingDetailReceipt.Metric,
                                  firstListing: SECListing, secondListing: SECListing, period: ReportedScreenPeriod) -> Row? {
        guard let a = first.points.max(by: { $0.periodEnd < $1.periodEnd }),
              let b = second.points.max(by: { $0.periodEnd < $1.periodEnd }) else { return nil }
        let status = comparisonStatus(a, b, first: first, second: second,
                                      firstListing: firstListing, secondListing: secondListing, period: period)
        return Row(first: a, second: b, status: status)
    }

    struct RevenueGrowth: Identifiable {
        let first: OwnerFinancialHistory.Point
        let second: OwnerFinancialHistory.Point
        let date: Date
        let firstChange: Decimal
        let secondChange: Decimal
        var id: String { first.periodEnd + "|" + second.periodEnd }
    }

    /// Percentage change from a shared reporting window. Each line uses its own reported baseline.
    static func revenueGrowth(_ rows: [Row], independentBases period: ReportedScreenPeriod? = nil) -> [RevenueGrowth] {
        let matched = rows.reversed().compactMap { row -> (OwnerFinancialHistory.Point, OwnerFinancialHistory.Point)? in
            guard let first = row.first, let second = row.second else { return nil }
            switch row.status {
            case .comparable:
                return (first, second)
            case .differentUnit, .differentBasis:
                guard let period, let start = day(first.periodStart), let end = day(first.periodEnd),
                      let otherEnd = day(second.periodEnd), abs(end.timeIntervalSince(otherEnd)) <= 7 * 86_400,
                      matchingPeriods(start: start, end: end, other: second, period: period) else { return nil }
                return (first, second)
            default:
                return nil
            }
        }
        guard matched.count > 1, let firstPair = matched.first,
              let firstBase = firstPair.0.decimal, firstBase > 0,
              let secondBase = firstPair.1.decimal, secondBase > 0 else { return [] }
        return matched.compactMap { first, second in
            guard let date = day(first.periodEnd), let a = first.decimal, a >= 0, let b = second.decimal, b >= 0 else { return nil }
            let aChange = (a - firstBase) / firstBase * 100
            let bChange = (b - secondBase) / secondBase * 100
            guard !aChange.isNaN, !bChange.isNaN else { return nil }
            return .init(first: first, second: second, date: date, firstChange: aChange, secondChange: bChange)
        }
    }

    struct RevenueYearOverYear {
        let current: OwnerFinancialHistory.Point
        let prior: OwnerFinancialHistory.Point
        let date: Date
        let percent: Decimal
    }

    struct QuarterlyStatement {
        let point: OwnerFinancialHistory.Point
        let source: URL
        let amount: Decimal
        let revenueLabel: String
        let currency: String
        let revenueGrowth: RevenueYearOverYear?
        let dilutedEPS: Decimal?
        var priorRevenue: Decimal? { revenueGrowth?.prior.decimal }
    }

    struct QuarterlyRelease {
        let id: String
        let revenue: OwnerFilingWatch.VerifiedRevenue
        let eps: OwnerFilingWatch.VerifiedEPS?
        let filedAt: String

        init?(_ item: OwnerFilingWatch.Item, listing: SECListing, now: Date) {
            let prefix = "sec:\(listing.cik):"
            guard item.eventId.hasPrefix(prefix), OwnerFilingWatch.reportedRevenueIssuers[item.symbol] == listing.cik,
                  let revenue = item.verifiedRevenue(now: now),
                  listing.originalURL(revenue.exhibit.absoluteString, accession: String(item.eventId.dropFirst(prefix.count))) == revenue.exhibit
            else { return nil }
            id = item.eventId
            self.revenue = revenue
            eps = item.verifiedDilutedEPS(now: now)
            filedAt = item.publishedAt
        }
    }

    /// The same fiscal-end tolerance as the historical quarterly comparison. Ties pick the earlier close.
    static func nearbyQuarter<Figure>(_ figures: [Figure], endingNear reference: String,
                                      end: (Figure) -> String) -> Figure? {
        guard let target = day(reference) else { return nil }
        return figures.compactMap { figure -> (figure: Figure, end: String, distance: TimeInterval)? in
            let key = end(figure)
            guard let date = day(key) else { return nil }
            let distance = abs(date.timeIntervalSince(target))
            guard distance <= 45 * 86_400 else { return nil }
            return (figure, key, distance)
        }.min { ($0.distance, $0.end) < ($1.distance, $1.end) }?.figure
    }

    static func latestQuarterlyStatement(in metrics: [SECListingDetailReceipt.Metric], listing: SECListing) -> QuarterlyStatement? {
        quarterlyStatement(in: metrics, listing: listing, endingNear: nil)
    }

    static func quarterlyStatement(in metrics: [SECListingDetailReceipt.Metric], listing: SECListing,
                                   endingNear reference: String?) -> QuarterlyStatement? {
        guard let revenue = metrics.first(where: { $0.id == OwnerFinancialHistory.Metric.ID.revenue.rawValue }) else { return nil }
        let candidates = revenue.points.compactMap { point -> (OwnerFinancialHistory.Point, URL, Decimal)? in
            guard let start = day(point.periodStart), let end = day(point.periodEnd),
                  ReportedScreenPeriod.quarterly.window.contains(Int(end.timeIntervalSince(start) / 86_400) + 1),
                  let amount = point.decimal, !amount.isNaN,
                  let source = listing.originalURL(point.filingUrl, accession: point.accession) else { return nil }
            return (point, source, amount)
        }
        let quarter = if let reference {
            nearbyQuarter(candidates, endingNear: reference) { $0.0.periodEnd }
        } else {
            candidates.max { $0.0.periodEnd < $1.0.periodEnd }
        }
        guard let (point, source, amount) = quarter else { return nil }
        let growth: RevenueYearOverYear? = if let comparison = yearOverYearRevenue(revenue, listing: listing, period: .quarterly)[point.periodEnd],
                                             comparison.current.periodStart == point.periodStart,
                                             comparison.current.accession == point.accession,
                                             comparison.current.decimal == amount,
                                             listing.originalURL(comparison.current.filingUrl, accession: point.accession) == source {
            comparison
        } else {
            nil
        }
        let eps = metrics.first {
            $0.id == OwnerFinancialHistory.Metric.ID.dilutedEPS.rawValue
                && $0.unit == "\(revenue.unit)/shares" && $0.accountingBasis == revenue.accountingBasis
        }?.points.first {
            $0.periodStart == point.periodStart && $0.periodEnd == point.periodEnd && $0.accession == point.accession
                && listing.originalURL($0.filingUrl, accession: $0.accession) == source
        }?.decimal
        return .init(point: point, source: source, amount: amount, revenueLabel: revenue.displayLabel,
                     currency: revenue.unit, revenueGrowth: growth, dilutedEPS: eps)
    }

    struct RevenueRatePair: Identifiable {
        let first: RevenueYearOverYear?
        let second: RevenueYearOverYear?
        var id: String { (first?.current.periodEnd ?? "-") + "|" + (second?.current.periodEnd ?? "-") }
        var dates: [Date] { Set([first?.date, second?.date].compactMap { $0 }).sorted() }
        var periodEnd: String { max(first?.current.periodEnd ?? "", second?.current.periodEnd ?? "") }
    }

    struct ExportFigure {
        let listing: SECListing
        let metric: SECListingDetailReceipt.Metric
        let current: OwnerFinancialHistory.Point?
        var baseline: OwnerFinancialHistory.Point? = nil
        var change: Decimal? = nil
    }

    static func csv(period: ReportedScreenPeriod, mode: String, figures: [ExportFigure]) -> String? {
        let header = ["Ticker", "Exchange", "SEC CIK", "Metric", "Frequency", "Mode", "Currency or unit", "Accounting basis",
                      "Fiscal period start", "Fiscal period end", "Filed", "Value", "Original filing", "Baseline period start",
                      "Baseline period end", "Baseline value", "Baseline filing", "Change percent"]
        var hasValues = false
        let rows = figures.map { figure -> String in
            func source(_ point: OwnerFinancialHistory.Point?) -> URL? {
                point.flatMap { figure.listing.originalURL($0.filingUrl, accession: $0.accession) }
            }
            let original = source(figure.current)
            let current = original == nil ? nil : figure.current
            let priorURL = current == nil ? nil : source(figure.baseline)
            let baseline = priorURL == nil ? nil : figure.baseline
            hasValues = hasValues || current?.decimal != nil
            let field = ComparisonCSVValue.field
            let number = ComparisonCSVValue.number
            let metadata = [figure.listing.symbol, figure.listing.exchange, figure.listing.cik, figure.metric.displayLabel, period.label,
                            mode, figure.metric.unit, figure.metric.accountingBasis,
                            isBalanceMetric(figure.metric.id) ? "" : current?.periodStart ?? "", current?.periodEnd ?? "",
                            current?.filedAt ?? ""].map(field)
            let values = [number(current?.decimal), field(original?.absoluteString ?? ""), field(baseline?.periodStart ?? ""),
                          field(baseline?.periodEnd ?? ""), number(baseline?.decimal), field(priorURL?.absoluteString ?? ""),
                          number(baseline == nil ? nil : figure.change)]
            return (metadata + values).joined(separator: ",")
        }
        return hasValues ? ([header.joined(separator: ",")] + rows).joined(separator: "\r\n") + "\r\n" : nil
    }

    static func yearOverYearPairs(in rows: [Row], first: [String: RevenueYearOverYear],
                                  second: [String: RevenueYearOverYear]) -> (latest: RevenueRatePair?, history: [RevenueRatePair]) {
        let newestFirst = first.values.max { $0.date < $1.date }
        let newestSecond = second.values.max { $0.date < $1.date }
        let latest = newestFirst == nil || newestSecond == nil ? nil : RevenueRatePair(first: newestFirst, second: newestSecond)
        let history = rows.compactMap { row -> RevenueRatePair? in
            let a = row.first.flatMap { first[$0.periodEnd] }
            let b = row.second.flatMap { second[$0.periodEnd] }
            return a == nil && b == nil ? nil : .init(first: a, second: b)
        }
        return (latest, history)
    }

    static func yearOverYearPair(in history: [RevenueRatePair], near date: Date) -> RevenueRatePair? {
        func distance(_ pair: RevenueRatePair) -> TimeInterval {
            pair.dates.map { abs($0.timeIntervalSince(date)) }.min() ?? .infinity
        }
        return history.min { distance($0) < distance($1) }
    }

    /// Each rate compares one issuer's reported amounts from matching fiscal periods a year apart.
    static func yearOverYearRevenue(_ metric: SECListingDetailReceipt.Metric, listing: SECListing,
                                    period: ReportedScreenPeriod) -> [String: RevenueYearOverYear] {
        guard metric.id == "revenue" else { return [:] }
        let points = metric.points.compactMap { point -> (point: OwnerFinancialHistory.Point, start: Date, end: Date)? in
            guard let start = day(point.periodStart), let end = day(point.periodEnd),
                  period.window.contains(Int(end.timeIntervalSince(start) / 86_400) + 1),
                  listing.originalURL(point.filingUrl, accession: point.accession) != nil else { return nil }
            return (point, start, end)
        }
        var results: [String: RevenueYearOverYear] = [:]
        for current in points {
            guard let amount = current.point.decimal, amount >= 0 else { continue }
            let candidates = points.filter { candidate in
                let startGap = Int(current.start.timeIntervalSince(candidate.start) / 86_400)
                let endGap = Int(current.end.timeIntervalSince(candidate.end) / 86_400)
                return (349...381).contains(startGap) && (349...381).contains(endGap)
                    && matchingPeriods(start: current.start, end: current.end, other: candidate.point, period: period)
            }
            let prior = candidates.min { lhs, rhs in
                let left = (lhs.point.accession == current.point.accession ? 0 : 1, abs(current.end.timeIntervalSince(lhs.end) - 365 * 86_400), lhs.point.periodEnd)
                let right = (rhs.point.accession == current.point.accession ? 0 : 1, abs(current.end.timeIntervalSince(rhs.end) - 365 * 86_400), rhs.point.periodEnd)
                return left < right
            }
            guard let prior, let base = prior.point.decimal, base > 0 else { continue }
            let percent = (amount - base) / base * 100
            guard !percent.isNaN else { continue }
            results[current.point.periodEnd] = .init(current: current.point, prior: prior.point, date: current.end, percent: percent)
        }
        return results
    }

    private static let profitMargins: [(String, ReportedMarginSeries.Kind)] = [
        ("gross_margin", .gross), ("operating_margin", .operating), ("net_margin", .net),
    ]
    private static let freeCashMarginID = "free_cash_flow_margin"
    private static let marginMetrics = profitMargins.map { (id: $0.0, operand: $0.1.metric.rawValue, label: $0.1.rawValue) }
        + [(id: freeCashMarginID, operand: "free_cash_flow", label: "Free cash flow margin")]

    static let metricOrder = (OwnerFinancialHistory.Metric.ID.core + [.dilutedEPS]).map(\.rawValue) + profitMargins.map(\.0)
    private static let balanceFields: [OwnerFinancialHistory.BalanceSheets.Balance.Field] = [.cash, .assets, .liabilities, .equity, .parentEquity]
    private static let liabilitiesToAssetsID = "balance_liabilities_to_assets"
    private static let cashFields: [(String, OwnerFinancialHistory.CashFlowStatements.Report.Field)] = [
        ("operating_cash_flow", .operating), ("investing_cash_flow", .investing), ("financing_cash_flow", .financing),
        ("capital_expenditure", .capitalExpenditure),
    ]
    static let peerMetricOrder = (OwnerFinancialHistory.Metric.ID.core.filter { $0 != .cashFlow } + [.dilutedEPS]).map(\.rawValue)
        + cashFields.map(\.0) + ["free_cash_flow"] + marginMetrics.map(\.id)
        + balanceFields.map { balanceMetricID($0) } + [liabilitiesToAssetsID]

    private static func balanceMetricID(_ field: OwnerFinancialHistory.BalanceSheets.Balance.Field) -> String {
        "balance_" + field.rawValue
    }

    static func isBalanceMetric(_ id: String) -> Bool {
        id == liabilitiesToAssetsID || balanceFields.contains { balanceMetricID($0) == id }
    }

    static func isCashMetric(_ id: String) -> Bool {
        id == "free_cash_flow" || id == freeCashMarginID || cashFields.contains { $0.0 == id }
    }

    static func balanceMetrics(_ reports: [OwnerFinancialHistory.BalanceSheets.Balance],
                               listing: SECListing) -> [SECListingDetailReceipt.Metric] {
        let valid = reports.filter { report in
            day(report.asOf) != nil && listing.originalURL(report.filingUrl, accession: report.accession) != nil
        }
        guard let latest = valid.max(by: { $0.asOf < $1.asOf }) else { return [] }
        let matching = valid.filter { $0.unit == latest.unit && $0.accountingBasis == latest.accountingBasis }
        let dateCounts = Dictionary(grouping: matching, by: \.asOf).mapValues(\.count)
        func metric(_ id: String, _ label: String, unit: String,
                    value: (OwnerFinancialHistory.BalanceSheets.Balance) -> String?) -> SECListingDetailReceipt.Metric? {
            let points = matching.compactMap { report -> OwnerFinancialHistory.Point? in
                guard dateCounts[report.asOf] == 1, let amount = value(report) else { return nil }
                return .init(value: amount, periodStart: report.asOf, periodEnd: report.asOf, form: report.form,
                             filedAt: report.filedAt, accession: report.accession, filingUrl: report.filingUrl)
            }.filter { $0.decimal != nil }.sorted { $0.periodEnd > $1.periodEnd }
            guard !points.isEmpty else { return nil }
            return .init(id: id, label: label, unit: unit, accountingBasis: latest.accountingBasis, points: points)
        }
        var metrics = balanceFields.compactMap { field in
            metric(balanceMetricID(field), field.label, unit: latest.unit) { $0.values[field.rawValue] }
        }
        if let ratio = metric(liabilitiesToAssetsID, "Liabilities / assets", unit: "%", value: {
            ComparisonCSVValue.number($0.liabilitiesAsPercentOfAssets)
        }) {
            metrics.append(ratio)
        }
        return metrics
    }

    static func addingCashStatements(to metrics: [SECListingDetailReceipt.Metric],
                                    reports: [OwnerFinancialHistory.CashFlowStatements.Report],
                                    listing: SECListing, period: ReportedScreenPeriod) -> [SECListingDetailReceipt.Metric] {
        typealias Report = OwnerFinancialHistory.CashFlowStatements.Report
        let valid = reports.filter { report in
            guard let start = day(report.periodStart), let end = day(report.periodEnd),
                  listing.originalURL(report.documentUrl ?? report.filingUrl, accession: report.accession) != nil else { return false }
            return period.window.contains(Int(end.timeIntervalSince(start) / 86_400) + 1)
        }
        guard let reference = valid.max(by: { $0.periodEnd < $1.periodEnd }) else { return metrics }
        let matching = valid.filter { $0.unit == reference.unit && $0.accountingBasis == reference.accountingBasis }
        let byEnd = Dictionary(grouping: matching, by: \.periodEnd)
        let reported = cashFields.map { id, field in (id, field.label, { (report: Report) in report.amount(field) }) }
        let candidates = reported + [("free_cash_flow", "Free cash flow (calculated)", { (report: Report) in report.freeCashFlow })]
        let additions = candidates.compactMap { id, label, value -> SECListingDetailReceipt.Metric? in
            let points = matching.compactMap { report -> OwnerFinancialHistory.Point? in
                guard byEnd[report.periodEnd]?.count == 1, let amount = value(report), !amount.isNaN,
                      let source = listing.originalURL(report.documentUrl ?? report.filingUrl, accession: report.accession) else { return nil }
                return .init(value: NSDecimalNumber(decimal: amount).stringValue, periodStart: report.periodStart,
                             periodEnd: report.periodEnd, form: report.form, filedAt: report.filedAt,
                             accession: report.accession, filingUrl: source.absoluteString, sourceRetrievedAt: report.retrievedAt)
            }.sorted { $0.periodEnd > $1.periodEnd }
            guard !points.isEmpty else { return nil }
            return .init(id: id, label: label, unit: reference.unit, accountingBasis: reference.accountingBasis, points: points)
        }
        return addingIncludedHistory(verified: metrics, included: additions, listing: listing, period: period).figures
    }

    static func includingMargins(_ metrics: [SECListingDetailReceipt.Metric]) -> [SECListingDetailReceipt.Metric] {
        guard let revenue = metrics.first(where: { $0.id == "revenue" }) else { return metrics }
        let ratios = marginMetrics.compactMap { id, operandID, label -> SECListingDetailReceipt.Metric? in
            guard let operand = metrics.first(where: {
                $0.id == operandID && $0.unit == revenue.unit && $0.accountingBasis == revenue.accountingBasis
            }) else { return nil }
            let points = revenue.points.compactMap { source -> OwnerFinancialHistory.Point? in
                guard let point = ReportedMarginSeries.match(revenue: source, amounts: operand.points) else { return nil }
                return .init(value: NSDecimalNumber(decimal: point.rate * 100).stringValue,
                             periodStart: source.periodStart, periodEnd: source.periodEnd, form: source.form,
                             filedAt: source.filedAt, accession: source.accession, filingUrl: source.filingUrl,
                             sourceSha256: source.sourceSha256, sourceRetrievedAt: source.sourceRetrievedAt)
            }
            guard !points.isEmpty else { return nil }
            return .init(id: id, label: label + (revenue.isNetRevenue ? " on net revenue" : ""),
                         unit: "%", accountingBasis: revenue.accountingBasis, points: points,
                         revenueConcept: revenue.revenueConcept, revenueNetOfInterest: revenue.revenueNetOfInterest)
        }
        return metrics + ratios
    }

    static func marginFormula(_ id: String) -> String? {
        switch id {
        case "gross_margin": "Gross profit divided by revenue in the same filing."
        case "operating_margin": "Operating income divided by revenue in the same filing."
        case "net_margin": "Net income divided by revenue in the same filing."
        case "free_cash_flow": "Operating cash flow less capital expenditure in the same filing."
        case freeCashMarginID: "Operating cash flow less capital expenditure, divided by revenue from the same filing and period."
        case liabilitiesToAssetsID: "Total liabilities divided by total assets from the same balance sheet. Each ratio uses its company’s reported currency."
        default: nil
        }
    }

    static func rejection(first: SECListing, candidate: SECListing) -> Rejection? {
        guard first.valid, candidate.valid else { return .invalid }
        if candidate.id == first.id { return .sameListing }
        if candidate.cik == first.cik { return .sameIssuer }
        return nil
    }

    static func searchMatches(included: [SECListing], verified: [SECListing], query: String) -> [SECListing] {
        let ticker = query.uppercased()
        var seen: Set<String> = []
        let matches = (verified + included).filter { $0.valid && seen.insert($0.id).inserted }
        let exact = matches.filter { $0.symbol == ticker }
        let others = matches.filter { $0.symbol != ticker }
        return Array((exact + others).prefix(12))
    }

    static func prospectusMetrics(_ prospectus: OwnerProspectusFinancials, listing: SECListing, now: Date) -> [SECListingDetailReceipt.Metric] {
        guard listing.valid, listing.id == "0002130357:ANT:Nasdaq",
              (try? prospectus.validate(now: now)) != nil, let report = prospectus.report else { return [] }
        let values: [(OwnerFinancialHistory.Metric.ID, KeyPath<OwnerProspectusFinancials.Quarter, String>)] = [
            (.revenue, \.revenue), (.operatingIncome, \.operatingIncome), (.netIncome, \.netIncome),
        ]
        return values.map { metric, path in
            let points = report.quarterly.reversed().map { quarter in
                OwnerFinancialHistory.Point(value: quarter[keyPath: path], periodStart: quarter.periodStart, periodEnd: quarter.periodEnd,
                    form: "424B4", filedAt: report.filedAt, accession: report.accession, filingUrl: report.originalUrl,
                    sourceSha256: report.sourceSha256, sourceRetrievedAt: report.retrievedAt)
            }
            return .init(id: metric.rawValue, label: metric.label, unit: report.currency, accountingBasis: report.accountingBasis, points: points)
        }
    }

    static func tsmQuarterMetrics(_ quarter: OwnerTSMQuarterReport, listing: SECListing, now: Date) -> [SECListingDetailReceipt.Metric] {
        guard listing.valid, listing.id == "0001046179:TSM:NYSE",
              (try? quarter.validate(now: now)) != nil, let report = quarter.report else { return [] }
        let revenue = quarter.historyPoints(now: now)
        guard !revenue.isEmpty else { return [] }
        var earnings: [String: OwnerFinancialHistory.Point] = [:]
        for filing in quarter.verifiedReports(now: now) {
            guard let eps = filing.verifiedDilutedEPS else { continue }
            for (period, amount) in [(filing.current, eps.current.amount), (filing.prior, eps.prior.amount)] where earnings[period.periodEnd] == nil {
                earnings[period.periodEnd] = .init(value: NSDecimalNumber(decimal: amount).stringValue, periodStart: period.periodStart,
                    periodEnd: period.periodEnd, form: "6-K", filedAt: filing.filedAt, accession: filing.accession, filingUrl: filing.exhibitUrl)
            }
        }
        var metrics: [SECListingDetailReceipt.Metric] = [
            .init(id: "revenue", label: "Revenue", unit: report.currency, accountingBasis: report.accountingBasis, points: revenue),
        ]
        if !earnings.isEmpty {
            metrics.append(.init(id: "diluted_eps", label: "Diluted EPS", unit: report.currency + "/shares", accountingBasis: report.accountingBasis,
                                 points: earnings.values.sorted { $0.periodEnd > $1.periodEnd }))
        }
        return metrics
    }

    /// Metric ids both receipts report, revenue first.
    static func sharedMetrics(_ first: SECListingDetailReceipt, _ second: SECListingDetailReceipt) -> [String] {
        sharedMetrics(first.annualMetrics, second.annualMetrics)
    }

    static func sharedMetrics(_ first: [SECListingDetailReceipt.Metric], _ second: [SECListingDetailReceipt.Metric]) -> [String] {
        let a = Set(first.map(\.id)), b = Set(second.map(\.id))
        return peerMetricOrder.filter { a.contains($0) && b.contains($0) }
    }

    struct History {
        let figures: [SECListingDetailReceipt.Metric]
        let includedPeriods: [String: Set<String>]

        func usesIncluded(_ id: String, ending end: String) -> Bool {
            let dependencies = SECPeerComparison.marginMetrics.first { $0.id == id }.map { ["revenue", $0.operand] } ?? []
            return ([id] + dependencies).contains { includedPeriods[$0]?.contains(end) == true }
        }
    }

    /// Keep connected observations for overlapping fiscal periods. Extend only with original SEC points
    /// of the same measure and basis, so a shorter live receipt cannot erase verified history.
    static func addingIncludedHistory(verified: [SECListingDetailReceipt.Metric], included: [SECListingDetailReceipt.Metric],
                                     listing: SECListing, period: ReportedScreenPeriod) -> History {
        let archiveByID = Dictionary(grouping: included, by: \.id)
        var includedPeriods: [String: Set<String>] = [:]
        var figures = verified.map { current -> SECListingDetailReceipt.Metric in
            guard let candidates = archiveByID[current.id], candidates.count == 1, let archived = candidates.first,
                  current.unit == archived.unit, current.accountingBasis == archived.accountingBasis,
                  current.isNetRevenue == archived.isNetRevenue, current.revenueConcept == archived.revenueConcept else { return current }
            let ends = Set(current.points.map(\.periodEnd))
            let pairedDates = isBalanceMetric(current.id) ? [] : current.points.compactMap { point -> (Date, Date)? in
                guard let start = day(point.periodStart), let end = day(point.periodEnd) else { return nil }
                return (start, end)
            }
            let week: TimeInterval = 7 * 86_400
            let additions = archivePoints(archived, listing: listing, period: period).filter { point in
                !ends.contains(point.point.periodEnd) && !pairedDates.contains { start, end in
                    abs(start.timeIntervalSince(point.start)) <= week && abs(end.timeIntervalSince(point.end)) <= week
                }
            }.map(\.point)
            guard !additions.isEmpty else { return current }
            includedPeriods[current.id] = Set(additions.map(\.periodEnd))
            return .init(id: current.id, label: current.label, unit: current.unit, accountingBasis: current.accountingBasis,
                         points: (current.points + additions).sorted { $0.periodEnd > $1.periodEnd },
                         revenueConcept: current.revenueConcept, revenueNetOfInterest: current.revenueNetOfInterest)
        }
        let checked = Set(verified.map(\.id))
        for archived in included where !checked.contains(archived.id) && archiveByID[archived.id]?.count == 1 {
            let points = archivePoints(archived, listing: listing, period: period).map(\.point)
            guard !points.isEmpty else { continue }
            figures.append(.init(id: archived.id, label: archived.label, unit: archived.unit, accountingBasis: archived.accountingBasis,
                                 points: points, revenueConcept: archived.revenueConcept, revenueNetOfInterest: archived.revenueNetOfInterest))
            includedPeriods[archived.id] = Set(points.map(\.periodEnd))
        }
        return .init(figures: figures, includedPeriods: includedPeriods)
    }

    private static func archivePoints(_ metric: SECListingDetailReceipt.Metric, listing: SECListing,
                                      period: ReportedScreenPeriod) -> [(point: OwnerFinancialHistory.Point, start: Date, end: Date)] {
        let counts = Dictionary(grouping: metric.points, by: \.periodEnd).mapValues(\.count)
        return metric.points.compactMap { point in
            guard counts[point.periodEnd] == 1, let amount = point.decimal, !amount.isNaN,
                  let start = day(point.periodStart), let end = day(point.periodEnd),
                  listing.originalURL(point.filingUrl, accession: point.accession) != nil else { return nil }
            let matches = isBalanceMetric(metric.id) ? start == end : period.window.contains(Int(end.timeIntervalSince(start) / 86_400) + 1)
            return matches ? (point, start, end) : nil
        }.sorted { $0.point.periodEnd > $1.point.periodEnd }
    }

    /// Fiscal periods paired by nearest close within about half their length, most recent first.
    static func rows(first: SECListingDetailReceipt.Metric, second: SECListingDetailReceipt.Metric,
                     firstListing: SECListing, secondListing: SECListing, period: ReportedScreenPeriod = .annual) -> [Row] {
        let maximumGap: TimeInterval = (period == .annual ? 183 : 45) * 86_400
        let a = first.points.sorted { $0.periodEnd > $1.periodEnd }
        var remaining = second.points.sorted { $0.periodEnd > $1.periodEnd }
        var rows: [Row] = []
        for point in a {
            guard let end = day(point.periodEnd), day(point.periodStart) != nil else { continue }
            let nearest = remaining.enumerated().compactMap { index, other -> (Int, TimeInterval)? in
                guard let otherEnd = day(other.periodEnd) else { return nil }
                let gap = abs(otherEnd.timeIntervalSince(end))
                return gap <= maximumGap ? (index, gap) : nil
            }.min { $0.1 < $1.1 }
            guard let (index, _) = nearest else { rows.append(Row(first: point, second: nil, status: .onlyFirst)); continue }
            let other = remaining.remove(at: index)
            let status = comparisonStatus(point, other, first: first, second: second,
                                          firstListing: firstListing, secondListing: secondListing, period: period)
            rows.append(Row(first: point, second: other, status: status))
        }
        rows += remaining.map { Row(first: nil, second: $0, status: .onlySecond) }
        return rows.sorted { $0.periodEnd > $1.periodEnd }
    }

    private static func comparisonStatus(_ a: OwnerFinancialHistory.Point, _ b: OwnerFinancialHistory.Point,
                                         first: SECListingDetailReceipt.Metric, second: SECListingDetailReceipt.Metric,
                                         firstListing: SECListing, secondListing: SECListing, period: ReportedScreenPeriod) -> Status {
        if first.unit != second.unit { return .differentUnit }
        if first.accountingBasis != second.accountingBasis { return .differentBasis }
        if first.isNetRevenue != second.isNetRevenue { return .differentRevenue }
        guard let end = day(a.periodEnd), let otherEnd = day(b.periodEnd),
              abs(end.timeIntervalSince(otherEnd)) <= 7 * 86_400 else { return .differentClose }
        let aligned = if isBalanceMetric(first.id) {
            first.id == second.id && a.periodStart == a.periodEnd && b.periodStart == b.periodEnd
        } else {
            day(a.periodStart).map { matchingPeriods(start: $0, end: end, other: b, period: period) } ?? false
        }
        guard aligned else {
            return .differentLength
        }
        guard let x = a.decimal, let y = b.decimal else { return .differentUnit }
        return .comparable(difference: x - y, higher: x > y ? firstListing : x < y ? secondListing : nil)
    }

    private static func day(_ text: String) -> Date? {
        OwnerFilingCheckValidator.timestamp(text, dateAllowed: true)
    }

    private static func matchingPeriods(start: Date, end: Date, other: OwnerFinancialHistory.Point,
                                        period: ReportedScreenPeriod) -> Bool {
        guard let otherStart = day(other.periodStart), let otherEnd = day(other.periodEnd) else { return false }
        let days = Int((end.timeIntervalSince(start) / 86_400).rounded()) + 1
        let otherDays = Int((otherEnd.timeIntervalSince(otherStart) / 86_400).rounded()) + 1
        return period.window.contains(days) && period.window.contains(otherDays) && abs(days - otherDays) <= 7
    }

    /// Why a pair isn't computed, with the actual dates or bases.
    static func explanation(_ row: Row, first: SECListingDetailReceipt.Metric, second: SECListingDetailReceipt.Metric,
                            firstListing: SECListing, secondListing: SECListing, period: ReportedScreenPeriod = .annual) -> String? {
        let cadence = period == .annual ? "fiscal year" : "fiscal quarter"
        switch row.status {
        case .comparable: return nil
        case .differentClose:
            if isBalanceMetric(first.id) {
                return "The balance sheets use different reporting dates (\(row.first?.periodEnd ?? "") vs \(row.second?.periodEnd ?? ""))."
            }
            let plural = period == .annual ? "Fiscal years" : "Fiscal quarters"
            return "\(plural) close on different dates (\(row.first?.periodEnd ?? "") vs \(row.second?.periodEnd ?? ""))."
        case .differentLength: return "A direct comparison needs two full \(cadence)s of similar length."
        case .differentBasis: return "Different accounting bases (\(first.accountingBasis) vs \(second.accountingBasis)), so they aren't compared."
        case .differentRevenue: return "Each company reports a different measure of revenue."
        case .differentUnit: return "Reported in \(first.unit) and \(second.unit). Each amount uses its original unit."
        case .onlyFirst:
            return isBalanceMetric(first.id) ? "\(secondListing.symbol) has no balance-sheet figure near this date."
                : "\(secondListing.symbol) has no \(cadence) near this one in the checked SEC facts."
        case .onlySecond:
            return isBalanceMetric(second.id) ? "\(firstListing.symbol) has no balance-sheet figure near this date."
                : "\(firstListing.symbol) has no \(cadence) near this one in the checked SEC facts."
        }
    }
}

/// The comparison peer chosen for each first stock, kept across sources and returns.
struct SECPeerSelection: Codable, Equatable {
    var peers: [String: SECListing] = [:]
    static func decode(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self, from: data)) ?? .init() }
    func peer(for listing: SECListing) -> SECListing? {
        guard let peer = peers[listing.id], SECPeerComparison.rejection(first: listing, candidate: peer) == nil else { return nil }
        return peer
    }
}
// END FOUNDATION SEC PEER COMPARISON

// BEGIN FOUNDATION SEC LISTING ABOUT
/// Text for the SEC listing About section. Pointers to the original report only; no generated summary.
enum SECListingAbout {
    /// Where the annual report describes the business and how it earns revenue.
    static func businessGuide(form: String) -> String {
        switch form {
        case "10-K": "Item 1 (Business) of this annual report describes the company’s products, segments and how it earns revenue."
        case "20-F": "Item 4 (Information on the Company) of this annual report describes the company’s business and how it earns revenue."
        case "40-F": "The annual information form filed with this report describes the company’s business and how it earns revenue."
        default: "The original annual report describes the company’s business."
        }
    }

    /// "From Jan 2, 2001 to Mar 4, 2005", "Until Mar 4, 2005", "From Jan 2, 2001", or "Dates not reported".
    static func dates(from: String?, to: String?, locale: Locale = .current) -> String {
        func day(_ value: String) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let parts = value.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
            style.timeZone = TimeZone(secondsFromGMT: 0)!
            return date.formatted(style)
        }
        switch (from, to) {
        case let (from?, to?): return "From \(day(from)) to \(day(to))"
        case let (nil, to?): return "Until \(day(to))"
        case let (from?, nil): return "From \(day(from))"
        case (nil, nil): return "Dates not reported"
        }
    }
}
// END FOUNDATION SEC LISTING ABOUT

// BEGIN FOUNDATION SEC LISTING SERIES
/// Selection rules for a listed company's interactive financials. Annual comes from the validated
/// annual metrics; quarterly only from validated standalone 10-Q quarters, and only when present.
enum SECListingSeries {
    static func includedMetrics(_ listing: SECListing, period: ReportedScreenPeriod, now: Date = .now,
                                includePeerStatements: Bool = false) -> [SECListingDetailReceipt.Metric] {
        if period == .quarterly, listing.id == "0002130357:ANT:Nasdaq", let prospectus = IncludedFinancialHistory.antQuarter {
            return SECPeerComparison.prospectusMetrics(prospectus, listing: listing, now: now)
        }
        if period == .quarterly, listing.id == "0001046179:TSM:NYSE", let report = IncludedFinancialHistory.tsmQuarter {
            return SECPeerComparison.tsmQuarterMetrics(report, listing: listing, now: now)
        }
        if let receipt = IncludedListedFinancialHistory.history(for: listing) {
            let rows = metrics(receipt, period: period == .annual ? .annual : .quarterly, now: now, includePeerStatements: includePeerStatements)
            if !rows.isEmpty { return rows }
        }
        if let company = ResearchCompany.initial.first(where: { $0.symbol == listing.symbol && $0.cik == listing.cik }),
           let history = IncludedFinancialHistory.recent(for: company) {
            let rows = (history.metrics + (history.supplementalMetrics ?? [])).compactMap { metric -> SECListingDetailReceipt.Metric? in
                let points = period == .annual ? metric.annual : metric.quarterly
                guard SECPeerComparison.metricOrder.contains(metric.id.rawValue), !points.isEmpty,
                      let unit = metric.unit, let basis = metric.accountingBasis else { return nil }
                let concept = ReportedRevenueConcept.required(for: listing.cik, metric: metric.id.rawValue)
                guard concept.map({ metric.concept == $0.rawValue }) ?? true else { return nil }
                return .init(id: metric.id.rawValue, label: metric.label, unit: unit, accountingBasis: basis,
                             points: points, revenueConcept: concept)
            }
            if includePeerStatements {
                let flows = history.cashFlows(for: period == .annual ? .annual : .quarterly, depth: .recent)
                let balances = period == .annual ? history.balanceSheets?.annual : history.balanceSheets?.quarterly
                let enriched = SECPeerComparison.addingCashStatements(to: rows, reports: flows, listing: listing, period: period)
                    + SECPeerComparison.balanceMetrics(balances ?? [], listing: listing)
                if !enriched.isEmpty { return enriched }
            } else if !rows.isEmpty { return rows }
        }
        return IncludedReportedScreens.comparisonMetrics(for: listing, period: period)
    }

    static let klaListingID = "0000319201:KLAC:Nasdaq"
    private static let klaSplitDate = "2026-06-11"
    static let klaPerShareBasis = "KLA’s per-share chart uses filings after its June 2026 ten-for-one split."

    enum Period: String, Codable, CaseIterable { case annual = "Annual", quarterly = "Quarterly" }

    struct Selection: Codable, Equatable {
        var period: Period = .annual
        var metric: String? = nil
    }

    /// The period and metric chosen for each listing, kept when sources open and close.
    struct Store: Codable, Equatable {
        var byListing: [String: Selection] = [:]
        static func decode(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self, from: data)) ?? .init() }
    }

    /// Revenue first, then the other reported lines.
    static func metrics(_ receipt: SECListingDetailReceipt, period: Period, now: Date,
                        includePeerStatements: Bool = false) -> [SECListingDetailReceipt.Metric] {
        let source = period == .annual ? receipt.annualMetrics : receipt.validatedQuarterlyMetrics(now: now)
        let figures = SECPeerComparison.metricOrder.compactMap { id -> SECListingDetailReceipt.Metric? in
            guard let metric = source.first(where: { $0.id == id }) else { return nil }
            guard receipt.listing.id == klaListingID, id == OwnerFinancialHistory.Metric.ID.dilutedEPS.rawValue else { return metric }
            let restated = metric.points.filter { $0.filedAt >= klaSplitDate }
            guard !restated.isEmpty else { return nil }
            return .init(id: metric.id, label: metric.label, unit: metric.unit, accountingBasis: metric.accountingBasis,
                         points: restated, revenueConcept: metric.revenueConcept, revenueNetOfInterest: metric.revenueNetOfInterest)
        }
        guard includePeerStatements else { return figures }
        let flows = receipt.validatedCashFlows(now: now)
        let balances = receipt.validatedBalanceSheets(now: now)
        return SECPeerComparison.addingCashStatements(to: figures, reports: period == .annual ? flows.annual : flows.interim,
                                                     listing: receipt.listing, period: period == .annual ? .annual : .quarterly)
            + SECPeerComparison.balanceMetrics(period == .annual ? balances.annual : balances.interim, listing: receipt.listing)
    }

    /// The saved selection where it still applies; otherwise Annual (when quarterly is absent) and revenue or the first metric.
    static func resolve(_ selection: Selection, receipt: SECListingDetailReceipt, now: Date) -> (period: Period, metric: SECListingDetailReceipt.Metric?) {
        var period = selection.period
        if metrics(receipt, period: period, now: now).isEmpty { period = .annual }
        let available = metrics(receipt, period: period, now: now)
        return (period, available.first { $0.id == selection.metric } ?? available.first)
    }

    /// Oldest first, for a chart on real dates.
    static func chronological(_ metric: SECListingDetailReceipt.Metric) -> [OwnerFinancialHistory.Point] {
        metric.points.sorted { $0.periodEnd < $1.periodEnd }
    }

    /// The reported period nearest a touched date; nil for an empty series.
    static func nearest(_ metric: SECListingDetailReceipt.Metric, to date: Date) -> OwnerFinancialHistory.Point? {
        metric.points.min { lhs, rhs in
            let a = OwnerFilingCheckValidator.timestamp(lhs.periodEnd, dateAllowed: true).map { abs($0.timeIntervalSince(date)) } ?? .infinity
            let b = OwnerFilingCheckValidator.timestamp(rhs.periodEnd, dateAllowed: true).map { abs($0.timeIntervalSince(date)) } ?? .infinity
            return a < b
        }
    }

    /// "USD 130.5B" or "USD 2.94 per diluted share"; exact digits stay available in the row.
    static func valueText(_ point: OwnerFinancialHistory.Point, unit: String, locale: Locale = .current) -> String {
        guard let amount = point.decimal else { return point.value }
        return amountText(amount, unit: unit, locale: locale)
    }

    static func amountText(_ amount: Decimal, unit: String, locale: Locale) -> String {
        let currency = unit.prefix(3)
        if unit.hasSuffix("/shares") {
            return "\(currency) \(amount.formatted(.number.precision(.fractionLength(2...4)).locale(locale))) per diluted share"
        }
        return "\(currency) \(amount.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))"
    }

    static func unitText(_ unit: String) -> String {
        let code = unit.prefix(3)
        let currency = code == "USD" ? "US dollars" : String(code)
        return unit.hasSuffix("/shares") ? "\(currency) per diluted share" : currency
    }
}

/// Labels for as-filed statement periods. Interim cash flows are named by their complete cumulative range.
enum SECListingStatementText {
    static func months(start: String, end: String, interim: Bool) -> Int? {
        guard let from = OwnerFilingCheckValidator.timestamp(start, dateAllowed: true),
              let to = OwnerFilingCheckValidator.timestamp(end, dateAllowed: true) else { return nil }
        return SECListingDetailReceipt.cashFlowMonths(start: from, end: to, interim: interim)
    }

    /// "Fiscal year Jan 27, 2025 – Jan 25, 2026", "Three months …", "Six months … (year to date)".
    static func period(start: String, end: String, interim: Bool, locale: Locale = .current) -> String {
        let range = "\(day(start, locale)) – \(day(end, locale))"
        switch months(start: start, end: end, interim: interim) {
        case 12?: return "Fiscal year \(range)"
        case 3?: return "Three months \(range)"
        case 6?: return "Six months \(range) (year to date)"
        case 9?: return "Nine months \(range) (year to date)"
        default: return range
        }
    }

    /// Short chip titles: "FY Jan 25, 2026", "3 mo · Jul 27, 2026", "6 mo · Jul 27, 2026".
    static func chip(start: String, end: String, interim: Bool, locale: Locale = .current) -> String {
        guard let months = months(start: start, end: end, interim: interim) else { return day(end, locale) }
        return months == 12 ? "FY \(day(end, locale))" : "\(months) mo · \(day(end, locale))"
    }

    private static func day(_ value: String, _ locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.formatted(style)
    }
}
// END FOUNDATION SEC LISTING SERIES

// MARK: - SEC listing pages

/// The page for any SEC-listed ticker. Funds go to fund research; with a server connected it
/// reads live (`SECListingReader`), otherwise it shows the bundled snapshot when one exists.
struct SECListingView: View {
    @Environment(\.localCompanyNavigation) private var localNavigation
    let listing: SECListing
    var prefersIncluded = false
    var originTab: AppTab? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var switcherShown = false
    @State private var selected: SECListing?
    @State private var embeddedListing: SECListing?

    var body: some View {
        let current = embeddedListing ?? listing
        Group {
            stockPage(current)
        }
        .toolbar {
            if current.valid && store.mode != .demo {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { switcherShown = true } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Switch company")
                    .accessibilityHint("Current company: \(current.name)")
                    .accessibilityIdentifier("company.listing.switch")
                }
            }
        }
        .trackScreen("listing", ["ticker": .string(current.symbol)])
        .sheet(isPresented: $switcherShown, onDismiss: switchCompany) {
            ListingSwitchPicker(current: current) { next in
                selected = next
                switcherShown = false
            }
        }
    }

    @ViewBuilder private func stockPage(_ listing: SECListing) -> some View {
        if store.mode != .demo, let fund = FundResearch.matches(listing) {
            FundResearchView(fund: fund).id(listing.id)
        } else if listing.valid && store.mode != .demo && owner.isConnected && (!prefersIncluded || embeddedListing != nil) {
            SECListingReader(listing: listing).id("\(owner.sessionID)|\(listing.id)")
        } else if listing.valid && store.mode != .demo {
            IncludedSECListingRoute(listing: listing).id(listing)
        } else {
            RouteUnavailableView(title: "SEC listing unavailable",
                                 message: "Return to Companies to find a listing on your connected private desk.")
        }
    }

    private func switchCompany() {
        guard let selected else { return }
        self.selected = nil
        if let originTab, localNavigation == nil { router.switchListing(to: selected, from: listing, in: originTab) }
        else { embeddedListing = selected }
    }
}

// BEGIN FOUNDATION INCLUDED LISTING SNAPSHOT
/// The bundled figures one exact listing screen reads, prepared once off the main thread when the listing opens.
/// Each render previously rescanned the screens archive and, for some listings, revalidated the whole filed receipt.
struct IncludedListingSnapshot {
    let listing: SECListing
    let factsByPeriod: [ReportedScreenPeriod: [IncludedReportedScreens.ListingFact]]
    let release: (item: OwnerFilingWatch.Item, revenue: OwnerFilingWatch.VerifiedRevenue)?
    /// The latest filed result from the bundled receipt, for listings without bundled earnings releases or with interim 6-K figures.
    let filedResult: EarningsCalendarEvent?
    let history: SECListingDetailReceipt?
    let hasComparableFigures: Bool

    /// Same identity checks as the calls it replaces: every lookup keys on this exact listing.
    static func prepare(_ listing: SECListing, now: Date) -> Self {
        let facts = Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map {
            ($0, IncludedReportedScreens.facts(for: listing, period: $0))
        })
        let quarterly = latest(facts[.quarterly] ?? [])
        let history = IncludedListedFinancialHistory.history(for: listing)
        let needsFiled = SECListingDetailReceipt.reportedInterimListingIDs.contains(listing.id) || !IncludedListedEarnings.supports(listing)
        return .init(listing: listing, factsByPeriod: facts,
                     release: IncludedListedEarnings.newest(for: listing, after: quarterly?.result.periodEnd, now: now),
                     filedResult: history != nil && needsFiled ? EarningsCalendarEvent.includedFiledResult(for: listing, now: now) : nil,
                     history: history,
                     hasComparableFigures: ReportedScreenPeriod.allCases.contains { IncludedReportedScreens.hasFigures(listing, period: $0) })
    }

    /// Whether the included route has anything to show: screen figures or a validated history.
    var isAvailable: Bool { factsByPeriod.values.contains { !$0.isEmpty } || history != nil }

    /// The interim 6-K result, only for listings whose quarterly figures come from one.
    var interim: EarningsCalendarEvent? {
        SECListingDetailReceipt.reportedInterimListingIDs.contains(listing.id) ? filedResult : nil
    }

    /// Shown while the connected read is pending, only where no bundled earnings release covers the listing.
    var connectedPreview: EarningsCalendarEvent? {
        IncludedListedEarnings.supports(listing) ? nil : filedResult
    }

    var availablePeriods: [ReportedScreenPeriod] {
        ReportedScreenPeriod.allCases.filter {
            ($0 == .quarterly && (release != nil || interim?.fiscalPeriod == "Fiscal quarter")) || !(factsByPeriod[$0] ?? []).isEmpty
        }
    }

    func facts(_ period: ReportedScreenPeriod) -> [IncludedReportedScreens.ListingFact] { factsByPeriod[period] ?? [] }
    func latestFact(_ period: ReportedScreenPeriod) -> IncludedReportedScreens.ListingFact? { Self.latest(facts(period)) }

    /// Matches `IncludedReportedScreens.latestFact`.
    private static func latest(_ facts: [IncludedReportedScreens.ListingFact]) -> IncludedReportedScreens.ListingFact? {
        facts.max {
            ($0.result.periodEnd, $0.result.filedAt, $0.result.accession) < ($1.result.periodEnd, $1.result.filedAt, $1.result.accession)
        }
    }
}
// END FOUNDATION INCLUDED LISTING SNAPSHOT

/// Prepares the bundled snapshot for a listing, then shows `IncludedSECListingReader`.
private struct IncludedSECListingRoute: View {
    let listing: SECListing
    @State private var prepared: IncludedListingSnapshot?

    var body: some View {
        Group {
            if let prepared, prepared.listing == listing {
                if prepared.isAvailable {
                    IncludedSECListingReader(listing: listing, prepared: prepared)
                } else {
                    RouteUnavailableView(title: "SEC listing unavailable",
                                         message: "Return to Companies to find a listing on your connected private desk.")
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: listing.name, detail: "\(listing.symbol) · \(listing.exchange)")
                    ProgressView("Reading included SEC reports").font(.kea(.footnote))
                }
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .canvasBackground()
                .navigationTitle(listing.symbol)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task(id: listing) {
            guard prepared?.listing != listing else { return }
            let requested = listing
            // Prepare the archives and this listing's figures once, before the research view renders them.
            let result = await Task.detached(priority: .userInitiated) { IncludedListingSnapshot.prepare(requested, now: .now) }.value
            guard !Task.isCancelled else { return }
            prepared = result
        }
    }
}

/// Sheet for switching between listings the user follows.
private struct ListingSwitchPicker: View {
    let current: SECListing
    let choose: (SECListing) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var owner: OwnerResearchStore
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedFollows = Data()
    @State private var search = ""
    private var following = CompanyFollowing()

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if query.isEmpty {
                        suggestions
                    } else {
                        SECListingSearchSection(query: query, curated: [], included: !following.usesPrivateDesk,
                                                excluding: current.id, choose: choose)
                            .id(SECListingSearchSection.Key(session: owner.sessionID, query: query))
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 8).readableWidth()
            }
            .canvasBackground()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ticker or company name")
            .navigationTitle("Switch company").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let related = SECPeerComparison.suggestedPeers(for: current, in: IncludedListedFinancialHistory.listings)
        let curated = following.directory.filter { following.followedSymbols.contains($0.symbol) }.flatMap { company in
            IncludedReportedScreens.exactListings(symbol: company.symbol).filter { $0.cik == company.cik }
        }
        var seen = Set([current.id] + (related?.listings.map(\.id) ?? []))
        let confirmed = (owner.currentListingWatch?.results.map(\.listing) ?? []) + IncludedListingWatchlist.listings(from: includedFollows) + curated
        let watched = Array(confirmed.filter { $0.valid && seen.insert($0.id).inserted }.prefix(8))
        if let related { section(related.title, listings: related.listings) }
        if !watched.isEmpty { section("Following", listings: watched) }
        if related == nil && watched.isEmpty {
            Text("Search by ticker or company name to open another listing.")
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
        }
    }

    private func section(_ title: String, listings: [SECListing]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title)
            ForEach(listings) { listing in
                ListingNavigationRow(listing: listing) { choose(listing) }
                    .accessibilityIdentifier("company.switch.pick.\(listing.id)")
                Hairline()
            }
        }
    }
}

/// A listing page built only from bundled SEC data, with quarterly/annual selection.
private struct IncludedSECListingReader: View {
    let listing: SECListing
    let prepared: IncludedListingSnapshot
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 44
    @State private var selection = ReportedScreenPeriod.quarterly

    var body: some View {
        let release = prepared.release
        let interim = prepared.interim
        let available = prepared.availablePeriods
        let period = available.contains(selection) ? selection : available.first ?? .quarterly
        let facts = prepared.facts(period)
        let latest = prepared.latestFact(period)
        let filings = Dictionary(grouping: facts, by: \.filingPeriod)
        let history = available.isEmpty ? prepared.history : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(listing.symbol) · \(listing.exchange)").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                Text(listing.name).font(.display(.title2)).fixedSize(horizontal: false, vertical: true)
                if let profile = CompanyAboutProfile.lookup(listedSymbol: listing.symbol, cik: listing.cik, exchange: listing.exchange) {
                    Text(profile.whatItDoes).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("company.included.businessSummary")
                }
                CorporateTransactionEntry(issuers: [listing.cik], recentOnly: false)
                if available.count > 1 {
                    Picker("Fiscal period", selection: $selection) {
                        ForEach(available) { scope in Text(scope.label).tag(scope) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("company.included.period")
                }
                if period == .quarterly, let (item, revenue) = release {
                    releaseFigure(item, revenue: revenue)
                } else if period == .quarterly, let interim, interim.fiscalPeriod == "Fiscal quarter" {
                    interimFigure(interim)
                } else if let latest {
                    figure(latest, comparison: filings[latest.filingPeriod]?.first { $0.metric == .revenueGrowth && $0.sameRevenue(as: latest) })
                } else if let history {
                    historyFigure(history)
                }
                CompanyPositionsEntry(context: .init(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik), listing: listing))
                    .id(listing.id)
                IncludedListingHistoryLink(listing: listing)
                ListedEarningsDocumentsLink(listing: listing)
                IncludedListingSourcesLink(listing: listing)
                IncludedListingWatchButton(listing: listing)
                ListingPriceAlertsLink(listing: listing)
                if prepared.hasComparableFigures {
                    NavigationLink(value: Route.includedSECComparison(listing)) {
                        Label("Compare financials", systemImage: "square.split.2x1")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("company.included.compare")
                }
                CompanyIssuerHeadlinesSection(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik))
                ForEach(filings.keys.sorted(by: >), id: \.self) { key in
                    if let group = filings[key], let row = group.first?.result {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Reported ratios", detail: "Ended \(ResearchDate.display(row.periodEnd)) · \(row.basis)")
                            ForEach(group) { fact in
                                if let rate = fact.result.signedRate {
                                    LabeledContent(fact.metric.label) {
                                        Text(ReportedScreenPreset.figureText(rate, metric: fact.metric, locale: locale))
                                            .foregroundStyle(ReportedScreenPreset.figureTint(rate, metric: fact.metric))
                                    }
                                    .font(.kea(.subheadline)).monospacedDigit()
                                }
                            }
                            if row.accession != latest?.result.accession, let source = row.filing {
                                CompactSECFilingLink(title: "Original \(row.form)", url: source)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .navigationTitle(listing.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .canvasBackground()
    }

    @ViewBuilder private func historyFigure(_ history: SECListingDetailReceipt) -> some View {
        let now = Date.now
        let quarterly = history.validatedQuarterlyMetrics(now: now)
        let annual = quarterly.isEmpty
        if let metric = (annual ? history.annualMetrics : quarterly).first,
           let point = metric.points.max(by: { $0.periodEnd < $1.periodEnd }), let amount = point.decimal {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(annual ? "Fiscal year" : "Quarter") ended \(ResearchDate.display(point.periodEnd)) · \(metric.accountingBasis)")
                    .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                Text(metric.displayLabel).font(.kea(.subheadline, weight: .semibold))
                FinancialNumberText(text: SECListingSeries.amountText(amount, unit: metric.unit, locale: locale),
                                    value: amount, contextID: "\(listing.id)|\(metric.id)|\(point.id)")
                    .font(.display(size: figureSize, weight: .light)).lineLimit(1).minimumScaleFactor(0.65)
                if let source = listing.originalURL(point.filingUrl, accession: point.accession) {
                    CompactSECFilingLink(title: "Original Form \(point.form)", url: source)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
            .accessibilityIdentifier("company.included.archiveFigure")
        }
    }

    @ViewBuilder private func interimFigure(_ event: EarningsCalendarEvent) -> some View {
        if let figures = event.filedFigures, let periodEnd = event.periodEnd {
            VStack(alignment: .leading, spacing: 6) {
                Text("Form 6-K · \(ResearchDate.display(figures.filedAt))")
                    .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                Text("Quarterly revenue").font(.kea(.subheadline, weight: .semibold))
                FinancialNumberText(text: EarningsCalendarResult.revenueText(figures.revenue / 1_000_000, currency: figures.currency, locale: locale),
                                    value: figures.revenue, contextID: event.id)
                    .font(.display(size: figureSize, weight: .light)).lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityLabel("\(figures.currency) \(figures.revenue.formatted(.number.locale(locale)))")
                ForEach(figures.detailParts(locale: locale), id: \.self) { detail in
                    detail.styled.font(.kea(.footnote)).monospacedDigit()
                }
                Text("Quarter ended \(ResearchDate.display(periodEnd)) · \(figures.basis)")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if let source = event.source {
                    CompactSECFilingLink(title: listing.id == SECListingDetailReceipt.asmlListingID
                                         ? "Original Form 6-K financial statements" : "Original Form 6-K", url: source)
                        .accessibilityIdentifier("company.included.originalInterim")
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
        }
    }

    private func releaseFigure(_ item: OwnerFilingWatch.Item, revenue: OwnerFilingWatch.VerifiedRevenue) -> some View {
        let amount = revenue.current.amountMillions * 1_000_000
        let figures = DigestReportedFigures.release(revenue, eps: nil, locale: locale)
        return VStack(alignment: .leading, spacing: 6) {
            Text("SEC earnings release · \(ResearchDate.display(item.publishedAt))")
                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            Text("Reported quarterly revenue").font(.kea(.subheadline, weight: .semibold))
            FinancialNumberText(text: ReportedAmountText.compact(amount, currency: revenue.currency, locale: locale),
                                value: amount, contextID: item.eventId)
                .font(.display(size: figureSize, weight: .light)).lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityLabel(revenue.currency.map { "\($0) \(amount.formatted(.number.locale(locale)))" }
                                    ?? "\(amount.formatted(.number.locale(locale))) reported")
            if let change = figures.lines.first?.styledChange(locale: locale) {
                change.font(.mono(.subheadline, weight: .semibold))
                    .accessibilityIdentifier("company.included.revenueGrowth")
            }
            Text("Quarter ended \(ResearchDate.display(revenue.current.periodEnd))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let eps = item.verifiedDilutedEPS(now: .now) {
                Text("GAAP diluted EPS \(EarningsCalendarResult.epsText(eps.current.amount, currency: eps.currency, locale: locale))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
            }
            CompactSECFilingLink(title: "Original SEC earnings exhibit", url: revenue.exhibit)
                .accessibilityIdentifier("company.included.originalRelease")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("company.included.latestRelease")
    }

    private func figure(_ fact: IncludedReportedScreens.ListingFact, comparison: IncludedReportedScreens.ListingFact?) -> some View {
        let row = fact.result
        return VStack(alignment: .leading, spacing: 6) {
            Text("Included SEC figures · \(ResearchDate.display(String(fact.checkedAt.prefix(10))))")
                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            Text("Reported \(row.revenueLabel.lowercased())")
                .font(.kea(.subheadline, weight: .semibold))
            if let amount = row.reportedRevenue {
                let compact = amount.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale))
                FinancialNumberText(text: "\(row.unit) \(compact)", value: amount, contextID: row.accession)
                    .font(.display(size: figureSize, weight: .light)).lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityLabel("\(row.unit) \(amount.formatted(.number.locale(locale)))")
            }
            Text("Ended \(ResearchDate.display(row.periodEnd)) · \(row.basis)").font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let growth = comparison?.result, growth.signedRate != nil, let current = row.reportedRevenue, let previous = growth.priorRevenue,
               let priorEnd = growth.previousEnd {
                (SECReportedChangeFigures.movement(current: current, prior: previous, unit: row.unit, locale: locale)
                    + Text(" year over year").foregroundStyle(Palette.muted))
                    .font(.mono(.subheadline, weight: .semibold))
                    .accessibilityIdentifier("company.included.revenueGrowth")
                Text("Prior year \(SECListingSeries.amountText(previous, unit: row.unit, locale: locale)) · Ended \(ResearchDate.display(priorEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if let source = row.filing {
                CompactSECFilingLink(title: "Open original \(row.form)", url: source)
                    .accessibilityIdentifier("company.included.original")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
    }
}

/// The screener's presets as cards: the question, its criteria and the top three ranked results from
/// the included SEC archive. A card opens the screener with that preset applied.
private struct ScreenPresetsRail: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @State private var previews: [ReportedScreenPreset: ReportedStockScreenReceipt]?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Screens", detail: "Ranked by reported figures in the included SEC archive")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(ReportedScreenPreset.allCases) { preset in card(preset) }
                }
            }
            .scrollClipDisabled()
        }
        .task {
            guard previews == nil else { return }
            let results = await Task.detached(priority: .userInitiated) {
                var receipts: [ReportedScreenPreset: ReportedStockScreenReceipt] = [:]
                for preset in ReportedScreenPreset.allCases {
                    receipts[preset] = IncludedReportedScreens.screen(metric: preset.metric, period: preset.period,
                                                                      criteria: preset.criteria)
                }
                return receipts
            }.value
            guard !Task.isCancelled else { return }
            previews = results
        }
    }

    private func card(_ preset: ReportedScreenPreset) -> some View {
        let top = ReportedScreenPreset.top(previews?[preset], locale: locale)
        return Button {
            preset.apply(to: .standard)
            router.push(.reportedStockScreen, in: .companies)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(preset.rawValue).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(preset.summary).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 6) {
                    ForEach(Array(top.enumerated()), id: \.offset) { index, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)").font(.mono(.caption2, weight: .semibold)).foregroundStyle(Palette.muted)
                            Text(item.symbol).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                            Spacer(minLength: 6)
                            Text(item.figure).font(.kea(.footnote, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(ReportedScreenPreset.figureTint(item.rate, metric: preset.metric))
                        }
                    }
                    if previews == nil {
                        ProgressView("Reading included rankings").font(.kea(.caption))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if top.isEmpty {
                        Text("Open to rank with the connected archive").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 2)
            }
            .padding(14)
            .frame(width: 228, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([preset.rawValue, preset.summary] + top.enumerated().map { "\($0.offset + 1), \($0.element.symbol) \($0.element.figure)" })
            .joined(separator: ". "))
        .accessibilityHint("Opens the stock screener with this screen")
        .accessibilityIdentifier("companies.screen.\(preset.metric.rawValue)")
    }
}

/// Link to the bundled financial history, shown only when the listing has one.
private struct IncludedListingHistoryLink: View {
    let listing: SECListing

    var body: some View {
        if IncludedListedFinancialHistory.contains(listing) {
            NavigationLink {
                IncludedListingHistoryScreen(listing: listing)
            } label: {
                Label("Financial history", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("company.included.history")
        }
    }
}

/// The bundled financial history for one listing.
private struct IncludedListingHistoryScreen: View {
    let listing: SECListing
    @State private var receipt: SECListingDetailReceipt?
    @State private var checked = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let receipt {
                    Text("Included SEC figures · \(listing.symbol) · \(listing.exchange)")
                        .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    if !receipt.validatedBalanceSheets(now: .now).isEmpty || !receipt.validatedCashFlows(now: .now).isEmpty {
                        NavigationLink {
                            ScrollView {
                                SECListingStatements(listing: listing, receipt: receipt, included: true)
                                    .padding(20).readableWidth()
                            }
                            .canvasBackground()
                            .navigationTitle("\(listing.symbol) statements").navigationBarTitleDisplayMode(.inline)
                        } label: {
                            Label("Balance sheet and cash flow", systemImage: "doc.text")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("company.included.statements")
                    }
                    SECListingFinancials(listing: listing, receipt: receipt, included: true)
                    if receipt.dcfReference(now: .now) != nil {
                        SECListingDCFLink(listing: listing, receipt: receipt, included: true)
                    }
                } else if checked {
                    SectionHeader(title: "Financial history unavailable", detail: "The included figures couldn’t be verified for this listing.")
                } else {
                    ProgressView("Checking included SEC figures")
                }
            }
            .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("\(listing.symbol) Financials").navigationBarTitleDisplayMode(.inline)
        .task {
            await Task.yield()
            receipt = IncludedListedFinancialHistory.history(for: listing)
            checked = true
        }
    }
}

/// Link to the bundled filings behind a listing's figures.
private struct IncludedListingSourcesLink: View {
    let listing: SECListing

    var body: some View {
        if IncludedListedFinancialHistory.contains(listing) {
            NavigationLink {
                IncludedListingSourcesScreen(listing: listing)
            } label: {
                Label("About and filings", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("company.included.sources")
        }
    }
}

/// The bundled filings for one listing, with their reported changes.
private struct IncludedListingSourcesScreen: View {
    let listing: SECListing
    @State private var receipt: SECListingDetailReceipt?
    @State private var comparisons: [String: SECListingDetailReceipt.ReportedChanges.Report] = [:]
    @State private var checked = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let receipt, receipt.filingsRetrievedAt != nil {
                    SECListingAboutContent(listing: listing, receipt: receipt, included: true)
                    Hairline()
                    SECListingFilingList(listing: listing, receipt: receipt, showsRetrievalTime: false,
                                        archivedComparisons: comparisons)
                } else if checked {
                    SectionHeader(title: "Company sources unavailable", detail: "Kea has no verified included filings for this listing.")
                } else {
                    ProgressView("Checking included SEC filings")
                }
            }.padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("\(listing.symbol) sources").navigationBarTitleDisplayMode(.inline)
        .task {
            await Task.yield()
            let history = IncludedListedFinancialHistory.history(for: listing)
            comparisons = history?.archivedReportedChanges(for: history?.filings ?? [], now: .now) ?? [:]
            receipt = history
            checked = true
        }
    }
}

// MARK: - Listed statements and financials

/// Direct financial-statement entry from a confirmed SEC search result.
struct ListedCompanyStatementPage: View {
    let listing: SECListing
    let statement: FinancialHistorySelection.Statement
    let originTab: AppTab
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.localCompanyNavigation) private var localNavigation
    @State private var included: SECListingDetailReceipt?
    @State private var connected: (session: UUID, receipt: SECListingDetailReceipt?)?
    @State private var checkedIncluded = false
    @State private var failed = false
    @State private var attempt = 0

    private var online: SECListingDetailReceipt? { owner.isConnected && connected?.session == owner.sessionID ? connected?.receipt : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.mode == .demo || !listing.valid {
                    SectionHeader(title: "Statement unavailable")
                } else {
                    SectionHeader(title: listing.name, detail: "\(listing.symbol) · \(listing.exchange)")
                    if !checkedIncluded || (owner.isConnected && connected?.session != owner.sessionID && !failed) {
                        ProgressView("Checking SEC statements").font(.kea(.footnote))
                    }
                    statementContent(now: .now)
                    if failed {
                        Text("Kea couldn’t check for newer SEC statements.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Open \(listing.symbol) research") {
                        if let localNavigation { localNavigation.wrappedValue.append(.secListing(listing)) }
                        else { router.push(.secListing(listing), in: originTab) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("\(listing.symbol) \(statement.rawValue.lowercased())")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(store.mode == .demo)|\(attempt)") { await read() }
    }

    @ViewBuilder private func statementContent(now: Date) -> some View {
        let bundledEnd = latestReportEnd(in: included, now: now)
        let connectedEnd = latestReportEnd(in: online, now: now)
        let useIncluded = bundledEnd.map { $0 > (connectedEnd ?? "") } ?? false
        if let receipt = useIncluded ? included : online ?? included,
           latestReportEnd(in: receipt, now: now) != nil {
            let fromArchive = useIncluded || online == nil
            if statement == .income {
                ListedIncomeStatementView(receipt: receipt, included: fromArchive)
            } else {
                SECListingStatements(listing: listing, receipt: receipt, included: fromArchive, requested: statement)
            }
        } else if checkedIncluded {
            SectionHeader(title: "\(statement.rawValue) figures unavailable", detail: "Look for the statement in the original SEC report.")
            if let filing = (online?.filings ?? []).first(where: Self.isFinancialReport)
                ?? included?.filings.first(where: Self.isFinancialReport),
               let url = listing.originalURL(filing.documentUrl, accession: filing.accession) {
                CompactSECFilingLink(title: "Open \(filing.form) · Filed \(ResearchDate.display(filing.filedAt))", url: url)
            } else if let indexed = ReportedScreenPeriod.allCases.compactMap({ IncludedReportedScreens.latestFact(for: listing, period: $0)?.result })
                .max(by: { ($0.periodEnd, $0.filedAt) < ($1.periodEnd, $1.filedAt) }), let url = indexed.filing {
                CompactSECFilingLink(title: "Open \(indexed.form) index · Filed \(ResearchDate.display(indexed.filedAt))", url: url)
            } else if let url = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik).edgarURL {
                CompactSECFilingLink(title: "Browse original SEC filings", url: url)
            }
        }
    }

    private static func isFinancialReport(_ filing: SECListingDetailReceipt.Filing) -> Bool {
        SECListingStatementReceipt.comparisonPeriod(filing.form) != nil
            || (filing.form == "6-K" && filing.noticeKind == .earningsRelease)
    }

    private func latestReportEnd(in receipt: SECListingDetailReceipt?, now: Date) -> String? {
        guard let receipt else { return nil }
        switch statement {
        case .income:
            return [true, false].compactMap { quarterly in ListedIncomeStatement.reports(in: receipt, quarterly: quarterly, now: now).first?.period.end }.max()
        case .balance:
            let reports = receipt.validatedBalanceSheets(now: now)
            return [reports.annual.first?.asOf, reports.interim.first?.asOf].compactMap { $0 }.max()
        case .cashFlow:
            let reports = receipt.validatedCashFlows(now: now)
            return [reports.annual.first?.periodEnd, reports.interim.first?.periodEnd].compactMap { $0 }.max()
        }
    }

    private func read() async {
        guard store.mode != .demo, listing.valid else { return }
        if !checkedIncluded {
            await Task.yield()
            guard !Task.isCancelled else { return }
            included = IncludedListedFinancialHistory.history(for: listing)
            checkedIncluded = true
        }
        guard owner.isConnected else { failed = false; return }
        let session = owner.sessionID
        failed = false
        do {
            let result = try await owner.readSECListing(listing)
            guard !Task.isCancelled, owner.sessionID == session else { return }
            connected = (session, result)
        } catch is CancellationError { return }
        catch { if !Task.isCancelled, owner.sessionID == session { failed = true } }
    }
}

/// A listing's income statement for a chosen quarter or year.
private struct ListedIncomeStatementView: View {
    let receipt: SECListingDetailReceipt
    let included: Bool
    @Environment(\.locale) private var locale
    @State private var preferred: FinancialHistorySelection.Period = .quarterly
    @State private var selected: ListedIncomeStatement.Period?

    var body: some View {
        let now = Date.now
        let annual = ListedIncomeStatement.reports(in: receipt, quarterly: false, now: now)
        let quarterly = ListedIncomeStatement.reports(in: receipt, quarterly: true, now: now)
        let period: FinancialHistorySelection.Period = quarterly.isEmpty ? .annual : (annual.isEmpty ? .quarterly : preferred)
        let reports = period == .annual ? annual : quarterly
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Reported income statement figures")
            if included, let checked = receipt.financialsRetrievedAt { IncludedSECSourceLabel(retrievedAt: checked) }
            if !annual.isEmpty && !quarterly.isEmpty {
                Picker("Reporting period", selection: Binding(get: { period }, set: { preferred = $0; selected = nil })) {
                    ForEach(FinancialHistorySelection.Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("sec.listing.income.period")
            }
            if let report = reports.first(where: { $0.id == selected }) ?? reports.first {
                if reports.count > 1 {
                    Picker("Filed period", selection: Binding(get: { report.id }, set: { selected = $0 })) {
                        ForEach(reports) { row in
                            Text("\(StatementPresentation.chip(row.period.end)) · Filed \(ResearchDate.display(row.period.filed))").tag(row.id)
                        }
                    }
                    .accessibilityIdentifier("sec.listing.income.filing")
                }
                figures(report)
            }
        }
    }

    private func figures(_ report: ListedIncomeStatement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(StatementPresentation.periodTitle(start: report.period.start, end: report.period.end))
                .font(.kea(.headline)).accessibilityIdentifier("sec.listing.income.interval")
            Text("\(report.period.currency) · \(report.period.basis)").font(.kea(.caption)).foregroundStyle(Palette.muted)
            CompactSECFilingLink(title: "Original \(report.period.form) · Filed \(ResearchDate.display(report.period.filed))", url: report.source)
                .accessibilityIdentifier("sec.listing.statement.original")
            ForEach(report.figures) { figure in
                LabeledContent(figure.label, value: SECListingSeries.valueText(figure.point, unit: figure.unit, locale: locale))
                    .font(.kea(.subheadline)).monospacedDigit()
                    .accessibilityIdentifier("sec.listing.income.\(figure.id.rawValue)")
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A listed company's financials: Annual or Quarterly, one metric at a time (revenue first), on a chart
/// with real period-end dates. The selected figure shows its exact interval, unit, basis and original filing.
private struct SECListingFinancials: View {
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    var included = false
    @Environment(\.locale) private var locale
    /// Period and metric per listing, kept when sources open and close and when returning here.
    @SceneStorage("kea.secListingSeries.v1") private var stored = Data()
    @State private var selectedEnd: String?
    @State private var touched: Date?

    private var selection: SECListingSeries.Selection { SECListingSeries.Store.decode(stored).byListing[listing.id] ?? .init() }

    private func save(_ next: SECListingSeries.Selection) {
        var store = SECListingSeries.Store.decode(stored)
        store.byListing[listing.id] = next
        if let data = try? JSONEncoder().encode(store) { stored = data }
        selectedEnd = nil
    }

    var body: some View {
        let now = Date()
        let resolved = SECListingSeries.resolve(selection, receipt: receipt, now: now)
        let quarterly = !SECListingSeries.metrics(receipt, period: .quarterly, now: now).isEmpty
        let foreignInterim = resolved.metric?.points.first?.form == "6-K"
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Financials", detail: resolved.period == .annual
                          ? "Up to \(receipt.annualLimit) fiscal years from SEC Company Facts."
                          : foreignInterim ? "Standalone fiscal quarters from original Forms 6-K."
                            : "Up to \(receipt.quarterlyLimit) standalone quarters reported in 10-Q filings.")
            if let time = receipt.financialsRetrievedAt {
                Text("Checked " + ResearchDate.displayWithTimeZone(time)).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if quarterly {
                Picker("Period", selection: Binding(get: { resolved.period }, set: { save(.init(period: $0, metric: resolved.metric?.id)) })) {
                    ForEach(SECListingSeries.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("sec.listing.series.period")
            } else {
                Text(included ? "This archive contains fiscal-year figures for this company." : "Quarterly figures aren’t available for this company from this private desk; annual figures are shown.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            let available = SECListingSeries.metrics(receipt, period: resolved.period, now: now)
            if let metric = resolved.metric {
                if available.count > 1 {
                    Picker("Metric", selection: Binding(get: { metric.id }, set: { save(.init(period: resolved.period, metric: $0)) })) {
                        ForEach(available) { Text($0.displayLabel).tag($0.id) }
                    }
                    .pickerStyle(.menu).tint(Palette.accent)
                    .accessibilityIdentifier("sec.listing.series.metric")
                }
                if listing.id == SECListingSeries.klaListingID && metric.id == OwnerFinancialHistory.Metric.ID.dilutedEPS.rawValue {
                    Text(SECListingSeries.klaPerShareBasis).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                let points = SECListingSeries.chronological(metric)
                let selected = points.first { $0.periodEnd == selectedEnd } ?? points.last
                // The selected figure leads, directly under the controls that choose it (as in 118).
                if let selected {
                    readout(selected, points: points, metric: metric)
                    if points.count > 1 { periodChips(points, selected: selected) }
                }
                chart(points, metric: metric, selected: selected)
                if resolved.period == .quarterly {
                    Text(foreignInterim ? "Gaps mark quarters without a verified standalone result. The prior-year figures use the comparison columns of the same filings."
                         : "Only standalone quarters from 10-Q reports are shown. Fourth quarters usually appear only in annual reports, so they and any missing quarters are gaps.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                ReportedMarginTrend(series: receipt.profitMargins(quarterly: resolved.period == .quarterly, now: now),
                                    quarterly: resolved.period == .quarterly)
                if resolved.period == .annual, metric.id == OwnerFinancialHistory.Metric.ID.revenue.rawValue {
                    ReportedRevenueGrowthView(windows: ReportedRevenueGrowth.windows(metric.points),
                                              unit: metric.unit, basis: metric.accountingBasis)
                }
                DisclosureGroup("All \(points.count) \(resolved.period == .annual ? "fiscal years" : "quarters")") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(points.reversed()) { point in row(point, metric: metric) }
                    }
                    .padding(.top, 6)
                }
                .font(.kea(.subheadline, weight: .semibold))
            } else {
                Text("No comparable \(resolved.period == .annual ? "annual" : "quarterly") figures were found in the checked SEC facts.")
                    .font(.kea(.footnote))
            }
        }
        .onChange(of: resolved.metric?.id) { _, _ in selectedEnd = nil }
    }

    private func chart(_ points: [OwnerFinancialHistory.Point], metric: SECListingDetailReceipt.Metric,
                       selected: OwnerFinancialHistory.Point?) -> some View {
        struct Bar: Identifiable { let end: Date; let value: Double; let key: String; var id: String { key } }
        let bars = points.compactMap { point -> Bar? in
            guard let end = OwnerFilingCheckValidator.timestamp(point.periodEnd, dateAllowed: true), let amount = point.decimal else { return nil }
            let value = NSDecimalNumber(decimal: amount).doubleValue
            return value.isFinite ? Bar(end: end, value: value, key: point.periodEnd) : nil
        }
        let width: CGFloat = bars.count > 24 ? 6 : bars.count > 8 ? 10 : 18
        return Chart(bars) { bar in
            BarMark(x: .value("Period ended", bar.end), y: .value(metric.displayLabel, bar.value), width: .fixed(width))
                .foregroundStyle(bar.key == selected?.periodEnd ? Palette.focus : Palette.faint)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Palette.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text(number.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))) }
                }.foregroundStyle(Palette.muted)
            }
        }
        .chartXSelection(value: $touched)
        .onChange(of: touched) { _, date in
            if let date, let point = SECListingSeries.nearest(metric, to: date) { selectedEnd = point.periodEnd }
        }
        .frame(height: 150)
        // The selected figure and the rows below carry every value; the chart is a visual summary.
        .accessibilityHidden(true)
    }

    /// Amount and verified change together, then what they are: interval, units, basis, the exact
    /// reported figure and the original filing. The change uses the shared same-period rule.
    private func readout(_ point: OwnerFinancialHistory.Point, points: [OwnerFinancialHistory.Point],
                         metric: SECListingDetailReceipt.Metric) -> some View {
        let change = OwnerFinancialHistory.Metric.yearOverYear(for: point, in: points)
        let figure = FinancialNumberText(text: SECListingSeries.valueText(point, unit: metric.unit, locale: locale),
                                         value: point.decimal,
                                         contextID: "\(listing.id)|\(metric.id)|\(point.periodStart)|\(point.periodEnd)")
            .font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("sec.listing.series.amount")
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(metric.displayLabel) · \(StatementPresentation.periodTitle(start: point.periodStart, end: point.periodEnd))")
                .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sec.listing.series.periodTitle")
            if let change {
                let badge = ReportedPeriodChange(current: point, prior: change.prior, percent: change.percent, unit: metric.unit)
                    .accessibilityIdentifier("sec.listing.series.change")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        figure.fixedSize()
                        badge
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        figure
                        badge
                    }
                }
                Text("vs \(StatementPresentation.comparedTitle(start: change.prior.periodStart, end: change.prior.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            } else {
                figure
                Text("No verified year-over-year comparison for this period")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sec.listing.series.change")
            }
            Text("\(SECListingSeries.unitText(metric.unit)) · \(metric.accountingBasis) · reported \(point.value)")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            if let url = listing.originalURL(point.filingUrl, accession: point.accession) {
                CompactSECFilingLink(title: "Original \(point.form) · Filed \(ResearchDate.display(point.filedAt))", url: url)
                    .accessibilityIdentifier("sec.listing.series.source")
            }
        }
    }

    /// One chip per reported period, newest first: the keyboard and VoiceOver way to choose a period.
    private func periodChips(_ points: [OwnerFinancialHistory.Point], selected: OwnerFinancialHistory.Point) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(points.reversed(), id: \.periodEnd) { point in
                        let isOn = point.periodEnd == selected.periodEnd
                        Button { selectedEnd = point.periodEnd } label: {
                            Text(StatementPresentation.chip(point.periodEnd))
                                .font(.mono(.footnote, weight: isOn ? .semibold : .regular))
                                .foregroundStyle(isOn ? Palette.ink : Palette.muted)
                                .padding(.horizontal, 12).frame(minHeight: 36)
                                .background(isOn ? Palette.focus.opacity(0.16) : Palette.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(isOn ? Palette.focus.opacity(0.6) : Palette.hairline, lineWidth: 1))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(point.periodEnd)
                        .accessibilityLabel(StatementPresentation.periodTitle(start: point.periodStart, end: point.periodEnd))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("sec.listing.series.chip.\(point.periodEnd)")
                    }
                }
            }
            .scrollClipDisabled()
            .onChange(of: selected.periodEnd) { _, end in proxy.scrollTo(end) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sec.listing.series.chartPeriod")
        }
    }

    private func row(_ point: OwnerFinancialHistory.Point, metric: SECListingDetailReceipt.Metric) -> some View {
        VStack(alignment: .leading, spacing: 0) {
        Button { selectedEnd = point.periodEnd } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(ResearchDate.display(point.periodStart)) – \(ResearchDate.display(point.periodEnd))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                Text(SECListingSeries.valueText(point, unit: metric.unit, locale: locale)).font(.kea(.subheadline)).monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Shows this period’s exact figure and original filing above")
        if let url = listing.originalURL(point.filingUrl, accession: point.accession) {
            CompactSECFilingLink(title: "\(point.form) · Filed \(ResearchDate.display(point.filedAt))", url: url)
        }
        }
    }
}

/// As-filed balance sheets and cash-flow statements for a listed company. Each report keeps its exact
/// dates (interim cash flows by their full cumulative range), currency, basis and original filing.
private struct SECListingStatements: View {
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    var included = false
    var requested: FinancialHistorySelection.Statement? = nil
    @State private var enteredChoice: Choice?
    @Environment(\.locale) private var locale
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var selectedSource: OriginalSource?
    /// Statement, period and report per listing, kept when sources open and close.
    @SceneStorage("kea.secListingStatements.v1") private var stored = Data()

    private enum Kind: String, Codable, CaseIterable { case balance = "Balance sheet", cashFlow = "Cash flow" }
    private struct Choice: Codable, Equatable { var kind: Kind = .balance; var interim = false; var report: String? }
    private struct OriginalSource: Identifiable { let url: URL; var id: URL { url } }

    private var choice: Choice {
        if let enteredChoice { return enteredChoice }
        if let requested { return .init(kind: requested == .cashFlow ? .cashFlow : .balance, interim: true) }
        return ((try? JSONDecoder().decode([String: Choice].self, from: stored)) ?? [:])[listing.id] ?? .init()
    }
    private func save(_ next: Choice) {
        if requested != nil { enteredChoice = next; return }
        var all = (try? JSONDecoder().decode([String: Choice].self, from: stored)) ?? [:]
        all[listing.id] = next
        if let data = try? JSONEncoder().encode(all) { stored = data }
    }

    var body: some View {
        let now = Date()
        let sheets = receipt.validatedBalanceSheets(now: now), flows = receipt.validatedCashFlows(now: now)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Statements", detail: "As filed with the SEC, each report on its own dates.")
            if included, let checked = receipt.financialsRetrievedAt {
                IncludedSECSourceLabel(retrievedAt: checked)
            }
            if sheets.isEmpty && flows.isEmpty {
                Text("As-filed statements aren’t available for this company from this private desk. The figures above are unaffected.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                let current = choice
                let kind: Kind = requested != nil ? current.kind
                    : (current.kind == .balance ? (sheets.isEmpty ? .cashFlow : .balance) : (flows.isEmpty ? .balance : .cashFlow))
                if requested == nil {
                    Picker("Statement", selection: Binding(get: { kind }, set: { save(.init(kind: $0, interim: current.interim)) })) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if kind == .balance { balance(sheets, choice: current) } else { cash(flows, choice: current) }
            }
        }
        .fullScreenCover(item: $selectedSource) { SafariView(url: $0.url).ignoresSafeArea() }
        .onChange(of: owner.sessionID) { _, _ in selectedSource = nil }
    }

    @ViewBuilder private func periodPicker(annual: Bool, interim: Bool, choice: Choice) -> some View {
        if annual && interim {
            Picker("Period", selection: Binding(get: { choice.interim }, set: { save(.init(kind: choice.kind, interim: $0)) })) {
                Text("Annual").tag(false)
                Text("Interim").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private func balance(_ sheets: SECListingDetailReceipt.ValidatedStatements<OwnerFinancialHistory.BalanceSheets.Balance>, choice: Choice) -> some View {
        if sheets.isEmpty {
            Text("Balance sheets aren’t available for this company. Cash-flow statements are listed under Cash flow.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else {
            periodPicker(annual: !sheets.annual.isEmpty, interim: !sheets.interim.isEmpty, choice: choice)
            let interim = sheets.annual.isEmpty || (choice.interim && !sheets.interim.isEmpty)
            let reports = interim ? sheets.interim : sheets.annual
            let selected = reports.first { $0.accession + $0.asOf == choice.report } ?? reports[0]
            chips(reports.map { ($0.accession + $0.asOf, ResearchDate.display($0.asOf)) }, selected: selected.accession + selected.asOf, choice: choice)
            VStack(alignment: .leading, spacing: 6) {
                Text("As of \(ResearchDate.display(selected.asOf))").font(.kea(.subheadline, weight: .semibold))
                    .accessibilityIdentifier("sec.listing.statement.interval")
                ForEach(OwnerFinancialHistory.BalanceSheets.Balance.Field.allCases, id: \.self) { field in
                    if let raw = selected.values[field.rawValue] { line(field.label, raw: raw, unit: selected.unit) }
                }
                source(form: selected.form, filed: selected.filedAt, basis: selected.accountingBasis, unit: selected.unit,
                       accession: selected.accession, url: selected.filingUrl)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder private func cash(_ flows: SECListingDetailReceipt.ValidatedStatements<OwnerFinancialHistory.CashFlowStatements.Report>, choice: Choice) -> some View {
        if flows.isEmpty {
            Text("Cash-flow statements aren’t available for this company. Balance sheets are listed under Balance sheet.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else {
            periodPicker(annual: !flows.annual.isEmpty, interim: !flows.interim.isEmpty, choice: choice)
            let interim = flows.annual.isEmpty || (choice.interim && !flows.interim.isEmpty)
            let reports = interim ? flows.interim : flows.annual
            let key: (OwnerFinancialHistory.CashFlowStatements.Report) -> String = { $0.accession + $0.periodStart + $0.periodEnd }
            let selected = reports.first { key($0) == choice.report } ?? reports[0]
            chips(reports.map { (key($0), SECListingStatementText.chip(start: $0.periodStart, end: $0.periodEnd, interim: interim)) },
                  selected: key(selected), choice: choice)
            VStack(alignment: .leading, spacing: 6) {
                Text(SECListingStatementText.period(start: selected.periodStart, end: selected.periodEnd, interim: interim))
                    .font(.kea(.subheadline, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sec.listing.statement.interval")
                ForEach(OwnerFinancialHistory.CashFlowStatements.Report.Field.allCases, id: \.self) { field in
                    if let raw = selected.values[field.rawValue] {
                        line(field.label + (field.isOutlay ? " (outflow)" : ""), raw: raw, unit: selected.unit)
                    }
                }
                if !interim, let free = selected.freeCashFlow {
                    line("Operating cash flow less capital expenditure", raw: "\(free)", unit: selected.unit)
                }
                source(form: selected.form, filed: selected.filedAt, basis: selected.accountingBasis, unit: selected.unit,
                       accession: selected.accession, url: selected.documentUrl ?? selected.filingUrl)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func chips(_ items: [(id: String, title: String)], selected: String, choice: Choice) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.id) { item in
                    FilterChip(title: item.title, isSelected: item.id == selected) {
                        save(.init(kind: choice.kind, interim: choice.interim, report: item.id))
                    }
                }
            }
        }
    }

    private func line(_ label: String, raw: String, unit: String) -> some View {
        let amount = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        return HStack(alignment: .firstTextBaseline) {
            Text(label).font(.kea(.footnote)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(amount.map { "\(unit) \($0.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))" } ?? raw)
                .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func source(form: String, filed: String, basis: String, unit: String, accession: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(unit) · \(basis) · \(accession)").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
            if let link = listing.originalURL(url, accession: accession) {
                Button { selectedSource = OriginalSource(url: link) } label: {
                    Label("Original \(form) · Filed \(ResearchDate.display(filed))", systemImage: "arrow.up.right")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                        .fixedSize(horizontal: false, vertical: true).frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the original SEC document")
            }
        }
    }
}

/// Follow or unfollow one exact listing's filings on the private desk. Following is always an explicit tap,
/// explained first; the control reflects the server's saved state and its latest check.
private struct SECListingFollowControl: View {
    let listing: SECListing
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var confirming = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        let receipt = owner.currentListingWatch
        let entry = receipt?.entry(for: listing)
        VStack(alignment: .leading, spacing: 4) {
            if owner.listingWatchUnsupported && entry == nil {
                Text("Following filings isn’t available on this private desk.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else if receipt != nil || owner.listingWatchSupported?.session == owner.sessionID {
                HStack(spacing: 12) {
                    if entry != nil {
                        Button { Task { await set(false) } } label: { Label("Following filings", systemImage: "checkmark") }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityHint("Stops server monitoring of this company’s filings")
                    } else {
                        Button("Follow filings") { confirming = true }.buttonStyle(SecondaryButtonStyle())
                    }
                    if working { ProgressView().controlSize(.small) }
                }
                .disabled(working)
                .accessibilityIdentifier("sec.listing.follow")
                if let entry {
                    Text(SECListingWatchText.status(entry, clock: ownerClock) + " New filings appear in Updates.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let problem { Text(problem).font(.kea(.caption)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .confirmationDialog("Follow \(listing.symbol) filings?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Follow filings") { Task { await set(true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your private desk’s server will check \(listing.name)’s SEC filings and list them under Updates → Followed stock filings. It doesn’t send notifications or write research.")
        }
        .task(id: owner.sessionID) {
            guard owner.isConnected, owner.currentListingWatch == nil else { return }
            _ = try? await owner.readListingWatch()
        }
    }

    private func set(_ followed: Bool) async {
        guard !working else { return }
        working = true
        problem = nil
        defer { working = false }
        do { _ = try await owner.setListingFollowed(listing, followed: followed) }
        catch let error as SECListingWatchError { problem = error.message }
        catch is CancellationError { return }
        catch { problem = SECListingWatchError.unavailable.message }
    }
}

/// The annual cash flow supplies a dated starting assumption for the editable DCF.
private struct SECListingDCFLink: View {
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    var included = false
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let reference = receipt.dcfReference(now: .now)
        NavigationLink {
            CompanyDiscountedCashFlowView(company: ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                                          isSample: false, referenceSession: owner.sessionID, reference: included ? nil : reference,
                                          includedReference: included ? reference : nil)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Discounted cash flow").font(.kea(.headline))
                    Text(reference.map { "Reference: filed cash flow for the year ended \(ResearchDate.display($0.periodEnd)), \($0.unit)" }
                         ?? "No validated annual cash flow; enter your own inputs")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("sec.listing.dcf")
    }
}

// MARK: - Peer comparison pages

/// Peer comparison for a listing using bundled data, with an optional suggested peer.
struct IncludedSECComparisonPage: View {
    let listing: SECListing
    var suggestedPeer: SECListing? = nil
    var startingPeriod: ReportedScreenPeriod = .annual
    @EnvironmentObject private var store: ResearchStore
    @State private var prepared: (request: Request, listing: SECListing?, peer: SECListing?)?

    private struct Request: Equatable {
        let listing: SECListing
        let peer: SECListing?
    }

    var body: some View {
        let request = store.mode != .demo ? Request(listing: listing, peer: suggestedPeer) : nil
        Group {
            if let request, prepared?.request != request {
                ProgressView("Reading included SEC figures")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).canvasBackground()
                    .navigationTitle("Compare \(listing.symbol)").navigationBarTitleDisplayMode(.inline)
            } else if request != nil, let prepared, let canonical = prepared.listing {
                ScrollView {
                    SECPeerComparisonSection(first: canonical, suggestedPeer: prepared.peer, startingPeriod: startingPeriod)
                        .padding(20).readableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .canvasBackground()
                .navigationTitle("Compare \(canonical.symbol)")
                .navigationBarTitleDisplayMode(.inline)
            } else {
                RouteUnavailableView(title: "Comparison unavailable", message: "Return to Companies and choose a stock with included SEC figures.")
            }
        }
        .task(id: request) {
            guard let request, prepared?.request != request else { return }
            let pair = await Task.detached(priority: .userInitiated) {
                let first = Self.canonicalListing(request.listing).flatMap { Self.hasFigures($0) ? $0 : nil }
                let peer = request.peer.flatMap(Self.canonicalListing).flatMap { candidate -> SECListing? in
                    guard let first, SECPeerComparison.rejection(first: first, candidate: candidate) == nil,
                          Self.hasFigures(candidate) else { return nil }
                    return candidate
                }
                return (first, peer)
            }.value
            guard !Task.isCancelled else { return }
            prepared = (request, pair.0, pair.1)
        }
    }

    nonisolated static func canonicalListing(_ listing: SECListing) -> SECListing? {
        IncludedReportedScreens.comparisonListing(symbol: listing.symbol, cik: listing.cik, exchange: listing.exchange)
    }

    private nonisolated static func hasFigures(_ listing: SECListing) -> Bool {
        ReportedScreenPeriod.allCases.contains { !SECListingSeries.includedMetrics(listing, period: $0).isEmpty }
    }

}

/// Compare this SEC listing with a peer from the included or connected listing directory.
private struct SECPeerComparisonSection: View {
    let first: SECListing
    let firstReceipt: SECListingDetailReceipt?
    let firstReceiptRevision: UUID?
    let suggestedPeer: SECListing?
    let connectsToDirectory: Bool
    let openingQuarter: SECPeerComparison.QuarterlyRelease?
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The chosen peer per first stock, kept when sources open and close and when returning here.
    @SceneStorage("kea.secPeerComparison.v1") private var stored = Data()
    @State private var query = ""
    @FocusState private var peerSearchFocused: Bool
    @State private var search: (request: SearchRequest, phase: Search)?
    @State private var peerRead: (request: PeerRequest, phase: PeerPhase)?
    @State private var checkedPeer: CheckedPeer?
    @State private var preparedComparison: PreparedComparison?
    @State private var monitoredReleases: (session: UUID, items: [OwnerFilingWatch.Item])?
    @State private var metricID: String?
    @State private var choosingMetric = false
    @State private var period: ReportedScreenPeriod
    @State private var chartScale: ChartScale?
    @State private var selectedEnd: Date?
    @State private var revenueRateSelection: RevenueRateSelection?
    @State private var showsLatestReports = false
    @State private var showsQuarterlyResults = false
    @State private var showsEarlierPeriods = false
    @State private var searchAttempt = 0
    @State private var peerAttempt = 0
    @State private var industry: (session: UUID, receipt: SECIndustryPeers)?
    @State private var includedIndustry: (listing: SECListing, receipt: SECIndustryPeers?)?
    /// Included suggestions and matches read off the main thread while the bundled directory wasn't ready.
    @State private var includedSuggestions: IncludedPeerSuggestions.Prepared?
    @State private var includedSearch: IncludedListingSearch.Prepared?
    @State private var updatedPeer = false
    @State private var source: Source?
    @State private var exportDocument: ComparisonCSVDocument?
    @State private var exporting = false
    @State private var exportFailed = false

    private enum Search { case searching, unsupported, unavailable, found([SECListing]) }
    private enum PeerPhase { case checking, unavailable, failed, checked }
    private struct SearchRequest: Equatable {
        let session: UUID
        let query: String
        let attempt: Int
    }
    private struct PeerRequest: Equatable {
        let session: UUID
        let listing: SECListing
        let attempt: Int
    }
    private struct CheckedPeer {
        let session: UUID
        let listingID: String
        let series: [ReportedScreenPeriod: [SECListingDetailReceipt.Metric]]
        let releases: [OwnerFilingWatch.Item]
        let revision = UUID()
    }
    private struct ComparisonRequest: Equatable {
        let first: SECListing
        let peer: SECListing
        let session: UUID?
        let anchorRevision: UUID?
        let peerRevision: UUID?

        func hasSameScope(as other: Self) -> Bool {
            first == other.first && peer == other.peer && session == other.session
                && (anchorRevision == nil || other.anchorRevision != nil)
                && (peerRevision == nil || other.peerRevision != nil)
        }
    }
    private struct PreparedComparison {
        let request: ComparisonRequest
        let anchor: [ReportedScreenPeriod: Series]
        let peer: [ReportedScreenPeriod: Series]
        let anchorReleases: [OwnerFilingWatch.Item]
        let peerReleases: [OwnerFilingWatch.Item]
    }
    private enum ChartScale: String {
        case reported = "Reported"
        case growth = "Since start"
        case yearOverYear = "Year over year"
    }
    private enum RevenueRateSelection {
        case pair(String)
        case cursor(Date)
    }

    private typealias Series = SECPeerComparison.History
    private typealias PairHistory = (first: Series, peer: Series)

    private struct Source: Identifiable {
        let url: URL
        var id: URL { url }
    }

    init(first: SECListing, firstReceipt: SECListingDetailReceipt? = nil, firstReceiptRevision: UUID? = nil,
         suggestedPeer: SECListing? = nil,
         startingPeriod: ReportedScreenPeriod = .annual, connectsToDirectory: Bool? = nil,
         openingQuarter: SECPeerComparison.QuarterlyRelease? = nil) {
        self.first = first
        self.firstReceipt = firstReceipt
        self.firstReceiptRevision = firstReceiptRevision
        self.suggestedPeer = suggestedPeer
        self.connectsToDirectory = connectsToDirectory ?? (firstReceipt != nil)
        self.openingQuarter = openingQuarter
        _period = State(initialValue: startingPeriod)
    }

    private var peer: SECListing? {
        if !updatedPeer, let suggestedPeer { return suggestedPeer }
        return SECPeerSelection.decode(stored).peer(for: first)
    }
    private var connected: Bool { connectsToDirectory && owner.isConnected }
    private var searchRequest: SearchRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connected, peer == nil, SECListing.validQuery(trimmed) else { return nil }
        return .init(session: owner.sessionID, query: trimmed, attempt: searchAttempt)
    }

    private var peerRequest: PeerRequest? {
        guard connected, let peer else { return nil }
        return .init(session: owner.sessionID, listing: peer, attempt: peerAttempt)
    }

    private func verifiedPeer(for peer: SECListing) -> CheckedPeer? {
        guard connected, let checkedPeer, checkedPeer.session == owner.sessionID,
              checkedPeer.listingID == peer.id else { return nil }
        return checkedPeer
    }

    private var comparisonRequest: ComparisonRequest? {
        guard let peer else { return nil }
        return .init(first: first, peer: peer, session: connected ? owner.sessionID : nil,
                     anchorRevision: connected ? firstReceiptRevision : nil, peerRevision: verifiedPeer(for: peer)?.revision)
    }

    private func monitoredCompany(_ listing: SECListing) -> ResearchCompany? {
        guard IncludedSECComparisonPage.canonicalListing(listing)?.id == listing.id else { return nil }
        let symbol = listing.id == "0001652044:GOOGL:Nasdaq" ? "GOOG" : listing.symbol
        return ResearchCompany.initial.first {
            $0.symbol == symbol && $0.cik == listing.cik && OwnerFilingWatch.reportedRevenueIssuers[$0.symbol] == $0.cik
        }
    }

    private var releaseMonitorSession: UUID? {
        guard connected, let peer, [first, peer].contains(where: { monitoredCompany($0) != nil }) else { return nil }
        return owner.sessionID
    }

    private nonisolated static func verifiedSeries(_ receipt: SECListingDetailReceipt?, now: Date) -> [ReportedScreenPeriod: [SECListingDetailReceipt.Metric]] {
        guard let receipt, receipt.financialsRetrievedAt != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.compactMap { period in
            let figures = SECListingSeries.metrics(receipt, period: period == .annual ? .annual : .quarterly, now: now, includePeerStatements: true)
            return figures.isEmpty ? nil : (period, figures)
        })
    }

    private nonisolated static func series(_ listing: SECListing, verified: [ReportedScreenPeriod: [SECListingDetailReceipt.Metric]]) -> [ReportedScreenPeriod: Series] {
        let archivedListing = IncludedSECComparisonPage.canonicalListing(listing) ?? listing
        return Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map { period in
            let figures = verified[period] ?? []
            let included = SECListingSeries.includedMetrics(archivedListing, period: period, includePeerStatements: true)
            return (period, SECPeerComparison.addingIncludedHistory(verified: figures, included: included, listing: listing, period: period))
        })
    }

    private struct IncludedRequest: Equatable {
        let first: SECListing
        let query: String
        let preparing: Bool
    }

    /// One render's included phase while choosing a peer: suggestions for the empty query, matches for a typed one.
    private struct IncludedState {
        let request: IncludedRequest
        let suggestions: IncludedPeerSuggestions.Phase?
        let matches: IncludedListingSearch.Phase?
    }

    /// Computed once per render, so the rows shown and the preparation task's key come from the same phase.
    private var includedState: IncludedState? {
        guard peer == nil else { return nil }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let phase = IncludedPeerSuggestions.phase(for: first, prepared: includedSuggestions)
            return .init(request: .init(first: first, query: trimmed, preparing: phase.isPreparing), suggestions: phase, matches: nil)
        }
        let phase = includedMatches(trimmed)
        return .init(request: .init(first: first, query: trimmed, preparing: phase == .preparing), suggestions: nil, matches: phase)
    }

    /// Included matches for a typed query; an invalid query is a verified empty result, never preparing.
    private func includedMatches(_ trimmed: String) -> IncludedListingSearch.Phase {
        SECListing.validQuery(trimmed) ? IncludedListingSearch.phase(for: trimmed, prepared: includedSearch) : .ready([])
    }

    /// Stores a result for any render that showed preparing, even when the directory became ready in between.
    private func prepareIncluded(_ request: IncludedRequest) async {
        guard request.preparing else { return }
        if request.query.isEmpty {
            let result = await IncludedPeerSuggestions.prepare(request.first)
            guard !Task.isCancelled, result.listing == first else { return }
            includedSuggestions = result
        } else {
            guard IncludedListingSearch.needsPreparedResult(query: request.query, rendered: .preparing, prepared: includedSearch) else { return }
            let result = await IncludedListingSearch.prepare(request.query)
            guard !Task.isCancelled, result.query == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            includedSearch = result
        }
    }

    private var industryPeers: SECIndustryPeers? {
        if connected, let industry, industry.session == owner.sessionID, industry.receipt.listing.id == first.id,
           industry.receipt.status == .available { return industry.receipt }
        return includedIndustry?.listing == first ? includedIndustry?.receipt : nil
    }

    private func setPeer(_ listing: SECListing?) {
        var selection = SECPeerSelection.decode(stored)
        selection.peers[first.id] = listing
        if let data = try? JSONEncoder().encode(selection) { stored = data }
        updatedPeer = true
        peerRead = nil
        checkedPeer = nil
        preparedComparison = nil
        metricID = nil
        choosingMetric = false
        chartScale = nil
        selectedEnd = nil
        revenueRateSelection = nil
        showsLatestReports = false
        showsQuarterlyResults = false
        showsEarlierPeriods = false
        peerSearchFocused = false
    }

    var body: some View {
        let figuresRequest = comparisonRequest
        let included = includedState
        VStack(alignment: .leading, spacing: 12) {
            if let peer {
                peerHeading(peer)
                if let figuresRequest, let preparedComparison, preparedComparison.request.hasSameScope(as: figuresRequest) {
                    comparison(peer, using: preparedComparison, preparingRefresh: preparedComparison.request != figuresRequest)
                } else {
                    if let openingQuarter {
                        SectionHeader(title: "Quarter from earnings")
                        releaseRow(first, quarter: openingQuarter, identifier: "sec.peer.openingQuarter.anchor")
                    }
                    ProgressView("Preparing reported figures").font(.kea(.footnote))
                }
            } else {
                if let openingQuarter {
                    SectionHeader(title: "Compare this quarter", detail: "Choose a peer for the quarter ended \(ResearchDate.display(openingQuarter.revenue.current.periodEnd)).")
                } else {
                    SectionHeader(title: "Compare with another stock", detail: "Reported SEC figures on each company’s fiscal dates.")
                }
                TextField("Peer ticker or company name", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($peerSearchFocused).submitLabel(.done)
                    .onSubmit { peerSearchFocused = false }
                    .padding(10).background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityIdentifier("sec.peer.search")
                if let included { results(included) }
            }
        }
        .task(id: searchRequest) { if let request = searchRequest { await runSearch(request) } }
        .task(id: included?.request) { if let request = included?.request { await prepareIncluded(request) } }
        .task(id: peerRequest) { if let request = peerRequest { await readPeer(request) } }
        .task(id: figuresRequest) { if let figuresRequest { await prepareComparison(figuresRequest) } }
        .task(id: peer == nil ? first : nil) {
            guard peer == nil, includedIndustry?.listing != first else { return }
            let listing = first
            let receipt = await Task.detached(priority: .userInitiated) { IncludedReportedScreens.industryPeers(for: listing) }.value
            guard !Task.isCancelled else { return }
            includedIndustry = (listing, receipt)
        }
        .task(id: releaseMonitorSession) {
            guard let session = releaseMonitorSession, monitoredReleases?.session != session,
                  let watch = try? await owner.readFilingWatch(), !Task.isCancelled, releaseMonitorSession == session else { return }
            monitoredReleases = (session, watch.items)
        }
        .fullScreenCover(item: $source) { SafariView(url: $0.url).ignoresSafeArea() }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .commaSeparatedText,
                      defaultFilename: peer.map { "Kea-\(first.symbol)-\($0.symbol)" } ?? "Kea-comparison") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { exportFailed = true }
            exportDocument = nil
        }
        .alert("Comparison couldn’t be saved", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
        .onChange(of: owner.sessionID) { _, _ in source = nil; exporting = false; exportDocument = nil }
        .task(id: "\(owner.sessionID)|\(first.id)|\(connected)|\(peer == nil)") {
            guard connected, peer == nil else { return }
            let session = owner.sessionID
            if let industry, industry.session == session, industry.receipt.listing.id == first.id { return }
            industry = nil
            guard let receipt = try? await owner.readIndustryPeers(first), !Task.isCancelled, owner.sessionID == session else { return }
            industry = (session, receipt)
        }
    }

    private func prepareComparison(_ request: ComparisonRequest) async {
        guard comparisonRequest == request, preparedComparison?.request != request else { return }
        let receipt = request.session != nil ? firstReceipt : nil
        let checked = verifiedPeer(for: request.peer)
        let data = await Task.detached(priority: .userInitiated) {
            let now = Date.now
            let anchor = Self.series(request.first, verified: Self.verifiedSeries(receipt, now: now))
            let peer = Self.series(request.peer, verified: checked?.series ?? [:])
            return PreparedComparison(request: request, anchor: anchor, peer: peer,
                                      anchorReleases: receipt?.listing.id == request.first.id ? receipt?.validatedEarningsReleases(now: now) ?? [] : [],
                                      peerReleases: checked?.releases ?? [])
        }.value
        guard !Task.isCancelled, comparisonRequest == request else { return }
        preparedComparison = data
    }

    private func peerHeading(_ peer: SECListing) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(first.symbol) vs \(peer.symbol)").font(.display(.title2, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if !connected {
                    Text("Included SEC figures").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Change peer") { setPeer(nil) }
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44).contentShape(Rectangle())
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func results(_ included: IncludedState) -> some View {
        let trimmed = included.request.query
        if trimmed.isEmpty {
            Text("Find a listed company by ticker or name to compare its reported financials.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            let suggestionPhase = included.suggestions ?? .preparing
            let suggestions: IncludedPeerSuggestions.Suggestions? = if case .ready(let found) = suggestionPhase { found } else { nil }
            if suggestionPhase.isPreparing {
                ProgressView("Finding suggested peers").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            if let suggestions {
                SectionHeader(title: suggestions.title)
                ForEach(suggestions.listings) { listing in peerOption(listing) }
            }
            let suggestedIDs = Set(suggestions?.listings.map(\.id) ?? [])
            if let peers = industryPeers, let assignment = peers.classification, !peers.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Same SEC industry", detail: "\(assignment.name) · SIC \(assignment.code)")
                    if !connectsToDirectory {
                        NavigationLink("Screen industry", value: Route.reportedIndustryScreen(code: assignment.code))
                            .font(.kea(.subheadline, weight: .semibold))
                    }
                    ForEach(peers.candidates.filter { !suggestedIDs.contains($0.listing.id) }) { entry in
                        peerOption(entry.listing)
                    }
                    SafariLinkButton(title: "How the SEC classifies industries", url: SECIndustryPeers.source, prominent: false)
                }
            }
        } else {
            let localPhase = included.matches ?? .preparing
            let local: [SECListing] = if case .ready(let found) = localPhase { found } else { [] }
            let connectedPhase = searchRequest.flatMap { search?.request == $0 ? search?.phase : .searching }
            // Until the included directory is read, an empty list isn't a verified "no match": signed out or with a
            // connected result in hand, keep searching. Connected failures still show, with their retry.
            let phase: Search? = switch (localPhase, connectedPhase) {
            case (.preparing, nil), (.preparing, .found?): .searching
            default: connectedPhase
            }
            // Verified connected rows stay visible while the bundled archive is still being read.
            let remote: [SECListing] = if case .found(let listings)? = connectedPhase { listings } else { [] }
            let listings = SECPeerComparison.searchMatches(included: local, verified: remote, query: trimmed)
            ForEach(listings) { peerOption($0) }
            switch phase {
            case .searching:
                if listings.isEmpty { ProgressView("Searching SEC listings") }
            case .unsupported:
                searchNote(listings.isEmpty ? "The connected SEC directory isn’t available." : "Showing included matches.")
            case .unavailable:
                searchNote(listings.isEmpty ? "The SEC directory couldn’t be read." : "Couldn’t search the SEC directory. Showing included matches.")
                Button("Retry search") { searchAttempt += 1 }.font(.kea(.footnote, weight: .semibold))
            case .found, nil:
                if listings.isEmpty { Text("No SEC listings match “\(trimmed)”.").font(.kea(.footnote)) }
            }
        }
    }

    private func searchNote(_ text: String) -> some View {
        Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            .accessibilityIdentifier("sec.peer.searchStatus")
    }

    private func peerOption(_ listing: SECListing) -> some View {
        let rejected = SECPeerComparison.rejection(first: first, candidate: listing)
        return VStack(alignment: .leading, spacing: 6) {
            Button { if rejected == nil { setPeer(listing) } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(listing.symbol) · \(listing.exchange)").font(.kea(.subheadline, weight: .semibold))
                    Text(listing.name).font(.kea(.footnote)).foregroundStyle(Palette.ink)
                    if let rejected { Text(rejected.message).font(.kea(.caption)).foregroundStyle(Palette.muted) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .disabled(rejected != nil)
            .accessibilityIdentifier("sec.peer." + listing.id)
            Hairline()
        }
    }

    @ViewBuilder private func comparison(_ peer: SECListing, using data: PreparedComparison, preparingRefresh: Bool) -> some View {
        let anchor = data.anchor
        let figures = data.peer
        let available = ReportedScreenPeriod.allCases.reversed().filter {
            anchor[$0]?.figures.isEmpty == false && figures[$0]?.figures.isEmpty == false
        }
        let selected = available.contains(period) ? period : available.first
        let phase: PeerPhase? = preparingRefresh ? .checking
            : peerRequest.flatMap { peerRead?.request == $0 ? peerRead?.phase : .checking }
        if let openingQuarter {
            selectedQuarter(openingQuarter, peer: peer, peerFigures: figures[.quarterly]?.figures ?? [],
                            peerReleases: data.peerReleases, checking: phase == .checking)
        }
        if let selected, let lhs = anchor[selected], let rhs = figures[selected] {
            if openingQuarter != nil { SectionHeader(title: "Financial statement history") }
            if available.count > 1 {
                FlowLayout(spacing: 6) {
                    ForEach(available) { choice in
                        FilterChip(title: choice.label, isSelected: selected == choice) {
                            guard selected != choice else { return }
                            period = choice
                            choosingMetric = false
                            selectedEnd = nil
                            revenueRateSelection = nil
                            showsLatestReports = false
                            showsQuarterlyResults = false
                            showsEarlierPeriods = false
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Comparison period")
                .accessibilityIdentifier("sec.peer.period")
            } else {
                Text("\(selected.label) results").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("sec.peer.periodLabel")
            }
            if selected == .quarterly {
                earningsReleases(peer: peer, anchor: lhs, peerSeries: rhs,
                                 anchorReleases: data.anchorReleases, peerReleases: data.peerReleases)
            }
            reportedComparison(lhs, rhs, period: selected, peer: peer)
            if selected == .quarterly {
                if first.cik == "0002130357" || peer.cik == "0002130357" {
                    Text("Anthropic’s quarterly figures come from its unaudited SEC prospectus.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if first.cik == "0001046179" || peer.cik == "0001046179" {
                    Text("TSMC reports in TWD. Its earnings per share are per diluted ordinary share.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
        }
        switch phase {
        case .checking where selected == nil:
            ProgressView("Reading \(peer.symbol) SEC records")
        case .failed, .unavailable:
            Text(selected == nil ? "Couldn’t read \(peer.symbol)’s SEC records." : "Couldn’t refresh \(peer.symbol). Showing available filed figures.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("sec.peer.refreshStatus")
            Button("Retry peer") { peerAttempt += 1 }.font(.kea(.footnote, weight: .semibold))
        case .checking, .checked, nil:
            if selected == nil {
                Text("These listings have no shared annual or quarterly coverage in the available SEC figures.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder private func earningsReleases(peer: SECListing, anchor: Series, peerSeries: Series,
                                               anchorReleases: [OwnerFilingWatch.Item], peerReleases: [OwnerFilingWatch.Item]) -> some View {
        let now = Date.now
        let firstStatement = SECPeerComparison.latestQuarterlyStatement(in: anchor.figures, listing: first)
        let peerStatement = SECPeerComparison.latestQuarterlyStatement(in: peerSeries.figures, listing: peer)
        let firstRelease = earningsRelease(first, after: firstStatement?.point.periodEnd, retained: anchorReleases, now: now)
        let peerRelease = earningsRelease(peer, after: peerStatement?.point.periodEnd, retained: peerReleases, now: now)
        if firstRelease != nil || peerRelease != nil {
            DisclosureGroup("Latest quarterly results", isExpanded: $showsQuarterlyResults) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Each company’s latest results follow its own fiscal calendar.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    quarterRow(first, release: firstRelease, statement: firstStatement)
                    Hairline()
                    quarterRow(peer, release: peerRelease, statement: peerStatement)
                }
                .padding(.top, 6)
            }
            .font(.kea(.subheadline, weight: .semibold))
        }
    }

    private func earningsRelease(_ listing: SECListing, after periodEnd: String?, retained: [OwnerFilingWatch.Item],
                                 now: Date) -> CompanyLatestReport.Earnings? {
        let issuer = monitoredCompany(listing)
        let company = issuer ?? ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
        let reports = earningsCandidates(listing, retained: retained, now: now)
        guard let release = CompanyLatestReport.latestEarnings(in: reports, for: company, now: now),
              release.isAheadOfQuarterlyStatements(through: periodEnd) else { return nil }
        return release
    }

    private func earningsCandidates(_ listing: SECListing, retained: [OwnerFilingWatch.Item], now: Date) -> [OwnerFilingWatch.Item] {
        let checked = connected ? owner.currentListingWatch?.entry(for: listing)?.verifiedEarningsRelease(now: now) : nil
        var reports = IncludedListedEarnings.forListing(listing, checked: checked, retained: retained, now: now)
        reports += IncludedListedEarnings.history(for: listing, now: now)
        if let issuer = monitoredCompany(listing) {
            reports += IncludedFinancialHistory.recent(for: issuer)?.earningsReleases ?? []
            if connected, let monitor = monitoredReleases, monitor.session == owner.sessionID { reports += monitor.items }
        }
        return reports
    }

    private func selectedQuarter(_ quarter: SECPeerComparison.QuarterlyRelease, peer: SECListing,
                                 peerFigures: [SECListingDetailReceipt.Metric], peerReleases: [OwnerFilingWatch.Item],
                                 checking: Bool) -> some View {
        let now = Date.now
        let end = quarter.revenue.current.periodEnd
        let statement = SECPeerComparison.quarterlyStatement(in: peerFigures, listing: peer, endingNear: end)
        let peerCompany = ResearchCompany(symbol: peer.symbol, name: peer.name, cik: peer.cik)
        let reports = IssuerEarningsRelease.recent(for: peerCompany, history: nil, watch: nil, now: now,
                                                  listedArchive: earningsCandidates(peer, retained: peerReleases, now: now),
                                                  displayLimit: IncludedListedEarnings.historyLimit + IncludedListedEarnings.recentLimit)
        let releases = reports.compactMap { SECPeerComparison.QuarterlyRelease($0.item, listing: peer, now: now) }
        let counterpart = SECPeerComparison.nearbyQuarter(releases, endingNear: end) { $0.revenue.current.periodEnd }
        let nearestEnd = SECPeerComparison.nearbyQuarter([statement?.point.periodEnd, counterpart?.revenue.current.periodEnd].compactMap { $0 },
                                                         endingNear: end) { $0 }
        let alignedStatement = statement.flatMap { $0.point.periodEnd == nearestEnd ? $0 : nil }
        let peerRate = alignedStatement == nil ? counterpart?.revenue.changePercent : alignedStatement?.revenueGrowth?.percent
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Quarter from earnings")
            releaseRow(first, quarter: quarter, identifier: "sec.peer.openingQuarter.anchor")
            Hairline()
            if let alignedStatement {
                quarterRow(peer, release: nil, statement: alignedStatement, identifier: "sec.peer.openingQuarter.peer.\(peer.symbol)")
                if let prior = alignedStatement.revenueGrowth?.prior,
                   let original = peer.originalURL(prior.filingUrl, accession: prior.accession), original != alignedStatement.source {
                    CompactSECFilingLink(title: "\(peer.symbol) prior-year filing", url: original)
                        .accessibilityIdentifier("sec.peer.openingQuarter.prior.\(peer.symbol)")
                }
            } else if let counterpart {
                releaseRow(peer, quarter: counterpart, identifier: "sec.peer.openingQuarter.peer.\(peer.symbol)")
            } else if checking {
                ProgressView("Checking \(peer.symbol) for a nearby quarter")
            } else {
                Text("\(peer.symbol) · No verified quarter ending within 45 days")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            if let peerRate {
                let gap = quarter.revenue.changePercent - peerRate
                if !gap.isNaN {
                    Hairline()
                    revenueGrowthGap(gap, peer: peer)
                }
            }
            Hairline()
        }
    }

    private func revenueGrowthGap(_ gap: Decimal, peer: SECListing) -> some View {
        let signed = gap.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
        return VStack(alignment: .leading, spacing: 3) {
            Text("Revenue growth gap").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            (Text("\(first.symbol) vs \(peer.symbol) ").foregroundStyle(Palette.ink)
             + Text("\(signed) pp").foregroundStyle(ChangeTint.forPercent(gap)))
                .font(.mono(.subheadline, weight: .semibold))
            Text("Year-over-year revenue growth for the quarters above.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(first.symbol) versus \(peer.symbol), \(signed) percentage points in year-over-year revenue growth")
        .accessibilityIdentifier("sec.peer.openingQuarter.revenueGrowthGap")
    }

    private func releaseRow(_ listing: SECListing, quarter: SECPeerComparison.QuarterlyRelease, identifier: String) -> some View {
        let eps = quarter.eps.map { "Diluted EPS " + EarningsCalendarResult.epsText($0.current.amount, currency: $0.currency, locale: locale) }
        return releaseSourceRow(listing, revenue: quarter.revenue, eps: eps, filedAt: quarter.filedAt, identifier: identifier)
    }

    @ViewBuilder private func quarterRow(_ listing: SECListing, release: CompanyLatestReport.Earnings?,
                                         statement: SECPeerComparison.QuarterlyStatement?, identifier: String? = nil) -> some View {
        if let release {
            let eps = release.eps.map { "GAAP diluted EPS " + EarningsCalendarResult.epsText($0.current.amount, currency: $0.currency, locale: locale) }
            releaseSourceRow(listing, revenue: release.revenue, eps: eps, filedAt: release.item.publishedAt,
                             identifier: identifier ?? "sec.peer.earnings.\(listing.symbol)")
        } else if let statement {
            let amount = SECListingSeries.amountText(statement.amount, unit: statement.currency, locale: locale)
            let eps = statement.dilutedEPS.map { "Diluted EPS " + EarningsCalendarResult.epsText($0, currency: statement.currency, locale: locale) }
            let move = statement.priorRevenue.map {
                SECReportedChangeFigures.movement(current: statement.amount, prior: $0, unit: statement.currency, locale: locale)
                    + Text(" year over year").foregroundStyle(Palette.muted)
            }
            quarterSourceRow(listing, end: statement.point.periodEnd, revenue: "\(statement.revenueLabel) \(amount)", move: move,
                             eps: eps, attribution: "Form \(statement.point.form) · Filed \(ResearchDate.display(statement.point.filedAt))",
                             url: statement.source, identifier: identifier ?? "sec.peer.latestStatement.\(listing.symbol)")
        } else {
            Text("\(listing.symbol) · Quarterly revenue unavailable").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    private func releaseSourceRow(_ listing: SECListing, revenue: OwnerFilingWatch.VerifiedRevenue, eps: String?,
                                  filedAt: String, identifier: String) -> some View {
        let line = DigestReportedFigures.release(revenue, eps: nil, locale: locale).lines.first
        let amount = ReportedAmountText.compact(revenue.current.amountMillions * 1_000_000, currency: revenue.currency, locale: locale)
        return quarterSourceRow(listing, end: revenue.current.periodEnd, revenue: "Revenue \(amount)", move: line?.styledChange(locale: locale),
                                eps: eps, attribution: "SEC earnings exhibit · Filed \(ResearchDate.display(filedAt))",
                                url: revenue.exhibit, identifier: identifier)
    }

    private func quarterSourceRow(_ listing: SECListing, end: String, revenue: String, move: Text?, eps: String?,
                                  attribution: String, url: URL, identifier: String) -> some View {
        Button { source = .init(url: url) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(listing.symbol) · Quarter ended \(ResearchDate.display(end))")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(revenue).font(.kea(.subheadline)).foregroundStyle(Palette.ink).monospacedDigit()
                    if let move {
                        move.font(.mono(.footnote, weight: .medium))
                    }
                    if let eps {
                        Text(eps).font(.kea(.footnote)).monospacedDigit().foregroundStyle(Palette.muted)
                    }
                    Text(attribution)
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.kea(.footnote)).foregroundStyle(Palette.accent).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Opens the original SEC document")
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private func reportedComparison(_ firstSeries: Series, _ peerSeries: Series,
                                                 period: ReportedScreenPeriod, peer: SECListing) -> some View {
        let a = firstSeries.figures, b = peerSeries.figures
        let firstMetrics = SECPeerComparison.includingMargins(a)
        let peerMetrics = SECPeerComparison.includingMargins(b)
        let shared = SECPeerComparison.sharedMetrics(firstMetrics, peerMetrics)
        if let id = shared.contains(metricID ?? "") ? metricID : shared.first,
           let lhs = firstMetrics.first(where: { $0.id == id }), let rhs = peerMetrics.first(where: { $0.id == id }) {
            if shared.count > 1 {
                metricPicker(current: lhs, candidates: shared.compactMap { key in firstMetrics.first { $0.id == key } })
            } else {
                Text(lhs.displayLabel).font(.kea(.subheadline, weight: .semibold))
                    .accessibilityIdentifier("sec.peer.metricName")
            }
            let histories: PairHistory = (firstSeries, peerSeries)
            let included = [(first, lhs, firstSeries), (peer, rhs, peerSeries)].compactMap { listing, metric, series in
                metric.points.contains { series.usesIncluded(id, ending: $0.periodEnd) } ? listing.symbol : nil
            }
            let rows = SECPeerComparison.rows(first: lhs, second: rhs, firstListing: first, secondListing: peer, period: period)
            let commonDefinition = lhs.isNetRevenue == rhs.isNetRevenue
            let canPlotAmounts = lhs.unit == rhs.unit && lhs.accountingBasis == rhs.accountingBasis && commonDefinition
                && (lhs.points.count > 1 && rhs.points.count > 1)
            let growth = id == "revenue" && commonDefinition
                ? SECPeerComparison.revenueGrowth(rows, independentBases: period) : []
            let firstRates = id == "revenue" ? SECPeerComparison.yearOverYearRevenue(lhs, listing: first, period: period) : [:]
            let peerRates = id == "revenue" ? SECPeerComparison.yearOverYearRevenue(rhs, listing: peer, period: period) : [:]
            let modes: [ChartScale] = [.reported] + (growth.count > 1 ? [.growth] : [])
                + (!firstRates.isEmpty && !peerRates.isEmpty ? [.yearOverYear] : [])
            let defaultScale: ChartScale = !canPlotAmounts && growth.count > 1 ? .growth : .reported
            let scale = chartScale.flatMap { modes.contains($0) ? $0 : nil } ?? defaultScale
            if modes.count > 1 {
                FlowLayout(spacing: 6) {
                    ForEach(modes, id: \.self) { choice in
                        FilterChip(title: choice.rawValue, isSelected: scale == choice) { chartScale = choice }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Revenue chart")
                .accessibilityIdentifier("sec.peer.chartScale")
            }
            if scale == .yearOverYear {
                yearOverYearChart(firstRates, peerRates, rows: rows, lhs: lhs, rhs: rhs, peer: peer, period: period, histories: histories)
            } else if scale == .growth {
                if !canPlotAmounts {
                    Text("Revenue growth · each company’s reported currency and accounting basis")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                }
                growthChart(growth, lhs, rhs, peer: peer, period: period, histories: histories)
            } else {
                reportedPeriods(rows, firstMetric: lhs, peerMetric: rhs, peer: peer, period: period,
                                histories: histories, showsChart: canPlotAmounts)
            }
            if let calculation = SECPeerComparison.marginFormula(id) {
                Text(calculation).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("sec.peer.marginFormula")
            }
            if [first.id, peer.id].contains(SECListingSeries.klaListingID), id == OwnerFinancialHistory.Metric.ID.dilutedEPS.rawValue {
                Text(SECListingSeries.klaPerShareBasis).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if connectsToDirectory, !included.isEmpty {
                Text("Includes archived SEC figures for \(included.joined(separator: " and "))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("sec.peer.includedFigures")
            }
            if rows.count > 1 {
                DisclosureGroup("All reported periods", isExpanded: $showsEarlierPeriods) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(rows) { row in pair(row, lhs, rhs, peer: peer, period: period, histories: histories) }
                    }.padding(.top, 8)
                }
                .font(.kea(.subheadline, weight: .medium))
                .accessibilityIdentifier("sec.peer.allPeriods")
            }
        }
        coverage(a, b, shared: shared, period: period, peer: peer)
    }

    private func metricPicker(current: SECListingDetailReceipt.Metric, candidates: [SECListingDetailReceipt.Metric]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withMotion(Motion.disclose, reduceMotion: reduceMotion) { choosingMetric.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(current.displayLabel).font(.kea(.subheadline, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: choosingMetric ? "chevron.up" : "chevron.down")
                        .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Metric, \(current.displayLabel)")
            .accessibilityValue(choosingMetric ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("sec.peer.metric")

            if choosingMetric {
                let cash = candidates.filter { SECPeerComparison.isCashMetric($0.id) }
                let balance = candidates.filter { SECPeerComparison.isBalanceMetric($0.id) }
                let income = candidates.filter { !SECPeerComparison.isCashMetric($0.id) && !SECPeerComparison.isBalanceMetric($0.id) }
                VStack(alignment: .leading, spacing: 12) {
                    metricGroup("Income statement", metrics: income, selected: current.id)
                    metricGroup("Cash flow", metrics: cash, selected: current.id)
                    metricGroup("Balance sheet", metrics: balance, selected: current.id)
                }
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private func metricGroup(_ title: String, metrics: [SECListingDetailReceipt.Metric], selected: String) -> some View {
        if !metrics.isEmpty {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 6) {
                ForEach(metrics, id: \.id) { metric in
                    FilterChip(title: metric.displayLabel, isSelected: selected == metric.id) {
                        withMotion(Motion.disclose, reduceMotion: reduceMotion) { choosingMetric = false }
                        guard selected != metric.id else { return }
                        metricID = metric.id
                        selectedEnd = nil
                        revenueRateSelection = nil
                        showsLatestReports = false
                        chartScale = nil
                        showsEarlierPeriods = false
                    }
                }
            }
        }
    }

    @ViewBuilder private func reportedPeriods(_ rows: [SECPeerComparison.Row], firstMetric: SECListingDetailReceipt.Metric,
                                              peerMetric: SECListingDetailReceipt.Metric, peer: SECListing,
                                              period: ReportedScreenPeriod, histories: PairHistory, showsChart: Bool) -> some View {
        let asOf = SECPeerComparison.isBalanceMetric(firstMetric.id)
        let aligned = SECPeerComparison.latestAlignedRow(in: rows, period: period, asOf: asOf)
        let latest = SECPeerComparison.latestReportedRow(first: firstMetric, second: peerMetric,
                                                         firstListing: first, secondListing: peer, period: period)
        let hasSeparateLatest = latest != nil && latest?.id != aligned?.id
        let byDate = selectedEnd.flatMap { SECPeerComparison.selectedRow(in: rows, near: $0) }
        let opened = openedQuarterEnd(for: period)
        let openedPeriod = SECPeerComparison.valueForOpenedQuarter(opened, in: rows) { $0.first?.periodEnd }
        let active = (showsLatestReports ? latest : nil) ?? byDate ?? openedPeriod ?? aligned ?? latest ?? rows.first
        if let active {
            openedQuarterContext(opened, available: openedPeriod != nil, selected: active.first?.periodEnd,
                                 measure: "filed \(firstMetric.displayLabel.lowercased())") {
                showsLatestReports = false
                selectedEnd = nil
            }
            if rows.count > 1 || hasSeparateLatest && active.id != rows.first?.id {
                Picker(asOf ? "Statement date shown" : "Fiscal period shown", selection: Binding(get: { active.id }, set: { id in
                    showsLatestReports = hasSeparateLatest && id == latest?.id
                    selectedEnd = showsLatestReports ? nil
                        : rows.first { $0.id == id }.flatMap { OwnerFinancialHistory.calendarDay($0.periodEnd) }
                })) {
                    if hasSeparateLatest, let latest { Text("Latest for each company").tag(latest.id) }
                    ForEach(rows.filter { !hasSeparateLatest || $0.id != latest?.id }) { row in
                        let date = ResearchDate.display(row.periodEnd)
                        Text(hasSeparateLatest && row.id == aligned?.id ? "Latest aligned · \(date)" : date).tag(row.id)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier(firstMetric.unit == "%" ? "sec.peer.marginPeriod" : "sec.peer.reportedPeriod")
            }
            pair(active, firstMetric, peerMetric, peer: peer, period: period, histories: histories)
            if showsChart {
                let anchorDates: [Date] = if let openedPeriod, openedPeriod.id == active.id {
                    [active.first?.periodEnd, active.second?.periodEnd].compactMap { $0.flatMap(OwnerFinancialHistory.calendarDay) }
                } else { [] }
                chart(firstMetric, peerMetric, peer: peer, anchorDates: anchorDates)
            }
            exportButton(period: period, mode: .reported, figures: [
                .init(listing: first, metric: firstMetric, current: active.first),
                .init(listing: peer, metric: peerMetric, current: active.second),
            ])
        }
    }

    private func openedQuarterEnd(for period: ReportedScreenPeriod) -> String? {
        period == .quarterly ? openingQuarter?.revenue.current.periodEnd : nil
    }

    @ViewBuilder private func openedQuarterContext(_ end: String?, available: Bool, selected: String?,
                                                   measure: String, reset: @escaping () -> Void) -> some View {
        if let end {
            if !available {
                Text("No \(measure) for \(first.symbol)’s quarter ended \(ResearchDate.display(end)). The dates below show the available figures.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sec.peer.openedQuarterCoverage")
            } else if selected != end {
                Button(action: reset) {
                    Label("Return to quarter ended \(ResearchDate.display(end))", systemImage: "arrow.uturn.backward")
                        .frame(minHeight: 44)
                }
                .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.focus)
                .accessibilityIdentifier("sec.peer.returnToOpenedQuarter")
            }
        }
    }

    @ViewBuilder private func exportButton(period: ReportedScreenPeriod, mode: ChartScale,
                                           figures: [SECPeerComparison.ExportFigure]) -> some View {
        if figures.contains(where: { $0.current != nil }) {
            Button {
                guard let contents = SECPeerComparison.csv(period: period, mode: mode.rawValue, figures: figures) else {
                    exportFailed = true
                    return
                }
                exportDocument = ComparisonCSVDocument(text: contents)
                exporting = true
            } label: {
                Label("Export comparison CSV", systemImage: "square.and.arrow.up").frame(minHeight: 44)
            }
            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
            .accessibilityIdentifier("sec.peer.export")
        }
    }

    @ViewBuilder private func coverage(_ a: [SECListingDetailReceipt.Metric], _ b: [SECListingDetailReceipt.Metric],
                                       shared: [String], period: ReportedScreenPeriod, peer: SECListing) -> some View {
        let onlyFirst = a.filter { !shared.contains($0.id) }.map(\.label)
        let onlySecond = b.filter { !shared.contains($0.id) }.map(\.label)
        if shared.isEmpty {
            Text("\(first.symbol) and \(peer.symbol) have no \(period.label.lowercased()) metric in common in the checked SEC facts.").font(.kea(.footnote))
        }
        if !onlyFirst.isEmpty { Text("Only \(first.symbol) reports: \(onlyFirst.joined(separator: ", ")).").font(.kea(.caption)).foregroundStyle(Palette.muted) }
        if !onlySecond.isEmpty { Text("Only \(peer.symbol) reports: \(onlySecond.joined(separator: ", ")).").font(.kea(.caption)).foregroundStyle(Palette.muted) }
    }

    private func value(_ point: OwnerFinancialHistory.Point, _ metric: SECListingDetailReceipt.Metric) -> String {
        point.decimal.map { amountText($0, metric) } ?? point.value
    }

    private func amountText(_ amount: Decimal, _ metric: SECListingDetailReceipt.Metric) -> String {
        if metric.unit == "%" {
            return (amount / 100).formatted(.percent.precision(.fractionLength(1...2)).locale(locale))
        }
        return SECListingSeries.amountText(amount, unit: metric.unit, locale: locale)
    }

    private func chart(_ a: SECListingDetailReceipt.Metric, _ b: SECListingDetailReceipt.Metric, peer: SECListing,
                       anchorDates: [Date]) -> some View {
        struct Mark: Identifiable { let ticker: String; let end: Date; let value: Double; var id: String { ticker + "\(end)" } }
        let marks = [(first.symbol, a), (peer.symbol, b)].flatMap { ticker, metric in
            metric.points.compactMap { point -> Mark? in
                guard let end = OwnerFilingCheckValidator.timestamp(point.periodEnd, dateAllowed: true), let amount = point.decimal else { return nil }
                let number = NSDecimalNumber(decimal: amount).doubleValue
                return number.isFinite ? Mark(ticker: ticker, end: end, value: number) : nil
            }
        }
        return Chart {
            ForEach(marks) { mark in
                LineMark(x: .value("Fiscal period ended", mark.end), y: .value(a.label, mark.value), series: .value("Company", mark.ticker))
                    .foregroundStyle(by: .value("Company", mark.ticker))
                PointMark(x: .value("Fiscal period ended", mark.end), y: .value(a.label, mark.value))
                    .foregroundStyle(by: .value("Company", mark.ticker))
            }
            ForEach(selectedEnd.map { [$0] } ?? Array(Set(anchorDates)).sorted(), id: \.self) { date in
                RuleMark(x: .value("Selected", date)).foregroundStyle(Palette.faint)
            }
        }
        .chartForegroundStyleScale(domain: [first.symbol, peer.symbol], range: [Palette.focus, Palette.caution])
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Palette.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { item in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let number = item.as(Double.self) {
                        Text(a.unit == "%" ? (number / 100).formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
                             : number.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale)))
                    }
                }.foregroundStyle(Palette.muted)
            }
        }
        .chartLegend(position: .top, alignment: .leading)
        .keaChartDateSelection(Binding(get: { selectedEnd }, set: {
            showsLatestReports = false
            selectedEnd = $0
        }))
        .frame(height: 170)
        // The selected period provides exact values, dates and sources independently of the chart.
        .accessibilityHidden(true)
    }

    private func growthChart(_ growth: [SECPeerComparison.RevenueGrowth], _ a: SECListingDetailReceipt.Metric,
                             _ b: SECListingDetailReceipt.Metric, peer: SECListing, period: ReportedScreenPeriod,
                             histories: PairHistory) -> some View {
        let opened = openedQuarterEnd(for: period)
        let openedGrowth = SECPeerComparison.valueForOpenedQuarter(opened, in: growth) { $0.first.periodEnd }
        let selection = selectedEnd.flatMap { target in
            growth.min { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) }
        } ?? openedGrowth ?? growth.last
        return VStack(alignment: .leading, spacing: 10) {
            openedQuarterContext(opened, available: openedGrowth != nil, selected: selection?.first.periodEnd,
                                 measure: "matched revenue growth reading") { selectedEnd = nil }
            if let baseline = growth.first {
                Text("Change from the first matched \(period == .annual ? "year" : "quarter") ending \(ResearchDate.display(baseline.first.periodEnd)).")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("sec.peer.growthBaseline")
            }
            Chart {
                ForEach(growth) { point in
                    ForEach([(first.symbol, point.firstChange), (peer.symbol, point.secondChange)], id: \.0) { ticker, change in
                        LineMark(x: .value("Fiscal period", point.date), y: .value("Revenue change", NSDecimalNumber(decimal: change).doubleValue),
                                 series: .value("Company", ticker))
                            .foregroundStyle(by: .value("Company", ticker))
                    }
                }
                if let selection { RuleMark(x: .value("Selected period", selection.date)).foregroundStyle(Palette.faint) }
            }
            .chartForegroundStyleScale(domain: [first.symbol, peer.symbol], range: [Palette.focus, Palette.caution])
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let amount = value.as(Double.self) { Text(amount.formatted(.number.notation(.compactName)) + "%") }
                    }.foregroundStyle(Palette.muted)
                }
            }
            .chartLegend(position: .top, alignment: .leading)
            .keaChartDateSelection($selectedEnd)
            .frame(height: 180)
            .accessibilityHidden(true)

            if let selection {
                Picker("Fiscal period shown", selection: Binding(get: { selection.date }, set: { selectedEnd = $0 })) {
                    ForEach(growth.reversed()) { point in Text(ResearchDate.display(point.first.periodEnd)).tag(point.date) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("sec.peer.chartPeriod")
                if let baseline = growth.first {
                    growthFigure(first, point: selection.first, baseline: baseline.first, change: selection.firstChange,
                                 metric: a, period: period, history: histories.first)
                    growthFigure(peer, point: selection.second, baseline: baseline.second, change: selection.secondChange,
                                 metric: b, period: period, history: histories.peer)
                    exportButton(period: period, mode: .growth, figures: [
                        .init(listing: first, metric: a, current: selection.first, baseline: baseline.first, change: selection.firstChange),
                        .init(listing: peer, metric: b, current: selection.second, baseline: baseline.second, change: selection.secondChange),
                    ])
                }
            }
        }
    }

    private func growthFigure(_ listing: SECListing, point: OwnerFinancialHistory.Point, baseline: OwnerFinancialHistory.Point, change: Decimal,
                              metric: SECListingDetailReceipt.Metric, period: ReportedScreenPeriod, history: Series) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(listing.symbol) · \(EarningsCalendarResult.percentText(change, locale: locale)) since start")
                .font(.mono(.subheadline, weight: .semibold))
                .foregroundStyle(ChangeTint.forPercent(change))
                .accessibilityIdentifier("sec.peer.growth." + listing.symbol)
            side(listing, point, metric, period: period, history: history)
            if point.filingUrl != baseline.filingUrl, let url = listing.originalURL(baseline.filingUrl, accession: baseline.accession) {
                let title = history.usesIncluded(metric.id, ending: baseline.periodEnd) ? "Growth baseline filing · Included archive" : "Growth baseline filing"
                comparisonSource(title, url: url).accessibilityIdentifier("sec.peer.growth.source.\(listing.symbol).baseline")
            }
        }
    }

    private func yearOverYearChart(_ firstRates: [String: SECPeerComparison.RevenueYearOverYear],
                                   _ peerRates: [String: SECPeerComparison.RevenueYearOverYear],
                                   rows: [SECPeerComparison.Row], lhs: SECListingDetailReceipt.Metric,
                                   rhs: SECListingDetailReceipt.Metric, peer: SECListing, period: ReportedScreenPeriod,
                                   histories: PairHistory) -> some View {
        let periods = SECPeerComparison.yearOverYearPairs(in: rows, first: firstRates, second: peerRates)
        let options = (periods.latest.map { [$0] } ?? []) + periods.history.filter { $0.id != periods.latest?.id }
        let opened = openedQuarterEnd(for: period)
        let openedRate = SECPeerComparison.valueForOpenedQuarter(opened, in: periods.history) { $0.first?.current.periodEnd }
        let initial = openedRate ?? options.first
        let selected: SECPeerComparison.RevenueRatePair? = switch revenueRateSelection {
        case .pair(let id): options.first { $0.id == id } ?? initial
        case .cursor(let date): SECPeerComparison.yearOverYearPair(in: periods.history, near: date) ?? initial
        case nil: initial
        }
        let cursor = Binding<Date?>(get: {
            if case .cursor(let date) = revenueRateSelection { return date }
            return nil
        }, set: { if let date = $0 { revenueRateSelection = .cursor(date) } })
        return VStack(alignment: .leading, spacing: 10) {
            openedQuarterContext(opened, available: openedRate != nil, selected: selected?.first?.current.periodEnd,
                                 measure: "filed year-over-year revenue reading") { revenueRateSelection = nil }
            Text("Each company compared with the same fiscal period one year earlier, in its reported currency.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            Chart {
                ForEach([first, peer], id: \.id) { listing in
                    let rates = listing.id == first.id ? firstRates : peerRates
                    ForEach(rates.values.sorted { $0.date < $1.date }, id: \.date) { rate in
                        let change = NSDecimalNumber(decimal: rate.percent).doubleValue
                        LineMark(x: .value("Fiscal period ended", rate.date), y: .value("Year-over-year revenue change", change),
                                 series: .value("Company", listing.symbol)).foregroundStyle(by: .value("Company", listing.symbol))
                        PointMark(x: .value("Fiscal period ended", rate.date), y: .value("Year-over-year revenue change", change))
                            .foregroundStyle(by: .value("Company", listing.symbol))
                    }
                }
                ForEach(selected?.dates ?? [], id: \.self) { end in
                    RuleMark(x: .value("Selected period", end)).foregroundStyle(Palette.faint)
                }
            }
            .chartForegroundStyleScale(domain: [first.symbol, peer.symbol], range: [Palette.focus, Palette.caution])
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let change = tick.as(Double.self) {
                            Text((change / 100).formatted(.percent.precision(.fractionLength(0...1)).locale(locale)))
                        }
                    }.foregroundStyle(Palette.muted)
                }
            }
            .chartLegend(position: .top, alignment: .leading)
            .keaChartDateSelection(cursor)
            .frame(height: 180)
            .accessibilityHidden(true)
            if let selected {
                if options.count > 1 {
                    Picker("Fiscal period shown", selection: Binding(get: { selected.id }, set: { id in
                        revenueRateSelection = .pair(id)
                    })) {
                        ForEach(options) { pair in
                            Text(pair.id == periods.latest?.id ? "Latest rates for each company" : ResearchDate.display(pair.periodEnd)).tag(pair.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("sec.peer.yoyPeriod")
                }
                if selected.dates.count > 1 {
                    Text("The companies’ fiscal periods end on different dates.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                yearOverYearFigure(first, rate: selected.first, metric: lhs, history: histories.first)
                Hairline()
                yearOverYearFigure(peer, rate: selected.second, metric: rhs, history: histories.peer)
                exportButton(period: period, mode: .yearOverYear, figures: [
                    .init(listing: first, metric: lhs, current: selected.first?.current,
                          baseline: selected.first?.prior, change: selected.first?.percent),
                    .init(listing: peer, metric: rhs, current: selected.second?.current,
                          baseline: selected.second?.prior, change: selected.second?.percent),
                ])
            }
        }
    }

    private func yearOverYearFigure(_ listing: SECListing, rate: SECPeerComparison.RevenueYearOverYear?,
                                   metric: SECListingDetailReceipt.Metric, history: Series) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(listing.symbol) · \(metric.displayLabel) · \(metric.accountingBasis)")
                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            if let rate {
                Text("\(EarningsCalendarResult.percentText(rate.percent, locale: locale)) year over year")
                    .font(.display(.title2)).monospacedDigit()
                    .foregroundStyle(ChangeTint.forPercent(rate.percent))
                    .accessibilityIdentifier("sec.peer.yoy.\(listing.symbol)")
                Text("\(value(rate.current, metric)) · Ended \(ResearchDate.display(rate.current.periodEnd))")
                    .font(.kea(.subheadline, weight: .semibold))
                Text("\(value(rate.prior, metric)) · Ended \(ResearchDate.display(rate.prior.periodEnd))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if history.usesIncluded(metric.id, ending: rate.current.periodEnd) || history.usesIncluded(metric.id, ending: rate.prior.periodEnd) {
                    Text("Includes archived SEC figures").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                if let url = listing.originalURL(rate.current.filingUrl, accession: rate.current.accession) {
                    comparisonSource(rate.current.filingUrl == rate.prior.filingUrl ? "Original SEC filing" : "Current period filing", url: url)
                        .accessibilityIdentifier("sec.peer.yoy.source.\(listing.symbol).current")
                }
                if rate.prior.filingUrl != rate.current.filingUrl,
                   let url = listing.originalURL(rate.prior.filingUrl, accession: rate.prior.accession) {
                    comparisonSource("Prior period filing", url: url)
                        .accessibilityIdentifier("sec.peer.yoy.source.\(listing.symbol).prior")
                }
            } else {
                Text("No comparable prior-year period for this selection.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder private func pair(_ row: SECPeerComparison.Row, _ a: SECListingDetailReceipt.Metric, _ b: SECListingDetailReceipt.Metric,
                                   peer: SECListing, period: ReportedScreenPeriod, histories: PairHistory) -> some View {
        let sides = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(alignment: .leading, spacing: 10) {
            sides {
                side(first, row.first, a, period: period, history: histories.first)
                    .frame(maxWidth: .infinity, alignment: .leading)
                side(peer, row.second, b, period: period, history: histories.peer)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if case .comparable(let difference, let higher) = row.status {
                let magnitude = abs(difference)
                let amount = a.unit == "%" ? magnitude.formatted(.number.precision(.fractionLength(1...2)).locale(locale)) + " pp"
                    : amountText(magnitude, a)
                Text(higher.map { "\($0.symbol) higher by \(amount)" } ?? "Equal").font(.kea(.footnote, weight: .semibold))
            } else if let reason = SECPeerComparison.explanation(row, first: a, second: b, firstListing: first, secondListing: peer, period: period) {
                Text(reason).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("sec.peer.reportedPair")
    }

    @ViewBuilder private func side(_ listing: SECListing, _ point: OwnerFinancialHistory.Point?, _ metric: SECListingDetailReceipt.Metric,
                                   period: ReportedScreenPeriod, history: Series) -> some View {
        if let point {
            VStack(alignment: .leading, spacing: 3) {
                Text(listing.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                Text(value(point, metric)).font(.display(.title3)).monospacedDigit()
                    .accessibilityIdentifier("sec.peer.amount." + listing.symbol)
                if metric.isNetRevenue && metric.unit != "%" { Text(metric.displayLabel).font(.kea(.caption)).foregroundStyle(Palette.muted) }
                let date = SECPeerComparison.isBalanceMetric(metric.id)
                    ? "As of \(ResearchDate.display(point.periodEnd))"
                    : "\(ResearchDate.display(point.periodStart)) – \(ResearchDate.display(point.periodEnd))"
                Text("\(date) · \(metric.accountingBasis)")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("sec.peer.fiscalInterval." + listing.symbol)
                if connectsToDirectory, history.usesIncluded(metric.id, ending: point.periodEnd) {
                    Text("Included SEC archive").font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("sec.peer.archive.\(listing.symbol)")
                }
                if let url = listing.originalURL(point.filingUrl, accession: point.accession) {
                    comparisonSource("\(point.form) · Filed \(ResearchDate.display(point.filedAt))", url: url)
                        .accessibilityIdentifier("sec.peer.source." + listing.symbol)
                }
            }
            .accessibilityElement(children: .contain)
        } else {
            let cadence = period == .annual ? "year" : "quarter"
            let missing = SECPeerComparison.isBalanceMetric(metric.id) ? "No balance-sheet figure near this date" : "No fiscal \(cadence) near this one"
            Text("\(listing.symbol) · \(missing)").font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    private func comparisonSource(_ title: String, url: URL) -> some View {
        CompactSECFilingLink(title: title, url: url, open: { source = .init(url: $0) })
    }

    // MARK: Reads (authenticated listing search and detail; nothing else)

    private func runSearch(_ request: SearchRequest) async {
        search = (request, .searching)
        do {
            try await Task.sleep(for: .milliseconds(350))
            let result = try await owner.searchSECListings(request.query)
            try Task.checkCancellation()
            guard searchRequest == request else { return }
            let phase = result.map { $0.status == .available ? Search.found($0.listings) : .unavailable } ?? .unsupported
            search = (request, phase)
        } catch is CancellationError { return }
        catch { if !Task.isCancelled, searchRequest == request { search = (request, .unavailable) } }
    }

    private func readPeer(_ request: PeerRequest) async {
        peerRead = (request, .checking)
        do {
            let result = try await owner.readSECListing(request.listing)
            try Task.checkCancellation()
            guard peerRequest == request else { return }
            let (figures, releases) = await Task.detached(priority: .userInitiated) {
                let now = Date.now
                return (Self.verifiedSeries(result, now: now), result?.validatedEarningsReleases(now: now) ?? [])
            }.value
            try Task.checkCancellation()
            guard peerRequest == request else { return }
            let retained = checkedPeer.flatMap { value in
                value.session == request.session && value.listingID == request.listing.id ? value : nil
            }
            checkedPeer = .init(session: request.session, listingID: request.listing.id,
                                series: (retained?.series ?? [:]).merging(figures) { _, updated in updated },
                                releases: releases.isEmpty ? retained?.releases ?? [] : releases)
            peerRead = (request, figures.isEmpty ? .unavailable : .checked)
        } catch is CancellationError { return }
        catch { if !Task.isCancelled, peerRequest == request { peerRead = (request, .failed) } }
    }
}

// MARK: - SEC listing reader (connected)

/// The latest reported changes for a listing, quarterly or annual.
private struct SECReportedChangesSection: View {
    let receipt: SECListingDetailReceipt
    @State private var preferred = SECListingDetailReceipt.ReportedChanges.Period.quarterly

    var body: some View {
        let now = Date()
        let annual = receipt.reportedChange(for: .annual, now: now)
        let quarterly = receipt.reportedChange(for: .quarterly, now: now)
        let comparison = (preferred == .quarterly ? quarterly ?? annual : annual ?? quarterly)
        if let comparison {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "What changed", detail: "Current and prior-year figures from the same SEC filing.")
                if annual != nil && quarterly != nil {
                    Picker("Reporting period", selection: $preferred) {
                        ForEach(SECListingDetailReceipt.ReportedChanges.Period.allCases) { period in
                            Text(period.title).tag(period)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("sec.listing.changes.period")
                }
                SECReportedChangeFigures(listing: receipt.listing, comparison: comparison)
                if let filing = receipt.filings.first(where: {
                    $0.accession == comparison.accession && $0.form == comparison.form && $0.filedAt == comparison.filedAt
                }) {
                    NavigationLink {
                        SECListingStatementView(listing: receipt.listing, filing: filing)
                    } label: {
                        Label("Open report details", systemImage: "doc.text").font(.kea(.footnote, weight: .semibold))
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("sec.listing.report.\(filing.accession)")
                }
            }
        }
    }
}

/// The figures of one reported-change comparison, with its source filing.
private struct SECReportedChangeFigures: View {
    let listing: SECListing
    let comparison: SECListingDetailReceipt.ReportedChanges.Report
    var showsSource = true
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(interval(comparison.periodStart, comparison.periodEnd)) vs \(interval(comparison.previousStart, comparison.previousEnd))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(comparison.metrics) { metric in
                if let amounts = metric.amounts { metricRow(metric, current: amounts.current, prior: amounts.prior) }
            }
            if showsSource, let source = listing.originalURL(comparison.filingUrl, accession: comparison.accession) {
                CompactSECFilingLink(title: "Original \(comparison.form) · Filed \(ResearchDate.display(comparison.filedAt))", url: source)
            }
        }
    }

    private func interval(_ start: String, _ end: String) -> String {
        "\(ResearchDate.display(start)) – \(ResearchDate.display(end))"
    }

    private func metricRow(_ metric: SECListingDetailReceipt.ReportedChanges.Report.Metric, current: Decimal, prior: Decimal) -> some View {
        let comparison = Self.movement(current: current, prior: prior, unit: metric.unit, locale: locale)
            .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
        return VStack(alignment: .leading, spacing: 4) {
            Text(metric.displayLabel).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(amount(current, unit: metric.unit)).font(.kea(.headline)).monospacedDigit()
                    Spacer(minLength: 8)
                    comparison
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(amount(current, unit: metric.unit)).font(.kea(.headline)).monospacedDigit()
                    comparison
                }
            }
            Text("Prior year \(amount(prior, unit: metric.unit)) · \(metric.accountingBasis)")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }.accessibilityElement(children: .combine)
    }

    private func amount(_ value: Decimal, unit: String) -> String {
        SECListingSeries.amountText(value, unit: unit, locale: locale)
    }

    static func movement(current: Decimal, prior: Decimal, unit: String, locale: Locale) -> Text {
        let difference = current - prior
        guard difference != 0 else { return Text("No change").foregroundStyle(Palette.muted) }
        let currency = String(unit.prefix(3))
        guard let move = DigestReportedFigures.signedAmount(difference, currency: currency,
                                                            perShare: unit.hasSuffix("/shares"), locale: locale) else {
            return Text("Change unavailable").foregroundStyle(Palette.muted)
        }
        let rate = ChangeMagnitude.relativePercent(change: difference, baseline: prior)
        return ChangeTint.amountAndRate(move.text, change: difference, relativePercent: rate, locale: locale)
    }
}

/// One filing's statement for a listing.
struct SECListingStatementView: View {
    let listing: SECListing
    let filing: SECListingDetailReceipt.Filing
    var includedComparison: SECListingDetailReceipt.ReportedChanges.Report? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 44
    @State private var result: (key: String, receipt: SECListingStatementReceipt?)?
    @State private var failure: String?
    @State private var attempt = 0

    private var readKey: String { "\(owner.sessionID)|\(listing.id)|\(filing.accession)|\(filing.form)|\(filing.filedAt)|\(filing.documentUrl)" }

    private func archivedComparison(now: Date) -> SECListingDetailReceipt.ReportedChanges.Report? {
        includedComparison ?? IncludedListedFinancialHistory.exactComparison(for: listing, filing: filing, now: now)
    }

    var body: some View {
        let active = owner.isConnected && result?.key == readKey ? result?.receipt : nil
        let watched = owner.currentListingWatch?.entry(for: listing)
        let now = Date.now
        let monitored = watched?.verifiedStatementPreview(for: filing, now: now)
        let comparison = active?.comparison ?? monitored ?? archivedComparison(now: now)
        let readNotes = active?.verifiedManagementNotes(now: now) ?? []
        let notes = readNotes.isEmpty ? watched?.verifiedManagementNotes(for: filing, now: now) ?? [] : readNotes
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "\(listing.symbol) · \(filing.form)", detail: "Filed \(ResearchDate.display(filing.filedAt))")
                if let comparison {
                    headline(comparison)
                }
                if let original = listing.originalURL(filing.documentUrl, accession: filing.accession) {
                    CompactSECFilingLink(title: "Open filed statement", url: original)
                }
                if !notes.isEmpty {
                    Hairline()
                    SectionHeader(title: "Management’s explanation", detail: "Excerpts from this filing’s discussion and analysis.")
                    ForEach(notes) { note in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.heading).font(.kea(.subheadline, weight: .semibold))
                            Text(note.quote).font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let comparison {
                    SectionHeader(title: "Reported figures", detail: active?.comparison == nil && monitored == nil ? "From Kea’s included SEC archive" : nil)
                    SECReportedChangeFigures(listing: listing, comparison: comparison, showsSource: false)
                }
                if owner.isConnected, failure == readKey {
                    Text(comparison == nil ? "The financial comparison couldn’t be read." : "Kea couldn’t check for more detail.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                } else if !owner.isConnected && comparison == nil {
                    Text("Connect to load the reported comparison.").foregroundStyle(Palette.muted)
                } else if comparison == nil && result?.key == readKey {
                    Text(active?.status == .noComparablePeriod ? "The available SEC data has no comparable prior-year figures for this filing."
                         : "A reported comparison is unavailable for this filing.").foregroundStyle(Palette.muted)
                } else if owner.isConnected && result?.key != readKey {
                    ProgressView(comparison == nil ? "Reading this filing’s figures" : "Checking for management commentary")
                        .font(.kea(.footnote))
                }
                if let checked = active?.financialsRetrievedAt {
                    Text("Financials checked " + ResearchDate.displayWithTimeZone(checked)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("What changed").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(readKey)|\(owner.isConnected)|\(attempt)") {
            let key = readKey
            if result?.key != key { result = nil }
            failure = nil
            guard owner.isConnected else { return }
            do {
                let receipt = try await owner.readListingStatement(listing, filing: filing)
                try Task.checkCancellation()
                guard readKey == key, owner.isConnected else { return }
                if receipt?.status == .unavailable || (receipt == nil && result?.receipt != nil) {
                    if let receipt, result?.receipt?.comparison == nil,
                       !receipt.verifiedManagementNotes(now: Date.now).isEmpty {
                        result = (key, receipt)
                    }
                    failure = key
                    return
                }
                result = (key, receipt)
            } catch is CancellationError { return }
            catch { if !Task.isCancelled && readKey == key && owner.isConnected { failure = key } }
        }
    }

    @ViewBuilder private func headline(_ comparison: SECListingDetailReceipt.ReportedChanges.Report) -> some View {
        if let revenue = comparison.metrics.first(where: { $0.id == "revenue" }), let values = revenue.amounts {
            VStack(alignment: .leading, spacing: 6) {
                Text(revenue.displayLabel).font(.kea(.subheadline, weight: .semibold))
                FinancialNumberText(text: DigestReportedFigures.amount(values.current, currency: revenue.unit, locale: locale),
                                    value: values.current, contextID: comparison.accession)
                    .font(.display(size: figureSize, weight: .light)).lineLimit(1).minimumScaleFactor(0.65)
                (SECReportedChangeFigures.movement(current: values.current, prior: values.prior, unit: revenue.unit, locale: locale)
                 + Text(" year over year").foregroundStyle(Palette.muted))
                    .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
                    .accessibilityIdentifier("sec.listing.statement.revenueChange")
                Text("Period ended \(ResearchDate.display(comparison.periodEnd)) · \(revenue.accountingBasis)")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if let margin = comparison.operatingMargins {
                    let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(2)).locale(locale)
                    let points = margin.percentagePointChange.formatted(.number.locale(locale).precision(.fractionLength(2))
                        .sign(strategy: .always(includingZero: false)))
                    (Text("Operating margin \(margin.current.formatted(style)) vs \(margin.previous.formatted(style)) · ")
                     + Text("\(points) pp").foregroundStyle(ChangeTint.forPercent(margin.percentagePointChange)))
                        .font(.kea(.footnote, weight: .medium)).monospacedDigit()
                        .accessibilityIdentifier("sec.listing.statement.margin")
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
        }
    }
}

/// The live listing page: reads the listing detail from the private server for this session.
private struct SECListingReader: View {
    let listing: SECListing
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @State private var state: StateOfRead = .loading
    @State private var comparisonReceiptRevision: UUID?
    @State private var pass = 0
    @StateObject private var activity = CompanyOverviewActivity()
    /// Bundled figures for the preview shown until the connected read finishes; prepared once off the main thread.
    @State private var included: IncludedListingSnapshot?

    private enum StateOfRead { case loading, missing, failed, loaded(SECListingDetailReceipt) }

    private enum Anchor: Hashable { case financials, compare, analysts, filings }

    /// Manual portfolios are gone (Dec 3): Kea is a linked portfolio or the analyst alone.
    private var canAddToPortfolio: Bool { false }

    private var legacyCanAddToPortfolio: Bool {
        switch state {
        case .loaded: true
        case .missing: false
        case .loading, .failed: IncludedListedFinancialHistory.contains(listing)
        }
    }

    private func retainedEarnings(now: Date) -> [OwnerFilingWatch.Item] {
        guard case .loaded(let receipt) = state else { return [] }
        return receipt.validatedEarningsReleases(now: now)
    }

    /// Third-party projections on their own screen, read only when opened, so SEC figures and filings
    /// here never wait for them and the two are never mixed.
    @ViewBuilder private var analystEntry: some View {
        if owner.isConnected {
            NavigationLink {
                SECListingAnalystView(listing: listing).id(owner.sessionID)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Analyst estimates and firm ratings").font(.kea(.headline)).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    Text("Third-party annual projections and dated rating actions, kept apart from the SEC figures on this page.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens analyst estimates and rating actions from a named provider")
            Hairline()
        }
    }

    /// As-filed Form 4 purchases and sales for this exact listing, read only when opened.
    @ViewBuilder private var insiderEntry: some View {
        if owner.isConnected {
            NavigationLink {
                SECInsiderTransactionsView(listing: listing).id(owner.sessionID)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Insider transactions").font(.kea(.headline)).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    Text("Purchases and sales reported on SEC Form 4 by officers, directors and large holders.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sec.listing.insider")
            Hairline()
        }
    }

    /// This session's price read for exactly this listing. The id changes with the session, so a price
    /// from an earlier session is never drawn; nil while disconnected or without the route.
    private var marketSource: CompanyMarketSource? {
        guard owner.isConnected, owner.canReadListingMarket else { return nil }
        let session = owner.sessionID
        let listing = listing
        return CompanyMarketSource(id: "\(session.uuidString)|listing|\(listing.id)") { [weak owner] symbol, range in
            guard let owner, symbol == listing.symbol else { throw CancellationError() }
            return try await owner.readListingMarket(listing, range: range, session: session)
        }
    }

    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(listing.name).font(.display(.title2)).fixedSize(horizontal: false, vertical: true)
                Text("\(listing.symbol) · \(listing.exchange) · CIK \(listing.cik)")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                // Price first, as on directory company pages, through this listing's own exact-identity route.
                CompanyMarketSection(listing: listing, source: marketSource)
                AnalystCompanyEntry(ticker: listing.symbol, name: listing.name, cik: listing.cik, originTab: router.tab)
                AnalystNewsSection(ticker: listing.symbol, cik: listing.cik)
                listedEarningsSummary
                if case .loaded = state { sectionLinks(reader) }
                CorporateTransactionEntry(issuers: [listing.cik], recentOnly: false)
                CompanyPositionsEntry(context: .init(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik), listing: listing))
                    .id(listing.id)
                SECListingFollowControl(listing: listing)
                ListingPriceAlertsLink(listing: listing)
                ListedEarningsDocumentsLink(listing: listing, retainedReleases: retainedEarnings(now: .now))
                CompanyIssuerHeadlinesSection(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik))
                if canAddToPortfolio {
                    NavigationLink {
                        PortfolioPositionsView(addingListing: listing, embedded: true)
                    } label: {
                        Label("Add to portfolio", systemImage: "plus")
                            .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 40)
                    }
                    .accessibilityIdentifier("sec.listing.addPosition")
                }
                switch state {
                case .loading:
                    ProgressView("Checking for newer SEC records")
                    includedPreview
                case .missing:
                    Text("The connected service couldn’t confirm this listing.")
                    includedPreview
                case .failed:
                    Text("The SEC records couldn’t be read.")
                    Button("Retry") { pass += 1 }
                    includedPreview
                    // Independent of the SEC read, so a failed read doesn't hide it.
                    analystEntry
                    insiderEntry
                case .loaded(let receipt):
                    SECReportedChangesSection(receipt: receipt)
                    SECListingAboutContent(listing: listing, receipt: receipt)
                    SECListingOverviewActivityView(activity: activity, listing: listing, receipt: receipt,
                                                   openFilings: { withAnimation { reader.scrollTo(Anchor.filings, anchor: .top) } },
                                                   openCompany: { router.push(.company($0)) })
                        .task(id: CompanyOverviewActivity.key(owner: owner, listing: listing)) {
                            await activity.load(listing: listing, owner: owner)
                        }
                    Hairline()
                    VStack(alignment: .leading, spacing: 18) { figures(receipt) }.id(Anchor.financials)
                    SECPeerComparisonSection(first: listing, firstReceipt: receipt, firstReceiptRevision: comparisonReceiptRevision)
                        .id(Anchor.compare)
                    Hairline()
                    analystEntry.id(Anchor.analysts)
                    insiderEntry
                    VStack(alignment: .leading, spacing: 18) { filings(receipt) }.id(Anchor.filings)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        }
        .scrollDismissesKeyboard(.interactively)
        .overviewBackground().navigationTitle(listing.symbol).navigationBarTitleDisplayMode(.inline)
        .task(id: pass) {
            state = .loading
            do {
                let result = try await owner.readSECListing(listing)
                try Task.checkCancellation()
                comparisonReceiptRevision = result.map { _ in UUID() }
                state = result.map(StateOfRead.loaded) ?? .missing
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { state = .failed } }
        }
        .task(id: listing) {
            guard included?.listing != listing, IncludedListedFinancialHistory.contains(listing) else { return }
            let requested = listing
            let result = await Task.detached(priority: .userInitiated) { IncludedListingSnapshot.prepare(requested, now: .now) }.value
            guard !Task.isCancelled else { return }
            included = result
        }
    }

    private func sectionLinks(_ reader: ScrollViewProxy) -> some View {
        FlowLayout(spacing: 12) {
            sectionLink("Financials", .financials, reader: reader)
            sectionLink("Compare", .compare, reader: reader)
            if owner.isConnected { sectionLink("Analysts", .analysts, reader: reader) }
            sectionLink("Filings", .filings, reader: reader)
                .accessibilityIdentifier("sec.listing.section.filings")
        }
    }

    private func sectionLink(_ title: String, _ anchor: Anchor, reader: ScrollViewProxy) -> some View {
        Button {
            withAnimation { reader.scrollTo(anchor, anchor: .top) }
        } label: {
            Text(title).font(.kea(.subheadline, weight: .semibold))
                .padding(.horizontal, 10).frame(minHeight: 34)
                .background(Palette.raised, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var includedPreview: some View {
        if let included, included.listing == listing, let receipt = included.history {
            if let latest = included.connectedPreview,
               let figures = latest.filedFigures, let end = latest.periodEnd, let url = latest.source {
                VStack(alignment: .leading, spacing: 5) {
                    SectionHeader(title: "Included SEC figures", detail: "Period ended \(ResearchDate.display(end))")
                    figures.summaryParts(locale: locale).styledSummary(separatedBy: " · ")
                        .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    CompactSECFilingLink(title: "Original SEC report", url: url)
                }
                .accessibilityIdentifier("sec.listing.includedPreview")
            }
            SECListingAboutContent(listing: listing, receipt: receipt, included: true)
        }
        IncludedListingHistoryLink(listing: listing)
        IncludedListingSourcesLink(listing: listing)
    }

    @ViewBuilder private var listedEarningsSummary: some View {
        let now = Date()
        let watched = owner.currentListingWatch?.entry(for: listing)?.verifiedEarningsRelease(now: now)
        if let report = IncludedListedEarnings.newest(for: listing, after: nil, checked: watched,
                                                     retained: retainedEarnings(now: now), now: now)?.item,
           let figures = EarningsCalendarResult.from(report, now: now) {
            VStack(alignment: .leading, spacing: 5) {
                SectionHeader(title: "Reported earnings", detail: "Filed \(ResearchDate.display(report.publishedAt))")
                figures.summaryParts(locale: locale, dilutedEPSLabel: "GAAP diluted EPS").styledSummary()
                    .font(.kea(.footnote, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sec.listing.reportedEarnings.figures")
                CompactSECFilingLink(title: "Original SEC earnings exhibit", url: figures.exhibit)
                    .accessibilityIdentifier("sec.listing.reportedEarnings.exhibit")
            }
        }
    }

    @ViewBuilder private func figures(_ receipt: SECListingDetailReceipt) -> some View {
        if receipt.financialsRetrievedAt != nil {
            SECListingFinancials(listing: listing, receipt: receipt)
            CompanyTrailingFinancialsLink(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                                          listing: listing)
            SECListingStatements(listing: listing, receipt: receipt)
            SECListingDCFLink(listing: listing, receipt: receipt)
        } else {
            SectionHeader(title: "Financials", detail: "From SEC Company Facts.")
            Text("SEC financials are unavailable.")
            IncludedListingHistoryLink(listing: listing)
            Button("Retry financials") { pass += 1 }
        }
        Hairline()
    }

    @ViewBuilder private func filings(_ receipt: SECListingDetailReceipt) -> some View {
        SECListingFilingList(listing: listing, receipt: receipt)
        if receipt.filingsRetrievedAt == nil {
            IncludedListingSourcesLink(listing: listing)
            Button("Retry filings") { pass += 1 }
        }
    }
}

/// The About block for a listing, with links to the original sources.
private struct SECListingAboutContent: View {
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    var included = false
    @State private var selectedSource: OriginalSource?

    private struct OriginalSource: Identifiable { let url: URL; var id: URL { url } }

    /// The sourced business story and the SEC's separate record of industry, names and filings.
    var body: some View {
        let profile = receipt.validatedProfile(now: Date())
        let business = CompanyAboutProfile.lookup(listedSymbol: listing.symbol, cik: listing.cik, exchange: listing.exchange)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "About", detail: "From SEC EDGAR company records")
            if let business {
                CompanyAboutSection(company: ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                                    listedProfile: business, listedRevenue: IncludedListedRevenueMix.reports(for: listing), showsHeading: false)
                Hairline()
            }
            if let profile, let checked = receipt.filingsRetrievedAt {
                if included {
                    Text("Included SEC record · checked \(ResearchDate.display(String(checked.prefix(10))))")
                        .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                } else {
                    Text("Checked " + ResearchDate.displayWithTimeZone(checked)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                aboutBlock("Business and revenue model") {
                    if let report = profile.businessReport, let url = listing.originalURL(report.documentUrl, accession: report.accession) {
                        if let passages = receipt.validatedPassages(now: Date()) {
                            if business != nil {
                                DisclosureGroup("Excerpts from the filing") {
                                    quotes(passages, report: report)
                                }.tint(Palette.focus)
                            } else {
                                quotes(passages, report: report)
                            }
                        } else if business == nil {
                            Text(SECListingAbout.businessGuide(form: report.form))
                                .font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        Button { selectedSource = OriginalSource(url: url) } label: {
                            Label("Business and revenue model · \(report.form) filed \(ResearchDate.display(report.filedAt))",
                                  systemImage: "arrow.up.right")
                                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sec.listing.businessSource")
                    } else {
                        Text("No original 10-K, 20-F or 40-F was found in the checked SEC filings. Recent filings are listed below.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                aboutBlock("SEC industry classification") {
                    if let industry = profile.industry {
                        Text("\(industry.name) · SIC \(industry.code)").font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("The SEC record has no industry classification for this filer.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                }
                if !profile.formerNames.isEmpty {
                    DisclosureGroup("Former registered names (\(profile.formerNames.count))") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Names this issuer previously used with the SEC, with the dates EDGAR reports.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(profile.formerNames.enumerated()), id: \.offset) { _, former in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(former.name).font(.kea(.subheadline))
                                    Text(SECListingAbout.dates(from: former.from, to: former.to)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.kea(.subheadline, weight: .semibold))
                }
            } else {
                Text("SEC company profile unavailable. Explore Financials and Filings below.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .fullScreenCover(item: $selectedSource) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    @ViewBuilder private func quotes(_ passages: SECListingDetailReceipt.BusinessPassages, report: SECListingDetailReceipt.Filing) -> some View {
        quote(passages.passages.business, label: "From the business section", report: report)
        if let revenue = passages.passages.revenue {
            quote(revenue, label: "On how it earns revenue", report: report)
        }
    }

    /// A short excerpt quoted from the issuer's own annual report, attributed and marked when clipped.
    private func quote(_ passage: SECListingDetailReceipt.BusinessPassages.Passage, label: String,
                       report: SECListingDetailReceipt.Filing) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("“\(passage.text.trimmingCharacters(in: .whitespacesAndNewlines))\(passage.truncated ? " …" : "")”")
                .font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Text("\(label) · quoted from the \(report.form) filed \(ResearchDate.display(report.filedAt))\(passage.truncated ? " · excerpt clipped" : "")")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
        .accessibilityElement(children: .combine)
    }

    private func aboutBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
            content()
        }
    }

}

/// A listing's recent filings.
private struct SECListingFilingList: View {
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    var showsRetrievalTime = true
    var archivedComparisons: [String: SECListingDetailReceipt.ReportedChanges.Report] = [:]
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        SectionHeader(title: "Recent SEC filings", detail: "Up to 12 annual, interim and current reports, including amendments.")
        if let time = receipt.filingsRetrievedAt {
            if showsRetrievalTime {
                Text("Checked " + ResearchDate.displayWithTimeZone(time)).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if receipt.filings.isEmpty { Text("No filings of these forms were found in the checked submissions.") }
            ForEach(receipt.filings.sorted { ($0.filedAt, $0.accession) > ($1.filedAt, $1.accession) }) { filing in
                if let url = listing.originalURL(filing.documentUrl, accession: filing.accession) {
                    VStack(alignment: .leading, spacing: 2) {
                        CompactSECFilingLink(title: "\(filing.form) · Filed \(ResearchDate.display(filing.filedAt))", url: url)
                        Text(filing.accession).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        let archived = archivedComparisons[filing.accession]
                        if archived != nil || (owner.isConnected && SECListingStatementReceipt.comparisonPeriod(filing.form) != nil) {
                            NavigationLink {
                                SECListingStatementView(listing: listing, filing: filing, includedComparison: archived)
                            } label: {
                                Label("What changed", systemImage: "chart.line.uptrend.xyaxis")
                                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                            }
                            .accessibilityLabel("What changed in the \(filing.form) filed \(ResearchDate.display(filing.filedAt))")
                            .accessibilityIdentifier("sec.listing.archivedReport.\(filing.accession)")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Hairline()
                }
            }
        } else {
            Text("Recent SEC filings are unavailable.")
        }
    }
}

// MARK: - Company rows

/// One company in a list: name, ticker and, when the analyst has a call, its rating.
struct CompanyRow: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var analystDesk: AnalystDeskStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    let company: ResearchCompany
    /// Today's move since the previous close, when a same-day quote exists. Nil shows no market data.
    let move: WatchlistHeatmap.Tile?
    private var watchlist = CompanyFollowing()

    init(company: ResearchCompany, move: WatchlistHeatmap.Tile? = nil) {
        self.company = company
        self.move = move
    }

    var body: some View {
        let isFollowing = watchlist.isFollowing(company)
        // At accessibility sizes the follow control moves under the name, so the name has the
        // row's width and a single word such as "Microsoft" is not hyphenated. The text keeps
        // its size; ordinary sizes keep the side-by-side row.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            Button { router.push(.company(company.symbol)) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(company.displayName).font(.kea(.headline)).foregroundStyle(Palette.ink)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let call = analystDesk.desk?.company(company.symbol) {
                        Text(call.label)
                            .font(.kea(.caption, weight: .semibold))
                            .foregroundStyle(KeaSignal.rating(call.label))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(KeaSignal.rating(call.label).opacity(0.12), in: Capsule())
                            .accessibilityLabel("Kea rates it \(call.label)")
                    }
                    if let move {
                        KeaChangePill(change: move.changePercent, text: WatchlistHeatmap.percentText(move.changePercent, locale: locale))
                            .accessibilityIdentifier("companies.move.\(company.symbol)")
                    }
                    Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold))
                        .foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("\(company.name), ticker \(company.symbol)\(isFollowing ? ", following" : "")"
                                + (move.map { ", " + WatchlistHeatmap.spoken($0, locale: locale).components(separatedBy: ", ").dropFirst(2).joined(separator: ", ") } ?? ""))
            .accessibilityHint("Opens company research")

            FollowButton(isFollowing: isFollowing, name: company.name, compact: true) {
                (isFollowing ? KeaTap.unfollow : KeaTap.follow).log(["ticker": .string(company.symbol)])
                watchlist.toggle(company)
            }
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Company hub

/// Route target for a company symbol. Resolves the company and opens `CompanyHub`, keeping any
/// local section or financials selection.
struct CompanyView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.localCompanyNavigation) private var localNavigation
    @State private var localCompany: (symbol: String, section: HubTab, financials: FinancialHistorySelection?)?
    let symbol: String
    let originTab: AppTab
    var startingSection = HubTab.overview
    var startingFinancials = FinancialHistorySelection()

    var body: some View {
        let connected = PrivateWatchlistSelection.isActive(connected: owner.isConnected, mode: store.mode)
        let activeSymbol = localCompany?.symbol ?? symbol
        let company = connected ? owner.companies.first { $0.symbol == activeSymbol } : store.company(activeSymbol)
        Group {
        if let company {
            CompanyHub(company: company, originTab: originTab, startingSection: localCompany?.section ?? startingSection,
                       startingFinancials: localCompany?.financials ?? startingFinancials,
                       switchLocally: localNavigation == nil ? nil : { symbol, section, financials in
                           localCompany = (symbol, section, financials)
                       })
            .id(activeSymbol)
        } else {
            RouteUnavailableView(title: "\(activeSymbol) isn't supported yet", message: "This build covers a small set of companies. Pick one from Companies.")
        }
        }
        .trackScreen("company", ["ticker": .string(symbol)])
    }
}

/// The company hub's sections.
enum HubTab: String, Codable, Hashable { case overview, research, financials, sources }

/// The company page: header, analyst entry and the Overview / Research / Financials / Sources
/// sections.
struct CompanyHub: View {
    @EnvironmentObject private var analystDesk: AnalystDeskStore
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.localCompanyNavigation) private var localNavigation
    @Environment(\.dynamicTypeSize) private var typeSize
    let company: ResearchCompany
    let originTab: AppTab
    private let switchLocally: ((String, HubTab, FinancialHistorySelection?) -> Void)?

    @State private var tab: HubTab
    @State private var financialSelection: FinancialHistorySelection
    @StateObject private var activity = CompanyOverviewActivity()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.companyMarketSource) private var marketSource
    @State private var comparison = SampleCompanyProfile.Comparison.quarter
    @State private var metric: SampleCompanyProfile.Metric?
    @State private var evidence: (brief: ResearchBrief, id: String)?
    @State private var evidenceShown = false
    @State private var companyPickerShown = false
    @State private var nextCompany: ResearchCompany?
    @State private var portfolioShown = false
    @State private var portfolioCompany: String?
    /// Whether this company's market section is showing a price, so it can lead the Overview.
    @State private var marketPriced: (symbol: String, priced: Bool)?
    /// Bumped by the identity's "How it makes money" link; the scroll reader moves to About.
    @State private var aboutRequest = 0
    /// Off until the owner opens the private desk from Settings.
    @AppStorage("owner.showOnToday") private var showOwnerEntry = false

    init(company: ResearchCompany, originTab: AppTab, startingSection: HubTab, startingFinancials: FinancialHistorySelection,
         switchLocally: ((String, HubTab, FinancialHistorySelection?) -> Void)? = nil) {
        self.company = company
        self.originTab = originTab
        self.switchLocally = switchLocally
        _tab = State(initialValue: startingSection)
        _financialSelection = State(initialValue: startingFinancials)
        if startingSection == .financials {
            _comparison = State(initialValue: startingFinancials.period == .annual ? .year : .quarter)
        }
    }

    private var watchlist = CompanyFollowing()
    private var isDemo: Bool { store.mode == .demo }
    private var briefs: [ResearchBrief] { store.briefsFor(symbol: company.symbol).filter { $0.isDemo == isDemo } }
    private var sourceCount: Int { briefs.reduce(0) { $0 + $1.sources.count } }
    private enum ScrollTarget { case identity, about }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    identity.padding(.bottom, 12).id(ScrollTarget.identity)
                    Section {
                        VStack(alignment: .leading, spacing: 26) {
                            switch tab {
                            case .overview: overview
                            case .research: allResearch
                            case .financials: financials
                            case .sources: sources
                            }
                        }
                        .padding(.top, 18)
                    } header: {
                        TextTabs(options: [(.overview, "Overview"), (.research, "Research"), (.financials, "Financials"), (.sources, "Sources")], selection: $tab)
                            .background {
                                if tab == .overview {
                                    OverviewBarBackground().padding(.horizontal, -20)
                                } else {
                                    Palette.canvas.padding(.horizontal, -20)
                                }
                            }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .readableWidth()
            }
            .onChange(of: tab) { _, _ in
                proxy.scrollTo(ScrollTarget.identity, anchor: .top)
            }
            .onChange(of: aboutRequest) { _, _ in
                withMotion(reduceMotion: reduceMotion) { proxy.scrollTo(ScrollTarget.about, anchor: UnitPoint(x: 0, y: 0.12)) }
            }
        }
        .overviewBackground(tab == .overview)
        .navigationTitle(company.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { companySwitcher } }
        .sheet(isPresented: $companyPickerShown, onDismiss: finishCompanySwitch) {
            companyPicker
        }
        .sheet(isPresented: $portfolioShown, onDismiss: openPortfolioCompany) {
            PortfolioPositionsView(addingCompany: company) { symbol in
                portfolioCompany = symbol
                portfolioShown = false
            }
        }
        .sheet(item: Binding(get: { metric.map { MetricBox(metric: $0) } }, set: { metric = $0?.metric })) { box in
            MetricSheet(metric: box.metric, comparison: comparison)
        }
        .sheet(isPresented: $evidenceShown) {
            if let evidence {
                EvidenceSheet(brief: evidence.brief, startID: evidence.id, linksEnabled: !evidence.brief.isDemo) { store.markEvidenceViewed($0, in: evidence.brief.id) }
            }
        }
    }

    // MARK: Identity

    /// Short recognizable name with Follow beside it when it fits. The ticker is the navigation
    /// title; the full legal name is spoken here and written in About.
    private var identity: some View {
        let name = Text(company.displayName).font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(company.name), ticker \(company.symbol)")
            .accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 10) {
            if typeSize.isAccessibilitySize {
                name
                VStack(alignment: .leading, spacing: 8) { followControl }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        name
                        Spacer(minLength: 8)
                        companyFollowButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        name
                        companyFollowButton
                    }
                }
                if isDemo {
                    SampleModeLabel(title: "Sample · fictional", detail: "The business profile, figures and readings here describe an imaginary company placed under \(company.symbol) to show what full coverage will look like. Nothing here is about \(company.name).")
                }
            }
            // What this company is, before any number: the profile's one sentence, with its business model a tap away.
            if tab == .overview, !isDemo, let profile = CompanyAboutProfile.lookup(company) {
                VStack(alignment: .leading, spacing: 2) {
                    // Kea's own current description, with this quarter's figures, when it has analyzed the company.
                    Text(analystDesk.desk?.company(company.symbol)?.business ?? profile.whatItDoes)
                        .font(.kea(.subheadline)).foregroundStyle(Palette.ink.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        withMotion(reduceMotion: reduceMotion) { aboutRequest &+= 1 }
                    } label: {
                        Label("Revenue model", systemImage: "arrow.down")
                            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
                            .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("company.overview.about")
                }
            }
        }
        .padding(.top, 4)
    }

    private var companyOptions: (followed: [ResearchCompany], others: [ResearchCompany]) {
        let alternatives = watchlist.directory.filter { $0.symbol != company.symbol }
        let selected = watchlist.followedSymbols
        let followed = alternatives.filter { selected.contains($0.symbol) }
        let remaining = alternatives.filter { !selected.contains($0.symbol) }
        let watchOrder = owner.isConnected ? owner.priorityCompanies.map(\.symbol) : []
        let watched = watchOrder.compactMap { symbol in remaining.first { $0.symbol == symbol } }
        return (followed, watched + remaining.filter { !watchOrder.contains($0.symbol) })
    }

    @ViewBuilder private var companySwitcher: some View {
        let companies = companyOptions
        let empty = companies.followed.isEmpty && companies.others.isEmpty
        Group {
            if typeSize.isAccessibilitySize {
                Button { companyPickerShown = true } label: { switchCompanyIcon }
            } else {
                Menu {
                    if !companies.followed.isEmpty {
                        Section("Following") { switcherOptions(companies.followed) }
                    }
                    if !companies.others.isEmpty {
                        Section("Other companies") { switcherOptions(companies.others) }
                    }
                } label: { switchCompanyIcon }
            }
        }
        .accessibilityLabel("Switch company")
        .accessibilityHint("Current company: \(company.name)")
        .disabled(empty)
    }

    private var switchCompanyIcon: some View {
        Image(systemName: "arrow.left.arrow.right")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func switcherOptions(_ companies: [ResearchCompany]) -> some View {
        ForEach(companies) { option in
            Button("\(option.symbol) · \(option.displayName)") { switchCompany(to: option) }
        }
    }

    private var companyPicker: some View {
        let companies = companyOptions
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !companies.followed.isEmpty {
                        pickerGroup(companies.followed, title: "Following")
                    }
                    if !companies.others.isEmpty {
                        pickerGroup(companies.others, title: companies.followed.isEmpty ? nil : "Other companies")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .readableWidth()
            }
            .canvasBackground()
            .navigationTitle("Switch company")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { companyPickerShown = false }
                }
            }
        }
    }

    private func pickerGroup(_ choices: [ResearchCompany], title: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { SectionHeader(title: title) }
            ForEach(choices) { option in
                Button {
                    nextCompany = option
                    companyPickerShown = false
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(option.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(option.displayName).font(.kea(.headline)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("\(option.symbol) · \(option.displayName)")
                Hairline()
            }
        }
    }

    private func finishCompanySwitch() {
        guard let nextCompany else { return }
        self.nextCompany = nil
        switchCompany(to: nextCompany)
    }

    private func switchCompany(to option: ResearchCompany) {
        let financials = isDemo ? nil : financialSelection
        if let switchLocally {
            switchLocally(option.symbol, tab, financials)
        } else {
            router.switchCompany(to: option.symbol, in: originTab, keeping: tab, financials: financials)
        }
    }

    private func pushCompanyRoute(_ route: Route) {
        if let localNavigation { localNavigation.wrappedValue.append(route) }
        else { router.push(route, in: originTab) }
    }

    private var companyFollowButton: some View {
        FollowButton(isFollowing: watchlist.isFollowing(company), name: company.name) { watchlist.toggle(company) }
    }

    @ViewBuilder private var followControl: some View {
        companyFollowButton
        if isDemo {
            SampleModeLabel(title: "Sample · fictional", detail: "The business profile, figures and readings here describe an imaginary company placed under \(company.symbol) to show what full coverage will look like. Nothing here is about \(company.name).")
        }
    }

    // MARK: Overview

    @ViewBuilder private var allResearch: some View {
        if !isDemo {
            OwnerCompanyEntry(company: company, showEarlierBriefs: true) {
                withMotion(reduceMotion: reduceMotion) { tab = .sources }
            }
        }
        EarningsCallEntry(company: company, isSample: isDemo) { event in
            pushCompanyRoute(.reportingEvent(symbol: event.symbol, eventID: event.id))
        }
        companyResearchLink("Earnings & estimates", detail: "Reported EPS and analyst coverage") {
            AnalystCoverageView(company: company)
        }
        if !isDemo && !company.cik.isEmpty {
            companyResearchLink("Insider transactions", detail: "SEC Form 4 purchases and sales") {
                CompanyInsiderTransactionsView(company: company)
            }
            .accessibilityIdentifier("company.insider")
        }
        if CompanyNoteIdentity(company) != nil {
            Button {
                pushCompanyRoute(.companyNotebook(symbol: company.symbol))
            } label: {
                companyResearchRow("Company notes", detail: "Keep your thesis, evidence and open questions")
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("company.notebook")
        }
        if store.mode != nil || !briefs.isEmpty { researchList(limit: nil) }
    }

    private func companyResearchLink<Destination: View>(_ title: String, detail: String,
                                                         @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            companyResearchRow(title, detail: detail)
        }
        .buttonStyle(RowPressStyle())
    }

    private func companyResearchRow(_ title: String, detail: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var overview: some View {
        // One lead. A live price chart leads when there is one, with the verified report as a compact
        // card beneath it; without a price the verified report leads on the brand field.
        // The market section keeps one position, so a price that arrives never rebuilds it; only the report moves.
        let priceLeads = marketPriced?.symbol == company.symbol && marketPriced?.priced == true
        market
        if !isDemo {
            AnalystCompanyEntry(ticker: company.symbol, name: company.displayName, cik: company.cik, originTab: originTab)
            AnalystNewsSection(ticker: company.symbol, cik: company.cik)
        }
        latestReport(lead: false)
        if !isDemo {
            CorporateTransactionEntry(issuers: [company.cik], recentOnly: false)
            CompanyPositionsEntry(context: .init(company: company))
                .id("\(company.symbol)|\(company.cik)|\(portfolioShown)")
        }
        overviewActions
        if isDemo {
            business
            latestPreview
            readings
        } else {
            about.id(ScrollTarget.about)
            CompanyIssuerHeadlinesSection(company: company)
            // Latest filings, insider activity and same-industry companies; each appears only
            // when connected and verified, and links to the full section it previews.
            CompanyOverviewActivityView(activity: activity, company: company,
                                        openSources: { withMotion(reduceMotion: reduceMotion) { tab = .sources } },
                                        openCompany: { symbol in
                                            if symbol != company.symbol { pushCompanyRoute(.company(symbol)) }
                                        })
            // The previews load when this always-present section first appears, right below them.
            nextInKea
                .task(id: CompanyOverviewActivity.key(owner: owner, company: company)) {
                    await activity.load(company: company, owner: owner)
                }
            if store.mode != nil || !briefs.isEmpty { latestPreview }
            // With no research loaded there can be no interpretations; a third empty block only pushed
            // the coverage line and actions further down. The coverage line still states 0 loaded.
            if !briefs.isEmpty { readings }
        }
        coverageLine
    }

    @ViewBuilder private func latestReport(lead: Bool) -> some View {
        if !isDemo {
            CompanyLatestReportSection(company: company, lead: lead) { quarterly in
                financialSelection = FinancialHistorySelection(period: quarterly ? .quarterly : .annual, metric: .revenue)
                withMotion(reduceMotion: reduceMotion) { tab = .financials }
            }
            if company.symbol == "TSM", company.cik == "0001046179" {
                CompanyMonthlyReportSection()
            }
        }
    }

    private var market: some View {
        CompanyMarketSection(company: company, isSample: isDemo,
                             nextAction: isDemo || company.cik.isEmpty ? nil
                                : .init(title: "Reported financials", symbol: "chart.bar.xaxis") {
                                    withMotion(reduceMotion: reduceMotion) { tab = .financials }
                                },
                             onPriced: { priced in
                                 guard marketPriced?.symbol != company.symbol || marketPriced?.priced != priced else { return }
                                 withMotion(reduceMotion: reduceMotion) { marketPriced = (company.symbol, priced) }
                             })
    }

    /// Next steps as compact cards: the same destinations as before, one swipe instead of stacked buttons.
    private var overviewActions: some View {
        KeaGlanceRail {
            if !isDemo && !company.cik.isEmpty {
                KeaGlanceCard(title: "Financials", detail: "Reported statements by period", symbol: "chart.bar.xaxis") {
                    withMotion(reduceMotion: reduceMotion) { tab = .financials }
                }
                .accessibilityIdentifier("company.overview.financials")
            }
            KeaGlanceCard(title: "Price alerts", detail: "Targets for \(company.symbol)", symbol: "bell") {
                pushCompanyRoute(.priceAlerts(symbol: company.symbol))
            }
            .accessibilityIdentifier("company.priceAlerts")
            KeaGlanceCard(title: "Compare", detail: "Reported figures side by side", symbol: "square.split.2x1", action: presentComparison)
                .accessibilityIdentifier("company.overview.compare")
        }
    }

    private func openPortfolioCompany() {
        guard let symbol = portfolioCompany else { return }
        portfolioCompany = nil
        if symbol != company.symbol { pushCompanyRoute(.company(symbol)) }
    }

    private var nextInKea: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Kea research")
            // Connected, or holding a saved private version of this company, the exact latest
            // brief (or that saved version) is one tap away; otherwise only if the desk is enabled.
            if showOwnerEntry || owner.isConnected || !owner.savedSnapshots(symbol: company.symbol).isEmpty {
                OwnerCompanyEntry(company: company)
            }
            pathRow(symbol: "doc.text.magnifyingglass", title: "Research",
                    detail: briefs.isEmpty ? "Briefs and the private desk for \(company.symbol)"
                        : "\(briefs.count) loaded · briefs and the private desk") { tab = .research }
                .padding(.horizontal, 12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func pathRow(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button {
            withMotion(reduceMotion: reduceMotion) { action() }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint)
                    .padding(.top, 8).accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityHint("Shows \(title) for \(company.name)")
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            if CompanyAboutProfile.lookup(company) != nil {
                CompanyAboutSection(company: company, showsIntro: false)
                legalName
            } else {
                SectionHeader(title: "About")
                Text("Open the original filings to learn about \(company.name).")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                legalName
                if !researchEmptyOffersFilings { edgarButton }
                OwnerInvestorRelationsLink(company: company)
            }
            if let newsroom = IssuerDisclosureNews.newsroom(for: company) {
                SafariLinkButton(title: "Read \(company.displayName) announcements", url: newsroom)
                    .accessibilityIdentifier("company.issuerNewsroom")
            }
        }
    }

    /// The registered name, written out wherever the heading uses a shorter one.
    @ViewBuilder private var legalName: some View {
        if company.displayName != company.name {
            VStack(alignment: .leading, spacing: 3) {
                Text("Registered name").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                Text(company.name).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The fictional sample's business profile. Real companies use `about`.
    @ViewBuilder private var business: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "The business")
            if isDemo {
                let profile = SampleCompanyProfile.shared
                Text(profile.businessSummary).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    ForEach(profile.segments) { SegmentFigure(segment: $0) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Questions to answer").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 6)
                    ForEach(Array(profile.questions.enumerated()), id: \.offset) { i, q in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(i + 1)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted).frame(width: 14).accessibilityHidden(true)
                            Text(q).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        if i < profile.questions.count - 1 { Hairline(inset: 26) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var edgarButton: some View { edgarLink(prominent: false) }

    @ViewBuilder private func edgarLink(prominent: Bool) -> some View {
        if let url = company.edgarURL, !company.cik.isEmpty {
            SafariLinkButton(title: "Read original filings on SEC EDGAR", url: url, prominent: prominent)
        }
    }

    /// Connected mode with nothing loaded for this company: the research empty state itself
    /// offers the original filings, so a refresh is never the only way forward.
    private var researchEmptyOffersFilings: Bool {
        briefs.isEmpty && store.mode == .live && !store.isLoading && !company.cik.isEmpty && company.edgarURL != nil
    }

    @ViewBuilder private var latestPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Latest", trailing: briefs.count > 3 ? ("See all", { tab = .research }) : nil)
            researchList(limit: 3)
        }
    }

    @ViewBuilder private func researchList(limit: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if briefs.isEmpty {
                researchEmpty
            } else {
                if store.mode == .live, store.isFollowing(company.symbol), case .failed(let message) = store.phase {
                    researchRefreshFailure(message)
                }
                let shown = limit.map { Array(briefs.prefix($0)) } ?? briefs
                ForEach(shown) { brief in
                    VStack(spacing: 0) {
                        Button { pushCompanyRoute(store.currentBrief(brief.id) != nil ? .brief(brief.id) : .savedBrief(brief.id)) } label: {
                            CompactBriefRow(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id))
                        }
                        .buttonStyle(.plain)
                        if brief.id != shown.last?.id { Hairline() }
                    }
                }
                if limit == nil {
                    Text("Loaded and saved items for \(company.symbol). Not a complete history.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).padding(.top, 12)
                }
            }
        }
    }

    @ViewBuilder private var researchEmpty: some View {
        if store.mode == nil {
            SectionStatusView(status: .empty, title: "Public feed isn't connected", message: "Connect a feed in Settings or open the private desk.")
            Button("Public feed settings") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
        } else if !store.isFollowing(company.symbol) {
            if watchlist.usesPrivateDesk {
                SectionStatusView(status: .empty, title: "No public feed items for \(company.symbol)", message: "Open Sources for this company’s filings.")
            } else {
                SectionStatusView(status: .empty, title: "Nothing loaded for \(company.symbol)", message: "Follow \(company.name) above to bring its research into Today and here.")
            }
            if store.mode == .live { edgarButton }
        } else if store.isLoading {
            SkeletonCard()
        } else if case .failed(let message) = store.phase {
            researchRefreshFailure(message)
        } else if store.mode == .live {
            // A successful empty response can still carry source/storage errors;
            // describe only local coverage, without diagnosing the server.
            SectionStatusView(status: .empty, title: "No research loaded for \(company.symbol)",
                              message: "No items loaded for \(company.name). This says nothing about the company itself. You can open its SEC filings page or check again.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { edgarLink(prominent: true).fixedSize(); checkAgainButton }
                VStack(alignment: .leading, spacing: 10) { edgarLink(prominent: true); checkAgainButton }
            }
            if !store.warnings.isEmpty { SourceNotes(notes: store.warnings, showAll: true) }
            previousResponseNotes
        } else {
            SectionStatusView(status: .empty, title: "Nothing loaded for \(company.symbol)", message: "The last refresh returned no items for this company.")
            Button("Refresh research") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func researchRefreshFailure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionStatusView(status: .unavailable, title: "Couldn't refresh research", message: "\(message) This isn't the same as having nothing new.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { Button("Try again") { store.refresh() }.buttonStyle(SecondaryButtonStyle()); edgarButton }
                VStack(alignment: .leading, spacing: 10) { Button("Try again") { store.refresh() }.buttonStyle(SecondaryButtonStyle()); edgarButton }
            }
            previousResponseNotes
        }
    }

    @ViewBuilder private var previousResponseNotes: some View {
        if let notes = store.previousResponseNotes, notes.requestedSymbols.contains(company.symbol) {
            PreviousResponseNotes(notes: notes)
        }
    }

    private var checkAgainButton: some View {
        Button("Check again") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private var readings: some View {
        let bull = briefs.flatMap { b in b.bullCase.map { (b, $0) } }
        let bear = briefs.flatMap { b in b.bearCase.map { (b, $0) } }
        let analysis = briefs.flatMap { b in b.analysis.map { (b, $0) } }
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: analysis.isEmpty ? "Where readings disagree" : "Research interpretations",
                          detail: "Interpretations, not forecasts. Each links to its brief and evidence.")
            if !analysis.isEmpty {
                AggregatedReadings(title: "Our analysis · AI-assisted", symbol: "text.alignleft", tint: Palette.ink, items: analysis)
            }
            if bull.isEmpty && bear.isEmpty && analysis.isEmpty {
                SectionStatusView(status: .empty, title: "No interpretations yet",
                                  message: "No interpretation is shown for this company yet. An empty list doesn't mean there are no opportunities or risks.")
            } else if !bull.isEmpty || !bear.isEmpty {
                AggregatedReadings(title: "Constructive", symbol: "arrow.up.right", tint: Palette.ink, items: bull)
                AggregatedReadings(title: "Cautious", symbol: "arrow.down.right", tint: Palette.ink, items: bear)
            }
        }
    }

    private var coverageLine: some View {
        Button { tab = .sources } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(Palette.muted).accessibilityHidden(true)
                Text(coverageSummary).font(.kea(.footnote)).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows sources and coverage")
    }

    private var coverageSummary: String {
        isDemo ? "Coverage: \(briefs.count) sample items · overview and financials are fictional examples"
               : "Coverage: \(briefs.count) public briefs · reported figures in Financials"
    }

    // MARK: Financials

    private var comparisonPeriod: FinancialHistorySelection.Period {
        if isDemo { return comparison == .year ? .annual : .quarterly }
        return financialSelection.period
    }

    private func presentComparison() {
        router.presentComparison(ticker: company.symbol, period: comparisonPeriod) { ticker, period in
            let selection = FinancialHistorySelection(period: period, metric: .revenue)
            if ticker == company.symbol {
                financialSelection = selection
                comparison = period == .annual ? .year : .quarter
            } else {
                pushCompanyRoute(.companyFinancials(symbol: ticker, selection: selection))
            }
        }
    }

    @ViewBuilder private var financials: some View {
        if financialSelection.statement == nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { financialTools }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { financialTools }
            }
        }
        if isDemo {
            let metrics = SampleCompanyProfile.metrics(comparison, symbol: company.symbol)
            VStack(alignment: .leading, spacing: 16) {
                SampleBanner(text: "Invented figures in an imaginary currency, showing how period, unit, basis and calculation travel with each number. Not \(company.name)'s results.")
                TextTabs(options: [(SampleCompanyProfile.Comparison.quarter, "Quarter"), (.year, "Year")],
                         selection: $comparison.animation(Motion.animation(.easeInOut(duration: 0.2), reduceMotion: reduceMotion)))
                // Quarter/Year is a context replacement, not a price tick: figures and their period
                // labels cross-fade together (static under Reduce Motion) with no counting through values.
                VStack(alignment: .leading, spacing: 16) {
                    if let margin = metrics.first(where: { $0.id == "operating-margin" }) {
                        Button { metric = margin } label: { HeadlineFigure(metric: margin) }.buttonStyle(.plain)
                    }
                    VStack(spacing: 0) {
                        if let first = metrics.first { MetricTableHeader(current: first.currentPeriod, prior: first.priorPeriod) }
                        ForEach(metrics) { m in
                            Button { metric = m } label: { MetricRow(metric: m) }.buttonStyle(.plain)
                            if m.id != metrics.last?.id { Hairline() }
                        }
                    }
                    Text("\(comparison.rawValue). Quarters are never compared with full years.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                .id(comparison)
                .transition(.opacity)
            }
        } else if !company.cik.isEmpty {
            OwnerFinancialHistorySection(company: company, selection: $financialSelection).id(company.symbol)
        } else {
            SectionStatusView(status: .unavailable, title: "No SEC issuer found",
                              message: "There is no SEC financial history route for \(company.symbol).")
        }
    }

    private var financialTools: some View {
        Group {
            Button(action: presentComparison) {
                Text("Compare").font(.kea(.footnote, weight: .semibold))
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityLabel("Compare \(company.symbol) with peers")
            .accessibilityIdentifier("financials.compare")
            NavigationLink {
                CompanyScorecardView(company: company)
            } label: {
                Text("Fundamentals").font(.kea(.footnote, weight: .semibold))
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("financials.fundamentals")
            CompanyValuationEntry(company: company, isSample: isDemo)
        }
    }

    // MARK: Sources

    @ViewBuilder private var sources: some View {
        if !isDemo {
            // The filings Kea's monitor has checked for this issuer come first when there are
            // any; the filing index and investor site below are always there.
            CompanyRecentFilings(company: company) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Original sources")
                    if !company.cik.isEmpty {
                        companyResearchLink("Browse all filings", detail: "Annual, quarterly, material updates and prospectuses by date") {
                            CompanyFilingBrowserView(company: company)
                        }
                        .accessibilityIdentifier("company.filingBrowser")
                    }
                    edgarButton
                    OwnerInvestorRelationsLink(company: company)
                }
            }
        }
        if !briefs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Cited sources")
                VStack(spacing: 0) {
                    ForEach(briefs) { brief in
                        ForEach(brief.sources) { source in
                            Button {
                                evidence = (brief, source.id)
                                evidenceShown = true
                            } label: {
                                SourceRow(source: source, viewed: store.viewedEvidence(brief.id).contains(source.id), isDemo: brief.isDemo)
                                    .environment(\.evidenceLabels, brief.evidenceLabels)
                            }
                            .buttonStyle(.plain)
                            Hairline()
                        }
                    }
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Coverage")
            // The issuer identifier lets a reader match these sources to the company's SEC filings.
            if !company.cik.isEmpty { coverageRow("SEC issuer (CIK)", company.cik, mono: true) }
            if !briefs.isEmpty { coverageRow("Briefs with citations", "\(briefs.count) on this device") }
            coverageRow("Business overview", isDemo ? "Fictional example" : (CompanyAboutProfile.lookup(company) == nil ? "Original filings" : "Issuer report in About"))
            coverageRow("Financial figures", isDemo ? "Fictional example" : "SEC history in Financials")
            coverageRow("Prices", isDemo ? "Fictional chart" : marketSource == nil ? "No connected feed" : "See Overview for feed and time")
            coverageRow("Earnings documents", isDemo ? "Fictional call and Q&A" : "See Research for available releases")
        }
    }

    private func coverageRow(_ label: String, _ status: String, mono: Bool = false) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(label).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(status).font(mono ? .mono(.footnote) : .footnote).foregroundStyle(Palette.muted)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

/// Sources: up to three recent SEC filings the monitor has checked for this issuer, ahead of
/// the generic links it wraps. It only reads the retained filing-watch receipt through the
/// store's session-checked route: no new SEC check, no research and no model call. Nothing is
/// shown when disconnected, when the read fails, or when the issuer has no recent checked filing.
private struct CompanyRecentFilings<Fallback: View>: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let company: ResearchCompany
    @ViewBuilder let fallback: Fallback
    /// Bound to the session and company that read it; another session or company never shows it.
    @State private var result: (key: String, filings: OwnerFilingWatch.RecentFilings?, readAt: Date)?

    private var key: String? {
        guard owner.isConnected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        return "\(owner.sessionID)|\(company.symbol)|\(company.cik)"
    }

    private var shown: OwnerFilingWatch.RecentFilings? {
        guard let key, let result, result.key == key else { return nil }
        return result.filings
    }

    var body: some View {
        // The same gap the Sources sections use between themselves.
        VStack(alignment: .leading, spacing: 26) {
            if let shown { section(shown) }
            fallback
        }
        .task(id: key) { await read() }
    }

    private func section(_ filings: OwnerFilingWatch.RecentFilings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Recent SEC filings")
            ForEach(filings.items) { item in
                row(item)
                if item.id != filings.items.last?.id { Hairline() }
            }
            Text("Monitor last checked \(ownerClock(filings.checkedAt))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("company.recentFilings")
    }

    @ViewBuilder private func row(_ item: OwnerFilingWatch.Item) -> some View {
        if let url = URL(string: item.sourceUrl) {
            let kind = item.filingTitle
            let title = kind == item.form ? "Form \(item.form)" : "\(kind) · Form \(item.form)"
            let filed = "Filed \(ownerClock(item.publishedAt))"
            VStack(alignment: .leading, spacing: 0) {
                CompactSECFilingLink(title: title, url: url)
                    .accessibilityLabel("\(title), \(filed)")
                Text(filed).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
            }
            .accessibilityIdentifier("company.recentFiling.\(item.eventId)")
        }
    }

    /// One read of the retained receipt on opening. Refreshes leave the SEC index and issuer site in place.
    private func read() async {
        guard let key else { return }
        if let result, result.key == key, Date().timeIntervalSince(result.readAt) < 120 { return }
        let session = owner.sessionID
        let receipt = try? await owner.readFilingWatch()
        guard !Task.isCancelled, owner.isConnected, owner.sessionID == session, key == self.key else { return }
        let now = Date()
        result = (key, receipt?.recentFilings(for: company, companies: owner.companies, now: now), now)
    }
}

private struct MetricBox: Identifiable { var metric: SampleCompanyProfile.Metric; var id: String { metric.id } }

// MARK: - Figures and metric rows

/// Editorial share figure (board: large light numerals with a small label).
struct SegmentFigure: View {
    let segment: SampleCompanyProfile.Segment
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 44
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(ResearchNumber.format(segment.share, digits: 0))%")
                .font(.display(size: size, weight: .light)).monospacedDigit().foregroundStyle(Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.raised)
                    Rectangle().fill(Palette.ink).frame(width: geo.size.width * CGFloat(truncating: segment.share as NSNumber) / 100)
                }
            }
            .frame(height: 3)
            Text(segment.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(segment.description).font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(padding: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(segment.name), \(segment.description), \(ResearchNumber.format(segment.share, digits: 0)) percent of revenue, fictional")
    }
}

/// One headline number per view, large and light, with its period and change beside it.
struct HeadlineFigure: View {
    let metric: SampleCompanyProfile.Metric
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 64
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metric.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            layout {
                // Grows with Dynamic Type up to a cap and wraps rather than shrinking the figure.
                FinancialNumberText(text: metric.isPercent ? "\(ResearchNumber.format(metric.current))%" : ResearchNumber.format(metric.current, digits: 0),
                                    value: metric.current, contextID: "\(numberContext)|current")
                    .font(.display(size: min(size, 96), weight: .light)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 2) {
                    let change = metric.isPercent ? metric.pointChange : metric.change
                    FinancialNumberText(text: changeText, value: change, contextID: "\(numberContext)|change")
                        .font(.mono(.subheadline, weight: .semibold))
                        .foregroundStyle(change.map(ChangeTint.forPercent) ?? Palette.muted)
                    Text("vs \(metric.priorPeriod)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            Text("\(metric.currentPeriod) · \(metric.basis)").font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.name), fictional. Unit: \(metric.unit). \(metric.currentPeriod): \(ResearchNumber.format(metric.current))\(metric.isPercent ? " percent" : ""). \(changeAccessibilityText) versus \(metric.priorPeriod).")
        .accessibilityHint("Opens definition and calculation")
        .accessibilityAddTraits(.isButton)
    }

    private var changeText: String {
        if metric.isPercent { return "\(ResearchNumber.signed(metric.pointChange)) pts" }
        return metric.change.map { "\(ResearchNumber.signed($0))%" } ?? "n/a"
    }
    /// Fictional sample identity: metric, unit, basis and both periods.
    private var numberContext: String { "sample|\(metric.id)|\(metric.unit)|\(metric.basis)|\(metric.currentPeriod)|\(metric.priorPeriod)" }
    private var changeAccessibilityText: String {
        if metric.isPercent { return "Change: \(ResearchNumber.signed(metric.pointChange)) percentage points" }
        return metric.change.map { "Change: \(ResearchNumber.signed($0)) percent" } ?? "Percentage change not available"
    }
}

/// Column header for the metric table: periods are named once, not per cell.
struct MetricTableHeader: View {
    let current: String
    let prior: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if !typeSize.isAccessibilitySize {
            HStack(spacing: 12) {
                Text("Metric").frame(maxWidth: .infinity, alignment: .leading)
                Text(current).frame(width: MetricRow.column, alignment: .trailing)
                Text(prior).frame(width: MetricRow.column, alignment: .trailing)
                Text("Change").frame(width: MetricRow.column, alignment: .trailing)
                Color.clear.frame(width: 10)
            }
            .font(.kea(.caption)).foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Hairline() }
            .accessibilityHidden(true)
        }
    }
}

/// One sample metric with its change, in a fixed-width value column.
struct MetricRow: View {
    static let column: CGFloat = 72
    let metric: SampleCompanyProfile.Metric
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let change = metric.isPercent ? metric.pointChange : metric.change
        let changeTint = change.map(ChangeTint.forPercent) ?? Palette.muted
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("\(metric.currentPeriod): \(display(metric.current))").foregroundStyle(Palette.ink)
                    Text("\(metric.priorPeriod): \(display(metric.prior))").foregroundStyle(Palette.muted)
                    (Text("Change ").foregroundStyle(Palette.muted) + Text(changeText).foregroundStyle(changeTint))
                }
                .font(.mono(.subheadline))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(metric.name).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    cell(display(metric.current), Palette.ink, .semibold, value: metric.current, role: "current")
                    cell(display(metric.prior), Palette.muted, .regular, value: metric.prior, role: "prior")
                    cell(changeText, changeTint, .semibold, value: change, role: "change")
                    Image(systemName: "chevron.right").font(.kea(.caption2, weight: .semibold)).foregroundStyle(Palette.faint)
                        .frame(width: 10).accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.name), fictional. Unit: \(metric.unit). \(metric.currentPeriod): \(display(metric.current)). \(metric.priorPeriod): \(display(metric.prior)). \(changeAccessibilityText).")
        .accessibilityHint("Opens definition and calculation")
        .accessibilityAddTraits(.isButton)
    }

    private func cell(_ text: String, _ color: Color, _ weight: Font.Weight, value: Decimal?, role: String) -> some View {
        FinancialNumberText(text: text, value: value, contextID: "sample|\(metric.id)|\(metric.unit)|\(metric.basis)|\(metric.currentPeriod)|\(metric.priorPeriod)|\(role)")
            .font(.mono(.subheadline, weight: weight)).foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: Self.column, alignment: .trailing)
    }

    private func display(_ v: Decimal) -> String { metric.isPercent ? "\(ResearchNumber.format(v))%" : ResearchNumber.format(v, digits: 0) }
    private var changeText: String {
        if metric.isPercent { return "\(ResearchNumber.signed(metric.pointChange)) pts" }
        guard let change = metric.change else { return "n/a" }
        return "\(ResearchNumber.signed(change))%"
    }
    private var changeAccessibilityText: String {
        if metric.isPercent { return "Change: \(ResearchNumber.signed(metric.pointChange)) percentage points" }
        guard let change = metric.change else { return "Percentage change not available" }
        return "Change: \(ResearchNumber.signed(change)) percent"
    }
}

/// Detail sheet for one sample metric and its comparison.
struct MetricSheet: View {
    let metric: SampleCompanyProfile.Metric
    let comparison: SampleCompanyProfile.Comparison
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HeadlineFigure(metric: metric).accessibilityRemoveTraits(.isButton)
                    SampleBanner(text: "Fictional metric from an imaginary company. It shows how a verified figure will carry its period, unit, basis and calculation.")
                    Text(metric.definition).font(.kea(.body)).foregroundStyle(Palette.ink)
                    VStack(spacing: 0) {
                        row("Period", "\(metric.currentPeriod) vs \(metric.priorPeriod)")
                        row("Comparison", comparison.rawValue)
                        row("Unit", metric.unit)
                        row("Basis", metric.basis)
                        row("Formula", metric.formula)
                        ForEach(metric.inputs, id: \.label) { input in row(input.label, input.value) }
                        row("Source", "Fictional sample — no document")
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Metric")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(label).font(.kea(.subheadline)).foregroundStyle(Palette.muted).frame(width: 110, alignment: .leading)
                    Text(value).font(.kea(.subheadline)).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                Text(value).font(.kea(.subheadline)).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

/// Claims of one kind collected across a company's briefs, each linking back to its brief.
struct AggregatedReadings: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    let title: String
    let symbol: String
    let tint: Color
    let items: [(ResearchBrief, ResearchClaim)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(tint).accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text("None supported in loaded items.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button { router.push(store.currentBrief(item.0.id) != nil ? .brief(item.0.id) : .savedBrief(item.0.id)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.1.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text("\(item.0.title) · \(item.1.evidenceIds.map(item.0.evidenceLabel).joined(separator: ", "))").font(.kea(.caption)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.0.isDemo ? "Fictional sample. " : "")\(title) interpretation, not a forecast. \(item.1.text). From \(item.0.title). Evidence: \(item.1.evidenceIds.map(item.0.evidenceLabel).joined(separator: ", ")).")
                .accessibilityHint("Opens the brief")
            }
        }
        .padding(.vertical, 4)
    }
}

/// Dense research row for the company hub.
struct CompactBriefRow: View {
    let brief: ResearchBrief
    var isRead = false
    var isSaved = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                metaLine([brief.kindLabel, ResearchDate.age(brief.publishedAt)] + (isRead ? ["Read"] : []))
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Text(brief.title).font(.kea(.headline, weight: isRead ? .medium : .semibold))
                    .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 10) {
                    CoverageBadge(brief: brief)
                    if isSaved { Badge(text: "Saved", symbol: "bookmark.fill", tint: Palette.ink) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 22).accessibilityHidden(true)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([brief.isDemo ? "Fictional sample" : brief.coverageLabel, brief.kindLabel, brief.title, "Published \(ResearchDate.display(brief.publishedAt))", isRead ? "Read" : nil, isSaved ? "Saved" : nil].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the brief")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Fundamental screening and comparison

/// One company's screener figures for one period: revenue, growth, operating margin, free cash
/// flow margin and EPS, with currency, basis and source.
private struct ComparisonFigures: ScreenableFigures {
    let period: String
    let currency: String
    let basis: String
    let revenue: Decimal
    let growth: Decimal?
    let operatingMargin: Decimal?
    let filing: URL?
    let cash: CashGeneration
    /// Diluted EPS for exactly this period, or why it's missing.
    let eps: Result<ComparisonEPS, ComparisonEPS.Missing>
    /// Standalone quarterly growth history from the same receipt (quarterly figures only).
    var quarterlyGrowth: QuarterlyRevenueGrowth? = nil
    var freeCashMargin: Decimal? { cash.ratio }

    /// `company` binds EPS to the displayed listing; the receipt must name it exactly.
    init?(history: OwnerFinancialHistory, quarterly: Bool, company: ResearchCompany? = nil) {
        let selection: FinancialHistorySelection.Period = quarterly ? .quarterly : .annual
        guard let sales = history.reportedRevenue(period: selection), sales.status == .available,
              let point = (quarterly ? sales.quarterly : sales.annual).first, let amount = point.decimal,
              let currency = sales.unit, let basis = sales.accountingBasis else { return nil }
        self.period = point.periodEnd
        self.revenue = amount
        self.currency = currency
        self.basis = basis
        self.filing = URL(string: point.filingUrl)
        let comparison = sales.yearOverYear(quarterly: quarterly)
        growth = comparison.flatMap { pair in
            pair.prior.filedAt < point.filedAt || pair.prior.accession == point.accession ? pair.percent / 100 : nil
        }
        operatingMargin = history.operatingMargin(for: point, period: selection, currency: currency, basis: basis)
        cash = CashGeneration(history: history, revenue: point, currency: currency, basis: basis, period: selection)
        eps = ComparisonEPS.find(in: history, company: company, interval: (point.periodStart, point.periodEnd), quarterly: quarterly)
        if quarterly { quarterlyGrowth = QuarterlyRevenueGrowth.make(from: history, company: company) }
    }

    /// EPS from a separate validated statement (another accession) keeps its own source link.
    var epsSource: URL? {
        guard case .success(let value) = eps else { return nil }
        return value.source == filing ? nil : value.source
    }

    init(report: CompanyLatestReport) {
        period = report.current.end
        currency = report.currency
        basis = report.basis
        revenue = report.current.amount
        growth = report.change
        operatingMargin = report.operatingMargin?.current
        filing = report.current.filingURL
        cash = .unavailable(.notInReport)
        eps = ComparisonEPS.from(report).map(Result.success) ?? .failure(.notInReport)
    }

    init?(sample metrics: [SampleCompanyProfile.Metric], symbol: String, period selection: FinancialHistorySelection.Period) {
        guard let sales = metrics.first(where: { $0.id == "revenue" }) else { return nil }
        period = sales.currentPeriod
        currency = "Sample M"
        basis = "Fictional figures"
        revenue = sales.current
        growth = sales.change.map { $0 / 100 }
        operatingMargin = metrics.first { $0.id == "operating-margin" }.map { $0.current / 100 }
        filing = nil
        cash = CashGeneration(sample: symbol, period: selection)
        eps = .failure(.sample)
    }
}

/// One company's reported diluted EPS for the exact fiscal interval its comparison figures show.
/// A per-company observation only: never ranked, summed or turned into implied share counts.
struct ComparisonEPS: Equatable {
    enum Missing: String, Error, Equatable {
        case notReported = "No diluted EPS in this company's SEC data."
        case noMatchingPeriod = "No diluted EPS for this exact period."
        case conflicting = "Diluted EPS filings disagree for this period, so none is shown."
        case notInReport = "This period's report doesn't include diluted EPS."
        case otherListing = "Diluted EPS isn't bound to this listing."
        case sample = "The fictional sample has no EPS."

        /// For a comparison table cell.
        var short: String {
            switch self {
            case .notReported: "Not reported"
            case .noMatchingPeriod: "Not for this period"
            case .conflicting: "Filings disagree"
            case .notInReport: "Not in this report"
            case .otherListing: "Unavailable"
            case .sample: "None (fictional)"
            }
        }
    }

    struct Prior: Equatable {
        let periodEnd: String
        let value: Decimal
        /// Current minus prior, per diluted share, both in this series' unit and basis.
        let change: Decimal
        let source: URL
    }

    let periodStart: String
    let periodEnd: String
    let value: Decimal
    let currency: String
    let basis: String
    let accession: String
    let source: URL
    /// Nil when no single comparable prior-year period exists.
    let prior: Prior?

    var unit: String { "\(currency) per diluted \(currency == "TWD" ? "ordinary share" : "share")" }

    static func from(_ report: CompanyLatestReport) -> Self? {
        guard let eps = report.dilutedEPS, let accession = report.accession, let prior = report.prior,
              eps.currency == report.currency, eps.exhibit == report.current.filingURL, eps.exhibit == prior.filingURL,
              eps.current.end == report.current.end, eps.prior.end == prior.end else { return nil }
        return .init(periodStart: report.current.start, periodEnd: report.current.end, value: eps.current.amount,
                     currency: report.currency, basis: report.basis, accession: accession, source: eps.exhibit,
                     prior: .init(periodEnd: eps.prior.end, value: eps.prior.amount, change: eps.current.amount - eps.prior.amount,
                                  source: eps.exhibit))
    }

    /// - Parameters:
    ///   - history: the same validated receipt the figures came from; it must name `company` exactly.
    ///   - interval: the displayed revenue period (start, end) to bind to.
    static func find(in history: OwnerFinancialHistory, company: ResearchCompany?, interval: (start: String, end: String),
                     quarterly: Bool) -> Result<Self, Missing> {
        if let company, history.symbol != company.symbol || history.cik != company.cik { return .failure(.otherListing) }
        guard let metric = history.allMetrics.first(where: { $0.id == .dilutedEPS && $0.status == .available }),
              let unit = metric.unit, unit.hasSuffix("/shares"), let basis = metric.accountingBasis, !basis.isEmpty else {
            return .failure(.notReported)
        }
        let currency = String(unit.dropLast(7))
        guard currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return .failure(.notReported) }
        let points = quarterly ? metric.quarterly : metric.annual
        let exact = points.filter { $0.periodStart == interval.start && $0.periodEnd == interval.end }
        let usable = exact.compactMap { point -> (OwnerFinancialHistory.Point, Decimal, URL)? in
            guard let value = point.decimal, let url = secURL(point.filingUrl) else { return nil }
            return (point, value, url)
        }
        guard !exact.isEmpty else { return .failure(.noMatchingPeriod) }
        guard let first = usable.first else { return .failure(.noMatchingPeriod) }
        guard usable.allSatisfy({ $0.1 == first.1 }) else { return .failure(.conflicting) }
        return .success(Self(periodStart: interval.start, periodEnd: interval.end, value: first.1, currency: currency, basis: basis,
                             accession: first.0.accession, source: first.2, prior: prior(of: first.0, value: first.1, in: points)))
    }

    /// Exactly one period of the same series ending a year earlier (±7 days) with a duration within 7 days.
    private static func prior(of current: OwnerFinancialHistory.Point, value: Decimal, in points: [OwnerFinancialHistory.Point]) -> Prior? {
        guard let start = day(current.periodStart), let end = day(current.periodEnd) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let expected = calendar.date(byAdding: .year, value: -1, to: end) else { return nil }
        let week: TimeInterval = 7 * 86_400, length = end.timeIntervalSince(start)
        var candidates: [String: (OwnerFinancialHistory.Point, Decimal, URL)] = [:]
        var conflicting = false
        for point in points {
            guard let otherStart = day(point.periodStart), let otherEnd = day(point.periodEnd),
                  abs(otherEnd.timeIntervalSince(expected)) <= week, abs(otherEnd.timeIntervalSince(otherStart) - length) <= week,
                  let amount = point.decimal, let url = secURL(point.filingUrl) else { continue }
            let key = point.periodStart + "|" + point.periodEnd
            if let existing = candidates[key], existing.1 != amount { conflicting = true }
            candidates[key] = candidates[key] ?? (point, amount, url)
        }
        guard !conflicting, candidates.count == 1, let match = candidates.values.first else { return nil }
        return Prior(periodEnd: match.0.periodEnd, value: match.1, change: value - match.1, source: match.2)
    }

    private static func day(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }

    private static func secURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host == "www.sec.gov",
              url.user == nil, url.password == nil, url.query == nil else { return nil }
        return url
    }
}

/// A company's standalone fiscal-quarter revenue growth versus the comparable quarter a year
/// earlier, from one validated Financials receipt. Same issuer, same revenue series (so one currency
/// and basis), exact original periods and filings. Missing or conflicting quarters stay missing.
struct QuarterlyRevenueGrowth: Equatable {
    struct Point: Equatable, Identifiable {
        let start: String
        let end: String
        let endDate: Date
        let revenue: Decimal
        let filing: URL
        let priorStart: String
        let priorEnd: String
        let priorRevenue: Decimal
        let priorFiling: URL
        /// (current − prior) ÷ prior × 100, from a positive prior.
        let percent: Decimal
        var id: String { start + "|" + end }
    }

    enum Trend: Equatable { case accelerated, slowed, unchanged }

    let symbol: String
    let cik: String
    let currency: String
    let basis: String
    /// Oldest first; at most `limit` of the most recent comparable quarters.
    let points: [Point]

    static let limit = 8

    static func make(from history: OwnerFinancialHistory, company: ResearchCompany?) -> Self? {
        if let company, history.symbol != company.symbol || history.cik != company.cik { return nil }
        // Pair each displayed quarter with its prior-year filing before applying the chart's eight-point limit.
        guard let sales = history.reportedRevenue(period: .quarterly, depth: .extended), sales.status == .available,
              let currency = sales.unit, let basis = sales.accountingBasis, !basis.isEmpty else { return nil }
        struct Quarter { let start: String; let end: String; let startDate: Date; let endDate: Date; let value: Decimal; let url: URL }
        var byInterval: [String: Quarter] = [:], conflicted = Set<String>()
        for point in sales.quarterly {
            guard let value = point.decimal, value >= 0, let url = secURL(point.filingUrl),
                  let start = day(point.periodStart), let end = day(point.periodEnd) else { continue }
            let days = end.timeIntervalSince(start) / 86_400
            guard (77...105).contains(days) else { continue }   // standalone quarters only, never year-to-date
            let key = point.periodStart + "|" + point.periodEnd
            if let existing = byInterval[key], existing.value != value { conflicted.insert(key) }
            if byInterval[key] == nil { byInterval[key] = Quarter(start: point.periodStart, end: point.periodEnd, startDate: start, endDate: end, value: value, url: url) }
        }
        for key in conflicted { byInterval[key] = nil }
        let quarters = Array(byInterval.values)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let week: TimeInterval = 7 * 86_400
        let points: [Point] = quarters.compactMap { current in
            guard let expected = calendar.date(byAdding: .year, value: -1, to: current.endDate) else { return nil }
            let length = current.endDate.timeIntervalSince(current.startDate)
            let priors = quarters.filter {
                abs($0.endDate.timeIntervalSince(expected)) <= week && abs($0.endDate.timeIntervalSince($0.startDate) - length) <= week
            }
            guard priors.count == 1, let prior = priors.first, prior.value > 0 else { return nil }
            let percent = (current.value - prior.value) / prior.value * 100
            guard !percent.isNaN else { return nil }
            return Point(start: current.start, end: current.end, endDate: current.endDate, revenue: current.value, filing: current.url,
                         priorStart: prior.start, priorEnd: prior.end, priorRevenue: prior.value, priorFiling: prior.url, percent: percent)
        }
        let recent = points.sorted { $0.endDate < $1.endDate }.suffix(limit)
        guard !recent.isEmpty else { return nil }
        return Self(symbol: history.symbol, cik: history.cik, currency: currency, basis: basis, points: Array(recent))
    }

    /// Latest quarter's growth against the one immediately before it (consecutive quarters only).
    var trend: (latest: Point, previous: Point, trend: Trend)? {
        guard points.count >= 2 else { return nil }
        let latest = points[points.count - 1], previous = points[points.count - 2]
        let gap = latest.endDate.timeIntervalSince(previous.endDate) / 86_400
        guard (77...105).contains(gap) else { return nil }
        let trend: Trend = latest.percent > previous.percent ? .accelerated : latest.percent < previous.percent ? .slowed : .unchanged
        return (latest, previous, trend)
    }

    /// The point whose quarter end is nearest `date`, for touch selection.
    func point(nearest date: Date) -> Point? {
        points.min { abs($0.endDate.timeIntervalSince(date)) < abs($1.endDate.timeIntervalSince(date)) }
    }

    static func percentText(_ value: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (value / 100).formatted(style)
        return value > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
    }

    private static func day(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }

    private static func secURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host == "www.sec.gov",
              url.user == nil, url.password == nil, url.query == nil else { return nil }
        return url
    }
}

/// Quick filters on the comparison desk.
private enum ComparisonFilter: String, CaseIterable {
    case all = "All companies", growth = "Revenue growth ≥ 10%", profitable = "Operating margin > 0%"
    case cashPositive = "Free cash flow margin > 0%"
    func includes(_ figures: ComparisonFigures?) -> Bool {
        switch self {
        case .all: true
        case .growth: figures?.growth.map { $0 >= Decimal(1) / 10 } ?? false
        case .profitable: figures?.operatingMargin.map { $0 > 0 } ?? false
        case .cashPositive: figures?.freeCashMargin.map { $0 > 0 } ?? false
        }
    }
}

// Saved screen criteria live in CompanyCashGeneration.swift so their decoding can be checked.

/// Builds the comparison CSV (one row per ticker, with sources and data mode).
private enum CompanyComparisonExport {
    static func csv(period: FinancialHistorySelection.Period, sample: Bool, rows: [(ticker: String, figures: ComparisonFigures?)]) -> String {
        let header = (["Ticker", "Period", "Period end", "Currency or unit", "Accounting basis", "Revenue", "Revenue growth percent",
                       "Operating margin percent", "Original source", "Data mode"] + CashGeneration.csvHeader
                      + ["Diluted EPS", "EPS unit", "EPS accounting basis", "EPS prior-year period end", "EPS prior-year value",
                         "EPS prior-year change per share", "EPS original source", "EPS prior-year original source", "EPS note"]).joined(separator: ",")
        let lines = rows.map { row in
            let values = row.figures
            let field = ComparisonCSVValue.field
            let number = ComparisonCSVValue.number
            return ([field(row.ticker), field(period.rawValue), field(values?.period ?? ""), field(values?.currency ?? ""),
                    field(values?.basis ?? ""), number(values?.revenue), number(values?.growth.map { $0 * 100 }),
                    number(values?.operatingMargin.map { $0 * 100 }), field(values?.filing?.absoluteString ?? ""),
                    field(sample ? "Fictional sample" : "Reported figures")]
                + (values?.cash.csvValues ?? CashGeneration.unavailable(.noSameFilingCashFlow).csvValues).map(field)
                + epsValues(values?.eps)).joined(separator: ",")
        }
        return ([header] + lines).joined(separator: "\r\n") + "\r\n"
    }

    /// The EPS shown in the comparison, its unit, basis, comparable prior and original source; or why it's missing.
    private static func epsValues(_ eps: Result<ComparisonEPS, ComparisonEPS.Missing>?) -> [String] {
        let field = ComparisonCSVValue.field
        let number = ComparisonCSVValue.number
        switch eps {
        case .success(let value)?:
            return [number(value.value), field(value.unit), field(value.basis), field(value.prior?.periodEnd ?? ""),
                    number(value.prior?.value), number(value.prior?.change), field(value.source.absoluteString),
                    field(value.prior?.source.absoluteString ?? ""), field(value.prior == nil ? "No comparable prior-year period" : "")]
        case .failure(let missing)?:
            return Array(repeating: "", count: 8) + [field(missing.rawValue)]
        case nil:
            return Array(repeating: "", count: 8) + [field("No figures")]
        }
    }
}

// BEGIN FOUNDATION SCREENER SCOPE
/// Which companies the screener lists. Scope narrows the already covered and loaded companies;
/// it never changes saved screens, filters, following, portfolios or the manual comparison rows.
enum ScreenerScope: Hashable {
    case all, following, portfolio(String)
    static let storageKey = "kea.comparison.scope"

    init(stored: String) {
        switch stored {
        case "following": self = .following
        case let value where value.hasPrefix("portfolio:") && value.count > 10: self = .portfolio(String(value.dropFirst(10)))
        default: self = .all
        }
    }

    var stored: String {
        switch self {
        case .all: "all"
        case .following: "following"
        case .portfolio(let id): "portfolio:" + id
        }
    }
}

/// A locally saved portfolio as the screener needs it: ticker membership only.
struct ScreenerPortfolio: Equatable, Identifiable {
    let id: String
    let name: String
    let symbols: [String]
}

/// The companies a scope resolves to, and which state to describe when it is empty.
struct ScreenerScopeResolution: Equatable {
    enum State: Equatable {
        case all
        case following
        case portfolio(name: String)
        /// The chosen portfolio is no longer saved; nothing is listed rather than widening to all.
        case missingPortfolio
        /// Saved portfolios couldn't be read; nothing is listed rather than widening to all.
        case portfoliosUnreadable
        /// Fictional figures: private following and holdings are never applied.
        case sample
        /// The local portfolio file hasn't been read yet; nothing is listed meanwhile.
        case loadingPortfolios
    }

    let state: State
    /// Covered companies in scope, in the covered list's order.
    let companies: [ResearchCompany]
    /// Followed listings or portfolio tickers outside comparison coverage, sorted.
    let outsideCoverage: [String]
    /// Tickers the scope names before matching against coverage (0 for all, sample and unavailable portfolios).
    let named: Int

    /// - Parameters:
    ///   - covered: companies the comparison has verified coverage for (and loads figures for).
    ///   - following: the saved private watchlist entries, exact ticker and CIK.
    ///   - portfolios: nil when saved portfolios couldn't be read.
    static func resolve(_ scope: ScreenerScope, covered: [ResearchCompany], sample: Bool,
                        following: [(symbol: String, cik: String)], portfolios: [ScreenerPortfolio]?,
                        portfoliosLoading: Bool = false) -> Self {
        if sample { return .init(state: .sample, companies: covered, outsideCoverage: [], named: 0) }
        if portfoliosLoading, case .portfolio = scope {
            return .init(state: .loadingPortfolios, companies: [], outsideCoverage: [], named: 0)
        }
        switch scope {
        case .all:
            return .init(state: .all, companies: covered, outsideCoverage: [], named: 0)
        case .following:
            var seen = Set<String>()
            let keys = following.filter { seen.insert($0.symbol + "|" + $0.cik).inserted }
            let members = Set(keys.map { $0.symbol + "|" + $0.cik })
            let inScope = covered.filter { members.contains($0.symbol + "|" + $0.cik) }
            let matched = Set(inScope.map { $0.symbol + "|" + $0.cik })
            let outside = keys.filter { !matched.contains($0.symbol + "|" + $0.cik) }.map(\.symbol).sorted()
            return .init(state: .following, companies: inScope, outsideCoverage: outside, named: keys.count)
        case .portfolio(let id):
            guard let portfolios else { return .init(state: .portfoliosUnreadable, companies: [], outsideCoverage: [], named: 0) }
            guard let portfolio = portfolios.first(where: { $0.id == id }) else {
                return .init(state: .missingPortfolio, companies: [], outsideCoverage: [], named: 0)
            }
            // Exact ticker membership: a holding of GOOGL is not GOOG, and lowercase never matches.
            let holdings = Set(portfolio.symbols)
            let inScope = covered.filter { holdings.contains($0.symbol) }
            let matched = Set(inScope.map(\.symbol))
            return .init(state: .portfolio(name: portfolio.name), companies: inScope,
                         outsideCoverage: holdings.subtracting(matched).sorted(), named: holdings.count)
        }
    }

    /// A plain explanation when the scope lists nothing, or nil when it lists companies.
    var emptyMessage: String? {
        guard companies.isEmpty else { return nil }
        switch state {
        case .loadingPortfolios: return nil
        case .all, .sample: return "No companies are in comparison coverage yet."
        case .following:
            return named == 0 ? "You aren't following any companies yet. Follow companies to screen them here."
                : "None of the companies you follow are in comparison coverage."
        case .portfolio(let name):
            return named == 0 ? "\(name) has no holdings yet."
                : "None of the \(named) \(named == 1 ? "holding" : "holdings") in \(name) \(named == 1 ? "is" : "are") in comparison coverage."
        case .missingPortfolio:
            return "The portfolio chosen for this screen is no longer saved on this device. Choose another scope."
        case .portfoliosUnreadable:
            return "Saved portfolios couldn't be read, so this portfolio scope can't be applied. Choose another scope."
        }
    }

    /// e.g. "2 holdings outside comparison coverage: SPY, VOO".
    var outsideNote: String? {
        guard !outsideCoverage.isEmpty else { return nil }
        let noun: String
        switch state {
        case .following: noun = outsideCoverage.count == 1 ? "followed company" : "followed companies"
        default: noun = outsideCoverage.count == 1 ? "holding" : "holdings"
        }
        return "\(outsideCoverage.count) \(noun) outside comparison coverage: \(outsideCoverage.joined(separator: ", "))"
    }
}
// END FOUNDATION SCREENER SCOPE

// BEGIN FOUNDATION SAVED COMPARISONS
/// A named comparison: exact listings (ticker and SEC issuer CIK) and a reporting period. Figures are
/// never stored; reopening reads the current verified figures for whichever listings are still covered.
struct SavedComparison: Codable, Equatable, Identifiable {
    struct Listing: Codable, Hashable {
        let symbol: String
        let cik: String
        init(symbol: String, cik: String) { self.symbol = symbol; self.cik = cik }
        init(_ company: ResearchCompany) { symbol = company.symbol; cik = company.cik }
    }

    let id: String
    var name: String
    var period: FinancialHistorySelection.Period
    var listings: [Listing]

    static let storageKey = "kea.comparison.savedGroups.v1"
    static let nameLimit = 60

    static func cleanName(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= nameLimit,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return name
    }

    static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Another saved comparison already uses this name (ignoring case, accents and spacing).
    static func nameTaken(_ value: String, in library: [Self], excluding id: String? = nil) -> Bool {
        guard let name = cleanName(value) else { return false }
        return library.contains { $0.id != id && nameKey($0.name) == nameKey(name) }
    }

    func valid(limit: Int) -> Bool {
        !id.isEmpty && Self.cleanName(name) == name && (1...limit).contains(listings.count)
            && Set(listings).count == listings.count && Set(listings.map(\.symbol)).count == listings.count
            && listings.allSatisfy { !$0.symbol.isEmpty && $0.cik.count == 10 && $0.cik.allSatisfy(\.isNumber) }
    }

    /// The comparison as it can be reopened now: listings still covered with the exact same ticker and CIK,
    /// and those that aren't. A missing listing is never replaced by another share class or ticker.
    struct Reopened: Equatable {
        let period: FinancialHistorySelection.Period
        let tickers: [String]
        let unavailable: [Listing]
    }

    func reopen(in covered: [ResearchCompany]) -> Reopened {
        let exact = Set(covered.map(Listing.init))
        return Reopened(period: period, tickers: listings.filter { exact.contains($0) }.map(\.symbol),
                        unavailable: listings.filter { !exact.contains($0) })
    }
}

/// Local library of saved comparisons. Only names, exact listings and periods are stored.
enum SavedComparisonLibrary {
    enum Issue: Error, Equatable { case name, duplicateName, notEnoughListings, tooManyListings, unknownListing, missing }

    /// Corrupt or invalid entries are dropped individually; the rest survive a relaunch.
    static func load(_ data: Data, limit: Int) -> [SavedComparison] {
        guard !data.isEmpty, let raw = try? JSONDecoder().decode([Lossy].self, from: data) else { return [] }
        var ids = Set<String>(), names = Set<String>()
        return raw.compactMap(\.value).filter { entry in
            entry.valid(limit: limit) && ids.insert(entry.id).inserted && names.insert(SavedComparison.nameKey(entry.name)).inserted
        }
    }

    static func encode(_ library: [SavedComparison]) -> Data? { try? JSONEncoder().encode(library) }

    /// Saves the manual comparison's tickers as exact covered listings. Every selected ticker must be
    /// exactly one covered listing; nothing is guessed.
    static func save(name: String, period: FinancialHistorySelection.Period, tickers: [String], covered: [ResearchCompany],
                     into library: [SavedComparison], limit: Int, id: String = UUID().uuidString) -> Result<[SavedComparison], Issue> {
        guard let clean = SavedComparison.cleanName(name) else { return .failure(.name) }
        guard !SavedComparison.nameTaken(clean, in: library) else { return .failure(.duplicateName) }
        var seen = Set<String>()
        let unique = tickers.filter { seen.insert($0).inserted }
        guard unique.count >= 2 else { return .failure(.notEnoughListings) }
        guard unique.count <= limit else { return .failure(.tooManyListings) }
        var listings: [SavedComparison.Listing] = []
        for ticker in unique {
            let matches = covered.filter { $0.symbol == ticker }
            guard matches.count == 1 else { return .failure(.unknownListing) }
            listings.append(.init(matches[0]))
        }
        let entry = SavedComparison(id: id, name: clean, period: period, listings: listings)
        guard entry.valid(limit: limit) else { return .failure(.unknownListing) }
        return .success(library + [entry])
    }

    static func rename(_ id: String, to name: String, in library: [SavedComparison]) -> Result<[SavedComparison], Issue> {
        guard let index = library.firstIndex(where: { $0.id == id }) else { return .failure(.missing) }
        guard let clean = SavedComparison.cleanName(name) else { return .failure(.name) }
        guard !SavedComparison.nameTaken(clean, in: library, excluding: id) else { return .failure(.duplicateName) }
        var next = library
        next[index].name = clean
        return .success(next)
    }

    static func remove(_ id: String, from library: [SavedComparison]) -> [SavedComparison] {
        library.filter { $0.id != id }
    }

    private struct Lossy: Decodable {
        let value: SavedComparison?
        init(from decoder: Decoder) throws { value = try? SavedComparison(from: decoder) }
    }
}

extension SavedComparisonLibrary.Issue {
    var message: String {
        switch self {
        case .name: "Enter a name of up to 60 characters."
        case .duplicateName: "Another saved comparison already uses this name."
        case .notEnoughListings: "Choose at least two companies to save a comparison."
        case .tooManyListings: "A saved comparison holds up to four companies."
        case .unknownListing: "Every company in the comparison must be a covered listing to save it."
        case .missing: "This saved comparison was already removed."
        }
    }
}
// END FOUNDATION SAVED COMPARISONS

/// The screener and comparison desk: pick companies, a period and filters, compare figures
/// side by side, save comparisons and export CSV.
struct CompanyComparisonDesk: View {
    typealias Period = FinancialHistorySelection.Period
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.locale) private var locale
    private let close: () -> Void
    private let openFinancials: (String, Period) -> Void
    private let comparisonLimit = 4
    private let chipPeers = ["NVDA", "AMD", "AVGO"]

    @State private var period: Period
    private enum Filter: Hashable { case preset(ComparisonFilter), saved(String) }
    private let restoreFilter: Bool
    @State private var filter = Filter.preset(.all)
    @State private var privateSelections: [String]
    @State private var sampleSelections: [String]
    private var selections: [String] {
        get { demo ? sampleSelections : privateSelections }
        nonmutating set {
            if demo { sampleSelections = newValue }
            else { privateSelections = newValue }
        }
    }
    @State private var reports: [String: [Period: ComparisonFigures]] = [:]
    @State private var reportSession: UUID?
    @State private var includedCompanies: [ResearchCompany]?
    @State private var finished = false
    @State private var attempt = 0
    @State private var exportDocument: ComparisonCSVDocument?
    @State private var exporting = false
    @State private var exportFailed = false

    @State private var samplePreview = false
    @State private var editingScreen = false
    @State private var screenDraft = NamedCompanyScreen()
    @AppStorage("kea.comparison.activeScreen") private var lastScreenID = ""
    @AppStorage("kea.comparison.savedScreen") private var screenData = Data()
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    /// Display scope only; saved screens, filters and the manual comparison rows are separate.
    @AppStorage(ScreenerScope.storageKey) private var scopeRaw = ScreenerScope.all.stored
    private enum PortfolioRead { case loading, loaded([ScreenerPortfolio]), unreadable }
    @State private var portfolioRead = PortfolioRead.loading
    /// Saved comparisons: names, exact listings and periods only. Never shown or used in sample mode.
    @AppStorage(SavedComparison.storageKey) private var groupData = Data()
    private struct Reopened: Equatable { let id: String; let tickers: [String]; let unavailable: [SavedComparison.Listing] }
    @State private var reopened: Reopened?
    private enum Naming: Identifiable, Equatable {
        case save, rename(String)
        var id: String { if case .rename(let id) = self { return "rename:" + id } else { return "save" } }
    }
    @State private var naming: Naming?
    @State private var proposedName = ""
    @State private var groupIssue: String?
    @State private var managingGroups = false

    init(initialTicker: String? = nil, initialPeriod: Period = .annual, close: @escaping () -> Void,
         openFinancials: @escaping (String, Period) -> Void) {
        self.close = close
        self.openFinancials = openFinancials
        restoreFilter = initialTicker == nil
        _period = State(initialValue: initialPeriod)
        let initialSelection = initialTicker.map { [$0] } ?? []
        _privateSelections = State(initialValue: initialSelection)
        _sampleSelections = State(initialValue: initialSelection)
    }

    private var screens: [NamedCompanyScreen] { NamedCompanyScreen.library(from: screenData) }

    private var selectedScreen: NamedCompanyScreen? {
        guard case .saved(let id) = filter else { return nil }
        return screens.first { $0.id == id }
    }

    private func select(_ value: Filter) {
        filter = value
        if let screen = selectedScreen { period = screen.criteria.period }
        if restoreFilter { lastScreenID = selectedScreen?.id ?? "" }
    }

    private var demo: Bool { store.mode == .demo || samplePreview }
    private var companies: [ResearchCompany] {
        if demo { return store.companies }
        if !owner.isConnected {
            let covered = includedCompanies ?? []
            return covered.filter { store.isFollowing($0.symbol) } + covered.filter { !store.isFollowing($0.symbol) }
        }
        let favorites = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
        var seen = Set<String>()
        return (favorites + owner.companies).filter { seen.insert($0.symbol).inserted }
    }
    private func figures(_ ticker: String) -> ComparisonFigures? {
        if demo {
            let metrics = SampleCompanyProfile.metrics(period == .annual ? .year : .quarter, symbol: ticker)
            return ComparisonFigures(sample: metrics, symbol: ticker, period: period)
        }
        guard reportSession == comparisonSession else { return nil }
        return reports[ticker]?[period]
    }

    private var scope: ScreenerScope { ScreenerScope(stored: scopeRaw) }

    private var savedPortfolios: [ScreenerPortfolio] {
        if case .loaded(let portfolios) = portfolioRead { return portfolios }
        return []
    }

    /// Scope over the covered companies already being loaded. Private following and holdings never
    /// apply to fictional figures, and an unavailable portfolio lists nothing rather than everything.
    private var scopeResolution: ScreenerScopeResolution {
        let connected = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).companies
        let following = owner.isConnected ? connected.map { (symbol: $0.symbol, cik: $0.cik) }
            : store.companies.filter { store.isFollowing($0.symbol) }.map { (symbol: $0.symbol, cik: $0.cik) }
        let portfolios: [ScreenerPortfolio]?
        switch portfolioRead {
        case .loaded(let saved): portfolios = saved
        case .unreadable: portfolios = nil
        case .loading: portfolios = []
        }
        // Until the local file is read, a portfolio scope lists nothing (never everything).
        return .resolve(scope, covered: companies, sample: demo, following: following, portfolios: portfolios,
                        portfoliosLoading: { if case .loading = portfolioRead { return true } else { return false } }())
    }

    /// Reads the locally saved portfolios once; ticker membership only.
    private func readPortfolios() {
        let book = PositionBook()
        portfolioRead = book.loadError ? .unreadable
            : .loaded(book.portfolios.map { ScreenerPortfolio(id: $0.id, name: $0.name, symbols: $0.positions.map(\.symbol)) })
    }

    private var comparisonSession: UUID? { !demo && owner.isConnected ? owner.sessionID : nil }

    private var loadKey: LoadKey {
        let session = comparisonSession
        let candidates = !demo && session == nil ? ResearchCompany.initial : companies
        return LoadKey(attempt: attempt, companies: candidates, session: session, demo: demo)
    }

    private var currentReportsFinished: Bool { reportSession == comparisonSession && finished }

    var body: some View {
        let request = loadKey
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if demo { SampleBanner(text: "Fictional company figures. Annual examples vary by ticker; fictional free cash flow exists only for annual NVDA, TSM, GOOG, ANT, COST and MSFT.") }
                    if !demo && !owner.isConnected && includedCompanies == nil {
                        ProgressView("Reading included filings…")
                    } else if !demo && !owner.isConnected && companies.isEmpty {
                        Text("Connect your private desk in Settings to compare SEC financials for your watched companies.").foregroundStyle(Palette.muted)
                        Button("Explore a sample comparison") { samplePreview = true }
                            .buttonStyle(SecondaryButtonStyle())
                    } else {
                        if !demo && !owner.isConnected {
                            IncludedSECSourceLabel()
                            Text("\(companies.count) listed stocks are available to compare without connecting.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        TextTabs(options: Period.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { period }, set: { next in
                            if let screen = selectedScreen, screen.criteria.period != next { select(.preset(.all)) }
                            period = next
                        })).accessibilityLabel("Reporting period")
                        if !demo { savedComparisons }
                        if !selections.isEmpty { comparisonTable }
                        if !demo, owner.isConnected, let symbol = selections.first,
                           let company = companies.first(where: { $0.symbol == symbol }) {
                            NavigationLink {
                                ListedPeerComparison(company: company)
                            } label: {
                                Label("Compare \(symbol) with another listed stock", systemImage: "chart.line.uptrend.xyaxis")
                            }
                            .font(.kea(.subheadline, weight: .semibold))
                            .accessibilityIdentifier("comparison.listedPeer")
                        }
                        HStack {
                            Text("Screener").font(.kea(.headline))
                            Spacer()
                            Picker("Filter", selection: Binding(get: { filter }, set: select)) {
                                ForEach(ComparisonFilter.allCases, id: \.self) { preset in
                                    Text(preset.rawValue).tag(Filter.preset(preset))
                                }
                                if !screens.isEmpty {
                                    Section("Saved screens") {
                                        ForEach(screens) { screen in Text(screen.name).tag(Filter.saved(screen.id)) }
                                    }
                                }
                            }.pickerStyle(.menu)
                        }
                        scopeControl
                        HStack(spacing: 24) {
                            Button("Create a screen") {
                                screenDraft = NamedCompanyScreen(criteria: SavedCompanyScreen(period: period))
                                editingScreen = true
                            }
                            if let selectedScreen {
                                Button("Edit screen") {
                                    screenDraft = selectedScreen
                                    editingScreen = true
                                }
                            }
                        }.font(.kea(.subheadline, weight: .semibold))
                        let resolution = scopeResolution
                        let visible = screenedCompanies(in: resolution)
                        scopeNotes(resolution)
                        if !demo && !currentReportsFinished { ProgressView("Reading filings…") }
                        if visible.isEmpty && !resolution.companies.isEmpty && (currentReportsFinished || demo) {
                            Text("No companies with available figures meet this filter.").font(.kea(.subheadline))
                            if filter != .preset(.all) { Button("Show all companies") { select(.preset(.all)) } }
                        }
                        ForEach(visible) { company in
                            screenRow(company)
                            Hairline()
                        }
                        if !demo && owner.isConnected && currentReportsFinished { Button("Refresh financials") { attempt += 1 } }
                    }
                }.padding(20).readableWidth()
            }.canvasBackground()
            .safeAreaInset(edge: .top, spacing: 0) { KeaPanelBar(title: "Screen & compare", close: close) }
            .toolbar(.hidden, for: .navigationBar)
            .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .commaSeparatedText,
                          defaultFilename: "Kea-comparison") { result in
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { exportFailed = true }
                exportDocument = nil
            }
            .alert("Comparison couldn’t be saved", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
            .task(id: request) { await load(request) }
            .task(id: demo) {
                if demo { portfolioRead = .loading }
                else if case .loading = portfolioRead { readPortfolios() }
            }
            .onAppear {
                if restoreFilter, let screen = screens.first(where: { $0.id == lastScreenID }) {
                    select(.saved(screen.id))
                }
            }
            .keaSidePanel(isPresented: $editingScreen) { close in screenEditor(close: close) }
            .keaSidePanel(isPresented: $managingGroups) { close in groupManager(close: close) }
            .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name", text: $proposedName)
                Button("Cancel", role: .cancel) { naming = nil }
                Button("Save") { commitName() }
            } message: {
                Text(naming == .save ? "Saves these companies and the \(period.rawValue.lowercased()) period on this device." : "Enter a new name.")
            }
            .alert("Comparison not saved", isPresented: Binding(get: { groupIssue != nil }, set: { if !$0 { groupIssue = nil } })) {
                Button("OK", role: .cancel) { groupIssue = nil }
            } message: { Text(groupIssue ?? "") }
        }
    }

    private struct LoadKey: Hashable {
        let attempt: Int
        let companies: [ResearchCompany]
        let session: UUID?
        let demo: Bool
    }

    private func screenedCompanies(in resolution: ScreenerScopeResolution) -> [ResearchCompany] {
        let companies = resolution.companies
        if case .preset(let preset) = filter { return companies.filter { preset.includes(figures($0.symbol)) } }
        guard let savedScreen = selectedScreen?.criteria else { return companies }
        return companies.filter { savedScreen.includes(figures($0.symbol)) }.sorted { left, right in
            switch (savedScreen.sortValue(figures(left.symbol)), savedScreen.sortValue(figures(right.symbol))) {
            case let (lhs?, rhs?) where lhs != rhs: return lhs > rhs
            case (.some, nil): return true
            case (nil, .some): return false
            default: return left.symbol < right.symbol
            }
        }
    }

    // MARK: Saved comparisons

    private var groups: [SavedComparison] { SavedComparisonLibrary.load(groupData, limit: comparisonLimit) }

    /// Every selected ticker is exactly one covered listing, so the saved group records exact identities.
    private var canSaveGroup: Bool {
        selections.count >= 2 && selections.allSatisfy { ticker in companies.filter { $0.symbol == ticker }.count == 1 }
    }

    private var namingTitle: String { naming == .save ? "Save comparison" : "Rename comparison" }

    @ViewBuilder private var savedComparisons: some View {
        if !groups.isEmpty || canSaveGroup {
            HStack(alignment: .firstTextBaseline) {
                Text("Saved comparisons").font(.kea(.subheadline))
                Spacer(minLength: 8)
                Menu {
                    ForEach(groups) { group in
                        Button("\(group.name) · \(group.period.rawValue)") { reopen(group) }
                    }
                    if canSaveGroup {
                        if !groups.isEmpty { Divider() }
                        Button("Save this comparison…") {
                            proposedName = ""
                            naming = .save
                        }
                    }
                    if !groups.isEmpty { Button("Rename or remove…") { managingGroups = true } }
                } label: {
                    Text(groups.isEmpty ? "Save" : "\(groups.count) saved").font(.kea(.subheadline, weight: .semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("comparison.saved")
                .accessibilityLabel(groups.isEmpty ? "Save this comparison" : "Saved comparisons, \(groups.count)")
            }
        }
        if let reopened, reopened.tickers == selections, let group = groups.first(where: { $0.id == reopened.id }) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Opened \(group.name)").font(.kea(.footnote, weight: .semibold))
                ForEach(reopened.unavailable, id: \.self) { listing in
                    Text("\(listing.symbol) is currently unavailable for this saved comparison.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Restores the saved period and the listings still covered; current verified figures fill them in.
    private func reopen(_ group: SavedComparison) {
        let result = group.reopen(in: companies)
        if let screen = selectedScreen, screen.criteria.period != result.period { select(.preset(.all)) }
        period = result.period
        let tickers = Array(result.tickers.prefix(comparisonLimit))
        selections = tickers
        reopened = Reopened(id: group.id, tickers: tickers, unavailable: result.unavailable)
    }

    private func commitName() {
        let action = naming
        naming = nil
        let library = groups
        let result: Result<[SavedComparison], SavedComparisonLibrary.Issue>
        switch action {
        case .save?:
            result = SavedComparisonLibrary.save(name: proposedName, period: period, tickers: selections, covered: companies,
                                                 into: library, limit: comparisonLimit)
        case .rename(let id)?:
            result = SavedComparisonLibrary.rename(id, to: proposedName, in: library)
        case nil:
            return
        }
        switch result {
        case .success(let next):
            if let data = SavedComparisonLibrary.encode(next) { groupData = data } else { groupIssue = "This device couldn't save the comparison." }
        case .failure(let issue):
            groupIssue = issue.message
        }
    }

    private func groupManager(close: @escaping () -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text("\(group.period.rawValue) · \(group.listings.map(\.symbol).joined(separator: ", "))")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        HStack(spacing: 20) {
                            Button("Open") { reopen(group); close() }
                            Button("Rename") {
                                proposedName = group.name
                                naming = .rename(group.id)
                                close()
                            }
                            Button("Remove", role: .destructive) {
                                if let data = SavedComparisonLibrary.encode(SavedComparisonLibrary.remove(group.id, from: groups)) { groupData = data }
                            }
                        }
                        .buttonStyle(.borderless).font(.kea(.footnote, weight: .semibold))
                    }
                    Hairline()
                }
                if groups.isEmpty { Text("No saved comparisons.").foregroundStyle(Palette.muted) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .safeAreaInset(edge: .top, spacing: 0) { KeaPanelBar(title: "Saved comparisons", close: close) }
    }

    // MARK: Scope

    @ViewBuilder private var scopeControl: some View {
        if demo {
            Text("Following and portfolio scopes use your own companies, so the sample lists every fictional company.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text("Companies").font(.kea(.subheadline))
                Spacer(minLength: 8)
                Picker("Companies", selection: $scopeRaw) {
                    Text("All covered").tag(ScreenerScope.all.stored)
                    Text("Following").tag(ScreenerScope.following.stored)
                    if !savedPortfolios.isEmpty {
                        Section("Portfolios") {
                            ForEach(savedPortfolios) { portfolio in Text(portfolio.name).tag(ScreenerScope.portfolio(portfolio.id).stored) }
                        }
                    }
                    if case .portfolio(let id) = scope, !savedPortfolios.contains(where: { $0.id == id }) {
                        Text("Unavailable portfolio").tag(scope.stored)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("comparison.scope")
            }
        }
    }

    @ViewBuilder private func scopeNotes(_ resolution: ScreenerScopeResolution) -> some View {
        if let note = resolution.outsideNote {
            Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        if let message = resolution.emptyMessage {
            Text(message).font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
            if scope != .all { Button("Show all covered companies") { scopeRaw = ScreenerScope.all.stored } }
        }
        if !demo, currentReportsFinished {
            let missing = resolution.companies.filter { figures($0.symbol) == nil }.count
            if missing > 0, scope != .all {
                Text("\(missing) in this scope \(missing == 1 ? "has" : "have") no reported \(period.rawValue.lowercased()) figures to screen.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func screenEditor(close: @escaping () -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Screen name").font(.kea(.subheadline, weight: .semibold))
                    TextField("Name", text: $screenDraft.name)
                        .textInputAutocapitalization(.sentences)
                        .font(.kea(.body)).padding(12).background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
                    if screenDraft.hasDuplicateName(in: screens) {
                        Text("A saved screen already uses this name.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                }
                Text("Reporting period").font(.kea(.subheadline, weight: .semibold))
                TextTabs(options: Period.allCases.map { ($0, $0.rawValue) }, selection: $screenDraft.criteria.period)
                    .accessibilityLabel("Reporting period")
                Hairline()
                threshold("Minimum revenue growth", value: $screenDraft.criteria.growth)
                threshold("Minimum operating margin", value: $screenDraft.criteria.margin)
                threshold("Minimum free cash flow margin", value: $screenDraft.criteria.cashMargin,
                          note: "Operating cash flow less capital expenditure, divided by revenue, all from the same filing and period. Companies without those figures are left out only while this minimum is on.")
                Picker("Sort by", selection: $screenDraft.criteria.sort) {
                    ForEach(SavedCompanyScreen.Sort.allCases, id: \.self) { sort in Text(sort.rawValue).tag(sort) }
                }.font(.kea(.subheadline))
            }.padding(20).readableWidth()
        }
        .canvasBackground().scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            KeaPanelBar(title: screens.contains { $0.id == screenDraft.id } ? "Edit screen" : "New screen", close: close)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Save screen") {
                var updated = screens
                var entry = screenDraft
                entry.name = entry.trimmedName
                if let index = updated.firstIndex(where: { $0.id == entry.id }) { updated[index] = entry }
                else { updated.append(entry) }
                guard let data = try? JSONEncoder().encode(updated) else { return }
                screenData = data
                select(.saved(entry.id))
                close()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(screenDraft.trimmedName.isEmpty || screenDraft.hasDuplicateName(in: screens))
            .padding(.horizontal, 20).padding(.vertical, 8).readableWidth()
            .background(Palette.canvas.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Hairline() }
        }
    }

    private func threshold(_ title: String, value: Binding<Int?>, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: Binding(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? 0 : nil }))
            if let current = value.wrappedValue {
                Stepper("\(current)%", value: Binding(get: { value.wrappedValue ?? 0 }, set: { value.wrappedValue = $0 }),
                        in: -100...500, step: 5)
            }
            if let note { Text(note).font(.kea(.caption)).foregroundStyle(Palette.muted) }
        }.font(.kea(.subheadline))
    }

    private func screenRow(_ company: ResearchCompany) -> some View {
        let data = figures(company.symbol)
        let chosen = selections.contains(company.symbol)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(company.symbol).font(.kea(.headline))
                Text(company.displayName).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if let data {
                    (Text("\(formatPercent(data.growth, signed: true)) revenue growth YoY").foregroundStyle(data.growth.map(ChangeTint.forFraction) ?? Palette.muted)
                     + Text(" · \(demo ? data.period : ResearchDate.display(data.period))").foregroundStyle(Palette.muted))
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    if filterReadsCash {
                        Text(data.cash.ratio.map { "\(formatPercent($0)) free cash flow margin\(demo ? " · fictional" : "")" }
                             ?? "Free cash flow margin unavailable")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                } else if finished {
                    Text("No reported revenue for this period").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            Spacer()
            Button(chosen ? "Remove" : "Compare") {
                if chosen { selections.removeAll { $0 == company.symbol } }
                else { selections.append(company.symbol) }
            }.font(.kea(.footnote, weight: .semibold))
                .disabled(!chosen && (selections.count >= comparisonLimit || data == nil))
                .accessibilityLabel("\(chosen ? "Remove" : "Compare") \(company.symbol)")
        }.frame(minHeight: 48)
    }

    private var filterReadsCash: Bool {
        if case .preset(let preset) = filter { return preset == .cashPositive }
        return selectedScreen?.criteria.usesCashGeneration == true
    }

    private func formatPercent(_ value: Decimal?, signed: Bool = false) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1))
        return value?.formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style) ?? "—"
    }

    private var comparisonTable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(selections.count == 1 ? "Choose one more company to compare" : "Comparison").font(.kea(.headline))
            if selections.count == 1, let ticker = selections.first, chipPeers.contains(ticker) {
                let supported = Set(companies.map(\.symbol))
                let peers = chipPeers.filter { $0 != ticker && supported.contains($0) && figures($0) != nil }
                if !peers.isEmpty {
                    Button("Add \(peers.joined(separator: " and "))") { selections.append(contentsOf: peers) }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            if selections.count >= 2 && selections.contains(where: { figures($0) != nil }) {
                Button("Export comparison CSV") {
                    let rows = selections.map { (ticker: $0, figures: figures($0)) }
                    exportDocument = ComparisonCSVDocument(text: CompanyComparisonExport.csv(period: period, sample: demo, rows: rows))
                    exporting = true
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            if selections.count == comparisonLimit {
                Text("\(comparisonLimit) companies selected").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                    GridRow {
                        Text("Company").font(.kea(.caption))
                        ForEach(selections, id: \.self) { ticker in
                            Button { selections.removeAll { $0 == ticker } } label: {
                                Label(ticker, systemImage: "xmark").font(.kea(.subheadline, weight: .semibold))
                            }.accessibilityLabel("Remove \(ticker) from comparison")
                        }
                    }
                    valueRow("Period ending") { demo ? $0.period : ResearchDate.display($0.period) }
                    valueRow("Revenue") { "\($0.currency) \($0.revenue.formatted(.number.notation(.compactName).precision(.fractionLength(0...2))))" }
                    readingRow("Growth YoY") { figures in
                        Text(formatPercent(figures.growth, signed: true))
                            .foregroundStyle(figures.growth.map(ChangeTint.forFraction) ?? Palette.muted)
                    }
                    valueRow("Operating margin") { formatPercent($0.operatingMargin) }
                    valueRow("Free cash flow margin") { figures in
                        figures.cash.ratio.map { formatPercent($0) + (figures.cash.margin?.sample == true ? " (fictional)" : "") } ?? "Unavailable"
                    }
                    valueRow("Diluted EPS") { figures in
                        switch figures.eps {
                        case .success(let eps):
                            let amount = "\(eps.currency) \(eps.value.formatted(.number.precision(.fractionLength(2...4))))"
                            return eps.basis == figures.basis ? amount : "\(amount) (\(eps.basis))"
                        case .failure(let missing): return missing.short
                        }
                    }
                    readingRow("EPS vs prior year") { figures in
                        guard case .success(let eps) = figures.eps else { return Text("—").foregroundStyle(Palette.muted) }
                        guard let prior = eps.prior else { return Text("No comparable prior").foregroundStyle(Palette.muted) }
                        let change = prior.change.formatted(.number.precision(.fractionLength(2...4))
                            .sign(strategy: .always(includingZero: false)).locale(locale))
                        let relative = ChangeMagnitude.relativePercent(change: prior.change, baseline: prior.value)
                        return ChangeTint.amountAndRate(change, change: prior.change, relativePercent: relative, locale: locale)
                            + Text(" from \(prior.value.formatted(.number.precision(.fractionLength(2...4)).locale(locale))) (\(ResearchDate.display(prior.periodEnd)))")
                    }
                    valueRow("Basis") { $0.basis }
                    if !samplePreview {
                        GridRow {
                            Text("Details").font(.kea(.caption))
                            ForEach(selections, id: \.self) { ticker in Button("Financials") { openFinancials(ticker, period) } }
                        }
                    }
                    if !demo {
                        GridRow {
                            Text("Source").font(.kea(.caption))
                            ForEach(selections, id: \.self) { ticker in
                                if let url = figures(ticker)?.filing {
                                    CompactSECFilingLink(title: "Filing", url: url)
                                        .accessibilityLabel("\(ticker) original SEC filing")
                                        .accessibilityIdentifier("comparison.source.\(ticker)")
                                } else { Text("—") }
                            }
                        }
                        GridRow {
                            Text("EPS filings").font(.kea(.caption))
                            ForEach(selections, id: \.self) { ticker in
                                let data = figures(ticker)
                                if case .success(let eps) = data?.eps {
                                    VStack(alignment: .leading, spacing: 6) {
                                        if let url = data?.epsSource { CompactSECFilingLink(title: "Current EPS", url: url) }
                                        else { Text("Same filing").foregroundStyle(Palette.muted) }
                                        if let prior = eps.prior, prior.source != eps.source {
                                            CompactSECFilingLink(title: "Prior-year EPS", url: prior.source)
                                        }
                                    }
                                } else { Text("—") }
                            }
                        }
                        GridRow {
                            Text("Cash flow source").font(.kea(.caption))
                            ForEach(selections, id: \.self) { ticker in
                                let data = figures(ticker)
                                if let url = data?.cash.margin?.source {
                                    if url == data?.filing { Text("Same filing").foregroundStyle(Palette.muted) }
                                    else { CompactSECFilingLink(title: "Cash flow", url: url) }
                                } else { Text("—") }
                            }
                        }
                    }
                }.font(.kea(.subheadline)).padding(.vertical, 4)
            }
            cashNotes
            epsNotes
            if period == .quarterly && !demo && selections.count >= 2 {
                QuarterlyGrowthComparison(rows: selections.map { QuarterlyGrowthComparison.Row(ticker: $0, growth: figures($0)?.quarterlyGrowth) },
                                          loading: !currentReportsFinished)
            }
        }
    }

    /// Show the source basis for each figure and explain missing periods.
    @ViewBuilder private var epsNotes: some View {
        let notes = selections.compactMap { ticker -> String? in
            guard case .failure(let missing)? = figures(ticker)?.eps, missing != .sample else { return nil }
            return "\(ticker): \(missing.rawValue)"
        }
        if selections.contains(where: { if case .success = figures($0)?.eps { return true } else { return false } }) || !notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("The change uses the same company's diluted EPS series for a comparable period one year earlier.")
                ForEach(notes, id: \.self) { Text($0) }
            }.font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    /// Why a selected company has no free cash flow margin, and how present margins were calculated.
    @ViewBuilder private var cashNotes: some View {
        let notes = selections.compactMap { ticker in figures(ticker).flatMap { $0.cash.reason }.map { "\(ticker): \($0.text)" } }
        if selections.contains(where: { figures($0)?.cash.margin != nil }) || !notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free cash flow margin is operating cash flow less capital expenditure, divided by revenue, all from the same filing, period, currency and basis.")
                ForEach(notes, id: \.self) { Text($0) }
            }.font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    private func valueRow(_ title: String, value: @escaping (ComparisonFigures) -> String) -> some View {
        readingRow(title) { Text(value($0)) }
    }

    private func readingRow(_ title: String, value: @escaping (ComparisonFigures) -> Text) -> some View {
        GridRow {
            Text(title).font(.kea(.caption)).foregroundStyle(Palette.muted)
            ForEach(selections, id: \.self) { ticker in
                (figures(ticker).map(value) ?? Text("—").foregroundStyle(Palette.muted)).monospacedDigit()
            }
        }
    }

    @MainActor private func load(_ request: LoadKey) async {
        guard request == loadKey else { return }
        guard let session = request.session else {
            if request.demo {
                reports = [:]
                reportSession = nil
                finished = true
                return
            }
            if reportSession != nil {
                reports = [:]
                reportSession = nil
            }
            finished = false
            let candidates = request.companies
            let read = Task.detached(priority: .userInitiated) {
                var covered: [ResearchCompany] = []
                var figures: [String: [Period: ComparisonFigures]] = [:]
                for company in candidates {
                    if Task.isCancelled { break }
                    let history = IncludedFinancialHistory.recent(for: company)
                    let supplemental = CompanyLatestReport.includedSupplemental(for: company)
                    guard history != nil || supplemental != nil else { continue }
                    covered.append(company)
                    figures[company.symbol] = Self.comparisonSeries(for: company, history: history, supplemental: supplemental)
                }
                return (covered, figures)
            }
            let (covered, figures) = await withTaskCancellationHandler {
                await read.value
            } onCancel: {
                read.cancel()
            }
            guard !Task.isCancelled, request == loadKey else { return }
            let available = Set(covered.map(\.symbol))
            privateSelections.removeAll { !available.contains($0) }
            includedCompanies = covered
            reports = figures
            finished = true
            return
        }
        if reportSession != session {
            reports = [:]
            reportSession = session
        }
        finished = false
        let selected = Set(selections)
        let priority = selected.isDisjoint(with: chipPeers) ? selected : selected.union(chipPeers)
        let ordered = request.companies.filter { priority.contains($0.symbol) }
            + request.companies.filter { !priority.contains($0.symbol) }
        await withTaskGroup(of: (String, [Period: ComparisonFigures]).self) { group in
            var pending = ordered.makeIterator()
            for _ in 0..<2 {
                if let company = pending.next() {
                    group.addTask { @MainActor in (company.symbol, await comparisonReports(for: company)) }
                }
            }
            for await (ticker, series) in group {
                guard !Task.isCancelled, request == loadKey else {
                    group.cancelAll()
                    return
                }
                reports[ticker] = series
                if let next = pending.next() {
                    group.addTask { @MainActor in (next.symbol, await comparisonReports(for: next)) }
                }
            }
        }
        if !Task.isCancelled, request == loadKey { finished = true }
    }

    @MainActor private func comparisonReports(for company: ResearchCompany) async -> [Period: ComparisonFigures] {
        let history: OwnerFinancialHistory?
        if let extended = try? await owner.readFinancialHistory(for: company, depth: .extended), extended.status == .available {
            history = extended
        } else {
            history = try? await owner.readFinancialHistory(for: company)
        }
        let supplemental = await owner.supplementalReport(for: company)
        return Self.comparisonSeries(for: company, history: history, supplemental: supplemental)
    }

    nonisolated private static func comparisonSeries(for company: ResearchCompany, history: OwnerFinancialHistory?,
                                                    supplemental: CompanyLatestReport?) -> [Period: ComparisonFigures] {
        var result: [Period: ComparisonFigures] = [:]
        for period in Period.allCases {
            result[period] = history.flatMap { ComparisonFigures(history: $0, quarterly: period == .quarterly, company: company) }
        }
        if let supplemental {
            let period: Period = supplemental.quarterly ? .quarterly : .annual
            if supplemental.current.end > (result[period]?.period ?? "") {
                var replacement = ComparisonFigures(report: supplemental)
                // The quarterly history still comes from the same issuer's Financials receipt.
                replacement.quarterlyGrowth = result[period]?.quarterlyGrowth
                result[period] = replacement
            }
        }
        return result
    }
}

/// Side-by-side figures for a company and a listed peer, annual or quarterly.
struct ListedPeerComparison: View {
    let company: ResearchCompany
    let startingPeriod: ReportedScreenPeriod
    private let exact: SECListing?
    private let suggestedPeer: SECListing?
    private let openingQuarter: SECPeerComparison.QuarterlyRelease?
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var phase: Phase = .checking
    @State private var checked: (session: UUID, receipt: SECListingDetailReceipt, revision: UUID)?
    @State private var attempt = 0

    private enum Phase { case checking, available, unavailable, failed }

    init(company: ResearchCompany, startingPeriod: ReportedScreenPeriod = .annual) {
        self.company = company
        self.startingPeriod = startingPeriod
        exact = nil
        suggestedPeer = nil
        openingQuarter = nil
    }

    init(listing: SECListing, suggestedPeer: SECListing? = nil, startingPeriod: ReportedScreenPeriod,
         openingQuarter: SECPeerComparison.QuarterlyRelease? = nil) {
        company = .init(symbol: listing.symbol, name: listing.name, cik: listing.cik)
        self.startingPeriod = startingPeriod
        exact = listing
        self.suggestedPeer = suggestedPeer
        self.openingQuarter = openingQuarter
    }

    private var included: SECListing? {
        IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik, exchange: exact?.exchange)
    }

    private var verified: SECListingDetailReceipt? {
        owner.isConnected && checked?.session == owner.sessionID ? checked?.receipt : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let receipt = verified
                let listing = receipt?.listing ?? included ?? (openingQuarter == nil ? nil : exact)
                if let listing {
                    SECPeerComparisonSection(first: listing, firstReceipt: receipt,
                                             firstReceiptRevision: receipt == nil ? nil : checked?.revision, suggestedPeer: suggestedPeer,
                                             startingPeriod: startingPeriod,
                                             connectsToDirectory: true, openingQuarter: openingQuarter)
                        .id(listing.id)
                } else if owner.isConnected && phase == .checking {
                    ProgressView("Reading \(company.symbol) SEC records")
                } else {
                    Text("SEC listing figures for \(company.symbol) are unavailable.").foregroundStyle(Palette.muted)
                }
                if owner.isConnected && (phase == .failed || phase == .unavailable) {
                    if listing != nil {
                        Text("Couldn’t refresh \(company.symbol). Showing available filed figures.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Compare \(company.symbol)").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(exact?.id ?? company.id)|\(attempt)") { await readAnchor() }
    }

    private func readAnchor() async {
        phase = .checking
        guard owner.isConnected else { return }
        let session = owner.sessionID
        do {
            let listing: SECListing
            if let known = verified?.listing ?? exact ?? included {
                listing = known
            } else {
                let search = try await owner.searchSECListings(company.symbol)
                try Task.checkCancellation()
                guard session == owner.sessionID, let search, search.status == .available else { phase = .failed; return }
                let matches = search.listings.filter { $0.symbol == company.symbol && $0.cik == company.cik }
                guard matches.count == 1, let match = matches.first else { phase = .unavailable; return }
                listing = match
            }
            let result = try await owner.readSECListing(listing)
            try Task.checkCancellation()
            guard session == owner.sessionID else { return }
            guard let result, result.financialsRetrievedAt != nil else { phase = .unavailable; return }
            checked = (session, result, UUID())
            phase = .available
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled && session == owner.sessionID { phase = .failed }
        }
    }
}

/// Quarterly revenue growth for the compared companies, each on its own real quarter-end dates.
/// Values come only from each company's validated receipt; nothing is aligned, interpolated or ranked.
private struct QuarterlyGrowthComparison: View {
    struct Row: Identifiable, Equatable {
        let ticker: String
        let growth: QuarterlyRevenueGrowth?
        var id: String { ticker }
    }
    private struct Selection: Equatable { let ticker: String; let pointID: String }
    private struct Plotted: Identifiable {
        let ticker: String
        let segment: String
        let point: QuarterlyRevenueGrowth.Point
        var id: String { ticker + point.id }
    }

    let rows: [Row]
    let loading: Bool
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: Selection?
    @State private var chartDate: Date?

    private static let colors: [Color] = [Palette.focus, Palette.caution, Palette.ink, Palette.muted]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quarterly revenue growth").font(.kea(.headline)).accessibilityAddTraits(.isHeader)
            Text("Each company's standalone fiscal quarter against the same quarter a year earlier, from its own SEC filings. Quarter ends differ by company; gaps are quarters without a comparable figure.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let plotted = Self.plotted(rows)
            if !plotted.isEmpty && !typeSize.isAccessibilitySize { chart(plotted) }
            ForEach(rows) { row in companyLine(row) }
            if let selection, let row = rows.first(where: { $0.ticker == selection.ticker }),
               let point = row.growth?.points.first(where: { $0.id == selection.pointID }), let growth = row.growth {
                detail(ticker: row.ticker, growth: growth, point: point)
            }
        }
        .onChange(of: rows.map(\.ticker)) { _, _ in selection = nil; chartDate = nil }
    }

    /// Consecutive quarters (77–105 days apart) share a line segment; a missing quarter breaks the line.
    private static func plotted(_ rows: [Row]) -> [Plotted] {
        rows.flatMap { row -> [Plotted] in
            guard let points = row.growth?.points else { return [] }
            var segment = 0
            return points.enumerated().map { index, point in
                if index > 0 {
                    let gap = point.endDate.timeIntervalSince(points[index - 1].endDate) / 86_400
                    if !(77...105).contains(gap) { segment += 1 }
                }
                return Plotted(ticker: row.ticker, segment: "\(row.ticker)#\(segment)", point: point)
            }
        }
    }

    private func chart(_ plotted: [Plotted]) -> some View {
        let tickers = rows.filter { $0.growth != nil }.map(\.ticker)
        return Chart {
            RuleMark(y: .value("No change", 0)).foregroundStyle(Palette.hairline)
            ForEach(plotted) { item in
                let percent = NSDecimalNumber(decimal: item.point.percent).doubleValue
                LineMark(x: .value("Quarter ended", item.point.endDate), y: .value("Growth", percent), series: .value("Segment", item.segment))
                    .foregroundStyle(by: .value("Company", item.ticker))
                PointMark(x: .value("Quarter ended", item.point.endDate), y: .value("Growth", percent))
                    .foregroundStyle(by: .value("Company", item.ticker))
                    .symbolSize(selection == Selection(ticker: item.ticker, pointID: item.point.id) ? 90 : 30)
            }
            if let chartDate { RuleMark(x: .value("Selected", chartDate)).foregroundStyle(Palette.faint) }
        }
        .chartForegroundStyleScale(domain: tickers, range: Array(Self.colors.prefix(max(tickers.count, 1))))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Palette.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text("\(amount.formatted(.number.precision(.fractionLength(0))))%") }
                }.foregroundStyle(Palette.muted)
            }
        }
        .chartLegend(position: .top, alignment: .leading)
        .chartXSelection(value: $chartDate)
        .onChange(of: chartDate) { _, date in
            guard let date else { return }
            // The nearest actual quarter end across the companies; never an interpolated value.
            let nearest = plotted.min { abs($0.point.endDate.timeIntervalSince(date)) < abs($1.point.endDate.timeIntervalSince(date)) }
            if let nearest { selection = Selection(ticker: nearest.ticker, pointID: nearest.point.id) }
        }
        .frame(height: 190)
        // The list below gives every value, date and filing; the chart is a visual summary.
        .accessibilityHidden(true)
    }

    @ViewBuilder private func companyLine(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.ticker).font(.kea(.subheadline, weight: .semibold))
                if let growth = row.growth { Text("\(growth.currency) · \(growth.basis)").font(.kea(.caption)).foregroundStyle(Palette.muted) }
            }
            if let growth = row.growth {
                trendText(growth).font(.kea(.footnote)).fixedSize(horizontal: false, vertical: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(growth.points.reversed()) { point in
                            FilterChip(title: "\(ResearchDate.display(point.end)) \(QuarterlyRevenueGrowth.percentText(point.percent, locale: locale))",
                                       isSelected: selection == Selection(ticker: row.ticker, pointID: point.id)) {
                                selection = Selection(ticker: row.ticker, pointID: point.id)
                            }
                            .accessibilityLabel("\(row.ticker), quarter ended \(ResearchDate.display(point.end)), \(QuarterlyRevenueGrowth.percentText(point.percent, locale: locale)) year over year")
                        }
                    }
                }
            } else {
                Text(loading ? "Reading filings…" : "No comparable standalone quarters in the loaded filings.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 4)
    }

    private func trendText(_ growth: QuarterlyRevenueGrowth) -> Text {
        guard let result = growth.trend else {
            return Text(growth.points.count < 2 ? "One comparable quarter; not enough to show a trend."
                : "The latest two comparable quarters aren't consecutive, so no trend is shown.")
        }
        let from = QuarterlyRevenueGrowth.percentText(result.previous.percent, locale: locale)
        let to = QuarterlyRevenueGrowth.percentText(result.latest.percent, locale: locale)
        let word = switch result.trend { case .accelerated: "Accelerated"; case .slowed: "Slowed"; case .unchanged: "Unchanged" }
        return Text("\(word): ") + Text(from).foregroundStyle(ChangeTint.forPercent(result.previous.percent))
            + Text(" → ") + Text(to).foregroundStyle(ChangeTint.forPercent(result.latest.percent))
            + Text(" (quarters ended \(ResearchDate.display(result.previous.end)) and \(ResearchDate.display(result.latest.end)))")
    }

    private func detail(ticker: String, growth: QuarterlyRevenueGrowth, point: QuarterlyRevenueGrowth.Point) -> some View {
        func amount(_ value: Decimal) -> String {
            "\(growth.currency) \(value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))"
        }
        let change = point.revenue - point.priorRevenue
        let percent = QuarterlyRevenueGrowth.percentText(point.percent, locale: locale)
        let movement = ChangeTint.paired(amount: DigestReportedFigures.signedAmount(change, currency: growth.currency, locale: locale)?.text,
                                         percent: percent, amountChange: change, percentChange: point.percent)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(ticker) · quarter ended \(ResearchDate.display(point.end))").font(.kea(.subheadline, weight: .semibold))
            Text("\(ResearchDate.display(point.start)) to \(ResearchDate.display(point.end)): \(amount(point.revenue))")
                .font(.kea(.footnote)).monospacedDigit()
            Text("\(ResearchDate.display(point.priorStart)) to \(ResearchDate.display(point.priorEnd)): \(amount(point.priorRevenue))")
                .font(.kea(.footnote)).monospacedDigit()
            (movement + Text(" year over year · \(growth.basis)").foregroundStyle(Palette.muted))
                .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
            if point.filing == point.priorFiling {
                CompactSECFilingLink(title: "Original filing (both quarters)", url: point.filing)
            } else {
                CompactSECFilingLink(title: "Quarter filing", url: point.filing)
                CompactSECFilingLink(title: "Prior-year quarter filing", url: point.priorFiling)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// The CSV file handed to the system exporter.
private struct ComparisonCSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    private let data: Data

    init(text: String) { data = Data(text.utf8) }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}


// MARK: - Insider transactions (sec-insider-history-v1)

/// A curated company's insider transactions: its exact SEC listing is confirmed first (same ticker and CIK),
/// so another share class or issuer is never read in its place.
struct CompanyInsiderTransactionsView: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var attempt = 0
    @State private var result: (key: String, listing: SECListing?, failed: Bool)?

    private var key: String { "\(owner.sessionID)|\(owner.isConnected)|\(company.symbol)|\(company.cik)|\(attempt)" }

    var body: some View {
        Group {
            if let result, result.key == key, let listing = result.listing {
                SECInsiderTransactionsView(listing: listing)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(company.displayName).font(.kea(.headline))
                        if !owner.isConnected {
                            SectionStatusView(status: .unavailable, title: "Insider transactions",
                                              message: "Connect your private desk to read SEC ownership filings for this company.")
                        } else if let result, result.key == key {
                            SectionStatusView(status: .unavailable, title: "Insider transactions",
                                              message: result.failed ? "The SEC listing couldn’t be checked."
                                                  : "Kea couldn’t confirm this company’s exact SEC listing, so no ownership filings were read.")
                            Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                        } else {
                            ProgressView("Confirming the SEC listing")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
                }
                .canvasBackground().navigationTitle("Insider transactions").navigationBarTitleDisplayMode(.inline)
            }
        }
        .task(id: key) {
            let requested = key
            guard owner.isConnected else { return }
            do {
                let listing = try await owner.exactListing(for: company)
                guard !Task.isCancelled, requested == key else { return }
                result = (requested, listing, false)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, requested == key else { return }
                result = (requested, nil, true)
            }
        }
    }
}

/// As-filed SEC Form 4 purchases and sales for one exact listing, read only when this screen opens.
struct SECInsiderTransactionsView: View {
    let listing: SECListing
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var filter = SECInsiderText.Filter.all
    @State private var retry = 0
    @State private var result: (request: Request, phase: Phase)?

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let listing: SECListing
        let retry: Int
    }

    private enum Phase { case loaded(SECInsiderHistory), missing, failed }

    private var request: Request { .init(session: owner.sessionID, connected: owner.isConnected, listing: listing, retry: retry) }
    private var phase: Phase? { result.flatMap { $0.request == request ? $0.phase : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(listing.name).font(.kea(.headline)).fixedSize(horizontal: false, vertical: true)
                Text("\(listing.symbol) · \(listing.exchange) · CIK \(listing.cik)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                Text("Company insiders’ purchases and sales as reported on SEC Form 4. Each row identifies the security named in the filing.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Hairline()
                if !owner.isConnected {
                    SectionStatusView(status: .unavailable, title: "Insider transactions",
                                      message: "Connect Kea to read SEC ownership filings.")
                } else {
                    switch phase {
                    case nil: ProgressView("Reading SEC ownership filings")
                    case .missing?: noSource
                    case .failed?:
                        SectionStatusView(status: .unavailable, title: "Insider transactions", message: "SEC ownership filings couldn’t be read.")
                        Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                    case .loaded(let history)?:
                        if history.status == .unavailable { noSource } else { content(history) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Insider transactions").navigationBarTitleDisplayMode(.inline)
        .refreshable { retry += 1 }
        .task(id: request) {
            let key = request
            guard key.connected else { return }
            do {
                let history = try await owner.readListingInsider(key.listing)
                guard !Task.isCancelled, key == request else { return }
                result = (key, history.map(Phase.loaded) ?? .missing)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, key == request else { return }
                result = (key, .failed)
            }
        }
    }

    /// No private ownership source: says so without implying any data exists on this device.
    private var noSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionStatusView(status: .unavailable, title: "Insider transactions",
                              message: "SEC ownership history is unavailable on this connection.")
            Link("About the SEC data sets", destination: URL(string: "https://www.sec.gov/data-research/sec-markets-data/insider-transactions-data-sets")!)
                .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44, alignment: .leading)
        }
    }

    @ViewBuilder private func content(_ history: SECInsiderHistory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SECInsiderText.coverage(history, clock: { ResearchDate.displayWithTimeZone($0) }), id: \.self) { line in
                Text(line).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("insider.coverage")
        if history.transactions.isEmpty {
            Text("No Form 4 purchases or sales were reported for this issuer in this source window.")
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            Picker("Transaction type", selection: $filter) {
                ForEach(SECInsiderText.Filter.allCases) { option in
                    Text("\(option.rawValue) (\(history.transactions.filter(option.includes).count))").tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("insider.filter")
            let rows = history.transactions.filter(filter.includes)
            if rows.isEmpty {
                Text(filter == .purchases ? "No purchases in this window." : "No sales in this window.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            }
            ForEach(rows) { row in
                transaction(row)
                Hairline()
            }
        }
    }

    @ViewBuilder private func transaction(_ row: SECInsiderHistory.Transaction) -> some View {
        let original = listing.originalURL(row.filing.sourceUrl, accession: row.filing.accession)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(SECInsiderText.kind(row)).font(.kea(.headline))
                Spacer(minLength: 8)
                Text("\(amount(row.shares)) shares").font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
            }
            Text(SECInsiderText.reporters(row)).font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
            let roles = row.reportingOwners.compactMap(SECInsiderText.role)
            if !roles.isEmpty {
                Text(roles.joined(separator: " · ")).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("Transaction \(ResearchDate.display(row.transactionDate)) · Reported \(ResearchDate.display(row.filing.filedAt))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            Text(row.securityTitle).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let details = [SECInsiderText.price(row), row.sharesAfter.map { "\(amount($0)) shares afterward" }, SECInsiderText.ownership(row)].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(SECInsiderText.flags(row), id: \.self) { flag in
                Text(flag).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            if let original {
                CompactSECFilingLink(title: "Original Form \(row.filing.form)\(row.hasFootnotes ? " and footnotes" : "")", url: original)
            }
            Text(SECInsiderText.source(row)).font(.kea(.caption2)).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insider.row.\(row.id)")
    }

    /// The as-filed decimal with grouping; never a currency.
    private func amount(_ raw: String) -> String {
        guard let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        return value.formatted(.number.precision(.fractionLength(0...12)).locale(locale))
    }
}

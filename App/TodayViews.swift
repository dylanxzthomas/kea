//
//  TodayViews.swift
//  Kea
//
//  The Today tab: summary, the latest filing from the private desk (`TodayFilingModel` /
//  `TodayFilingCard`, from the owner filing watch), corporate transactions, the watchlist (owner-connected
//  `PrivateWatchlistSection`, or followed companies with bundled revenue figures), followed exact
//  listings, market moves, news entry, and the public feed list with filters. Data comes from
//  ResearchStore, OwnerResearchStore, bundled IncludedFinancials and UserDefaults watchlists. The
//  FOUNDATION blocks are extracted by test scripts.
//  Design: docs/ui/today-and-updates.md
//  Design: docs/design/monitoring-and-alerts.md
//

import SwiftUI

// BEGIN FOUNDATION FOLLOWED ROWS
/// Signed-out Today keeps one watchlist: every followed company the directory knows, whether
/// or not an included figure qualifies, then exact listings followed on this device or through
/// the connected service that aren't already listed. Selection only; nothing is fetched here.
enum FollowedRows {
    /// Followed directory companies, in directory order. A ticker with no known issuer is skipped.
    static func companies(following symbols: Set<String>, directory: [ResearchCompany]) -> [ResearchCompany] {
        var seen = Set<String>()
        return directory.filter { symbols.contains($0.symbol) && !$0.cik.isEmpty && seen.insert("\($0.cik):\($0.symbol)").inserted }
    }

    /// One row per issuer and ticker. Another share class of the same issuer keeps its own row.
    static func extraListings(_ listings: [SECListing], shown: [ResearchCompany]) -> [SECListing] {
        let primary = Set(shown.map { "\($0.cik):\($0.symbol)" })
        var seen = Set<String>()
        return listings.filter { !primary.contains("\($0.cik):\($0.symbol)") && seen.insert($0.id).inserted }
    }

    /// Table order. Revenue is not a sort key: followed companies report in different currencies.
    enum Sort: String, CaseIterable, Identifiable {
        case followed, company, period, change
        var id: String { rawValue }
        var title: String {
            switch self {
            case .followed: "Followed order"
            case .company: "Company A–Z"
            case .period: "Latest period"
            case .change: "Year-over-year change"
            }
        }
    }

    struct Figure: Equatable {
        let symbol: String
        let name: String
        let periodEnd: String?
        let change: Decimal?
    }

    /// Today's "Top growth" glance (Robinhood's Top mover, on verified filed figures): the followed
    /// company with the largest year-over-year change, only when at least two have one to compare.
    static func topGrowth(_ rows: [Figure]) -> Figure? {
        let changed = rows.filter { $0.change != nil }
        guard changed.count >= 2 else { return nil }
        return order(changed, by: .change).first.map { changed[$0] }
    }

    /// Indices into `rows` in display order. Rows without the sorted value go last, in followed order.
    static func order(_ rows: [Figure], by sort: Sort) -> [Int] {
        let indices = Array(rows.indices)
        switch sort {
        case .followed:
            return indices
        case .company:
            return indices.sorted {
                let left = rows[$0].name.lowercased(), right = rows[$1].name.lowercased()
                return left != right ? left < right : rows[$0].symbol < rows[$1].symbol
            }
        case .period:
            return indices.sorted { a, b in
                switch (rows[a].periodEnd, rows[b].periodEnd) {
                case let (x?, y?): return x != y ? x > y : a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return a < b
                }
            }
        case .change:
            return indices.sorted { a, b in
                switch (rows[a].change, rows[b].change) {
                case let (x?, y?): return x != y ? x > y : a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return a < b
                }
            }
        }
    }
}
// END FOUNDATION FOLLOWED ROWS

// MARK: - Today screen

/// Feed filter chips; the choice is kept per scene in SceneStorage (`today.filter`).
enum TodayFilter: String, CaseIterable, Identifiable {
    case all = "All", unread = "Unread", filings = "Filings", earnings = "Earnings", updates = "Updates"
    var id: String { rawValue }

    func matches(_ brief: ResearchBrief, isRead: Bool) -> Bool {
        switch self {
        case .all: true
        case .unread: !isRead
        case .filings: brief.kindValue == .filing
        case .earnings: brief.kindValue == .earnings
        case .updates: brief.kindValue == .companyUpdate
        }
    }
}

/// Root of the Today tab. Restores the reader's scroll position, refreshes the private filing card, and
/// switches between watched companies (connected owner) and followed companies (public/sample).
struct TodayView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @SceneStorage("today.filter") private var filterRaw = TodayFilter.all.rawValue
    @State private var scrollAnchor: String?
    @State private var restoredAnchor = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Off until the owner opens the private desk from Settings. Private drafts are never feed items.
    @AppStorage("owner.showOnToday") private var showOwnerDesk = false
    @AppStorage(PrivateWatchlistSelection.storageKey) private var privateWatchlist = Data()
    @AppStorage(IncludedListingWatchlist.storageKey) private var exactWatchlist = Data()
    /// The connected private desk's newest automatic SEC update. Never a feed item or a sample.
    @StateObject private var latestFiling = TodayFilingModel()
    @State private var filingRefresh = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("kea.today.followed.layout") private var followedLayout = "rows"
    @AppStorage("kea.today.followed.sort") private var followedSortRaw = FollowedRows.Sort.followed.rawValue
    @State private var includedRevenue: (scope: IncludedWatchlistScope, values: [ResearchCompany: WatchlistRevenue])?

    private struct IncludedWatchlistScope: Equatable {
        let companies: [ResearchCompany]
        let day: String

        nonisolated func read(now: Date) -> [ResearchCompany: WatchlistRevenue] {
            Dictionary(companies.compactMap { company in
                WatchlistRevenue.included(for: company, now: now).map { (company, $0) }
            }, uniquingKeysWith: { first, _ in first })
        }
    }

    private var includedScope: IncludedWatchlistScope? {
        guard !showsWatchedCompanies, store.mode != .demo else { return nil }
        let companies = FollowedRows.companies(following: store.symbols, directory: store.companies)
        return companies.isEmpty ? nil : .init(companies: companies, day: InvestorDigest.day(.now))
    }

    /// Changes only when Today's kind of content changes (setup, loading, failure, empty, items),
    /// so loading-to-content fades in while routine updates such as read state don't move content.
    private var contentState: String {
        if privateDeskOnly { return "watched-companies" }
        if store.symbols.isEmpty { return "no-companies" }
        if store.mode == nil { return "no-source" }
        if store.items.isEmpty {
            switch store.phase {
            case .loading: return "loading"
            case .failed: return "failed"
            default: return store.warnings.isEmpty ? "up-to-date" : "empty-with-notes"
            }
        }
        return filtered.isEmpty ? "filter-empty" : "items"
    }

    private var filter: TodayFilter { TodayFilter(rawValue: filterRaw) ?? .all }
    private var filtered: [ResearchBrief] { store.items.filter { filter.matches($0, isRead: store.isRead($0.id)) } }
    private var filterBinding: Binding<TodayFilter> { Binding(get: { filter }, set: { filterRaw = $0.rawValue }) }
    private var showsWatchedCompanies: Bool { PrivateWatchlistSelection.isActive(connected: owner.isConnected, mode: store.mode) }
    private var privateDeskOnly: Bool { owner.isConnected && store.mode == nil }
    private var quotedWatchlist: [ResearchCompany] {
        if store.mode == .demo { return store.companies.filter { store.isFollowing($0.symbol) } }
        guard showsWatchedCompanies else { return [] }
        return PrivateWatchlistSelection.load(privateWatchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }
    private var watchlistFilings: [TodayFiling] {
        guard showsWatchedCompanies else { return [] }
        return latestFiling.highlights(companies: owner.companies, followed: quotedWatchlist, session: owner.sessionID)
    }

    private var transactionIssuers: Set<String> {
        let directory = showsWatchedCompanies ? quotedWatchlist : store.followedCompanies
        let local = IncludedListingWatchlist.listings(from: exactWatchlist).map(\.cik)
        let connected = owner.currentListingWatch?.results.map(\.listing.cik) ?? []
        return Set(directory.map(\.cik) + local + connected)
    }

    var body: some View {
        let included = includedScope
        let figures = includedRevenue.flatMap { $0.scope == included ? $0.values : nil }
        let rows = (included?.companies ?? []).map { ($0, figures?[$0]) }
        let watchlist = quotedWatchlist
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                let filings = watchlistFilings
                VStack(alignment: .leading, spacing: 14) {
                    TodayHeader()
                        // Always present, so the read is tied to Today itself and not to the card it may show.
                        .background { TodayFilingReader(model: latestFiling, enabled: showsWatchedCompanies, refreshToken: filingRefresh) }
                    KeaTodayTake()
                    if !store.items.isEmpty { TodaySummary(items: store.items, unread: store.items.filter { !store.isRead($0.id) }.count) }
                    if store.mode != .demo { CorporateTransactionEntry(issuers: transactionIssuers) }
                    TodayFilingSection(filings: filings, notRefreshed: latestFiling.notRefreshed)
                    TodayGlanceStrip(showsWatchlistTools: store.mode != .demo,
                                     topGrowth: topGrowth(rows))
                    if !watchlist.isEmpty {
                        WatchlistMarketMoves(companies: watchlist, sample: store.mode == .demo, refresh: filingRefresh)
                    }
                    if showsWatchedCompanies { watchedCompanies }
                    else if store.mode != .demo { includedWatchlist(rows, finished: figures != nil) }
                    if store.mode != .demo {
                        let shown = showsWatchedCompanies ? watchlist : included?.companies ?? []
                        FollowedListingWatchlistSection(known: shown, refresh: filingRefresh)
                    }
                    // Ahead of the status lines: in sample mode the "Sample data · fictional"
                    // label must sit with the feed it describes, not above the private entry.
                    if showOwnerDesk || owner.isConnected { OwnerDeskEntry() }
                    statusArea
                    MarketNewsEntry()
                }
                .padding(.bottom, 8)
                // Only a filing arriving, changing or clearing animates here: a short fade, nothing with Reduce Motion.
                .animation(Motion.animation(Motion.fade, reduceMotion: reduceMotion), value: filings.map(\.item.id))
                .id("top")

                Section {
                    Group { content }
                        .animation(Motion.animation(.easeOut(duration: 0.25), reduceMotion: reduceMotion), value: contentState)
                    if store.items.isEmpty, let notes = store.previousResponseNotes {
                        PreviousResponseNotes(notes: notes)
                    }
                    footer
                } header: {
                    if !store.items.isEmpty {
                        TextTabs(options: TodayFilter.allCases.map { ($0, $0.rawValue) }, selection: filterBinding)
                            .background(Palette.canvas)
                            .accessibilityLabel("Filter")
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth()
        }
        .scrollPosition(id: $scrollAnchor, anchor: .top)
        .canvasBackground()
        .refreshable {
            // An explicit pull also re-reads the private desk's filing monitor, when connected.
            filingRefresh &+= 1
            await store.refreshAndWait()
        }
        .navigationTitle("Today")
        .trackScreen("today")
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: scrollAnchor) { _, anchor in
            guard restoredAnchor else { return }
            store.setTodayAnchor(anchor == "top" ? nil : anchor)
        }
        .task(id: included) {
            guard let included, includedRevenue?.scope != included else { return }
            let now = Date.now
            let figures = await Task.detached(priority: .userInitiated) { included.read(now: now) }.value
            guard !Task.isCancelled, includedScope == included else { return }
            includedRevenue = (included, figures)
        }
        .task(id: store.items.map(\.id)) { restoreAnchorIfNeeded() }
    }

    private func restoreAnchorIfNeeded() {
        guard !restoredAnchor else { return }
        guard let saved = store.todayAnchor else { restoredAnchor = true; return }
        if filtered.contains(where: { $0.id == saved }) {
            scrollAnchor = saved
            restoredAnchor = true
        } else if store.phase != .loading {
            restoredAnchor = true
        }
    }

    // MARK: Status (one quiet line each; details on demand)

    @ViewBuilder private var statusArea: some View {
        if store.mode == .demo {
            SampleModeLabel(detail: "Invented scenarios under real tickers so you can try the full reading flow. No actual company information, documents or prices. Every fictional item keeps a Sample tag, including after you save it.")
        }
        if store.mode == .live { ConnectedStatusView() }
        if let warning = store.persistenceWarning {
            NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution)
        }
        if let retained = store.retained, !store.items.isEmpty {
            RetainedNotice(retained: retained)
        }
        if !store.items.isEmpty, let notes = store.previousResponseNotes {
            PreviousResponseNotes(notes: notes)
        }
        // When the server answered with nothing, the notes are the explanation: they move below the
        // empty state's actions (unfolded) so the way forward stays on the first screen at large sizes.
        if !store.warnings.isEmpty && !notesExplainEmptyFeed { SourceNotes(notes: store.warnings) }
    }

    @ViewBuilder private var content: some View {
        if privateDeskOnly {
            EmptyView()
        } else if store.symbols.isEmpty {
            if showOwnerDesk {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Optional feed").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("The Private desk above keeps its own companies and saves. This feed uses a separate follow list.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Choose feed companies") { router.companies = []; router.show(.companies) }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TodayEmptyState(symbol: "list.bullet", title: "Pick a few companies",
                                message: "Today collects research and filing notices for the companies you follow. No brokerage account needed.",
                                primary: ("Choose companies", { router.companies = []; router.show(.companies) }))
            }
        } else if store.mode == nil {
            // Real company profiles and original filings need no setup; a research source is optional.
            TodayEmptyState(symbol: "list.bullet", title: "Browse your companies",
                            message: showOwnerDesk
                                ? "Company profiles and original SEC filings are ready now. For research briefs, open the Private desk above or choose a research source."
                                : "Company profiles and original SEC filings are ready now. For research briefs, choose a research source.",
                            primary: ("Browse companies", { router.companies = []; router.show(.companies) }),
                            secondary: ("Choose a research source", { router.showSettings = true }))
        } else if store.phase == .loading && store.items.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("Checking \(store.symbols.count) \(store.symbols.count == 1 ? "company" : "companies")…")
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            .padding(.top, 12)
            ForEach(0..<4, id: \.self) { _ in SkeletonCard() }
        } else if case .failed(let message) = store.phase, store.items.isEmpty {
            TodayEmptyState(symbol: "wifi.exclamationmark", title: "Couldn't refresh Today",
                            message: "\(message) Nothing was replaced with sample content.",
                            primary: ("Try again", { store.refresh() }),
                            secondary: ("Connection settings", { router.show(.settings) }))
        } else if store.items.isEmpty && store.phase == .loaded && !store.warnings.isEmpty {
            // Refreshing re-reads the same publications; the useful next step is a company page,
            // which links to that company's original filings.
            TodayEmptyState(symbol: "exclamationmark.bubble", title: "Nothing to read yet",
                            message: "The server's notes below say why. It isn't news about the companies, and each company page links to its original filings.",
                            primary: followedCompanyAction ?? ("Your companies", { router.companies = []; router.show(.companies) }),
                            secondary: ("Refresh", { store.refresh() }))
            SourceNotes(notes: store.warnings, showAll: true)
        } else if store.items.isEmpty && store.phase == .loaded {
            TodayEmptyState(symbol: "doc.text.magnifyingglass", title: "No items in this response",
                            message: store.mode == .live
                                ? "The last response\(store.lastSuccessAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? "") contained no items for your companies. It doesn't establish complete source coverage."
                                : "Nothing to show for the companies you follow.",
                            primary: ("Refresh", { store.refresh() }),
                            secondary: ("Browse companies", { router.companies = []; router.show(.companies) }))
        } else if filtered.isEmpty && !store.items.isEmpty {
            TodayEmptyState(symbol: "line.3.horizontal.decrease", title: "Nothing in \(filter.rawValue)",
                            message: "\(store.items.count) \(store.items.count == 1 ? "item is" : "items are") in other tabs.",
                            primary: ("Show all", { filterRaw = TodayFilter.all.rawValue }))
        } else {
            if store.phase == .loading {
                Label("Refreshing…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .padding(.top, 10)
            }
            ForEach(filtered) { brief in
                VStack(spacing: 0) {
                    BriefCard(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id),
                              openBrief: { router.push(.brief(brief.id)) },
                              openCompany: { router.push(.company(brief.symbol)) })
                    if brief.id != filtered.last?.id { Hairline() }
                }
                .id(brief.id)
            }
        }
    }

    private var watchedCompanies: some View {
        PrivateWatchlistSection(watch: latestFiling.watch(for: owner.sessionID), browse: {
            router.companies = []
            router.show(.companies)
        }) { rows, sort in
            // One ForEach keyed by listing: a row keeps its identity and loaded figure while it moves
            // between sorts or groups, so re-sorting never starts another read.
            let firstOther = rows.first { $0.group == .other }?.id
            ForEach(rows) { row in
                if row.id == firstOther, let title = WatchlistArrangement.otherTitle(for: sort) {
                    WatchlistGroupHeading(title: title, detail: WatchlistArrangement.otherDetail(for: sort))
                }
                TodayRevenueRow(company: row.company, watch: latestFiling.watch(for: owner.sessionID), refresh: filingRefresh)
                    .id(RevenueIdentity(session: owner.sessionID, company: row.company))
                if row.id != rows.last?.id { Hairline() }
            }
        }
        .padding(.top, 12)
    }

    private func topGrowth(_ rows: [(ResearchCompany, WatchlistRevenue?)]) -> FollowedRows.Figure? {
        FollowedRows.topGrowth(rows.map {
            FollowedRows.Figure(symbol: $0.0.symbol, name: $0.0.displayName, periodEnd: $0.1?.end, change: $0.1?.change)
        })
    }

    @ViewBuilder private func includedWatchlist(_ rows: [(ResearchCompany, WatchlistRevenue?)], finished: Bool) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(title: "Followed companies")
                    Spacer(minLength: 8)
                    if !typeSize.isAccessibilitySize && rows.count > 1 { followedControls }
                }
                if rows.contains(where: { $0.1 != nil }) { IncludedSECSourceLabel() }
                if !finished { ProgressView("Reading included SEC filings").font(.kea(.footnote)) }
                if followedLayout == "table" && !typeSize.isAccessibilitySize && rows.count > 1 {
                    FollowedTable(rows: rows, sort: followedSort)
                } else {
                    ForEach(rows, id: \.0.id) { company, revenue in
                        HStack(alignment: .top, spacing: 0) {
                            WatchlistRevenueRow(company: company, revenue: revenue, finished: finished,
                                                missing: "No included filed figure · research and filings")
                            Menu {
                                Button("Unfollow \(company.symbol)", role: .destructive) { store.toggleCompany(company) }
                            } label: {
                                Image(systemName: "ellipsis").foregroundStyle(Palette.muted)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .padding(.top, 8)
                            .accessibilityLabel("Manage \(company.symbol)")
                            .accessibilityIdentifier("today.watch.manage.\(company.symbol)")
                        }
                        if company.id != rows.last?.0.id { Hairline() }
                    }
                }
            }
            .padding(.top, 12)
        }
    }

    private var followedSort: FollowedRows.Sort { FollowedRows.Sort(rawValue: followedSortRaw) ?? .followed }

    /// Rows or a compact table (Robinhood's watchlist table), and the table's order.
    private var followedControls: some View {
        HStack(spacing: 6) {
            if followedLayout == "table" {
                Menu {
                    Picker("Sort", selection: $followedSortRaw) {
                        ForEach(FollowedRows.Sort.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                        .labelStyle(.iconOnly)
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .frame(width: 36, height: 32)
                        .background(Palette.surface, in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Sort followed companies")
                .accessibilityValue(followedSort.title)
                .accessibilityIdentifier("today.followed.sort")
            }
            HStack(spacing: 0) {
                ForEach([("rows", "list.bullet", "Rows"), ("table", "tablecells", "Table")], id: \.0) { key, symbol, title in
                    let on = followedLayout == key
                    Button { followedLayout = key } label: {
                        Image(systemName: symbol).font(.kea(.footnote, weight: .semibold))
                            .foregroundStyle(on ? Palette.canvas : Palette.muted)
                            .frame(width: 36, height: 30)
                            .background(on ? Palette.ink : Color.clear, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("today.followed.layout.\(key)")
                }
            }
            .padding(2)
            .background(Palette.surface, in: Capsule())
        }
    }

    private var notesExplainEmptyFeed: Bool {
        store.symbols.isEmpty == false && store.mode != nil && store.items.isEmpty && store.phase == .loaded
    }

    /// One followed company opens directly; several go to the list, where they're grouped first.
    private var followedCompanyAction: (title: String, action: () -> Void)? {
        guard store.symbols.count == 1, let symbol = store.symbols.first, let company = store.company(symbol) else { return nil }
        return ("Open \(company.name)", { router.push(.company(symbol)) })
    }

    @ViewBuilder private var footer: some View {
        if !store.items.isEmpty {
            Text(store.mode == .demo ? "Pull down to rebuild samples." : "Pull down to refresh. Nothing runs in the background.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
        }
    }
}

/// Followed companies as a compact table: ticker and filed period, the readable amount, and the
/// verified change. Every row opens the same company route as the full rows.
private struct FollowedTable: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    let rows: [(ResearchCompany, WatchlistRevenue?)]
    let sort: FollowedRows.Sort

    var body: some View {
        let figures = rows.map { FollowedRows.Figure(symbol: $0.0.symbol, name: $0.0.displayName, periodEnd: $0.1?.end, change: $0.1?.change) }
        let order = FollowedRows.order(figures, by: sort)
        VStack(spacing: 0) {
            HStack {
                Text("Company").frame(maxWidth: .infinity, alignment: .leading)
                Text("Revenue").frame(width: 104, alignment: .trailing)
                Text("YoY").frame(width: 76, alignment: .trailing)
            }
            .font(.mono(.caption2, weight: .semibold)).textCase(.uppercase).tracking(0.5).foregroundStyle(Palette.muted)
            .padding(.vertical, 6)
            .accessibilityHidden(true)
            Hairline()
            ForEach(order, id: \.self) { index in
                let (company, revenue) = rows[index]
                row(company, revenue)
                Hairline()
            }
        }
        // A group, so each row keeps its own identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.followed.table")
    }

    private func row(_ company: ResearchCompany, _ revenue: WatchlistRevenue?) -> some View {
        let amount = revenue?.displayAmount(locale: locale)
        let change = revenue?.change.map { $0.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale)) }
        let period = revenue.map { "\(short($0.period)) ended \(ResearchDate.display($0.end))" } ?? "No included figure"
        return Button { router.push(.company(company.symbol)) } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(company.symbol).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(company.displayName).font(.kea(.caption)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Text(period).font(.kea(.caption2)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(amount ?? "—").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(amount == nil ? Palette.muted : Palette.ink)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: 104, alignment: .trailing)
                Group {
                    if let change, let value = revenue?.change { KeaChangePill(change: value * 100, text: change) }
                    else { Text("—").font(.kea(.subheadline)).foregroundStyle(Palette.muted) }
                }
                .frame(width: 76, alignment: .trailing)
            }
            .padding(.vertical, 9)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([company.displayName, company.symbol, period, amount.map { "revenue \($0)" },
                             change.map { "\($0) year over year" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens company research")
        .accessibilityIdentifier("today.followed.row.\(company.symbol)")
    }

    private func short(_ period: WatchlistRevenue.Period) -> String {
        switch period {
        case .month: "Month"
        case .quarter: "Qtr"
        case .year: "FY"
        }
    }
}

// MARK: - Watchlist sections and rows

/// Wider SEC listings the reader follows on this device or through the owner server, excluding ones
/// already shown in the main watchlist.
private struct FollowedListingWatchlistSection: View {
    let known: [ResearchCompany]
    let refresh: Int
    @AppStorage(IncludedListingWatchlist.storageKey) private var data = Data()
    @Environment(\.locale) private var locale
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var lastRefresh = 0
    @State private var removing: Set<String> = []
    @State private var failure: String?
    @State private var includedRevenue: (scope: ListingRevenueScope, values: [SECListing: WatchlistRevenue])?

    private struct Request: Equatable {
        let session: UUID
        let refresh: Int
    }

    private struct ListingRevenueScope: Equatable {
        struct Entry: Equatable {
            let listing: SECListing
            let checked: OwnerFilingWatch.Item?
        }

        let session: UUID?
        let entries: [Entry]
        let day: String

        nonisolated func read(now: Date) -> [SECListing: WatchlistRevenue] {
            Dictionary(entries.compactMap { entry in
                WatchlistRevenue.included(for: entry.listing, checked: entry.checked, now: now).map { (entry.listing, $0) }
            }, uniquingKeysWith: { first, _ in first })
        }
    }

    private var request: Request? {
        owner.isConnected ? .init(session: owner.sessionID, refresh: refresh) : nil
    }

    var body: some View {
        let receipt = owner.currentListingWatch
        let connected = (receipt?.results ?? []).map(\.listing)
        let listings = FollowedRows.extraListings(IncludedListingWatchlist.listings(from: data) + connected, shown: known)
        let now = Date.now
        let scope = ListingRevenueScope(session: request?.session, entries: listings.map {
            .init(listing: $0, checked: receipt?.entry(for: $0)?.verifiedEarningsRelease(now: now))
        }, day: InvestorDigest.day(now))
        let figures = includedRevenue.flatMap { $0.scope == scope ? $0.values : nil }
        Group {
            if !listings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Followed stocks")
                    if figures == nil { ProgressView("Reading included SEC filings").font(.kea(.footnote)) }
                    ForEach(listings) { listing in
                        row(listing, watched: receipt?.entry(for: listing), revenue: figures?[listing])
                        Hairline()
                    }
                    if let failure {
                        Text(failure).font(.kea(.footnote)).foregroundStyle(Palette.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 12)
            }
        }
        .task(id: scope) {
            guard !scope.entries.isEmpty, includedRevenue?.scope != scope else { return }
            let figures = await Task.detached(priority: .userInitiated) { scope.read(now: now) }.value
            guard !Task.isCancelled, scope.session == request?.session else { return }
            includedRevenue = (scope, figures)
        }
        .task(id: request) {
            guard let request, lastRefresh != request.refresh || (receipt == nil && !owner.listingWatchUnsupported) else { return }
            lastRefresh = request.refresh
            _ = try? await owner.readListingWatch()
        }
        .onChange(of: owner.sessionID) { _, _ in failure = nil }
    }

    private func row(_ listing: SECListing, watched: SECListingWatchReceipt.Entry?, revenue: WatchlistRevenue?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                Button { router.push(.secListing(listing), in: .today) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(listing.symbol) · \(listing.exchange)")
                                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                            Text(listing.name).font(.kea(.headline)).foregroundStyle(Palette.ink)
                            if let revenue {
                                Text("\(revenue.label) · \(revenue.period.rawValue) \(ResearchDate.display(revenue.end))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                reportedFigure(revenue)
                            } else if let filing = watched?.filings.max(by: { ($0.filedAt, $0.accession) < ($1.filedAt, $1.accession) }) {
                                Text("\(filing.form) filed \(ResearchDate.display(filing.filedAt))")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    .padding(.vertical, 5)
                    .frame(minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier(watched == nil ? "today.includedWatch.\(listing.id)" : "today.followedStock.\(listing.id)")
                Menu {
                    Button("Remove from watchlist", role: .destructive) {
                        Task { await remove(listing, remote: watched != nil) }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Palette.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(removing.contains(listing.id))
                .accessibilityLabel("Manage \(listing.symbol)")
            }
            if let revenue {
                CompactSECFilingLink(title: "SEC source", url: revenue.source)
                    .accessibilityLabel("\(listing.symbol) original SEC source")
            }
        }
    }

    private func reportedFigure(_ revenue: WatchlistRevenue) -> some View {
        let amount = Text(revenue.displayAmount(locale: locale))
            .font(.kea(.subheadline, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
        let change = revenue.change.map {
            let percent = $0.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
            return KeaChangePill(change: $0 * 100, text: "\(percent) YoY").accessibilityLabel("\(percent) year over year")
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { amount; change }
            VStack(alignment: .leading, spacing: 5) { amount; change }
        }
    }

    @MainActor private func remove(_ listing: SECListing, remote: Bool) async {
        guard removing.insert(listing.id).inserted else { return }
        defer { removing.remove(listing.id) }
        failure = nil
        if remote {
            do {
                _ = try await owner.setListingFollowed(listing, followed: false)
            } catch is CancellationError {
                return
            } catch {
                failure = "Couldn’t remove \(listing.symbol). Try again."
                return
            }
        }
        if let next = IncludedListingWatchlist.setting(listing, followed: false, in: data) {
            data = next
        }
    }
}

/// Today's price moves for watchlist companies, as a ranked list or heatmap (`WatchlistHeatmap`).
private struct WatchlistMarketMoves: View {
    let companies: [ResearchCompany]
    let sample: Bool
    let refresh: Int
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @State private var state: (request: Request, quotes: [MarketSnapshot])?

    private struct Request: Equatable {
        let session: UUID
        let symbols: [String]
        let sample: Bool
        let active: Bool
        let refresh: Int
    }

    private var request: Request {
        Request(session: owner.sessionID, symbols: companies.map(\.symbol).sorted(), sample: sample,
                active: scenePhase == .active, refresh: refresh)
    }

    @AppStorage(WatchlistMarketLayout.storageKey) private var layoutRaw = WatchlistMarketLayout.tiles.rawValue
    private var layout: Binding<WatchlistMarketLayout> {
        Binding(get: { WatchlistMarketLayout(rawValue: layoutRaw) ?? .tiles }, set: { layoutRaw = $0.rawValue })
    }

    private var ranked: [MarketSnapshot] {
        guard let state, state.request == request else { return [] }
        return WatchlistMarketRanking.movers(state.quotes)
    }

    private var heatmap: WatchlistHeatmap.Map? {
        guard let state, state.request == request else { return nil }
        let map = WatchlistHeatmap.map(quotes: state.quotes, companies: companies.map { ($0.symbol, $0.displayName) })
        return map.tiles.isEmpty ? nil : map
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !ranked.isEmpty, let heatmap {
                SectionHeader(title: sample ? "Sample market moves" : "Market moves", detail: "Since previous close")
                WatchlistLayoutToggle(selection: layout)
                if layout.wrappedValue == .tiles {
                    WatchlistHeatmapGrid(map: heatmap) { router.push(.company($0), in: .today) }
                } else {
                    rankedRows
                }
            }
        }
        .task(id: request) { await load(request) }
    }

    @ViewBuilder private var rankedRows: some View {
        ForEach(ranked, id: \.ticker) { quote in
            if let company = companies.first(where: { $0.symbol == quote.ticker }),
               let change = quote.changePercent?.value, let trade = quote.asOfText, let feed = quote.feed {
                Button { router.push(.company(company.symbol), in: .today) } label: {
                    let identity = VStack(alignment: .leading, spacing: 3) {
                        Text(company.displayName + " · " + company.symbol).font(.kea(.subheadline, weight: .semibold))
                        Text("\(feed) · \(ResearchDate.displayWithTimeZone(trade))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    let percent = MarketFormat.percent(change, locale: locale)
                    let movement = Group {
                        if let amount = quote.change {
                            KeaChangePill(change: amount.value, text: MarketFormat.money(amount, currency: quote.currency,
                                signed: amount.value != 0, locale: locale), measure: .amount, percentText: percent, relativePercent: change)
                        } else {
                            KeaChangePill(change: change, text: percent)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            identity.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                            movement
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            identity
                            movement
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("today.marketMove.\(company.symbol)")
                Hairline()
            }
        }
    }

    @MainActor private func load(_ key: Request) async {
        if key.sample {
            state = (key, key.symbols.map { SampleMarketSeries.snapshot(symbol: $0, range: .day) })
            return
        }
        guard owner.isConnected, key.active else { return }
        while key == request && !Task.isCancelled {
            do {
                guard let values = try await owner.readMarketQuotes(key.symbols), key == request, !Task.isCancelled else { return }
                state = (key, values)
                guard values.contains(where: { $0.availability != .notConfigured }) else { return }
                try await Task.sleep(for: .seconds(30))
            } catch { return }
        }
    }
}

/// Shortcuts after the lead change (the reference home's small glance cards): Portfolio, the watchlist
/// digest and upcoming reports. Each opens an existing screen; none shows a figure of its own.
private struct TodayGlanceStrip: View {
    let showsWatchlistTools: Bool
    var topGrowth: FollowedRows.Figure? = nil
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @AppStorage(UpdatesSection.storageKey) private var updatesSection = UpdatesSection.now.rawValue

    var body: some View {
        KeaGlanceRail {
            if let topGrowth, let change = topGrowth.change {
                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                let detail = Text("\(topGrowth.symbol) ") + Text(percent).foregroundStyle(ChangeTint.forFraction(change)) + Text(" revenue YoY")
                KeaGlanceCard(title: "Top growth", detail: detail, symbol: "chart.line.uptrend.xyaxis") {
                    router.push(.company(topGrowth.symbol))
                }
                .accessibilityLabel("Top growth among followed companies: \(topGrowth.name), \(percent) revenue year over year")
                .accessibilityIdentifier("today.topGrowth")
            }
            if showsWatchlistTools {
                KeaGlanceCard(title: "Watchlist digest", detail: "What changed by day", symbol: "list.bullet.rectangle") {
                    router.updates = [.investorDigest]
                    router.show(.updates)
                }
                .accessibilityIdentifier("today.watchlistDigest")
            }
            KeaGlanceCard(title: "Upcoming reports", detail: "Confirmed dates and reminders", symbol: "calendar") {
                updatesSection = UpdatesSection.upcoming.rawValue
                router.updates = []
                router.show(.updates)
            }
            .accessibilityIdentifier("today.upcoming")
        }
    }
}

/// Cache key for a company's revenue read within one owner session.
private struct RevenueIdentity: Hashable {
    let session: UUID
    let company: ResearchCompany
}

/// Labels the companies a watchlist sort can't rank; they stay listed and tappable below it.
private struct WatchlistGroupHeading: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Hairline().padding(.bottom, 10)
            Text(title).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

/// A watchlist row that reads the company's latest filed report from the owner server.
private struct TodayRevenueRow: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let company: ResearchCompany
    let watch: OwnerFilingWatch?
    let refresh: Int
    @State private var filed: CompanyLatestReport?
    @State private var attempted = false

    var body: some View {
        let revenue = WatchlistRevenue.latest(for: company, filed: filed, watch: watch, now: Date())
        WatchlistRevenueRow(company: company, revenue: revenue, finished: attempted)
            .task(id: refresh) {
                let session = owner.sessionID
                async let history = try? owner.readFinancialHistory(for: company)
                let supplemental = await owner.latestSupplementalReport(for: company)
                let reported = await history.flatMap { CompanyLatestReport.from($0, for: company) }
                guard !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
                if let supplemental, reported.map({ supplemental.supersedes($0) }) ?? true {
                    filed = supplemental
                } else if reported != nil || filed == nil {
                    filed = reported
                }
                // Keep the last verified figure after a transient failure. Each row is tied to its session.
                attempted = true
            }
            .preference(key: WatchlistRankPreference.self,
                        value: [.init(session: owner.sessionID, company: .init(company)): .init(revenue: revenue, loaded: attempted)])
    }
}

/// A watchlist row showing the latest reported revenue and change, opening the company page.
private struct WatchlistRevenueRow: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    let company: ResearchCompany
    let revenue: WatchlistRevenue?
    let finished: Bool
    /// What the row says when no figure qualifies; the row still opens the company.
    var missing = "Revenue unavailable"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { router.push(.company(company.symbol)) } label: {
                // Name and what the figure covers on the left; the filed figure and its labeled change on the right.
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                          : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(company.displayName).font(.kea(.subheadline, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        if let revenue {
                            Text("Revenue · \(revenue.period.rawValue) \(ResearchDate.display(revenue.end))" + (revenue.isUnaudited ? " · Unaudited" : ""))
                                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        } else if finished {
                            Text(missing).font(.kea(.caption)).foregroundStyle(Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    if let revenue {
                        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                            Text(revenue.displayAmount(locale: locale)).font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                            if let change = revenue.change {
                                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                                KeaChangePill(change: change * 100, text: "\(percent) YoY")
                                    .accessibilityLabel("\(percent) year over year")
                            }
                        }
                    }
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(Palette.ink)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Opens company research")
            .accessibilityIdentifier("today.watch.\(company.symbol)")
            if let revenue {
                CompactSECFilingLink(title: "SEC filing", url: revenue.source)
                    .accessibilityLabel("\(company.symbol) original SEC filing")
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Latest filing from the private desk

// BEGIN FOUNDATION TODAY FILING
/// What Today may show for the newest automatic SEC update, bound to the private session that
/// read it. Pure, so selection and session binding can be checked off-device.
struct TodayFiling: Equatable {
    enum Figure: Equatable {
        /// Comparable-quarter revenue from the release's own exhibit (sec-earnings-revenue-v1).
        case quarter(OwnerFilingWatch.VerifiedRevenue)
        /// TSMC's filed monthly revenue (sec-tsm-monthly-revenue-v1).
        case month(OwnerFilingWatch.VerifiedMonthlyRevenue)
    }

    let item: OwnerFilingWatch.Item
    let company: ResearchCompany
    let figure: Figure?
    let session: UUID
    let readAt: Date

    /// Prefer a ready brief or a verified figure for a followed issuer. An original notice
    /// gives the reader a source when no verified figure or brief is available.
    /// `receipt` must already have passed `validate`.
    static func highlights(from receipt: OwnerFilingWatch, companies: [ResearchCompany], followed: [ResearchCompany],
                           session: UUID, readAt: Date, limit: Int = 3, preferNewestMaterial: Bool = false) -> [TodayFiling] {
        let followedIssuers = Set(followed.filter { selection in
            companies.contains { $0.symbol == selection.symbol && $0.cik == selection.cik }
        }.map(\.cik))
        let watchedCompanies = companies.filter { company in
            followedIssuers.contains(company.cik) &&
                receipt.issuers.contains { $0.cik == company.cik && $0.symbols.contains(company.symbol) }
        }
        var remaining = followedIssuers
        var results: [TodayFiling] = []
        while results.count < limit,
              let item = receipt.lead(now: readAt, matching: { item in
                  watchedCompanies.contains { $0.symbol == item.symbol && remaining.contains($0.cik) }
              }, allowingNotice: true, preferNewestMaterial: preferNewestMaterial),
              let company = watchedCompanies.first(where: { $0.symbol == item.symbol }) {
            let figure = item.verifiedMonthlyRevenue(now: readAt).map(Figure.month) ??
                item.verifiedRevenue(now: readAt).map(Figure.quarter)
            results.append(TodayFiling(item: item, company: company, figure: figure, session: session, readAt: readAt))
            remaining.remove(company.cik)
        }
        return results
    }

    /// Only the connected session that read this receipt may show it.
    func isCurrent(connected: Bool, session: UUID) -> Bool { connected && session == self.session }
}

/// When Today may read the filing monitor. One read per private session while the screen is
/// unchanged; a return to Today reads again only after `spacing`; a pull to refresh reads now.
struct TodayFilingReadPolicy: Equatable {
    /// Updates' own idle cadence. The server's monitor checks about every thirty minutes.
    static let spacing: TimeInterval = 120
    private(set) var session: UUID?
    private(set) var attemptedAt: Date?

    func shouldRead(visible: Bool, connected: Bool, session: UUID, now: Date, explicit: Bool = false) -> Bool {
        guard connected else { return false }
        if explicit { return true }
        return visible && delay(session: session, now: now) == 0
    }

    func delay(session: UUID, now: Date) -> TimeInterval {
        guard self.session == session, let attemptedAt else { return 0 }
        // A clock set backwards must not hold the next read forever.
        let elapsed = now.timeIntervalSince(attemptedAt)
        return elapsed < 0 ? 0 : max(0, Self.spacing - elapsed)
    }

    mutating func began(session: UUID, at now: Date) { self.session = session; attemptedAt = now }
    mutating func reset() { session = nil; attemptedAt = nil }
}
// END FOUNDATION TODAY FILING

extension TodayFiling {
    var original: FilingAlert.ListedReport? {
        guard let listing = IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik) else { return nil }
        return FilingAlert.originalReport(for: item, listing: listing, now: readAt)
    }
}

/// Holds the one validated receipt Today shows. It reads through the store's session-checked
/// route only; it never caches across sessions, persists, or substitutes a sample.
@MainActor
final class TodayFilingModel: ObservableObject {
    /// The newest read failed and the same session has an earlier result.
    @Published private(set) var notRefreshed = false
    @Published private var receipt: (session: UUID, watch: OwnerFilingWatch, readAt: Date)?
    func watch(for session: UUID) -> OwnerFilingWatch? {
        receipt?.session == session ? receipt?.watch : nil
    }
    func highlights(companies: [ResearchCompany], followed: [ResearchCompany], session: UUID) -> [TodayFiling] {
        guard let receipt, receipt.session == session else { return [] }
        return TodayFiling.highlights(from: receipt.watch, companies: companies, followed: followed, session: session, readAt: receipt.readAt)
    }
    private var policy = TodayFilingReadPolicy()
    private var reading: (session: UUID, attempt: UUID)?
    private var seenRefreshToken = 0

    func update(owner: OwnerResearchStore, enabled: Bool, visible: Bool, refreshToken: Int) {
        let explicit = refreshToken != seenRefreshToken
        seenRefreshToken = refreshToken
        let session = owner.sessionID
        guard enabled, owner.isConnected else {
            reading = nil; receipt = nil; notRefreshed = false; policy.reset()
            return
        }
        if receipt?.session != session { receipt = nil; notRefreshed = false }
        guard reading?.session != session,
              policy.shouldRead(visible: visible, connected: true, session: session, now: Date(), explicit: explicit) else { return }
        policy.began(session: session, at: Date())
        let attempt = UUID()
        reading = (session, attempt)
        // Not the view's task: leaving Today mid-read must not drop a result that is still valid.
        Task { [weak self, weak owner] in
            let outcome: Result<OwnerFilingWatch?, Error>
            do { outcome = .success(try await owner?.readFilingWatch()) } catch { outcome = .failure(error) }
            guard let self, self.reading?.attempt == attempt else { return }
            self.reading = nil
            guard let owner, owner.isConnected, owner.sessionID == session else { return }
            switch outcome {
            case .success(let receipt):
                self.receipt = receipt.map { (session, $0, Date()) }
                self.notRefreshed = false
            case .failure:
                // Keep this session's earlier validated filing, marked. Never invent or replace one.
                self.notRefreshed = self.receipt != nil
            }
        }
    }
}

/// Zero-size host for the read. It follows the session, the connection and whether Today's
/// root is on screen; while none of them changes, nothing is requested again.
private struct TodayFilingReader: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var model: TodayFilingModel
    let enabled: Bool
    let refreshToken: Int

    private struct Key: Equatable {
        let session: UUID
        let enabled: Bool
        let visible: Bool
        let refreshToken: Int
    }

    private var visible: Bool { router.tab == .today && router.today.isEmpty && scenePhase == .active }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .task(id: Key(session: owner.sessionID, enabled: enabled, visible: visible, refreshToken: refreshToken)) {
                model.update(owner: owner, enabled: enabled, visible: visible, refreshToken: refreshToken)
            }
    }
}

/// A short watchlist summary above the company list. The digest supplies the complete timeline.
private struct TodayFilingSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    let filings: [TodayFiling]
    let notRefreshed: Bool

    var body: some View {
        if let first = filings.first, first.isCurrent(connected: owner.isConnected, session: owner.sessionID) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "What changed")
                TodayFilingCard(filing: first, briefTitle: briefTitle(first), notRefreshed: notRefreshed, hero: true) {
                    open(first)
                }
                ForEach(filings.dropFirst(), id: \.item.id) { filing in
                    TodayFilingCard(filing: filing, briefTitle: nil, notRefreshed: false, compact: true) {
                        open(filing)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func open(_ filing: TodayFiling) {
        router.updates = [.filingUpdate(symbol: filing.item.symbol, eventID: filing.item.id, original: filing.original)]
        router.show(.updates)
    }

    /// The exact private brief's title, only when this device can already read that version:
    /// a private save or the brief open in the desk. Today never requests a brief for its title.
    private func briefTitle(_ filing: TodayFiling) -> String? {
        guard filing.item.status == .ready, let version = filing.item.versionId else { return nil }
        let foreground = owner.detailPhase == .loaded ? owner.availableDraft(owner.selectedDraft) : nil
        return [owner.availableSavedDraft(version), foreground].compactMap { $0 }
            .first { filing.item.matches($0, issuer: filing.company) }?.draft.title
    }
}

/// One verified filing highlight. Also used by Portfolio's holdings preview with its own label.
struct TodayFilingCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    let filing: TodayFiling
    let briefTitle: String?
    let notRefreshed: Bool
    var compact = false
    var eyebrow = "Watchlist filing"
    var featured = false
    /// Today's lead: the brand field and one large Light focal figure. Same content, routes and label.
    var hero = false
    let open: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 52

    private struct Reported {
        let text: String
        let value: Decimal
        let context: String
        let caption: String
        let spoken: String
        var changePercent: Decimal? = nil

        var tint: Color { changePercent.map(ChangeTint.forPercent) ?? Palette.ink }
    }

    private var item: OwnerFilingWatch.Item { filing.item }
    private var currentEvent: String? { item.verifiedCurrentEvent(now: filing.readAt)?.detail(locale: locale) }

    private var title: String {
        if case .month? = filing.figure { return "TSMC monthly revenue" }
        if let briefTitle { return briefTitle }
        let kind = item.filingTitle
        // "NVIDIA earnings release"; a bare form code stays as written.
        return kind == item.form ? "\(filing.company.displayName) Form \(item.form)"
            : "\(filing.company.displayName) \(kind.prefix(1).lowercased() + kind.dropFirst())"
    }

    private var reported: Reported? {
        switch filing.figure {
        case .quarter(let revenue)?:
            let percent = revenue.changePercent.formatted(.percent.scale(1).precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
            let period = "quarter ended \(ResearchDate.display(revenue.current.periodEnd))"
            return Reported(text: percent, value: revenue.changePercent,
                            context: "\(item.eventId)|release-revenue|\(revenue.sourceSHA256)|\(revenue.current.periodEnd)|\(revenue.prior.periodEnd)|\(revenue.currency ?? "reported")",
                            caption: "revenue year over year · \(period)",
                            spoken: "Reported revenue \(percent) year over year, \(period)", changePercent: revenue.changePercent)
        case .month(let report)?:
            let period = "month ended \(ResearchDate.display(report.currentEnd))"
            if let change = report.change {
                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                return Reported(text: percent, value: change, context: "\(report.eventID)|month-change|TWD|\(report.currentEnd)|\(report.priorEnd)",
                                caption: "revenue year over year · \(period)",
                                spoken: "Reported revenue \(percent) year over year, \(period)", changePercent: change * 100)
            }
            let billions = (report.currentTWD / 1_000_000_000).formatted(.number.precision(.fractionLength(2)).locale(locale))
            return Reported(text: "NT$\(billions)B", value: report.currentTWD, context: "\(report.eventID)|month|TWD",
                            caption: "revenue · \(period)", spoken: "Reported revenue \(billions) billion New Taiwan dollars, \(period)")
        case nil:
            return nil
        }
    }

    /// Original filing identity: ticker, form or kind, and the SEC publication date as filed.
    private var detail: String {
        let brief: String? = switch item.status {
        case .ready: "Kea brief ready"
        case .queued, .running: "Kea brief in progress"
        default: nil
        }
        // The title already names the kind unless it is the brief's own title.
        let kind = briefTitle == nil || title != briefTitle ? "Form \(item.form)" : item.filingTitle
        return [item.symbol, kind, "Filed \(ownerClock(item.publishedAt))", brief].compactMap { $0 }.joined(separator: " · ")
    }

    private var showsBriefTitle: Bool { briefTitle != nil && title == briefTitle }
    private var stale: String? {
        notRefreshed ? "Couldn’t refresh. Read \(filing.readAt.formatted(date: .omitted, time: .shortened))." : nil
    }

    var body: some View {
        if hero { heroBody } else { cardBody }
    }

    private var spokenLabel: String {
        [eyebrow, title, reported?.spoken, currentEvent, detail, showsBriefTitle ? "AI-generated brief, review not verified" : nil, stale]
            .compactMap { $0 }.joined(separator: ". ")
    }

    /// The lead change on the brand field: kicker, headline, one focal figure, then the filing identity.
    private var heroBody: some View {
        let reported = reported
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(eyebrow) · \(item.symbol)")
                        .font(.mono(.caption, weight: .semibold)).tracking(0.6).textCase(.uppercase)
                        .foregroundStyle(Palette.muted)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.focus)
                        .accessibilityHidden(true)
                }
                Text(title).font(.display(.title3)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let reported {
                    VStack(alignment: .leading, spacing: 2) {
                        FinancialNumberText(text: reported.text, value: reported.value, contextID: reported.context)
                            .font(.display(size: heroSize, weight: .light)).foregroundStyle(reported.tint)
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text(reported.caption).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let currentEvent { currentEventLine(currentEvent) }
                Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if showsBriefTitle {
                    Label("AI-generated brief · review not verified", systemImage: "sparkles")
                        .font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                } else if reported != nil || currentEvent != nil {
                    Label("Reported in the SEC filing · no AI interpretation", systemImage: "checkmark.seal")
                        .font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                }
                if let stale {
                    Text(stale).font(.kea(.caption)).foregroundStyle(Palette.caution).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .keaFeaturedSurface(reported != nil || currentEvent != nil || showsBriefTitle)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint("Opens this filing")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("today.latestFiling")
    }

    private var cardBody: some View {
        let reported = reported
        return Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                // Decorative mark at a fixed size, so it never outgrows its circle at accessibility sizes.
                Image(systemName: featured && reported != nil ? "chart.line.uptrend.xyaxis" : "bell")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(width: 28, height: 28).background(Palette.raised, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if !compact {
                        Text(eyebrow).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    }
                    Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let reported {
                        // Side by side when it fits; stacked, never clipped, at large text sizes.
                        if featured {
                            VStack(alignment: .leading, spacing: 2) { figure(reported) }
                                .padding(.vertical, 3)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) { figure(reported) }
                                VStack(alignment: .leading, spacing: 1) { figure(reported) }
                            }
                        }
                    }
                    if let currentEvent { currentEventLine(currentEvent) }
                    Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if showsBriefTitle {
                        Text("AI-generated brief · review not verified")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if let stale {
                        Text(stale).font(.kea(.caption)).foregroundStyle(Palette.caution).monospacedDigit()
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint)
                    .padding(.top, 8).accessibilityHidden(true)
            }
            .padding(.vertical, compact ? 8 : 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // One element on the button itself: the whole card reads and activates as a single control.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint("Opens this filing")
        // A replaced element does not inherit the button's role.
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(compact ? "today.watchlistFiling.\(item.symbol)" : "today.latestFiling")
        .padding(.horizontal, 12)
        .background { FilingPreviewSurface(featured: featured) }
    }

    @ViewBuilder private func figure(_ reported: Reported) -> some View {
        // First display is the final exact string; only a same-filing, same-period change animates.
        FinancialNumberText(text: reported.text, value: reported.value, contextID: reported.context)
            .font(featured ? .display(.title2, weight: .regular) : .kea(.subheadline, weight: .semibold))
            .foregroundStyle(reported.tint)
        Text(reported.caption).font(.kea(.caption)).foregroundStyle(Palette.muted)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }

    private func currentEventLine(_ detail: String) -> some View {
        Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.ink)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// Rounded background used by filing preview cards on Today, Updates, Portfolio and company pages.
struct FilingPreviewSurface: View {
    let featured: Bool
    var color = Palette.surface

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            shape.fill(color)
            if featured {
                shape.fill(LinearGradient(colors: [Palette.focus.opacity(0.13), Palette.focus.opacity(0.02)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(Palette.focus.opacity(0.24), lineWidth: 1)
            }
        }
    }
}

// MARK: - Header

/// "Today" title and the current date.
struct TodayHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Today").font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
        }
        .padding(.top, 4)
    }
}

/// "Morning note" built only from what is loaded: counts, kinds and tickers. No facts invented.
struct TodaySummary: View {
    let items: [ResearchBrief]
    let unread: Int

    var body: some View {
        sentence
            .font(.kea(.title3))
            .foregroundStyle(Palette.muted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(plain)
    }

    private var symbols: [String] {
        var seen = Set<String>()
        return items.map(\.symbol).filter { seen.insert($0).inserted }
    }

    private var tickerList: Text {
        let list = symbols.prefix(4)
        var text = Text("")
        for (i, s) in list.enumerated() {
            if i > 0 { text = text + Text(i == list.count - 1 ? " and " : ", ") }
            text = text + Text(s).foregroundStyle(Palette.ink).fontWeight(.semibold)
        }
        if symbols.count > 4 { text = text + Text(" +\(symbols.count - 4)") }
        return text
    }

    private var sentence: Text {
        let count = Text("\(items.count) \(items.count == 1 ? "item" : "items")").foregroundStyle(Palette.ink).fontWeight(.semibold)
        let unreadText = unread == 0 ? Text(". All read.") : Text(", ") + Text("\(unread) unread").foregroundStyle(Palette.ink) + Text(".")
        return count + Text(" across ") + tickerList + unreadText
    }

    private var plain: String {
        "\(items.count) items across \(symbols.joined(separator: ", ")). \(unread) unread."
    }
}

/// Server notes collapsed to the first one, with the rest on demand.
struct SourceNotes: View {
    let notes: [String]
    var showAll = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NoticeView(text: notes[0], symbol: "exclamationmark.triangle", tone: .caution)
            if showAll {
                ForEach(notes.dropFirst(), id: \.self) { NoticeView(text: $0, symbol: "exclamationmark.triangle", tone: .caution) }
            } else if notes.count > 1 {
                if expanded {
                    ForEach(notes.dropFirst(), id: \.self) {
                        NoticeView(text: $0, symbol: "exclamationmark.triangle", tone: .caution)
                            .transition(Motion.disclosure(reduceMotion: reduceMotion))
                    }
                }
                Button(expanded ? "Show fewer notes" : "Show \(notes.count - 1) more \(notes.count == 2 ? "note" : "notes")") {
                    withMotion(Motion.disclose, reduceMotion: reduceMotion) { expanded.toggle() }
                }
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
            }
        }
    }
}

/// Clearly historical source context, after the failure/cache recovery actions.
/// The ticker scope matters: these are whole-response notes, not company-specific diagnoses.
struct PreviousResponseNotes: View {
    let notes: ResearchStore.ResponseNotes
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes from previous response").font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text("Received \(notes.fetchedAt.formatted(date: .abbreviated, time: .shortened)) · \(notes.requestedSymbols.sorted().joined(separator: ", "))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Text("These describe that earlier response, not the latest refresh or the companies' current condition.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            SourceNotes(notes: notes.notes, showAll: true)
        }
        .padding(.vertical, 12)
    }
}

/// Expandable status of the connected public feed (server, last refresh, notes).
struct ConnectedStatusView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { expanded.toggle() } } label: {
                HStack(spacing: 7) {
                    Circle().fill(failed ? Palette.caution : Palette.focus).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(summary).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "info.circle").imageScale(.small).accessibilityHidden(true)
                }
                .font(.kea(.footnote, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows connection details")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Text(URL(string: store.server)?.host ?? store.server).font(.mono(.caption2)).foregroundStyle(Palette.muted)
                }
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
    }

    private var failed: Bool { if case .failed = store.phase { true } else { false } }

    private var summary: String {
        // "Server", not "Connected": a failed refresh may mean the server was never reached.
        if store.phase == .loading { return "Research server · checking" }
        if failed { return "Research server · refresh failed" }
        if let last = store.lastSuccessAt { return "Research server · updated \(last.formatted(date: .omitted, time: .shortened))" }
        return "Research server · refresh manually"
    }

    private var detail: String {
        if store.phase == .loading { return "Checking for published items." }
        if failed {
            let last = store.lastSuccessAt.map { " Last successful check: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""
            return "The latest refresh failed.\(last)"
        }
        return "Each item states its coverage: filing metadata or a reviewed source excerpt. Refreshing is manual; nothing runs in the background."
    }
}

/// Notice shown when feed items on screen are a saved copy or an earlier result after a failed refresh.
struct RetainedNotice: View {
    @EnvironmentObject private var store: ResearchStore
    let retained: ResearchStore.RetainedFeed
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeView(text: text, symbol: retained.reason == .refreshFailed ? "wifi.exclamationmark" : "clock.arrow.circlepath", tone: retained.reason == .refreshFailed ? .caution : .neutral)
            if retained.reason == .refreshFailed {
                Button("Retry") { store.refresh() }.font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44)
            }
        }
    }
    private var text: String {
        let when = retained.fetchedAt.formatted(date: .abbreviated, time: .shortened)
        switch retained.reason {
        case .savedCopy:
            return store.phase == .loading ? "Showing the copy from \(when) while checking." : "Showing the copy from \(when)."
        case .refreshFailed:
            if case .failed(let message) = store.phase { return "Not refreshed — showing items from \(when). \(message)" }
            return "Not refreshed — showing items from \(when)."
        }
    }
}

/// Empty and failure states: plain text block with a useful next action, never a fake success.
struct TodayEmptyState: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let symbol: String
    let title: String
    let message: String
    let primary: (title: String, action: () -> Void)
    var secondary: (title: String, action: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.kea(.title2)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                .padding(.bottom, 2)
            Text(title).font(.display(.title3)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) { buttons }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { buttons }
                        VStack(alignment: .leading, spacing: 10) { buttons }
                    }
                }
            }
            .padding(.top, 6)
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        // A capsule clipped the wrapped label at accessibility sizes ("Your companies" at AX5 on a 390 pt phone).
        // The padded, filled shape is the button's label, so the whole 44 pt capsule is tappable,
        // not only the text inside it.
        Button(action: primary.action) {
            Text(primary.title)
                .font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(Palette.onAccent)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 18)
                .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                .frame(minHeight: 44)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 18 : 22, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 18 : 22, style: .continuous))
        }
        .buttonStyle(.plain)
        if let secondary {
            Button(secondary.title, action: secondary.action).buttonStyle(SecondaryButtonStyle())
        }
    }
}

// MARK: - Row

/// Dense research row. Tapping the mark opens the company; anywhere else opens the brief.
/// Read state dims the title and adds a "Read" label; unread shows a dot and stays bold.
struct BriefCard: View {
    let brief: ResearchBrief
    var isRead = false
    var isSaved = false
    let openBrief: () -> Void
    var openCompany: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let openCompany {
                Button(action: openCompany) {
                    HStack(spacing: 6) {
                        Text(brief.symbol).font(.mono(.caption, weight: .semibold))
                        Image(systemName: "chevron.right").font(.kea(.caption2, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("Open \(brief.companyName), ticker \(brief.symbol)")
            }
            Button(action: openBrief) {
                VStack(alignment: .leading, spacing: 6) {
                    metaLine(openCompany == nil
                             ? [brief.symbol, brief.kindLabel, ResearchDate.age(brief.publishedAt)]
                             : [brief.kindLabel, ResearchDate.age(brief.publishedAt)],
                             emphasizeFirst: openCompany == nil)
                        .font(.kea(.caption))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(brief.title)
                        .font(.kea(.headline, weight: isRead ? .medium : .semibold))
                        .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(brief.summary)
                        .font(.kea(.subheadline))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    FlowLayout(spacing: 10) {
                        CoverageBadge(brief: brief)
                        if isRead { Badge(text: "Read", symbol: "checkmark") }
                        if isSaved { Badge(text: "Saved", symbol: "bookmark.fill", tint: Palette.ink) }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint("Opens the brief")
            .accessibilityAddTraits(.isButton)
        }
        .padding(.top, openCompany == nil ? 16 : 2)
        .padding(.bottom, 16)
    }

    private var accessibilityText: String {
        var parts = [isRead ? nil : "Unread", brief.isDemo ? "Fictional sample" : nil, brief.companyName, brief.kindLabel, brief.title, brief.summary,
                     "Published \(ResearchDate.display(brief.publishedAt))", brief.isDemo ? nil : brief.coverageLabel].compactMap { $0 }
        if isRead { parts.append("Read") }
        if isSaved { parts.append("Saved") }
        return parts.joined(separator: ". ")
    }
}

//
//  UpdatesViews.swift
//  Kea
//
//  The Updates page inside the Today tab, with Now and Upcoming sections. Now: recent filings for the
//  watchlist, linked holdings or everything monitored (owner filing and listing watches, or bundled
//  IncludedFinancials reports when signed out), news, price alerts, followed listings, private briefs and
//  connection prompts. Upcoming (`UpdatesUpcomingSection`): confirmed reporting dates, latest verified
//  releases and the macro calendar. Section and scope choices live in AppStorage/SceneStorage. The
//  FOUNDATION blocks are extracted by test scripts.
//  Design: docs/ui/today-and-updates.md
//  Design: docs/design/monitoring-and-alerts.md
//

import SwiftUI

// MARK: - Updates page

/// Root of Updates. `FilingScope` (watchlist, linked holdings, all monitored) picks which issuers' filings
/// the Now section reads; the watchlist is the owner selection plus followed exact listings.
struct UpdatesView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var priceChecks: PriceAlertChecks
    @Environment(\.companyMarketSource) private var marketSource
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("kea.price-alerts.sample.v1") private var samplePriceRules = Data()
    @AppStorage(StoredPriceAlerts.liveStorageKey) private var priceRules = Data()
    @State private var workspace: OwnerWorkspaceStart?
    @State private var listingReadFailed = false
    @State private var linkedFilingAccount: String?
    @State private var signedOutReports: (query: UpdatesArchiveQuery, entries: [InvestorDigest.Entry])?
    /// Now or Upcoming, kept for this window so returning to Updates reopens the same view.
    /// App storage, so Today's "Upcoming reports" shortcut can open this tab on Upcoming.
    @AppStorage(UpdatesSection.storageKey) private var sectionRaw = UpdatesSection.now.rawValue
    @SceneStorage("kea.updates.nowFilingScope.v1") private var filingScopeRaw = FilingScope.watchlist.rawValue
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedWatchlist = Data()

    private enum FilingScope: String, CaseIterable {
        case watchlist = "My watchlist", holdings = "Linked holdings", monitored = "All monitored"
    }

    private struct FilingReadScope: Hashable {
        let session: UUID
        let issuers: Set<String>?
    }

    private var watchedIssuers: Set<String>? {
        guard (FilingScope(rawValue: filingScopeRaw) ?? .watchlist) == .watchlist else { return nil }
        return publisherScope
    }

    private var connectedWatchlist: [ResearchCompany] {
        PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }

    private var exactWatchlist: [SECListing] {
        let local = IncludedListingWatchlist.listings(from: includedWatchlist)
        guard owner.isConnected else { return local }
        let monitored = (owner.currentListingWatch?.results ?? []).filter { $0.status != .unconfirmed }.map(\.listing)
        return local + monitored
    }

    private var publisherScope: Set<String> {
        Set(connectedWatchlist.map(\.cik) + exactWatchlist.map(\.cik))
    }

    private var watchedSymbols: Set<String> {
        let companies = owner.isConnected ? connectedWatchlist : store.followedCompanies
        return Set(companies.map(\.symbol) + exactWatchlist.map(\.symbol))
    }

    private var section: Binding<UpdatesSection> {
        Binding(get: { UpdatesSection(rawValue: sectionRaw) ?? .now }, set: { sectionRaw = $0.rawValue })
    }

    private var listingReadSession: UUID? {
        guard owner.isConnected, showsNow else { return nil }
        return owner.sessionID
    }

    private var followedReadSession: UUID? {
        // The linked holdings feed already reads the listing watch as part of checking its exact scope.
        guard FilingScope(rawValue: filingScopeRaw) != .holdings else { return nil }
        return listingReadSession
    }

    private var showsNow: Bool {
        router.tab == .updates && router.updates.isEmpty && section.wrappedValue == .now
            && scenePhase == .active && store.mode != .demo
    }

    private func signedOutQuery(now: Date) -> UpdatesArchiveQuery? {
        guard !owner.isConnected, store.mode != .demo else { return nil }
        let companies = store.followedCompanies
        let listings = exactWatchlist
        guard !companies.isEmpty || !listings.isEmpty else { return nil }
        return .init(companies: companies, listings: listings, day: InvestorDigest.day(now))
    }

    private var feedItems: [ResearchBrief] {
        guard store.mode == .live else { return [] }
        return store.items.filter { !$0.isDemo && store.isFollowing($0.symbol) }
    }

    var body: some View {
        let requestedAt = Date.now
        let query = showsNow ? signedOutQuery(now: requestedAt) : nil
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    Group {
                        switch section.wrappedValue {
                        case .now: now
                        case .upcoming: UpdatesUpcomingSection()
                        }
                    }
                    .padding(.top, 18)
                } header: {
                    TextTabs(options: [(UpdatesSection.now, "Now"), (.upcoming, "Upcoming")], selection: section)
                        .background(Palette.canvas)
                        .accessibilityIdentifier("updates.sections")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth()
        }
        .canvasBackground()
        .keaTabTitle("Updates")
        .trackScreen("updates")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
        .task(id: followedReadSession) {
            guard let session = followedReadSession else { return }
            await readFollowedFilings(session: session)
        }
        .task(id: query) {
            guard let query, signedOutReports?.query != query else { return }
            let entries = await Task.detached(priority: .userInitiated) { query.read(now: requestedAt) }.value
            guard !Task.isCancelled else { return }
            signedOutReports = (query, entries)
        }
        .onChange(of: owner.sessionID) { _, _ in
            if case .draft? = workspace?.route { workspace = nil }
            listingReadFailed = false
            linkedFilingAccount = nil
        }
    }

    @MainActor private func readFollowedFilings(session: UUID) async {
        while !Task.isCancelled, followedReadSession == session, !owner.listingWatchUnsupported {
            do {
                try await owner.readListingWatch()
                listingReadFailed = false
            } catch is CancellationError { return }
            catch { listingReadFailed = true }
            do { try await Task.sleep(for: .seconds(120)) }
            catch { return }
        }
    }

    /// The latest verified company changes first, then the other ways to follow what happened.
    private var now: some View {
            VStack(alignment: .leading, spacing: 24) {
                filingsSection
                VStack(alignment: .leading, spacing: 0) {
                    if !owner.isConnected || FilingScope(rawValue: filingScopeRaw) != .holdings {
                        updateTool("Watchlist digest", detail: "What changed by day and company", route: .investorDigest)
                        Hairline()
                    }
                    MarketNewsEntry()
                    Hairline()
                    priceAlertEntry
                    if store.mode != .demo {
                        Hairline()
                        updateTool("Filing notifications", detail: "Recent SEC alerts for your followed companies", route: .filingNotifications)
                            .accessibilityIdentifier("updates.filingNotifications")
                    }
                    if owner.isConnected && store.mode != .demo {
                        Hairline()
                        NavigationLink { FollowedListingFilingsView() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Followed stock filings").font(.kea(.headline)).foregroundStyle(Palette.ink)
                                    Text("SEC filings for the listed companies you follow").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Palette.muted).accessibilityHidden(true)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityIdentifier("updates.followedListings")
                    }
                }
                // Signed out, the private desk is a lower option, after the followed-company read and the tools.
                if !owner.isConnected && store.mode != .demo {
                    Hairline()
                    privateDesk
                }
                if owner.isConnected && store.mode != .demo {
                    Hairline()
                    UpdatesPrivateBriefs(ledger: owner.returnLedger, companies: owner.priorityCompanies) { route in
                        workspace = OwnerWorkspaceStart(route: route)
                    }
                }
                // Signed out with nothing followed, the lead card is the one way to find a company.
                if store.mode == .live && (owner.isConnected || !store.symbols.isEmpty) {
                    Hairline()
                    researchSection
                }
                // The on-demand check stays available, below the automatic result it supplements.
                if owner.connection == .connected && store.mode != .demo {
                    Hairline()
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Check SEC filings manually")
                        UpdatesFilings(
                            companies: owner.priorityCompanies,
                            open: { workspace = OwnerWorkspaceStart(route: $0) }
                        )
                        .environmentObject(owner.filingChecks)
                    }
                }
            }
    }

    private var priceAlertEntry: some View {
        let sample = store.mode == .demo
        let rules = StoredPriceAlerts.read(sample ? samplePriceRules : priceRules)?.rules ?? []
        let scope = PriceAlertChecks.Scope(session: owner.sessionID, source: marketSource?.id, sample: sample)
        return TimelineView(.periodic(from: .now, by: 60)) { clock in
            let summary = PriceAlertCheckResult.summarize(rules, checks: priceChecks.results(in: scope),
                                                          now: sample ? SampleMarketSeries.end : clock.date)
            updateTool("Price alerts", detail: priceAlertDetail(summary), route: .priceAlerts(symbol: nil))
                .accessibilityIdentifier("updates.priceAlerts")
        }
    }

    private func priceAlertDetail(_ summary: PriceAlertCheckResult.Summary) -> String {
        if summary.matches > 0 { return "\(summary.matches) of \(summary.active) targets met at recent prices" }
        if let seen = summary.lastSeen, summary.lastChecked.map({ $0 < seen }) ?? true {
            return "\(summary.active) active · Quote seen \(MarketFormat.instant(seen, range: .day))"
        }
        if let date = summary.lastChecked { return "\(summary.active) active · Checked \(MarketFormat.instant(date, range: .day))" }
        if summary.active > 0 { return "\(summary.active) active · Ready to check" }
        return "Set and check share-price thresholds"
    }

    private func updateTool(_ title: String, detail: String, route: Route) -> some View {
        Button { router.push(route, in: .updates) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private var filingsSection: some View {
        let transactionScope = owner.isConnected ? watchedIssuers : Set(store.followedCompanies.map(\.cik) + exactWatchlist.map(\.cik))
        return VStack(alignment: .leading, spacing: 10) {
            if store.mode == .demo {
                SectionHeader(title: "What changed")
                Text("Upcoming has a sample earnings calendar to explore.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                Button("Explore sample calendar") { sectionRaw = UpdatesSection.upcoming.rawValue }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                switch owner.connection {
                case .connected:
                    HStack {
                        SectionHeader(title: "What changed")
                        Picker("Filing scope", selection: $filingScopeRaw) {
                            ForEach(FilingScope.allCases, id: \.rawValue) { scope in Text(scope.rawValue).tag(scope.rawValue) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .accessibilityIdentifier("updates.filingScope")
                    }
                    if FilingScope(rawValue: filingScopeRaw) == .holdings {
                        LinkedHoldingsFilingUpdates(visible: listingReadSession != nil, selectedAccount: $linkedFilingAccount)
                            .id(owner.sessionID)
                    } else {
                        CorporateTransactionEntry(issuers: transactionScope)
                        let issuers = watchedIssuers
                        if issuers?.isEmpty == true {
                            Text("Follow a company to see its filings here.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            Button("Open Today") { router.show(.today) }.buttonStyle(SecondaryButtonStyle())
                        } else {
                            AutomatedFilingUpdates(issuerScope: issuers,
                                                   archiveCompanies: issuers == nil ? owner.priorityCompanies : connectedWatchlist,
                                                   archiveListings: issuers == nil ? [] : exactWatchlist,
                                                   archiveScope: issuers == nil ? .desk : .watchlist,
                                                   listingReadFailed: listingReadFailed,
                                                   open: { workspace = OwnerWorkspaceStart(route: $0) })
                                .id(FilingReadScope(session: owner.sessionID, issuers: issuers))
                        }
                        companyNews(transactionScope, detail: "From issuers on your watchlist")
                    }
                case .connecting, .disconnected, .failed:
                    let now = Date.now
                    let reports = signedOutReports.flatMap { $0.query == signedOutQuery(now: now) ? $0.entries : nil }
                    let lead = signedOutLead(transactionScope, filings: reports?.count, now: now)
                    SectionHeader(title: "What changed", detail: lead == .discover ? nil : "Companies you follow")
                    switch lead {
                    case .discover:
                        discoverCompanies
                    case .reading:
                        ProgressView("Reading included filings").font(.kea(.footnote))
                            .accessibilityIdentifier("updates.now.reading")
                    case .quiet:
                        Text("No included SEC filings or company announcements in the past 30 days for the companies you follow.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("updates.now.quiet")
                    case .results:
                        CorporateTransactionEntry(issuers: transactionScope)
                        IncludedFilingUpdates(entries: reports ?? [], listings: exactWatchlist, companyScope: .followed)
                        companyNews(transactionScope, detail: "From companies you follow")
                    }
                }
            }
        }
    }

    /// Original issuer announcements, from the issuers' own newsroom or SEC filing, opened in the shared reader.
    private func companyNews(_ transactionScope: Set<String>?, detail: String) -> some View {
        RecentIssuerNews(symbols: watchedSymbols, detail: detail, issuers: publisherScope,
                         excludingTransactions: Set(CorporateTransaction.recent(in: transactionScope).map(\.id)))
            .accessibilityIdentifier("updates.includedHeadlines")
    }

    private func signedOutLead(_ transactionScope: Set<String>?, filings: Int?, now: Date) -> UpdatesNowLead {
        let transactions = CorporateTransaction.recent(in: transactionScope, now: now)
        return UpdatesNowLead.state(
            followed: store.followedCompanies.count, listings: exactWatchlist.count,
            filings: filings,
            news: IncludedIssuerNews.recent(watched: watchedSymbols, now: now, transactions: CorporateTransaction.included,
                                            excludingTransactions: Set(transactions.map(\.id))).count,
            transactions: transactions.count)
    }

    /// Nothing followed yet: one direct way to the company directory.
    private var discoverCompanies: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Follow a company to see what changed")
                .font(.kea(.headline)).foregroundStyle(Palette.ink)
            Text("Updates shows original SEC filings and company announcements for the stocks you follow.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button { router.companies = []; router.show(.companies) } label: {
                Label("Find a company", systemImage: "list.bullet")
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("updates.now.findCompany")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Signed out: connecting adds private filing checks and Kea briefs; saved research stays readable.
    private var privateDesk: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Private desk")
            UpdatesConnectionPrompt()
            if owner.connection != .connecting {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { fallbacks }
                    VStack(alignment: .leading, spacing: 10) { fallbacks }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.privateDesk")
    }

    @ViewBuilder private var fallbacks: some View {
        if !store.followedCompanies.isEmpty || !exactWatchlist.isEmpty {
            Button { router.companies = []; router.show(.companies) } label: {
                Label("Browse companies", systemImage: "list.bullet")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        Button("Open Private desk") { workspace = .desk }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityHint("Saved private research stays readable without a connection")
    }

    private var researchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Research feed")
            if let retained = store.retained, !feedItems.isEmpty {
                RetainedNotice(retained: retained)
            }
            switch store.phase {
            case .loading:
                ProgressView("Refreshing research…").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            case .failed(let message):
                NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
            default:
                if feedItems.isEmpty {
                    Text(store.symbols.isEmpty
                        ? "Follow companies to see their research here."
                        : "There are no research items in the current response.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(feedItems.prefix(8)) { brief in
                BriefCard(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id),
                          openBrief: { router.push(.brief(brief.id), in: .updates) },
                          openCompany: { router.push(.company(brief.symbol), in: .updates) })
                Hairline()
            }
            if store.phase != .loading {
                if store.symbols.isEmpty {
                    Button("Follow companies") { router.show(.companies) }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Refresh research") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if feedItems.count > 8 {
                Button("Open Today") { router.show(.today) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}

/// The linked-portfolio feed is read only when explicitly selected in Updates.
private struct LinkedHoldingsFilingUpdates: View {
    let visible: Bool
    @Binding var selectedAccount: String?
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var linkedFilingStore: LinkedHoldingsFilingStore
    @State private var hasReadHoldings = false
    @State private var failed = false
    @State private var retries = 0
    @State private var handledRetry = 0

    private struct Trigger: Equatable {
        let visible: Bool
        let retries: Int
    }

    var body: some View {
        let scopeRead = linkedFilingStore.snapshot(in: owner.sessionID)
        let accounts = scopeRead?.accounts ?? []
        let account = accounts.first { $0.id == selectedAccount }
        let removed = scopeRead != nil && selectedAccount != nil && account == nil
        let snapshot = selectedAccount == nil ? scopeRead?.combined : account?.filings
        VStack(alignment: .leading, spacing: 12) {
            if accounts.count > 1 && !removed {
                Picker("Brokerage account", selection: $selectedAccount) {
                    Text("All linked accounts").tag(String?.none)
                    ForEach(accounts) { option in
                        Text(option.name).tag(Optional(option.id))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("updates.linkedAccountScope")
            }
            if failed {
                NoticeView(text: snapshot == nil ? "Couldn’t read linked holdings."
                                                  : "Couldn’t refresh linked holdings. Updates still use the last account read.",
                           symbol: "exclamationmark.triangle", tone: .caution)
            } else if let notice = snapshot?.retentionNote {
                NoticeView(text: notice, symbol: "clock", tone: .caution)
            }
            if failed || (snapshot?.unreadable ?? 0) > 0 {
                Button("Retry holdings") { retries += 1 }.buttonStyle(SecondaryButtonStyle())
            }
            if removed {
                Text("The selected brokerage account is no longer linked.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if accounts.isEmpty {
                    openPortfolio
                } else {
                    Button("Show all linked accounts") { selectedAccount = nil }
                        .buttonStyle(SecondaryButtonStyle())
                }
            } else if let snapshot {
                holdings(snapshot, account: account)
                    .id(account?.id)
            } else if !failed {
                ProgressView("Reading linked holdings").font(.kea(.footnote))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.linkedHoldings")
        .task(id: Trigger(visible: visible, retries: retries)) { await readWhileVisible() }
        .onReceive(owner.brokeragePortfolioUpdates) { result in
            guard owner.isConnected, result.session == owner.sessionID else { return }
            accept()
        }
        .onReceive(owner.$recentBrokeragePortfolio) { receipt in
            if receipt == nil, owner.isConnected, hasReadHoldings {
                hasReadHoldings = false
                failed = true
            }
        }
    }

    private var openPortfolio: some View {
        Button("Open Portfolio") {
            router.portfolio = []
            router.show(.portfolio)
        }.buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private func holdings(_ snapshot: LinkedHoldingsFilingScope.Snapshot, account: LinkedHoldingsFilingScope.Account?) -> some View {
        let accountName = account?.name
        if snapshot.accountCount == 0 {
            Text("Link a brokerage in Portfolio to see its holdings here.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            openPortfolio
        } else if snapshot.scope.isEmpty {
            Text(snapshot.unreadable > 0 ? "No linked stock holdings could be verified."
                                        : accountName.map { "\($0) has no supported stock holdings." } ?? "Linked accounts have no supported stock holdings.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else {
            let detail = accountName.map { "Filings for stocks in \($0)" }
                ?? (snapshot.accountCount == 1 ? "Filings for stocks in your linked account"
                    : "Filings for stocks across \(snapshot.accountCount) linked accounts")
            Text(detail)
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            let name = accountName ?? "All linked accounts"
            let follow = failed ? nil : PortfolioFilingFollowEntry(scope: snapshot.current, holdings: snapshot.holdingCount,
                                                                  portfolioName: name, linkedHoldings: .accounts(snapshot.currentAccountIDs))
            let digest = PortfolioDigestScope(name: name, symbols: Set(snapshot.scope.companies.map(\.symbol)), isSample: false,
                extraListings: snapshot.scope.listings, expectedListedIssuers: snapshot.scope.expectedIssuers,
                selectionID: "updates-holdings:\(account?.id ?? "all")",
                linkedAccounts: account.map { .account($0.id) } ?? .all, linkedHoldingsSession: owner.sessionID,
                holdingsNotice: failed ? "Showing filings for the last reported holdings." : snapshot.retentionNote)
            PortfolioChangesSection(scope: snapshot.scope, unreadableAccounts: snapshot.unreadable,
                                    lastReadAccounts: snapshot.retained, origin: .updates, linkedDigest: digest, followEntry: follow)
        }
    }

    @MainActor private func readWhileVisible() async {
        while visible, owner.isConnected, !Task.isCancelled {
            let remaining = owner.brokeragePortfolioReadDelay
            let delay: TimeInterval
            if retries == handledRetry, remaining > 0, failed || owner.recentBrokeragePortfolio != nil {
                if !hasReadHoldings, owner.recentBrokeragePortfolio != nil { hasReadHoldings = true }
                delay = remaining
            } else {
                handledRetry = retries
                await read()
                let next = owner.brokeragePortfolioReadDelay
                delay = next > 0 ? next : OwnerResearchStore.brokerageRefreshInterval
            }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
        }
    }

    @MainActor private func read() async {
        guard visible, owner.isConnected, !Task.isCancelled else { return }
        let session = owner.sessionID
        do {
            guard let result = try await owner.readBrokeragePortfolio(), result.status != .unavailable else {
                if !Task.isCancelled, session == owner.sessionID { failed = true }
                return
            }
            guard !Task.isCancelled, session == owner.sessionID else { return }
            accept()
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled, session == owner.sessionID { failed = true }
        }
    }

    private func accept() {
        hasReadHoldings = true
        failed = false
    }
}

// MARK: - Filing lists

/// The input for reading recent included (bundled) filing reports, or followed-listing filings when a
/// listing watch receipt is given. `nonisolated` so it can run off the main actor.
struct UpdatesArchiveQuery: Equatable {
    let companies: [ResearchCompany]
    let listings: [SECListing]
    let day: String

    nonisolated func read(watch: SECListingWatchReceipt? = nil, excluding: Set<String> = [], now: Date) -> [InvestorDigest.Entry] {
        if let watch {
            return InvestorDigest.recentFollowedFilings(companies: companies, listings: listings,
                                                       watch: watch, excluding: excluding, now: now)
        }
        return InvestorDigest.recentIncluded(companies: companies, listings: listings, now: now)
            .filter { !excluding.contains($0.id) }
    }
}

/// Filing report cards built from `InvestorDigest` entries, each saying why the company is listed.
struct IncludedFilingUpdates: View {
    let entries: [InvestorDigest.Entry]
    let listings: [SECListing]
    /// Why these companies are here (Robinhood B9); listings always say "You follow".
    var companyScope: UpdatesWhy.CompanyScope = .none
    var watch: SECListingWatchReceipt? = nil
    var featuresLead = true
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @State private var showing: Source?

    private struct Source: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        var seen = Set<String>()
        let entries = Array(self.entries.filter { seen.insert($0.company.cik).inserted }.prefix(5))
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(watch == nil ? "Included SEC filings · past 30 days" : "Followed stock filings · past 30 days")
                    .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, featured: index == 0 && featuresLead)
                    if index != entries.count - 1 { Hairline() }
                }
            }
            .fullScreenCover(item: $showing) { SafariView(url: $0.url).ignoresSafeArea() }
        }
    }

    private func watchedReport(_ entry: InvestorDigest.Entry) -> (SECListingWatchReceipt.Entry, SECListingDetailReceipt.Filing)? {
        for watched in watch?.results ?? [] where watched.listing.cik == entry.company.cik && watched.listing.symbol == entry.company.symbol {
            if let filing = watched.filings.first(where: { entry.id == "sec:\(watched.listing.cik):\($0.accession)" }) {
                return (watched, filing)
            }
        }
        return nil
    }

    private func changePill(_ pill: KeaChangePill, label: String) -> some View {
        HStack(spacing: 6) {
            pill
            Text("YoY").font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func movement(_ line: DigestReportedFigures.Line) -> (pill: KeaChangePill, label: String)? {
        if let move = line.amountMove {
            let percent = line.movement?.relativePercent
            let rate = percent.map { DigestReportedFigures.percentText($0, locale: locale) }
            let label = [move.text, rate].compactMap { $0 }.joined(separator: ", ") + " year over year"
            return (KeaChangePill(change: move.value, text: move.text, measure: .amount,
                                  percentText: rate, relativePercent: percent), label)
        }
        if case .percent(let percent)? = line.movement, let change = line.change, let pill = UpdatesWhy.pill(change) {
            return (KeaChangePill(change: percent, text: pill.text), change)
        }
        return nil
    }

    private func row(_ entry: InvestorDigest.Entry, featured: Bool) -> some View {
        let followedListings = (watch?.results.map(\.listing) ?? []) + listings
        let watched = watchedReport(entry)
        let listing = watched?.0.listing ?? followedListings.first {
            $0.cik == entry.company.cik && $0.symbol == entry.company.symbol
        }
        return VStack(alignment: .leading, spacing: 6) {
            reportHeadline(entry, listing: listing)
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("updates.recentReport.\(entry.id)")
            let why = UpdatesWhy.reason(symbol: entry.company.symbol, cik: entry.company.cik, scope: companyScope,
                                        listings: followedListings.map { ($0.symbol, $0.cik, $0.exchange) })
            Text(["Filed \(ResearchDate.display(entry.day))", why].compactMap { $0 }.joined(separator: " · "))
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("updates.included.why.\(entry.id)")
            if let figures = entry.figures, let line = figures.lines.first {
                Text(line.label).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                if let change = movement(line) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            amount(line.current, featured: featured).fixedSize(horizontal: true, vertical: false)
                            changePill(change.pill, label: change.label)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            amount(line.current, featured: featured)
                            changePill(change.pill, label: change.label)
                        }
                    }
                } else {
                    amount(line.current, featured: featured)
                    if let change = line.styledChange(locale: locale) {
                        change.font(.kea(.footnote)).monospacedDigit()
                    }
                }
                Text(figures.period).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if let note = entry.managementNote { FilingManagementExcerpt(note: note) }
            if let (checked, filing) = watched {
                let listing = checked.listing
                if checked.status == .unavailable, let lastCheck = checked.filingsRetrievedAt {
                    Text("Last verified check \(ownerClock(lastCheck))").font(.kea(.caption)).foregroundStyle(Palette.caution)
                }
                if SECListingStatementReceipt.comparisonPeriod(filing.form) != nil {
                    NavigationLink("Read what changed") {
                        SECListingStatementView(listing: listing, filing: filing)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("updates.monitored.statement.\(entry.id)")
                }
            }
            if let url = entry.source {
                Button { showing = Source(url: url) } label: {
                    Label(entry.figures?.isEarningsExhibit == true ? "Original SEC exhibit" : "Original SEC filing", systemImage: "arrow.up.right")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("updates.included.source.\(entry.id)")
            }
        }
        .padding(featured ? 14 : 0)
        .background { if featured { FilingPreviewSurface(featured: true, color: Palette.raised) } }
    }

    @ViewBuilder private func reportHeadline(_ entry: InvestorDigest.Entry, listing: SECListing?) -> some View {
        if let release = entry.earningsReceipt, let listing, IncludedListedEarnings.supports(listing) {
            NavigationLink {
                ListedEarningsHistoryReader(listing: listing, openingReleaseID: release.eventId,
                                           retainedReleases: [release], embedded: true)
            } label: { headlineLabel(entry) }
                .accessibilityHint("Opens this fiscal quarter")
        } else if let release = entry.earningsReceipt, IssuerEarningsRelease.supports(entry.company) {
            NavigationLink {
                EarningsDocumentReader(company: entry.company, openingReleaseID: release.eventId,
                                       embedded: true, retainedIssuerReleases: [release])
            } label: { headlineLabel(entry) }
                .accessibilityHint("Opens this fiscal quarter")
        } else {
            Button {
                if let listing {
                    router.push(.secListing(listing), in: .updates)
                } else {
                    router.push(.companySection(symbol: entry.company.symbol, section: .financials), in: .updates)
                }
            } label: { headlineLabel(entry) }
        }
    }

    private func headlineLabel(_ entry: InvestorDigest.Entry) -> some View {
        HStack {
            Text("\(entry.company.symbol) · \(entry.title)")
                .font(.kea(.headline)).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }
}

extension IncludedFilingUpdates {
    /// The lead amount large; an unlabeled amount's "reported" sits beside it in small type.
    @ViewBuilder func amount(_ text: String, featured: Bool) -> some View {
        if featured, text.hasSuffix(" reported") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(text.dropLast(" reported".count))).font(.display(size: 38, weight: .light)).monospacedDigit()
                Text("reported").font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(text).font(featured ? .display(size: 38, weight: .light) : .kea(.headline)).monospacedDigit()
        }
    }
}

/// On-demand SEC filing check for up to five watchlist companies, through OwnerFilingCheckStore.
private struct UpdatesFilings: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var filings: OwnerFilingCheckStore
    let companies: [ResearchCompany]
    let open: (OwnerRoute) -> Void
    private var symbols: [String] { Array(companies.prefix(5).map(\.symbol)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if symbols.isEmpty {
                Text("There are no companies to check on the private desk.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                Text("On demand · \(symbols.joined(separator: " · "))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let snapshot = filings.snapshot(for: owner.sessionID) {
                    results(snapshot)
                }
            }
        }
        .onChange(of: owner.sessionID, initial: true) { _, _ in adoptSession() }
        .onChange(of: owner.companies) { _, _ in adoptSession() }
    }

    private func adoptSession() {
        filings.adopt(sessionID: owner.sessionID, companies: owner.companies) { [weak owner] symbols in
            guard let owner else { throw OwnerFilingCheckError.unavailable }
            return try await owner.checkFilings(symbols: symbols)
        }
    }

    @ViewBuilder private func results(_ snapshot: OwnerFilingCheckStore.Snapshot) -> some View {
        if snapshot.phase == .checking {
            ProgressView("Checking SEC filings…")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            Button(snapshot.latestReceipt == nil ? "Check SEC filings" : "Check again") {
                filings.check(symbols: symbols)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        if case .failed(let message) = snapshot.phase {
            NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
        }
        let observations = snapshot.observations.filter { !Set(symbols).isDisjoint(with: $0.symbols) }
        ForEach(observations) { observation in
            ForEach(companies.filter { observation.symbols.contains($0.symbol) }.prefix(1)) { company in
                UpdatesFilingCompany(observation: observation, company: company, open: open)
                Hairline()
            }
        }
        if let receipt = snapshot.latestReceipt, !observations.isEmpty {
            OwnerLimitsDisclosure(title: "What this check covers",
                                  notes: ["Up to 100 recent supported SEC filings for each checked company."] + receipt.warnings)
        }
    }
}

/// One company's filing check result: new, first snapshot, nothing new, or failed.
private struct UpdatesFilingCompany: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let observation: OwnerFilingObservation
    let company: ResearchCompany
    let open: (OwnerRoute) -> Void

    private var status: String {
        switch observation.state {
        case .firstSnapshot: observation.items.isEmpty ? "No supported filings in the checked window" : "Recent filings · first check"
        case .newToLastCheck: "New since your last check"
        case .noNewWithinCheckedWindow: "Nothing new in the checked window"
        case .failed: observation.previousSuccessful == nil ? "Couldn’t check filings" : "Couldn’t check · showing the earlier result"
        }
    }

    private var items: [OwnerFilingDescriptor] {
        switch observation.state {
        case .firstSnapshot, .newToLastCheck: observation.items
        case .noNewWithinCheckedWindow: observation.receipt.items
        case .failed: observation.previousSuccessful?.items ?? []
        }
    }

    var body: some View {
        let session = owner.sessionID
        VStack(alignment: .leading, spacing: 4) {
            Button {
                guard owner.isConnected, owner.sessionID == session else { return }
                open(.company(company.symbol))
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(company.name).font(.kea(.headline)).foregroundStyle(Palette.ink)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold))
                        .foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Open \(company.name), ticker \(company.symbol)")

            Text(status).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(items.prefix(observation.state == .newToLastCheck ? 3 : 1), id: \.filingId) { item in
                OwnerFilingLinkRow(item: item, isNew: observation.state == .newToLastCheck,
                                   draft: owner.storedDraft(forFilingID: item.filingId, symbols: observation.symbols),
                                   company: company) { route in
                    guard owner.isConnected, owner.sessionID == session,
                          owner.storedDraft(forFilingID: item.filingId, symbols: observation.symbols) == route else { return }
                    open(route)
                }
            }
            if let clock = OwnerFilingCompanyRow.clock(observation) {
                Text(clock).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Stored private versions use the same list reads as the private desk. The
/// listing has no source expiry, so only an already verified draft can supply a title.
private struct UpdatesPrivateBriefs: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @ObservedObject var ledger: OwnerReturnLedger
    let companies: [ResearchCompany]
    let open: (OwnerRoute) -> Void

    private struct Item: Identifiable {
        let company: ResearchCompany
        let summary: OwnerDraftSummary
        let generated: Date
        var id: String { company.symbol }
    }

    private var symbols: [String] { companies.map(\.symbol) }
    private var loading: Bool {
        symbols.contains { symbol in
            owner.loadingSymbols.contains(symbol) || (owner.listings[symbol] == nil && owner.listErrors[symbol] == nil)
        }
    }
    private var failed: [String] { symbols.filter { owner.listErrors[$0] != nil } }

    private var items: [Item] {
        var issuers = Set<String>()
        return companies.compactMap { company -> Item? in
            guard let listing = owner.listings[company.symbol], issuers.insert(company.cik).inserted else { return nil }
            return listing.items.compactMap { summary in
                guard !summary.isAccessRedacted, let date = ResearchDate.parse(summary.generatedAt) else { return nil }
                return Item(company: company, summary: summary, generated: date)
            }
            .max { $0.generated < $1.generated }
        }
        .sorted { $0.generated == $1.generated ? $0.id < $1.id : $0.generated > $1.generated }
    }

    var body: some View {
        let session = owner.sessionID
        let rows = items
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Private briefs", detail: "AI-generated research · review not verified")
            if !failed.isEmpty {
                NoticeView(text: "Couldn’t check private briefs for \(failed.joined(separator: ", ")).",
                           symbol: "exclamationmark.triangle", tone: .caution)
            }
            if rows.isEmpty && !loading && failed.isEmpty {
                Text("There are no private versions available for these companies. Check SEC filings above for original documents.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(rows) { item in
                row(item, session: session)
                if item.id != rows.last?.id { Hairline() }
            }
            if loading {
                ProgressView("Checking stored private briefs…")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if !symbols.isEmpty {
                Button(failed.isEmpty ? "Refresh private briefs" : "Retry brief check") {
                    let requested = failed.isEmpty ? symbols : failed
                    Task {
                        guard owner.isConnected, owner.sessionID == session else { return }
                        await owner.refreshDrafts(symbols: requested)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .task(id: session) {
            guard owner.isConnected, owner.sessionID == session else { return }
            owner.loadMissingLists(symbols)
        }
    }

    private func row(_ item: Item, session: UUID) -> some View {
        let saved = readableSaved(item)
        let foreground = owner.isSaved(item.summary.versionId) ? nil : owner.availableDraft(owner.selectedDraft)
        let readable = saved ?? foreground.flatMap { item.summary.matches($0, company: item.company) ? $0 : nil }
        let state = returnState(item)
        return Button {
            guard owner.isConnected, owner.sessionID == session,
                  owner.listings[item.company.symbol]?.items.contains(item.summary) == true else { return }
            open(.draft(symbol: item.company.symbol, versionID: item.summary.versionId, preferSaved: readableSaved(item) != nil))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    Text(readable?.draft.title ?? item.company.name).font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text("Generated \(ownerClock(item.summary.generatedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    if let state {
                        Text(state).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    if saved != nil {
                        Label("Saved on this iPhone", systemImage: "bookmark.fill")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold))
                    .foregroundStyle(Palette.faint).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this version of the private brief for \(item.company.name)")
    }

    private func readableSaved(_ item: Item) -> OwnerDraft? {
        guard let draft = owner.availableSavedDraft(item.summary.versionId),
              item.summary.matches(draft, company: item.company) else { return nil }
        return draft
    }

    private func returnState(_ item: Item) -> String? {
        if owner.listErrors[item.company.symbol] != nil { return "From the previous check" }
        guard !owner.loadingSymbols.contains(item.company.symbol), let origin = owner.returnOrigin else { return nil }
        switch ledger.assessment(origin: origin, companyID: item.company.cik, summary: item.summary) {
        case .differentFiling: return "Different filing since your last read"
        case .sameFiling: return "New brief version from the same filing"
        case .seen: return "Opened"
        default: return nil
        }
    }
}

// MARK: - Connection prompt

/// Prompt to connect (or reconnect to a remembered) owner server, used on Updates, Portfolio and filing update pages.
struct UpdatesConnectionPrompt: View {
    var filingSymbol: String? = nil
    var portfolio: Bool = false
    var openConnection: (() -> Void)? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var showConnection = false
    @State private var reconnectFailure: String?

    var body: some View {
        Group {
            if owner.connection == .connecting {
                Label(portfolio ? "Connecting Kea…" : "Connecting to the private desk…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                controls
            }
        }
        .task { await owner.loadRememberedConnection() }
        .sheet(isPresented: $showConnection) {
            if portfolio { OwnerConnectionView(closePortfolioSetup: { showConnection = false }) }
            else { NavigationStack { OwnerConnectionView() } }
        }
    }

    private func description(for state: UpdatesReconnect.State) -> String {
        if portfolio {
            if owner.brokerageAccessRejected { return "Kea couldn’t authorize access to your linked accounts. Reconnect Kea to check access." }
            return "Restore access to see the brokerage accounts you already linked."
        }
        if let filingSymbol {
            return "Connect your private desk to open this \(filingSymbol) filing."
        }
        if state.failure != nil { return "Filing updates and Kea briefs need the private connection." }
        return state.action == .connect ? "Connect your private desk to see filing updates and Kea briefs."
                                        : "Reconnect to see filing updates and Kea briefs."
    }

    private var controls: some View {
        let state = UpdatesReconnect.state(connection: owner.connection, canRemember: owner.canRememberConnection,
                                           rememberedOrigin: owner.rememberedConnectionOrigin,
                                           rememberedWarning: owner.rememberedConnectionWarning)
        return VStack(alignment: .leading, spacing: 10) {
            if portfolio {
                Text(owner.brokerageAccessRejected ? "Linked account access needs attention" : "This iPhone is disconnected")
                    .font(.display(.title3, weight: .semibold))
            }
            if let failure = state.failure {
                // The store's sanitized message, unchanged.
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.kea(.footnote)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
            if let warning = state.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.kea(.footnote)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
            // "Reconnect" only when there is a remembered connection to return to.
            Text(description(for: state))
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            switch state.action {
            case .reconnect(let origin):
                VStack(alignment: .leading, spacing: 4) {
                    Text("Remembered server").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    Text(origin).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Remembered server origin: " + origin)
                Button {
                    reconnectFailure = nil
                    Task {
                        do { try await owner.reconnectRemembered(expectedOrigin: origin) }
                        catch is CancellationError {}
                        catch {
                            reconnectFailure = "The remembered connection could not be started. Nothing was sent to a different origin. Unlock this iPhone, check the origin above, or choose a current session file."
                        }
                    }
                } label: {
                    if owner.isReadingRememberedConnection { ProgressView("Opening saved connection…") }
                    else { Label(portfolio ? "Reconnect linked accounts" : "Reconnect", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(owner.isReadingRememberedConnection)
                .accessibilityHint(portfolio
                    ? "Connects to the remembered server shown above and reads your linked accounts."
                    : "Sends the remembered session token only to the exact origin shown. It reads your updates and does not start AI.")
                if let reconnectFailure {
                    Text(reconnectFailure).font(.kea(.footnote)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                }
                Button(portfolio ? "Use a connection file" : "Other connection options", action: presentConnection)
                    .buttonStyle(SecondaryButtonStyle())
            case .connect:
                Button(action: presentConnection) {
                    Label(portfolio ? "Restore linked accounts" : "Connect", systemImage: "lock.open")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityHint(portfolio ? "Opens setup for your Kea connection file" : "Opens the verified connection sheet")
            }
        }
        .onChange(of: owner.rememberedConnectionOrigin) { _, _ in reconnectFailure = nil }
    }

    private func presentConnection() {
        if let openConnection { openConnection() }
        else { showConnection = true }
    }
}

// BEGIN FOUNDATION UPDATES NOW LEAD
/// What signed-out Updates → Now leads with. Pure, so each state can be checked off-device.
enum UpdatesNowLead: Equatable {
    /// Nothing followed: one direct way to find a company.
    case discover
    case reading
    /// Companies followed, but nothing included from the past 30 days.
    case quiet
    /// Original filings, transactions or announcements from followed companies.
    case results

    static func state(followed: Int, listings: Int, filings: Int?, news: Int, transactions: Int) -> Self {
        guard followed + listings > 0 else { return .discover }
        if (filings ?? 0) + news + transactions > 0 { return .results }
        return filings == nil ? .reading : .quiet
    }
}
// END FOUNDATION UPDATES NOW LEAD

// BEGIN FOUNDATION UPDATES RECONNECT
/// What disconnected Updates offers. Pure, so every connection state can be checked off-device.
enum UpdatesReconnect {
    enum Action: Equatable {
        /// One tap reconnects to exactly this remembered origin.
        case reconnect(String)
        /// Open the verified connection sheet.
        case connect
    }

    struct State: Equatable {
        let action: Action
        let failure: String?
        let warning: String?
    }

    static func state(connection: OwnerResearchStore.Connection, canRemember: Bool,
                      rememberedOrigin: String?, rememberedWarning: String?) -> State {
        let failure: String? = if case .failed(let message) = connection { message } else { nil }
        // Reconnect only where remembering is supported, an origin was read and nothing is wrong
        // with the remembered item; otherwise the sheet handles forget, replace or a new file.
        if canRemember, rememberedWarning == nil, let origin = rememberedOrigin, !origin.isEmpty {
            return State(action: .reconnect(origin), failure: failure, warning: nil)
        }
        return State(action: .connect, failure: failure, warning: canRemember ? rememberedWarning : nil)
    }
}
// END FOUNDATION UPDATES RECONNECT


/// Filings Kea's server last checked for the SEC listings the reader follows, grouped by exact issuer.
/// Private to the connected desk; nothing here is generated, summarized or notified.
struct FollowedListingFilingsView: View {
    var inFollowSheet = false
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var failed = false
    @State private var refreshingSession: UUID?
    @State private var expanded: Set<String> = []

    private var activeSession: UUID? { owner.isConnected && scenePhase == .active ? owner.sessionID : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Kea checks the companies you follow for SEC filings while your private server is running.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if !owner.isConnected {
                    Text("Connect your private desk to see followed filings.").foregroundStyle(Palette.muted)
                } else if owner.listingWatchUnsupported {
                    Text("Following filings isn’t available on this private desk.").foregroundStyle(Palette.muted)
                } else if let receipt = owner.currentListingWatch {
                    if receipt.results.isEmpty {
                        Text("Follow holdings from Portfolio or choose Follow filings on a company’s SEC page.")
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(receipt.results) { entry in group(entry); Hairline() }
                    if failed {
                        Text("Couldn’t refresh. Showing the last list read in this session.").font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        Button("Try again") { Task { await refresh() } }
                    }
                } else if failed {
                    Text("Followed filings couldn’t be read.").foregroundStyle(Palette.muted)
                    Button("Try again") { Task { await refresh() } }
                } else {
                    ProgressView("Reading followed filings")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Followed stock filings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let session = activeSession, !owner.listingWatchUnsupported {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh followed filings")
                        .disabled(refreshingSession == session)
                }
            }
        }
        .refreshable { await refresh() }
        .task(id: activeSession) {
            guard let session = activeSession else { return }
            while !Task.isCancelled, activeSession == session {
                await refresh()
                guard !owner.listingWatchUnsupported else { return }
                let entries = owner.currentListingWatch?.results ?? []
                guard failed || !entries.isEmpty else { return }
                let delay = entries.contains { $0.status == .starting } ? 20 : 120
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            }
        }
    }

    private func refresh() async {
        guard let session = activeSession, refreshingSession != session else { return }
        refreshingSession = session
        defer { if refreshingSession == session { refreshingSession = nil } }
        do {
            _ = try await owner.readListingWatch()
            if activeSession == session { failed = false }
        }
        catch is CancellationError { return }
        catch { if activeSession == session { failed = true } }
    }

    @ViewBuilder private func group(_ entry: SECListingWatchReceipt.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if inFollowSheet {
                    NavigationLink {
                        SECListingView(listing: entry.listing, originTab: router.tab)
                    } label: { listingLabel(entry.listing) }
                } else {
                    Button { router.push(.secListing(entry.listing)) } label: { listingLabel(entry.listing) }
                }
            }
            .buttonStyle(RowPressStyle())
            // The exact followed listing, so the company opens directly without another search.
            .accessibilityHint("Opens \(entry.listing.symbol) on \(entry.listing.exchange)")
            .accessibilityIdentifier("updates.followed.\(entry.listing.id)")
            Text(SECListingWatchText.status(entry, clock: ownerClock))
                .font(.kea(.caption)).foregroundStyle(entry.status == .watching ? Palette.muted : Palette.caution)
                .fixedSize(horizontal: false, vertical: true)
            if entry.filingsRetrievedAt != nil && entry.filings.isEmpty {
                Text("No recent filings of the monitored forms were found.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            let filings = entry.filings.sorted { ($0.filedAt, $0.accession) > ($1.filedAt, $1.accession) }
            let shown = expanded.contains(entry.id) ? filings : Array(filings.prefix(4))
            ForEach(shown) { filing in row(filing, entry: entry) }
            if filings.count > shown.count {
                Button("Show all \(filings.count) filings") { expanded.insert(entry.id) }.font(.kea(.footnote, weight: .semibold))
            }
        }
    }

    private func listingLabel(_ listing: SECListing) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(listing.name).font(.kea(.headline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text("\(listing.symbol) · \(listing.exchange)").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    @ViewBuilder private func row(_ filing: SECListingDetailReceipt.Filing, entry: SECListingWatchReceipt.Entry) -> some View {
        if let url = entry.listing.originalURL(filing.documentUrl, accession: filing.accession) {
            VStack(alignment: .leading, spacing: 2) {
                let report = FilingAlert.ListedReport(listing: entry.listing, accession: filing.accession, form: filing.form,
                                                      filedAt: filing.filedAt, documentURL: filing.documentUrl)
                if report.canOpen {
                    NavigationLink {
                        ListedFilingNotificationPage(report: report, origin: router.tab)
                    } label: {
                        HStack {
                            Text(SECListingWatchText.label(filing)).font(.kea(.subheadline, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                        .foregroundStyle(Palette.ink)
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityHint("Opens this filing in Kea")
                    .accessibilityIdentifier("updates.followed.filing.\(report.listing.id).\(report.accession)")
                } else {
                    Text(SECListingWatchText.label(filing)).font(.kea(.subheadline, weight: .semibold))
                }
                let relation = SECListingWatchText.relation(filedAt: filing.filedAt, followedAt: entry.followedAt)
                Text("Filed \(ResearchDate.display(filing.filedAt))\(relation.map { " · " + SECListingWatchText.relationText($0) } ?? "")")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if let report = entry.verifiedStatementPreview(for: filing, now: .now) {
                    ForEach(report.headlineMetrics) { metric in
                        if let amounts = metric.amounts {
                            let value = amounts.current.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)))
                            let prior = amounts.prior.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)))
                            Text("\(metric.displayLabel) · \(metric.unit) \(value) vs \(prior) a year earlier")
                                .font(.kea(.footnote, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
                        }
                    }
                } else if let release = entry.verifiedEarningsRelease(for: filing, now: .now),
                          let figures = EarningsCalendarResult.from(release, now: .now) {
                    figures.summaryParts(locale: locale, dilutedEPSLabel: "GAAP diluted EPS").styledSummary()
                        .font(.kea(.footnote, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
                        .accessibilityIdentifier("updates.exhibit.figures.\(filing.accession)")
                }
                if SECListingStatementReceipt.comparisonPeriod(filing.form) != nil {
                    NavigationLink {
                        SECListingStatementView(listing: entry.listing, filing: filing)
                    } label: {
                        Text("Read what changed").font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 40)
                    }
                    .accessibilityIdentifier("updates.report.\(filing.accession)")
                }
                // The exhibit comes first only when it is bound to this issuer and accession.
                if let exhibit = entry.listing.earningsExhibitURL(for: filing) {
                    CompactSECFilingLink(title: "Read earnings exhibit", url: exhibit)
                        .accessibilityIdentifier("updates.exhibit.\(filing.accession)")
                }
                CompactSECFilingLink(title: "Original \(filing.form)", url: url)
            }
            .accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Now and Upcoming

/// Now or Upcoming, stored under `kea.updates.section.v1` so Today can open Updates on Upcoming.
enum UpdatesSection: String {
    case now, upcoming
    static let storageKey = "kea.updates.section.v1"
}

/// Upcoming: confirmed reporting events for the companies the reader follows, then each one's latest
/// verified release. Dates come from the supported issuer calendars and event feeds and
/// results come from SEC releases and TSMC monthly filings kept by the filing monitor.
struct UpdatesUpcomingSection: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedWatchlist = Data()
    @State private var attempt = 0
    @State private var read: Read?
    @State private var source: SourceLink?
    @ScaledMetric(relativeTo: .largeTitle) private var featuredSize: CGFloat = 64
    @ScaledMetric(relativeTo: .title) private var tileSize: CGFloat = 30

    private struct SourceLink: Identifiable { let url: URL; var id: URL { url } }

    private struct Request: Equatable {
        let session: UUID
        let followed: [ResearchCompany]
        let exactListings: [SECListing]
        let attempt: Int
    }

    private struct Read {
        let request: Request
        let coveredListings: [SECListing]
        let schedule: [EarningsCalendarEvent]
        let uncheckedSchedules: [String]
        let reported: [EarningsCalendarEvent]
        let filingWatch: OwnerFilingWatch?
        let retainedEarnings: ListedEarningsArchiveReceipt?
        let at: Date
    }

    /// The same followed-company scope Today and the earnings calendar use on the private desk.
    private var followed: [ResearchCompany] {
        PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }

    private var exactListings: [SECListing] { IncludedListingWatchlist.listings(from: includedWatchlist) }

    private var request: Request? {
        guard owner.isConnected, store.mode != .demo else { return nil }
        return Request(session: owner.sessionID, followed: followed, exactListings: exactListings, attempt: attempt)
    }

    private var current: Read? {
        guard let request, let read, read.request == request else { return nil }
        return read
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if store.mode == .demo {
                Text("Sample mode has no confirmed reporting dates. The earnings calendar shows fictional dates for exploring.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else if !owner.isConnected {
                includedUpcoming(for: store.followedCompanies)
            } else if let current {
                if current.request.followed.isEmpty && current.coveredListings.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Upcoming reports")
                        Text("Follow companies on Today to see their confirmed reporting dates and latest results here.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Button { router.show(.today) } label: { Label("Open Today", systemImage: "list.bullet") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    content(current)
                }
            } else {
                includedUpcoming(for: followed)
                ProgressView("Checking for newer reporting dates…").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            calendarLink
            if store.mode != .demo { macroCalendarLink }
        }
        .task(id: request) { await load(request) }
        .sheet(item: $source) { SafariView(url: $0.url).ignoresSafeArea() }
        .onChange(of: owner.sessionID) { _, _ in source = nil }
        .onChange(of: owner.listingWatchState?.revision) { previous, _ in
            if previous != nil { attempt += 1 }
        }
    }

    @ViewBuilder private func includedUpcoming(for followed: [ResearchCompany]) -> some View {
        let now = Date()
        let scheduleCompanies = EarningsCalendarEvent.followedScheduleCompanies(followed, exactListings: exactListings)
        let schedule = (EarningsCalendarEvent.includedSchedule(companies: scheduleCompanies, now: now)
                        + EarningsCalendarEvent.widerIncludedSchedule(now: now, for: exactListings)).sorted { $0.date < $1.date }
        if let next = schedule.first {
            featuredCard(next, now: now, inWeek: false)
            ForEach(schedule.dropFirst().prefix(3)) { event in
                tileRow(event, now: now)
                Hairline()
            }
        }
        let reports = EarningsCalendarEvent.merge(
            releases: EarningsCalendarEvent.reports(companies: followed, now: now),
            filings: EarningsCalendarEvent.widerIncludedReports(now: now, for: exactListings, excluding: followed))
        var seen = Set<String>()
        let latest = reports.filter { seen.insert($0.symbol).inserted }
        lastReported(Array(latest.prefix(5)), detail: "Latest included SEC figures for your followed companies.")
        if schedule.isEmpty && !owner.isConnected {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Upcoming reports")
                UpdatesConnectionPrompt()
            }
        }
    }

    @ViewBuilder private func content(_ read: Read) -> some View {
        let byID = Dictionary((read.schedule + read.reported).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let plan = UpdatesUpcoming.plan(
            entries: read.schedule.map { .init(id: $0.id, symbol: $0.symbol, date: $0.date, upcoming: true) }
                + read.reported.map { .init(id: $0.id, symbol: $0.symbol, date: $0.date, upcoming: false) },
            followed: read.request.followed.map(\.symbol) + read.coveredListings.map(\.symbol),
            confirmable: Set(IssuerCalendarReceipt.sourcesBySymbol.keys).union(read.schedule.compactMap { $0.exactListing?.symbol }),
            now: read.at, calendar: calendar)
        let week = plan.days.flatMap(\.entries)
        let featured = (week.first ?? plan.next).flatMap { byID[$0.id] }
        VStack(alignment: .leading, spacing: 14) {
            if !read.uncheckedSchedules.isEmpty {
                NoticeView(text: "Couldn’t confirm current reporting dates for \(read.uncheckedSchedules.joined(separator: ", ")).",
                           symbol: "exclamationmark.triangle", tone: .caution)
                Button("Check again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            }
            if let featured {
                featuredCard(featured, now: read.at, inWeek: !week.isEmpty)
            } else if read.uncheckedSchedules.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No confirmed reports ahead").font(.display(.title3)).foregroundStyle(Palette.ink)
                    Text(plan.latest.isEmpty ? "Browse the earnings calendar for reported results."
                                            : "See the latest reported results below.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                .surface(padding: 18)
                .accessibilityIdentifier("updates.upcoming.quietWeek")
            }
            if week.isEmpty, featured != nil, read.uncheckedSchedules.isEmpty {
                Text("Nothing is confirmed for your companies this week.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("updates.upcoming.quietWeek")
            }
            let rest = week.dropFirst().compactMap { byID[$0.id] }
            if !rest.isEmpty {
                Text("Also this week").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    .padding(.top, 6).accessibilityAddTraits(.isHeader)
                ForEach(rest, id: \.id) { event in tileRow(event, now: read.at); Hairline() }
            }
            let coverage = [UpdatesUpcoming.scopeText(count: Set(read.request.followed.map(\.symbol) + read.coveredListings.map(\.symbol)).count),
                            UpdatesUpcoming.coverageText(unconfirmed: plan.unconfirmed)].compactMap { $0 }.joined(separator: " ")
            Text(coverage).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("updates.upcoming.coverage")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.upcoming")
        lastReported(plan.latest.compactMap { byID[$0.id] }, detail: "Latest SEC financial results and monthly sales for your followed companies.")
    }

    @ViewBuilder private func lastReported(_ events: [EarningsCalendarEvent], detail: String) -> some View {
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Last reported", detail: detail)
                ForEach(events) { event in reportedRow(event); Hairline() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("updates.lastReported")
        }
    }

    /// The next confirmed report: a large, light countdown anchored beside the company and its exact time.
    private func featuredCard(_ event: EarningsCalendarEvent, now: Date, inWeek: Bool) -> some View {
        let countdown = UpdatesUpcoming.countdown(to: event.date, now: now, calendar: calendar)
        return VStack(alignment: .leading, spacing: 14) {
            Text(event.includedScheduleDay != nil ? "Published schedule" :
                 inWeek ? (event.kind == .investorEvent ? "Next investor event" : "Next report") : "Next confirmed · after this week")
                .font(.mono(.caption, weight: .semibold)).tracking(0.6).foregroundStyle(Palette.muted).textCase(.uppercase)
            companyButton(event) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(countdown.value).font(.display(size: featuredSize, weight: .light)).monospacedDigit()
                            .foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.5)
                        Text(countdown.unit).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    .accessibilityElement(children: .combine)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(event.symbol) · \(event.title)").font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text(event.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute().timeZone(.specificName(.short))))
                            .font(.kea(.subheadline)).foregroundStyle(Palette.ink).monospacedDigit()
                        detailLines(event)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("updates.upcoming.event.\(event.id)")
            actions(event)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
        .accessibilityIdentifier("updates.upcoming.featured")
    }

    /// Another event this week: a date tile with the day's numeral, then the company and time.
    private func tileRow(_ event: EarningsCalendarEvent, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            companyButton(event) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Text(event.date.formatted(.dateTime.weekday(.abbreviated))).font(.kea(.caption2, weight: .semibold))
                            .foregroundStyle(Palette.muted).textCase(.uppercase)
                        Text(event.date.formatted(.dateTime.day())).font(.display(size: tileSize, weight: .light))
                            .monospacedDigit().foregroundStyle(Palette.ink)
                    }
                    .frame(minWidth: 44)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(event.symbol) · \(event.title)").font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text(event.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute().timeZone(.specificName(.short))))
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        detailLines(event)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("updates.upcoming.event.\(event.id)")
            actions(event)
        }
    }

    @ViewBuilder private func detailLines(_ event: EarningsCalendarEvent) -> some View {
        if let period = event.fiscalPeriod {
            Text(period).font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else if let end = event.periodEnd {
            Text("Period ended \(ResearchDate.display(end))").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        if let checked = event.scheduleCheckedAt {
            Text("\(event.scheduleIsCurrent ? "Confirmed" : "Last confirmed") \(checked.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                .font(.kea(.caption)).foregroundStyle(event.scheduleIsCurrent ? Palette.muted : Palette.caution)
        }
        if let includedDay = event.includedScheduleDay {
            Text("Included schedule · checked \(ResearchDate.display(includedDay))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    /// Reminder and the issuer's own announcement, side by side when they fit.
    private func actions(_ event: EarningsCalendarEvent) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { actionItems(event) }
            VStack(alignment: .leading, spacing: 0) { actionItems(event) }
        }
    }

    @ViewBuilder private func actionItems(_ event: EarningsCalendarEvent) -> some View {
        ReportingReminderControl(event: event, sample: false, showsSource: false)
        if let url = event.source {
            Button { source = SourceLink(url: url) } label: {
                Label("Issuer’s calendar", systemImage: "safari").font(.kea(.footnote, weight: .semibold))
                    .foregroundStyle(Palette.focus).frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the original investor relations announcement")
        }
    }

    private func companyButton<Label: View>(_ event: EarningsCalendarEvent, @ViewBuilder label: () -> Label) -> some View {
        Button {
            if let listing = event.exactListing { router.push(.secListing(listing), in: .updates) }
            else { router.push(.companySection(symbol: event.symbol, section: .research), in: .updates) }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                label()
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.faint)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Opens company research")
    }

    private func reportedRow(_ event: EarningsCalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            companyButton(event) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Filed \(event.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    Text("\(event.symbol) · \(event.title)").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    if event.includedReport {
                        Text("Included SEC figures").font(.mono(.caption2, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                    if let month = event.monthlyReport {
                        monthlyRevenueSummary(month).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                            .monospacedDigit()
                        Text("Month ended \(ResearchDate.display(month.currentEnd))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    } else if let result = event.result {
                        result.summaryParts(locale: locale, dilutedEPSLabel: event.dilutedEPSLabel).styledSummary()
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                            .monospacedDigit()
                    } else if let figures = event.filedFigures {
                        figures.summaryParts(locale: locale).styledSummary(separatedBy: " · ")
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                            .monospacedDigit()
                        if let end = event.periodEnd {
                            Text("\(event.fiscalPeriod ?? "Period") ended \(ResearchDate.display(end))")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    } else if event.resultWithheld {
                        Text("The available records for this filing report different figures.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("updates.reported.\(event.id)")
            if let result = event.result {
                CompactSECFilingLink(title: "Original SEC earnings exhibit", url: result.exhibit)
                    .accessibilityIdentifier("updates.reported.source.\(event.id)")
            } else if let url = event.source {
                CompactSECFilingLink(title: event.monthlyReport == nil ? "Original SEC document" : "Original SEC monthly filing", url: url)
                    .accessibilityIdentifier("updates.reported.source.\(event.id)")
            }
            quarterLink(event)
            if let company = event.exactListing, let filing = event.statementFiling {
                NavigationLink {
                    SECListingStatementView(listing: company, filing: filing)
                } label: {
                    Text("Read what changed").font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("updates.reported.details.\(event.id)")
            }
        }
    }

    @ViewBuilder private func quarterLink(_ event: EarningsCalendarEvent) -> some View {
        if let listing = event.exactListing {
            let now = Date.now
            let archived = current?.retainedEarnings?.releases(for: listing, now: now) ?? []
            let checked = owner.currentListingWatch?.entry(for: listing)?.verifiedEarningsRelease(now: now)
            let retained = archived + (checked.map { [$0] } ?? [])
            let direct = event.kind == .release && event.result?.revenue != nil
            let companion = EarningsCalendarEvent.companionRelease(for: event,
                in: IncludedListedEarnings.forListing(listing, now: now) + retained, now: now)
            if let id = direct ? event.id : companion?.id {
                quarterLink(id, title: direct ? "Read this quarter" : "Read earnings release") {
                    ListedEarningsHistoryReader(listing: listing, openingReleaseID: id, retainedReleases: retained, embedded: true)
                }
            }
        } else if event.kind == .release, event.result?.revenue != nil,
                  let company = (owner.isConnected ? followed : store.followedCompanies).first(where: {
                $0.symbol == event.symbol && event.id.hasPrefix("sec:\($0.cik):") && IssuerEarningsRelease.supports($0)
            }) {
            let releases = current?.filingWatch?.items ?? []
            quarterLink(event.id) {
                EarningsDocumentReader(company: company, openingReleaseID: event.id, embedded: true, retainedIssuerReleases: releases)
            }
        }
    }

    private func quarterLink<Destination: View>(_ id: String, title: String = "Read this quarter",
                                                @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            Label(title, systemImage: "chart.bar.xaxis")
                .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityIdentifier("updates.reported.quarter.\(id)")
    }

    private func monthlyRevenueSummary(_ report: OwnerFilingWatch.VerifiedMonthlyRevenue) -> Text {
        let figure = WatchlistRevenue(period: .month, end: report.currentEnd, amount: report.currentTWD,
                                      currency: "TWD", change: report.change, source: report.filing)
        let revenue = Text("Revenue \(figure.displayAmount(locale: locale))")
        guard let change = report.change else { return revenue }
        let percent = change.formatted(.percent.precision(.fractionLength(1))
            .sign(strategy: .always(includingZero: false)).locale(locale))
        return revenue + Text(", ") + Text(percent).foregroundStyle(ChangeTint.forFraction(change)) + Text(" year over year")
    }

    private var calendarLink: some View {
        Button { router.push(.earningsCalendar, in: .updates) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Earnings calendar").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text("Every covered date by month, portfolio or company, with reminders").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("updates.earningsCalendar")
    }

    private var macroCalendarLink: some View {
        NavigationLink {
            MacroCalendarView()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("U.S. macro calendar").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text("Fed decisions, jobs and inflation dates").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("updates.macroCalendar")
    }

    /// Issuer schedules for followed covered companies, and the retained filing receipt for their releases.
    @MainActor private func load(_ requested: Request?) async {
        guard let requested, requested == request else { return }
        let covered = EarningsCalendarEvent.followedScheduleCompanies(requested.followed, exactListings: requested.exactListings)
            .filter { IssuerCalendarReceipt.issuersBySymbol[$0.symbol] == $0.cik }
        async let watch = requested.followed.isEmpty ? nil : try? await owner.readFilingWatch()
        async let listings = try? await owner.readListingWatch()
        async let listingEarnings = try? await owner.readListedEarningsArchive()
        var unchecked = covered.map(\.symbol)
        var schedule: [EarningsCalendarEvent] = []
        var readSources = Set<String>()
        if !covered.isEmpty {
            do {
                if let receipt = try await owner.readReportingCalendar(for: covered) {
                    schedule = EarningsCalendarEvent.refreshedSchedule(receipt, companies: covered, now: Date())
                    readSources = Set(receipt.sources.filter { $0.status != .unavailable }.map(\.symbol))
                    let checked = Set(receipt.sources.filter { $0.status == .checked }.map(\.symbol))
                    unchecked.removeAll(where: checked.contains)
                }
            } catch is CancellationError {
                return
            } catch { /* Keep the reporting sources that could not be checked. */ }
        }
        let receivedListings = await listings
        guard !Task.isCancelled, requested == request else { return }
        let listingWatch = owner.currentListingWatch ?? receivedListings
        var seen = Set<String>()
        let coveredListings = (requested.exactListings + (listingWatch?.results ?? []).map(\.listing))
            .filter { seen.insert($0.id).inserted }
        let widerCovered = coveredListings.filter(IssuerCalendarReceipt.supports)
        let confirmed = (listingWatch?.results ?? []).filter { $0.status != .unconfirmed }.map(\.listing)
        let additional = Array(EarningsCalendarEvent.followedScheduleCompanies(covered, exactListings: confirmed).dropFirst(covered.count))
        async let widerReceipt = try? await owner.readReportingCalendar(for: additional, listed: widerCovered)
        let (filingWatch, retainedEarnings, widerSchedule) = await (watch, listingEarnings, widerReceipt)
        guard !Task.isCancelled, requested == request else { return }
        let now = Date()
        let checked = Set(widerSchedule?.sources.filter { $0.status == .checked }.map(\.symbol) ?? [])
        unchecked += (widerCovered.map(\.symbol) + additional.map(\.symbol)).filter { !checked.contains($0) }
        if let widerSchedule {
            schedule += EarningsCalendarEvent.refreshedSchedule(widerSchedule, companies: additional, now: now)
            readSources.formUnion(widerSchedule.sources.filter { $0.status != .unavailable }.map(\.symbol))
        }
        schedule += EarningsCalendarEvent.includedSchedule(companies: (covered + additional).filter { !readSources.contains($0.symbol) }, now: now)
        schedule += EarningsCalendarEvent.widerSchedule(widerSchedule, now: now, for: coveredListings)
        let releases = EarningsCalendarEvent.reports(filingWatch, companies: requested.followed, now: now)
        let includedWider = EarningsCalendarEvent.widerIncludedReports(now: now, for: coveredListings, excluding: requested.followed)
        let checkedWider = EarningsCalendarEvent.watchedListedReports(listingWatch, now: now)
        let retainedWider = EarningsCalendarEvent.retainedListedReports(retainedEarnings, now: now,
                                                                         for: coveredListings, excluding: requested.followed)
        let wider = EarningsCalendarEvent.newerListedReports(checked: retainedWider + checkedWider, included: includedWider)
        let reported = EarningsCalendarEvent.merge(releases: releases, filings: wider)
        read = Read(request: requested, coveredListings: coveredListings, schedule: schedule, uncheckedSchedules: unchecked,
                    reported: reported, filingWatch: filingWatch, retainedEarnings: retainedEarnings, at: now)
    }
}

// BEGIN FOUNDATION UPDATES WHY
/// Why an included filing appears in Updates, taken only from the scope that produced it, and the
/// year-over-year part of a change line for the change pill. Wording only; nothing is inferred.
enum UpdatesWhy {
    /// The scope the companies came from. `.none` shows no reason.
    enum CompanyScope: Equatable { case none, followed, watchlist, desk }

    static func reason(symbol: String, cik: String, scope: CompanyScope,
                       listings: [(symbol: String, cik: String, exchange: String)]) -> String? {
        if let listing = listings.first(where: { $0.cik == cik && $0.symbol == symbol }) {
            return "You follow \(listing.symbol) on \(listing.exchange)"
        }
        switch scope {
        case .none: return nil
        case .followed: return "You follow \(symbol)"
        case .watchlist: return "On your watchlist"
        case .desk: return "On your private desk"
        }
    }

    /// "+103.2% year over year" → sign 1 and "+103.2%". Per-share or other change text → nil (kept as text).
    static func pill(_ change: String) -> (sign: Int, text: String)? {
        let suffix = " year over year"
        guard change.hasSuffix(suffix) else { return nil }
        let percent = String(change.dropLast(suffix.count))
        guard percent.hasSuffix("%"), let first = percent.first, "+-−0123456789".contains(first) else { return nil }
        let sign = first == "+" ? 1 : (first == "-" || first == "−") ? -1 : (percent.dropLast().allSatisfy { "0.,".contains($0) } ? 0 : 1)
        return (sign, percent)
    }
}
// END FOUNDATION UPDATES WHY

// BEGIN FOUNDATION UPDATES UPCOMING
/// What Upcoming shows for the followed companies. Pure, so it can be checked off-device.
enum UpdatesUpcoming {
    struct Entry: Equatable {
        let id: String
        let symbol: String
        let date: Date
        /// A confirmed scheduled event, rather than a release already filed.
        let upcoming: Bool
    }

    struct Day: Equatable {
        let start: Date
        let entries: [Entry]
    }

    struct Plan: Equatable {
        /// Confirmed events from now through the end of the window, grouped by local day.
        let days: [Day]
        /// When the window is empty, the earliest confirmed event after it.
        let next: Entry?
        /// Each followed company's most recent filed release, newest first.
        let latest: [Entry]
        /// Followed companies whose future dates Kea doesn't confirm, in followed order.
        let unconfirmed: [String]
    }

    static func plan(entries: [Entry], followed: [String], confirmable: Set<String>, now: Date, calendar: Calendar,
                     windowDays: Int = 7, latestLimit: Int = 3) -> Plan {
        let scope = Set(followed)
        let inScope = entries.filter { scope.contains($0.symbol) }
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: windowDays, to: today) ?? today
        let upcoming = inScope.filter { $0.upcoming && $0.date >= now }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        let window = upcoming.filter { $0.date < end }
        var days: [Day] = []
        for entry in window {
            let start = calendar.startOfDay(for: entry.date)
            if let last = days.last, last.start == start {
                days[days.count - 1] = Day(start: start, entries: last.entries + [entry])
            } else {
                days.append(Day(start: start, entries: [entry]))
            }
        }
        let next = window.isEmpty ? upcoming.first : nil
        var seen = Set<String>()
        let latest = inScope.filter { !$0.upcoming && $0.date <= now }
            .sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }
            .filter { seen.insert($0.symbol).inserted }
        var listed = Set<String>()
        let unconfirmed = followed.filter { !confirmable.contains($0) && listed.insert($0).inserted }
        return Plan(days: days, next: next, latest: Array(latest.prefix(max(0, latestLimit))), unconfirmed: unconfirmed)
    }

    static func dayLabel(_ start: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(start, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(start, inSameDayAs: tomorrow) { return "Tomorrow" }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return start.formatted(style)
    }

    /// Whole local days until the event: "Today" with the time on the day itself, otherwise the count.
    static func countdown(to date: Date, now: Date, calendar: Calendar) -> (value: String, unit: String) {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days <= 0 {
            var style = Date.FormatStyle.dateTime.hour().minute()
            style.timeZone = calendar.timeZone
            return (date.formatted(style), "today")
        }
        return ("\(days)", days == 1 ? "day · tomorrow" : "days")
    }

    static func scopeText(count: Int) -> String {
        "For the \(count) \(count == 1 ? "company" : "companies") you follow."
    }

    static func coverageText(unconfirmed: [String]) -> String? {
        guard !unconfirmed.isEmpty else { return nil }
        let names = unconfirmed.count <= 4 ? unconfirmed.joined(separator: ", ")
            : unconfirmed.prefix(3).joined(separator: ", ") + " and \(unconfirmed.count - 3) more"
        return "Kea checks AMD, Broadcom and TSMC for scheduled reports, and NVIDIA for investor events. For \(names), see each company’s last report below or in Research."
    }
}
// END FOUNDATION UPDATES UPCOMING

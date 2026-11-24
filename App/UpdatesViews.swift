import SwiftUI

struct UpdatesView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var workspace: OwnerWorkspaceStart?

    private var feedItems: [ResearchBrief] {
        guard store.mode == .live else { return [] }
        return store.items.filter { !$0.isDemo && store.isFollowing($0.symbol) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    updateTool("Watchlist digest", detail: "What changed by day and company", route: .investorDigest)
                    Hairline()
                    updateTool("Earnings calendar", detail: "Browse reporting dates by company", route: .earningsCalendar)
                    Hairline()
                    MarketNewsEntry()
                    Hairline()
                    updateTool("Price alerts", detail: "Set and check share-price thresholds", route: .priceAlerts(symbol: nil))
                    if owner.isConnected && store.mode != .demo {
                        Hairline()
                        NavigationLink { FollowedListingFilingsView() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Followed stock filings").font(.headline).foregroundStyle(Palette.ink)
                                    Text("SEC filings for the listed companies you follow").font(.footnote).foregroundStyle(Palette.muted)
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
                filingsSection
                if owner.isConnected {
                    Hairline()
                    UpdatesPrivateBriefs(ledger: owner.returnLedger, companies: owner.priorityCompanies) { route in
                        workspace = OwnerWorkspaceStart(route: route)
                    }
                }
                if store.mode == .live {
                    Hairline()
                    researchSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
        .onChange(of: owner.sessionID) { _, _ in
            if case .draft? = workspace?.route { workspace = nil }
        }
    }

    private func updateTool(_ title: String, detail: String, route: Route) -> some View {
        Button { router.push(route, in: .updates) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(Palette.ink)
                    Text(detail).font(.footnote).foregroundStyle(Palette.muted)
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
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "What changed")
            switch owner.connection {
            case .connected:
                AutomatedFilingUpdates(open: { workspace = OwnerWorkspaceStart(route: $0) })
                    .id(owner.sessionID)
                Hairline()
                SectionHeader(title: "Check SEC filings manually")
                UpdatesFilings(
                    companies: owner.priorityCompanies,
                    open: { workspace = OwnerWorkspaceStart(route: $0) }
                )
                .environmentObject(owner.filingChecks)
            case .connecting, .disconnected, .failed:
                UpdatesConnectionPrompt()
                if owner.connection != .connecting {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { fallbacks }
                        VStack(alignment: .leading, spacing: 10) { fallbacks }
                    }
                }
            }
        }
    }

    @ViewBuilder private var fallbacks: some View {
        Button { router.companies = []; router.show(.companies) } label: {
            Label("Browse companies", systemImage: "list.bullet")
        }
        .buttonStyle(SecondaryButtonStyle())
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
                ProgressView("Refreshing research…").font(.footnote).foregroundStyle(Palette.muted)
            case .failed(let message):
                NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
            default:
                if feedItems.isEmpty {
                    Text(store.symbols.isEmpty
                        ? "Follow companies to see their research here."
                        : "There are no research items in the current response.")
                        .font(.footnote).foregroundStyle(Palette.muted)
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
                    .font(.footnote).foregroundStyle(Palette.muted)
            } else {
                Text("On demand · \(symbols.joined(separator: " · "))")
                    .font(.footnote).foregroundStyle(Palette.muted)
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
                .font(.footnote).foregroundStyle(Palette.muted)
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
                        Text(company.name).font(.headline).foregroundStyle(Palette.ink)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Open \(company.name), ticker \(company.symbol)")

            Text(status).font(.footnote).foregroundStyle(Palette.muted)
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
                Text(clock).font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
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
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(rows) { item in
                row(item, session: session)
                if item.id != rows.last?.id { Hairline() }
            }
            if loading {
                ProgressView("Checking stored private briefs…")
                    .font(.footnote).foregroundStyle(Palette.muted)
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
                    Text(readable?.draft.title ?? item.company.name).font(.headline).foregroundStyle(Palette.ink)
                    Text("Generated \(ownerClock(item.summary.generatedAt))")
                        .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                    if let state {
                        Text(state).font(.footnote).foregroundStyle(Palette.muted)
                    }
                    if saved != nil {
                        Label("Saved on this iPhone", systemImage: "bookmark.fill")
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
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

struct UpdatesConnectionPrompt: View {
    var filingSymbol: String? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var showConnection = false
    @State private var reconnectFailure: String?

    var body: some View {
        Group {
            if owner.connection == .connecting {
                Label("Connecting to the private desk…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                controls
            }
        }
        .onAppear { owner.loadRememberedConnection() }
        .sheet(isPresented: $showConnection) { NavigationStack { OwnerConnectionView() } }
    }

    private func description(for state: UpdatesReconnect.State) -> String {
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
            if let failure = state.failure {
                // The store's sanitized message, unchanged.
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
            if let warning = state.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
            // "Reconnect" only when there is a remembered connection to return to.
            Text(description(for: state))
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            switch state.action {
            case .reconnect(let origin):
                VStack(alignment: .leading, spacing: 4) {
                    Text("Remembered server").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                    Text(origin).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Remembered server origin: " + origin)
                Button {
                    reconnectFailure = nil
                    do { try owner.reconnectRemembered(expectedOrigin: origin) }
                    catch {
                        reconnectFailure = "The remembered connection could not be started. Nothing was sent to a different origin. Unlock this iPhone, check the origin above, or choose a current session file."
                    }
                } label: {
                    Label("Reconnect", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityHint("Sends the remembered session token only to the exact origin shown. It reads your updates and does not start AI.")
                if let reconnectFailure {
                    Text(reconnectFailure).font(.footnote).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                }
                Button("Other connection options") { showConnection = true }
                    .buttonStyle(SecondaryButtonStyle())
            case .connect:
                Button {
                    showConnection = true
                } label: {
                    Label("Connect", systemImage: "lock.open")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityHint("Opens the verified connection sheet")
            }
        }
        .onChange(of: owner.rememberedConnectionOrigin) { _, _ in reconnectFailure = nil }
    }

}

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
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var failed = false
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Companies you follow from their SEC pages. Your private desk’s server checks their filings; only you see this list.")
                    .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if !owner.isConnected {
                    Text("Connect your private desk to see followed filings.").foregroundStyle(Palette.muted)
                } else if owner.listingWatchUnsupported {
                    Text("Following filings isn’t available on this private desk.").foregroundStyle(Palette.muted)
                } else if let receipt = owner.currentListingWatch {
                    if receipt.results.isEmpty {
                        Text("You aren’t following any listed companies yet. Search for a company in Companies, open it, and choose Follow filings.")
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(receipt.results) { entry in group(entry); Hairline() }
                    if failed { Text("Couldn’t refresh. Showing the last list read in this session.").font(.footnote).foregroundStyle(Palette.caution) }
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
        .refreshable { await refresh() }
        .task(id: owner.sessionID) { await refresh() }
    }

    private func refresh() async {
        guard owner.isConnected else { return }
        do { _ = try await owner.readListingWatch(); failed = false }
        catch is CancellationError { return }
        catch { failed = true }
    }

    @ViewBuilder private func group(_ entry: SECListingWatchReceipt.Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { router.push(.secListing(entry.listing), in: .updates) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.listing.name).font(.headline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        Text("\(entry.listing.symbol) · \(entry.listing.exchange)").font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            // The exact followed listing, so the company opens directly without another search.
            .accessibilityHint("Opens \(entry.listing.symbol) on \(entry.listing.exchange)")
            .accessibilityIdentifier("updates.followed.\(entry.listing.id)")
            Text(SECListingWatchText.status(entry, clock: ownerClock))
                .font(.caption).foregroundStyle(entry.status == .watching ? Palette.muted : Palette.caution)
                .fixedSize(horizontal: false, vertical: true)
            if entry.filingsRetrievedAt != nil && entry.filings.isEmpty {
                Text("No recent filings of the monitored forms were found.").font(.footnote).foregroundStyle(Palette.muted)
            }
            let filings = entry.filings.sorted { ($0.filedAt, $0.accession) > ($1.filedAt, $1.accession) }
            let shown = expanded.contains(entry.id) ? filings : Array(filings.prefix(4))
            ForEach(shown) { filing in row(filing, entry: entry) }
            if filings.count > shown.count {
                Button("Show all \(filings.count) filings") { expanded.insert(entry.id) }.font(.footnote.weight(.semibold))
            }
        }
    }

    @ViewBuilder private func row(_ filing: SECListingDetailReceipt.Filing, entry: SECListingWatchReceipt.Entry) -> some View {
        if let url = entry.listing.originalURL(filing.documentUrl, accession: filing.accession) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SECListingWatchText.label(filing)).font(.subheadline.weight(.semibold))
                let relation = SECListingWatchText.relation(filedAt: filing.filedAt, followedAt: entry.followedAt)
                Text("Filed \(ResearchDate.display(filing.filedAt))\(relation.map { " · " + SECListingWatchText.relationText($0) } ?? "")")
                    .font(.caption).foregroundStyle(Palette.muted)
                if let report = entry.verifiedStatementPreview(for: filing, now: .now) {
                    let operating = report.metrics.filter { ["revenue", "operating_income"].contains($0.id) }
                    let figures = operating.isEmpty ? Array(report.metrics.filter { $0.id == "net_income" }.prefix(1)) : operating
                    ForEach(figures) { metric in
                        if let amounts = metric.amounts {
                            let value = amounts.current.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)))
                            let prior = amounts.prior.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)))
                            Text("\(metric.label) · \(metric.unit) \(value) vs \(prior) a year earlier")
                                .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
                        }
                    }
                }
                if SECListingStatementReceipt.comparisonPeriod(filing.form) != nil {
                    NavigationLink {
                        SECListingStatementView(listing: entry.listing, filing: filing)
                    } label: {
                        Text("Read what changed").font(.subheadline.weight(.semibold)).frame(minHeight: 40)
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

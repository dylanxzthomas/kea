import SwiftUI

// MARK: - Directory

struct CompaniesView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var search = ""

    private var following: [ResearchCompany] {
        store.companies.filter { store.isFollowing($0.symbol) && $0.matchesDirectoryQuery(search) }
    }
    private var others: [ResearchCompany] {
        store.companies.filter { !store.isFollowing($0.symbol) && $0.matchesDirectoryQuery(search) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                directoryStatus.padding(.bottom, 6)

                if following.isEmpty && others.isEmpty {
                    TodayEmptyState(symbol: "magnifyingglass", title: "No supported match for “\(search)”",
                                    message: "Search Kea's covered companies by ticker or name.",
                                    primary: ("Clear search", { search = "" }))
                }
                if !following.isEmpty {
                    listHeader("Following", count: following.count)
                    rows(following)
                }
                if !others.isEmpty {
                    listHeader(following.isEmpty ? "Supported companies" : "More to research", count: others.count)
                    rows(others)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .canvasBackground()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search supported companies")
        .navigationTitle("Companies")
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
    }

    private func listHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            Spacer()
            Text("\(count)").font(.subheadline).foregroundStyle(Palette.muted).monospacedDigit()
        }
        .padding(.top, 18).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ companies: [ResearchCompany]) -> some View {
        ForEach(companies) { company in
            VStack(spacing: 0) {
                CompanyRow(company: company)
                if company.id != companies.last?.id { Hairline() }
            }
        }
    }

    @ViewBuilder private var directoryStatus: some View {
        switch store.directoryState {
        case .bundled, .loaded:
            EmptyView()
        case .loading:
            Label("Updating the supported list…", systemImage: "arrow.triangle.2.circlepath").font(.footnote).foregroundStyle(Palette.muted)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                NoticeView(text: "Showing the built-in list. \(message)", symbol: "exclamationmark.triangle", tone: .caution)
                Button("Retry") { store.loadDirectory() }.font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}

struct CompanyRow: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var typeSize
    let company: ResearchCompany

    var body: some View {
        // At accessibility sizes the follow control moves under the name, so the name has the
        // row's width and a single word such as "Microsoft" is not hyphenated. The text keeps
        // its size; ordinary sizes keep the side-by-side row.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            Button { router.push(.company(company.symbol)) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(company.displayName).font(.headline).foregroundStyle(Palette.ink)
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
            .accessibilityLabel("\(company.name), ticker \(company.symbol)\(store.isFollowing(company.symbol) ? ", following" : "")")
            .accessibilityHint("Opens company research")

            FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name, compact: true) { store.toggleCompany(company) }
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Company hub

struct CompanyView: View {
    @EnvironmentObject private var store: ResearchStore
    let symbol: String
    let originTab: AppTab
    var startingSection = HubTab.overview
    var startingFinancials = FinancialHistorySelection()

    var body: some View {
        if let company = store.company(symbol) {
            CompanyHub(company: company, originTab: originTab, startingSection: startingSection, startingFinancials: startingFinancials)
        } else {
            RouteUnavailableView(title: "\(symbol) isn't supported yet", message: "This build covers a small set of companies. Pick one from Companies.")
        }
    }
}

enum HubTab: String, Codable, Hashable { case overview, research, financials, sources }

struct CompanyHub: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let company: ResearchCompany
    let originTab: AppTab

    @State private var tab: HubTab
    @State private var financialSelection: FinancialHistorySelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.companyMarketSource) private var marketSource
    @State private var comparison = SampleCompanyProfile.Comparison.quarter
    @State private var metric: SampleCompanyProfile.Metric?
    @State private var evidence: (brief: ResearchBrief, id: String)?
    @State private var evidenceShown = false
    @State private var companyPickerShown = false
    @State private var nextCompany: ResearchCompany?
    /// Off until the owner opens the private desk from Settings.
    @AppStorage("owner.showOnToday") private var showOwnerEntry = false

    init(company: ResearchCompany, originTab: AppTab, startingSection: HubTab, startingFinancials: FinancialHistorySelection) {
        self.company = company
        self.originTab = originTab
        _tab = State(initialValue: startingSection)
        _financialSelection = State(initialValue: startingFinancials)
    }

    private var isDemo: Bool { store.mode == .demo }
    private var briefs: [ResearchBrief] { store.briefsFor(symbol: company.symbol).filter { $0.isDemo == isDemo } }
    private var sourceCount: Int { briefs.reduce(0) { $0 + $1.sources.count } }
    private enum ScrollTarget { case identity }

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
                            .background(Palette.canvas)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .readableWidth()
            }
            .onChange(of: tab) { _, _ in
                proxy.scrollTo(ScrollTarget.identity, anchor: .top)
            }
        }
        .canvasBackground()
        .navigationTitle(company.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { companySwitcher } }
        .sheet(isPresented: $companyPickerShown, onDismiss: finishCompanySwitch) {
            companyPicker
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
        let name = Text(company.displayName).font(.display(.largeTitle, weight: .bold)).foregroundStyle(Palette.ink)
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
                        FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name) { store.toggleCompany(company) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        name
                        FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name) { store.toggleCompany(company) }
                    }
                }
                if isDemo {
                    SampleModeLabel(title: "Sample · fictional", detail: "The business profile, figures and readings here describe an imaginary company placed under \(company.symbol) to show what full coverage will look like. Nothing here is about \(company.name).")
                }
            }
        }
        .padding(.top, 4)
    }

    private var companyOptions: (followed: [ResearchCompany], others: [ResearchCompany]) {
        let alternatives = store.companies.filter { $0.symbol != company.symbol }
        let followed = alternatives.filter { store.isFollowing($0.symbol) }
        let remaining = alternatives.filter { !store.isFollowing($0.symbol) }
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
                        Text(option.displayName).font(.headline).foregroundStyle(Palette.ink)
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
        router.switchCompany(to: option.symbol, in: originTab, keeping: tab,
                             financials: isDemo ? nil : financialSelection)
    }

    @ViewBuilder private var followControl: some View {
        FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name) { store.toggleCompany(company) }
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
        if store.mode != nil || !briefs.isEmpty { researchList(limit: nil) }
    }

    @ViewBuilder private var overview: some View {
        // The verified reported figure leads when there is one; it renders nothing otherwise.
        if !isDemo {
            CompanyLatestReportSection(company: company) { quarterly in
                financialSelection = FinancialHistorySelection(period: quarterly ? .quarterly : .annual, metric: .revenue)
                withMotion(reduceMotion: reduceMotion) { tab = .financials }
            }
            if company.symbol == "TSM", company.cik == "0001046179" {
                CompanyMonthlyReportSection()
            }
        }
        CompanyMarketSection(company: company, isSample: isDemo,
                             nextAction: isDemo || company.cik.isEmpty ? nil
                                : .init(title: "Reported financials", symbol: "chart.bar.xaxis") {
                                    withMotion(reduceMotion: reduceMotion) { tab = .financials }
                                })
        if isDemo {
            business
            latestPreview
            readings
        } else {
            about
            nextInKea
            if store.mode != nil || !briefs.isEmpty { latestPreview }
            // With no research loaded there can be no interpretations; a third empty block only pushed
            // the coverage line and actions further down. The coverage line still states 0 loaded.
            if !briefs.isEmpty { readings }
        }
        coverageLine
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
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text(detail).font(.caption).foregroundStyle(Palette.muted)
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
                CompanyAboutSection(company: company)
                legalName
            } else {
                SectionHeader(title: "About")
                Text("Open the original filings to learn about \(company.name).")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                legalName
                if !researchEmptyOffersFilings { edgarButton }
                OwnerInvestorRelationsLink(company: company)
            }
        }
    }

    /// The registered name, written out wherever the heading uses a shorter one.
    @ViewBuilder private var legalName: some View {
        if company.displayName != company.name {
            VStack(alignment: .leading, spacing: 3) {
                Text("Registered name").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                Text(company.name).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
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
                Text(profile.businessSummary).font(.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    ForEach(profile.segments) { SegmentFigure(segment: $0) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Questions to answer").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).padding(.bottom, 6)
                    ForEach(Array(profile.questions.enumerated()), id: \.offset) { i, q in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(i + 1)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted).frame(width: 14).accessibilityHidden(true)
                            Text(q).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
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
                        Button { router.push(store.currentBrief(brief.id) != nil ? .brief(brief.id) : .savedBrief(brief.id)) } label: {
                            CompactBriefRow(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id))
                        }
                        .buttonStyle(.plain)
                        if brief.id != shown.last?.id { Hairline() }
                    }
                }
                if limit == nil {
                    Text("Loaded and saved items for \(company.symbol). Not a complete history.")
                        .font(.caption).foregroundStyle(Palette.muted).padding(.top, 12)
                }
            }
        }
    }

    @ViewBuilder private var researchEmpty: some View {
        if store.mode == nil {
            SectionStatusView(status: .empty, title: "Public feed isn't connected", message: "Connect a feed in Settings or open the private desk.")
            Button("Public feed settings") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
        } else if !store.isFollowing(company.symbol) {
            // The header already carries Follow; a second identical button here was redundant.
            SectionStatusView(status: .empty, title: "Nothing loaded for \(company.symbol)", message: "Follow \(company.name) above to bring its research into Today and here.")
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
                Text(coverageSummary).font(.footnote).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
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

    @ViewBuilder private var financials: some View {
        if isDemo {
            let metrics = SampleCompanyProfile.metrics(comparison)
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
                    Text("\(comparison.rawValue). Quarters are never compared with full years.").font(.caption).foregroundStyle(Palette.muted)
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

    // MARK: Sources

    @ViewBuilder private var sources: some View {
        if !isDemo {
            // The filings Kea's monitor has checked for this issuer come first when there are
            // any; the filing index and investor site below are always there.
            CompanyRecentFilings(company: company) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Original sources")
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
            coverageRow("Prices", marketSource == nil || isDemo ? "No connected feed" : "See Overview for feed and time")
            coverageRow("Estimates, transcripts", "No connected feed")
        }
    }

    private func coverageRow(_ label: String, _ status: String, mono: Bool = false) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(label).font(.subheadline).foregroundStyle(Palette.ink)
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
                .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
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
                Text(filed).font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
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

/// Editorial share figure (board: large light numerals with a small label).
struct SegmentFigure: View {
    let segment: SampleCompanyProfile.Segment
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 44
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(ResearchNumber.format(segment.share, digits: 0))%")
                .font(.system(size: size, weight: .light)).monospacedDigit().foregroundStyle(Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.raised)
                    Rectangle().fill(Palette.ink).frame(width: geo.size.width * CGFloat(truncating: segment.share as NSNumber) / 100)
                }
            }
            .frame(height: 3)
            Text(segment.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            Text(segment.description).font(.caption).foregroundStyle(Palette.muted)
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
            Text(metric.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            layout {
                // Grows with Dynamic Type up to a cap and wraps rather than shrinking the figure.
                FinancialNumberText(text: metric.isPercent ? "\(ResearchNumber.format(metric.current))%" : ResearchNumber.format(metric.current, digits: 0),
                                    value: metric.current, contextID: "\(numberContext)|current")
                    .font(.system(size: min(size, 96), weight: .thin)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 2) {
                    FinancialNumberText(text: changeText, value: metric.isPercent ? metric.pointChange : metric.change, contextID: "\(numberContext)|change")
                        .font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("vs \(metric.priorPeriod)").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Text("\(metric.currentPeriod) · \(metric.basis)").font(.caption).foregroundStyle(Palette.muted)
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
            .font(.caption).foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Hairline() }
            .accessibilityHidden(true)
        }
    }
}

struct MetricRow: View {
    static let column: CGFloat = 72
    let metric: SampleCompanyProfile.Metric
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text("\(metric.currentPeriod): \(display(metric.current))").foregroundStyle(Palette.ink)
                    Text("\(metric.priorPeriod): \(display(metric.prior))").foregroundStyle(Palette.muted)
                    Text("Change \(changeText)").foregroundStyle(Palette.ink)
                }
                .font(.mono(.subheadline))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(metric.name).font(.subheadline).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    cell(display(metric.current), Palette.ink, .semibold, value: metric.current, role: "current")
                    cell(display(metric.prior), Palette.muted, .regular, value: metric.prior, role: "prior")
                    cell(changeText, Palette.ink, .semibold, value: metric.isPercent ? metric.pointChange : metric.change, role: "change")
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Palette.faint)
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
                    Text(metric.definition).font(.body).foregroundStyle(Palette.ink)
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
                    Text(label).font(.subheadline).foregroundStyle(Palette.muted).frame(width: 110, alignment: .leading)
                    Text(value).font(.subheadline).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.subheadline).foregroundStyle(Palette.muted)
                Text(value).font(.subheadline).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

struct AggregatedReadings: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    let title: String
    let symbol: String
    let tint: Color
    let items: [(ResearchBrief, ResearchClaim)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint).accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text("None supported in loaded items.").font(.subheadline).foregroundStyle(Palette.muted)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button { router.push(store.currentBrief(item.0.id) != nil ? .brief(item.0.id) : .savedBrief(item.0.id)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.1.text).font(.subheadline).foregroundStyle(Palette.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text("\(item.0.title) · \(item.1.evidenceIds.map(item.0.evidenceLabel).joined(separator: ", "))").font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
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
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Text(brief.title).font(.headline.weight(isRead ? .medium : .semibold))
                    .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 10) {
                    CoverageBadge(brief: brief)
                    if isSaved { Badge(text: "Saved", symbol: "bookmark.fill", tint: Palette.ink) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).padding(.top, 22).accessibilityHidden(true)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([brief.isDemo ? "Fictional sample" : brief.coverageLabel, brief.kindLabel, brief.title, "Published \(ResearchDate.display(brief.publishedAt))", isRead ? "Read" : nil, isSaved ? "Saved" : nil].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the brief")
        .accessibilityAddTraits(.isButton)
    }
}

// BEGIN FOUNDATION COMPANY DISPLAY NAME
extension ResearchCompany {
    func matchesDirectoryQuery(_ search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || [symbol, name, displayName].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// A short, recognizable name for headings and pickers. The registered name stays in `name`
    /// (About, accessibility). Share classes stay distinct (Alphabet Class A and Class C).
    var displayName: String {
        switch (cik, symbol) {
        case ("0001046179", _): return "TSMC"
        case ("0001652044", "GOOGL"): return "Alphabet Class A"
        case ("0001652044", "GOOG"): return "Alphabet Class C"
        default: break
        }
        var short = name
        for suffix in [", PBC", ", Inc.", " Inc.", ", Inc", " Inc", " Corporation", " Corp.", " Limited", " Ltd."] where short.hasSuffix(suffix) {
            short = String(short.dropLast(suffix.count))
            break
        }
        return short.isEmpty ? name : short
    }
}
// END FOUNDATION COMPANY DISPLAY NAME

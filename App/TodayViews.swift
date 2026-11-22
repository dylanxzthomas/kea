import SwiftUI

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

    /// Changes only when Today's kind of content changes (setup, loading, failure, empty, items),
    /// so loading-to-content fades in while routine updates such as read state don't move content.
    private var contentState: String {
        if showsWatchedCompanies { return "watched-companies" }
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
    private var showsWatchedCompanies: Bool { owner.isConnected && store.mode == nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                VStack(alignment: .leading, spacing: 14) {
                    TodayHeader()
                    if !store.items.isEmpty { TodaySummary(items: store.items, unread: store.items.filter { !store.isRead($0.id) }.count) }
                    // Ahead of the status lines: in sample mode the "Sample data · fictional"
                    // label must sit with the feed it describes, not above the private entry.
                    if showOwnerDesk || owner.isConnected { OwnerDeskEntry() }
                    statusArea
                }
                .padding(.bottom, 8)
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
        .refreshable { await store.refreshAndWait() }
        .navigationTitle("Today")
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: scrollAnchor) { _, anchor in
            guard restoredAnchor else { return }
            store.setTodayAnchor(anchor == "top" ? nil : anchor)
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
        if showsWatchedCompanies {
            watchedCompanies
        } else if store.symbols.isEmpty {
            if showOwnerDesk {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Optional feed").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("The Private desk above keeps its own companies and saves. This feed uses a separate follow list.")
                        .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
            .font(.footnote).foregroundStyle(Palette.muted)
            .padding(.top, 12)
            ForEach(0..<4, id: \.self) { _ in SkeletonCard() }
        } else if case .failed(let message) = store.phase, store.items.isEmpty {
            TodayEmptyState(symbol: "wifi.exclamationmark", title: "Couldn't refresh Today",
                            message: "\(message) Nothing was replaced with sample content.",
                            primary: ("Try again", { store.refresh() }),
                            secondary: store.saved.isEmpty ? ("Connection settings", { router.showSettings = true }) : ("Open Saved (\(store.saved.count))", { router.saved = []; router.show(.saved) }))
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
                    .font(.footnote).foregroundStyle(Palette.muted)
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
        VStack(alignment: .leading, spacing: 4) {
            let companies = owner.priorityCompanies
            SectionHeader(title: companies.isEmpty ? "Companies" : "Watched companies",
                          trailing: ("Browse all", { router.companies = []; router.show(.companies) }))
            ForEach(companies) { company in
                Button { router.push(.company(company.symbol)) } label: {
                    HStack(spacing: 12) {
                        Text(company.displayName)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Palette.faint)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("\(company.displayName), ticker \(company.symbol)")
                .accessibilityHint("Opens company research")
                .accessibilityIdentifier("today.watch.\(company.symbol)")
                if company.id != companies.last?.id { Hairline() }
            }
        }
        .padding(.top, 12)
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
                .font(.caption).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
        }
    }
}

// MARK: - Header

struct TodayHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center) {
                Wordmark()
                Spacer(minLength: 8)
                SettingsToolbarButton()
                    .foregroundStyle(Palette.ink)
            }
            .padding(.bottom, 10)
            Text("Today").font(.display(.largeTitle, weight: .bold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.subheadline).foregroundStyle(Palette.muted)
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
            .font(.title3)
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
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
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
            Text("Notes from previous response").font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text("Received \(notes.fetchedAt.formatted(date: .abbreviated, time: .shortened)) · \(notes.requestedSymbols.sorted().joined(separator: ", "))")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Text("These describe that earlier response, not the latest refresh or the companies' current condition.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            SourceNotes(notes: notes.notes, showAll: true)
        }
        .padding(.vertical, 12)
    }
}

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
                .font(.footnote.weight(.semibold))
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
                    Text(detail).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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

struct RetainedNotice: View {
    @EnvironmentObject private var store: ResearchStore
    let retained: ResearchStore.RetainedFeed
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeView(text: text, symbol: retained.reason == .refreshFailed ? "wifi.exclamationmark" : "clock.arrow.circlepath", tone: retained.reason == .refreshFailed ? .caution : .neutral)
            if retained.reason == .refreshFailed {
                Button("Retry") { store.refresh() }.font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44)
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
            Image(systemName: symbol).font(.title2).foregroundStyle(Palette.muted).accessibilityHidden(true)
                .padding(.bottom, 2)
            Text(title).font(.display(.title3)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                .font(.subheadline.weight(.semibold))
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
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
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
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(brief.title)
                        .font(.headline.weight(isRead ? .medium : .semibold))
                        .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(brief.summary)
                        .font(.subheadline)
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

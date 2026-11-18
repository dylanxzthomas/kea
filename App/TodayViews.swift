import SwiftUI

enum TodayFilter: String, CaseIterable, Identifiable {
    case all = "All", unread = "Unread", filings = "Filings", earnings = "Earnings", updates = "Company updates"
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
    @EnvironmentObject private var router: AppRouter
    @SceneStorage("today.filter") private var filterRaw = TodayFilter.all.rawValue
    @State private var scrollAnchor: String?
    @State private var restoredAnchor = false

    private var filter: TodayFilter { TodayFilter(rawValue: filterRaw) ?? .all }
    private var filtered: [ResearchBrief] { store.items.filter { filter.matches($0, isRead: store.isRead($0.id)) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                TodayHeader(itemCount: store.items.count, companyCount: Set(store.items.map(\.symbol)).count)
                    .id("top")
                statusArea
                if !store.items.isEmpty { filterBar }
                content
                footer
            }
            .scrollTargetLayout()
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
            .readableWidth()
        }
        .scrollPosition(id: $scrollAnchor, anchor: .top)
        .canvasBackground()
        .refreshable { await store.refreshAndWait() }
        .navigationTitle("Today")
        // The editorial header carries branding and Settings; the root needs no bar.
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

    // MARK: Sections

    @ViewBuilder private var statusArea: some View {
        if store.mode == .demo {
            SampleModeLabel(detail: "Invented scenarios placed under real tickers so the reading flow can be explored. No actual company information, documents or prices. Every fictional card, brief and saved item keeps this label.")
        }
        if store.mode == .live { ConnectedStatusView() }
        if let warning = store.persistenceWarning {
            NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution)
        }
        if let retained = store.retained, !store.items.isEmpty {
            RetainedNotice(retained: retained)
        }
        ForEach(store.warnings, id: \.self) { warning in
            NoticeView(text: warning, symbol: "exclamationmark.triangle", tone: .caution)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TodayFilter.allCases) { option in
                    FilterChip(title: option.rawValue, isSelected: filter == option) { filterRaw = option.rawValue }
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter")
    }

    @ViewBuilder private var content: some View {
        if store.symbols.isEmpty {
            TodayEmptyState(symbol: "building.columns", title: "Choose companies to follow", message: "Today shows research and filing notices for the companies you follow. Following needs no brokerage account or holdings.", actionTitle: "Choose companies") { router.companies = []; router.show(.companies) }
        } else if store.mode == nil {
            TodayEmptyState(symbol: "doc.text.magnifyingglass", title: "Choose a research source", message: "Explore fictional sample research or connect a research server in Settings.", actionTitle: "Choose a research source") { router.showSettings = true }
        } else if store.phase == .loading && store.items.isEmpty {
            Text("Checking sources for \(store.symbols.count) \(store.symbols.count == 1 ? "company" : "companies")…")
                .font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.updatesFrequently)
            ForEach(0..<3, id: \.self) { _ in SkeletonCard() }
        } else if case .failed(let message) = store.phase, store.items.isEmpty {
            FeedErrorCard(message: message)
        } else if store.items.isEmpty && store.phase == .loaded && !store.warnings.isEmpty {
            TodayEmptyState(symbol: "exclamationmark.bubble", title: "No items returned", message: "The server answered, but with the warnings above. A source that couldn't be checked is not the same as no new filings.", actionTitle: "Refresh") { store.refresh() }
        } else if store.items.isEmpty && store.phase == .loaded {
            TodayEmptyState(symbol: "checkmark.seal", title: "No supported updates", message: store.mode == .live
                ? "The last check finished\(store.lastSuccessAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? "") and returned nothing for your companies. This build refreshes when you ask; it does not monitor continuously."
                : "There's nothing to show for the companies you follow.", actionTitle: "Refresh") { store.refresh() }
        } else if filtered.isEmpty && !store.items.isEmpty {
            TodayEmptyState(symbol: "line.3.horizontal.decrease.circle", title: "Nothing matches “\(filter.rawValue)”", message: "\(store.items.count) \(store.items.count == 1 ? "item is" : "items are") hidden by this filter.", actionTitle: "Show all") { filterRaw = TodayFilter.all.rawValue }
        } else {
            if store.phase == .loading {
                Label("Refreshing…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            ForEach(filtered) { brief in
                BriefCard(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id),
                          openBrief: { router.push(.brief(brief.id)) },
                          openCompany: { router.push(.company(brief.symbol)) })
                .id(brief.id)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if !store.items.isEmpty {
            Text(store.mode == .demo
                 ? "Samples are created on this device. Pull to rebuild them."
                 : "Pull to refresh. Each refresh reloads published items; nothing runs in the background.")
                .font(.caption).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
    }
}

// MARK: - Masthead

/// Compact editorial header: brand, dateline and count in ~110 pt so research starts in the
/// upper third of the first screen.
struct TodayHeader: View {
    let itemCount: Int
    let companyCount: Int

    private var title: some View {
        Text("Today").font(.serif(.largeTitle, weight: .medium)).foregroundStyle(Palette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func dateline(_ now: Date, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Kicker(text: now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), tint: Palette.accent)
                .fixedSize()
            if itemCount > 0 {
                Kicker(text: "\(itemCount) items · \(companyCount) \(companyCount == 1 ? "co." : "cos.")")
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.formatted(date: .complete, time: .omitted) + (itemCount > 0 ? ", \(itemCount) items across \(companyCount) companies" : ""))
    }

    var body: some View {
        let now = Date.now
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Wordmark()
                Spacer(minLength: 8)
                SettingsToolbarButton()
                    .foregroundStyle(Palette.ink)
                    .background(Palette.surface, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    title
                    Spacer(minLength: 8)
                    dateline(now, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 4) {
                    title
                    dateline(now, alignment: .leading)
                }
            }
        }
        .padding(.top, 4)
    }
}

struct ConnectedStatusView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: failed ? "exclamationmark.triangle" : "point.3.connected.trianglepath.dotted").accessibilityHidden(true)
                    Text(summary).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                .foregroundStyle(failed ? Palette.caution : Palette.accent)
                .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44)
                .background(failed ? Palette.cautionWash : Palette.accentWash, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summary)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows connection details")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    Text(URL(string: store.server)?.host ?? store.server).font(.mono(.caption2)).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
        }
    }

    private var failed: Bool { if case .failed = store.phase { true } else { false } }

    private var summary: String {
        if store.phase == .loading { return "Connected · checking…" }
        if failed { return "Connected · refresh failed" }
        return "Connected · manual refresh"
    }

    private var detail: String {
        if store.phase == .loading { return "Checking for published items…" }
        if failed {
            let last = store.lastSuccessAt.map { " Last successful check: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""
            return "The latest refresh failed.\(last)"
        }
        if let generated = store.generatedAt, store.retained == nil {
            return "Feed assembled \(ResearchDate.displayWithTime(generated)). Live coverage is SEC filing metadata unless an item says otherwise. Nothing runs in the background."
        }
        return "Live coverage is SEC filing metadata unless an item says otherwise. Nothing runs in the background."
    }
}

struct RetainedNotice: View {
    @EnvironmentObject private var store: ResearchStore
    let retained: ResearchStore.RetainedFeed
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoticeView(text: text, symbol: retained.reason == .refreshFailed ? "wifi.exclamationmark" : "clock.arrow.circlepath", tone: retained.reason == .refreshFailed ? .caution : .neutral)
            if retained.reason == .refreshFailed {
                Button("Try again") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
    private var text: String {
        let when = retained.fetchedAt.formatted(date: .abbreviated, time: .shortened)
        switch retained.reason {
        case .savedCopy:
            return store.phase == .loading ? "Showing the copy loaded \(when) while checking for updates." : "Showing the copy loaded \(when)."
        case .refreshFailed:
            if case .failed(let message) = store.phase { return "Not refreshed. Showing items loaded \(when). \(message)" }
            return "Not refreshed. Showing items loaded \(when)."
        }
    }
}

struct FeedErrorCard: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Today couldn't be refreshed", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(Palette.caution)
            Text(message).font(.subheadline).foregroundStyle(Palette.ink)
            Text("You can still read saved research while the connection is unavailable.").font(.footnote).foregroundStyle(Palette.muted)
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button("Try again") { store.refresh() }.buttonStyle(PrimaryButtonStyle())
                Button("Saved research") { router.saved = []; router.show(.saved) }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .surface()
    }
}

struct TodayEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol).font(.title).foregroundStyle(Palette.accent).accessibilityHidden(true)
            Text(title).font(.serif(.title3)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action).buttonStyle(SecondaryButtonStyle())
        }
        .surface(padding: 20)
    }
}

// MARK: - Card

/// A research/event card. Two sibling targets: the company row opens the company; the body
/// opens the brief. Read state is subdued with a label, never by hiding the card.
struct BriefCard: View {
    let brief: ResearchBrief
    var isRead = false
    var isSaved = false
    let openBrief: () -> Void
    var openCompany: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    companyControl
                    Spacer(minLength: 4)
                    kindBadge
                }
                VStack(alignment: .leading, spacing: 6) {
                    companyControl
                    kindBadge
                }
            }

            Button(action: openBrief) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(brief.title)
                        .font(.serif(.title3, weight: .medium))
                        .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(brief.summary)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Divider().overlay(Palette.hairline)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            CoverageBadge(brief: brief)
                            ageText
                            Spacer(minLength: 0)
                            statusMarks
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            CoverageBadge(brief: brief)
                            HStack(spacing: 10) { ageText; Spacer(minLength: 0); statusMarks }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint("Opens the brief")
            .accessibilityAddTraits(.isButton)
        }
        .surface()
    }

    private func companyRow(chevron: Bool) -> some View {
        HStack(spacing: 8) {
            TickerChip(symbol: brief.symbol)
            Text(brief.companyName).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if chevron { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Palette.muted) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var companyControl: some View {
        if let openCompany {
            Button(action: openCompany) { companyRow(chevron: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(brief.companyName), open company")
        } else {
            companyRow(chevron: false)
        }
    }

    private var kindBadge: some View {
        Badge(text: brief.kindLabel, symbol: brief.kindSymbol, tint: Palette.muted).accessibilityHidden(true)
    }

    private var ageText: some View {
        Text(ResearchDate.age(brief.publishedAt)).font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var statusMarks: some View {
        if isRead || isSaved {
            HStack(spacing: 10) {
                if isRead { Badge(text: "Read", symbol: "checkmark", tint: Palette.muted) }
                if isSaved { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(Palette.accent) }
            }
        }
    }

    private var accessibilityText: String {
        var parts = [brief.isDemo ? "Fictional sample" : nil, brief.kindLabel, brief.title, brief.summary,
                     "Published \(ResearchDate.display(brief.publishedAt))", brief.isDemo ? nil : brief.coverageLabel].compactMap { $0 }
        if isRead { parts.append("Read") }
        if isSaved { parts.append("Saved") }
        return parts.joined(separator: ". ")
    }
}

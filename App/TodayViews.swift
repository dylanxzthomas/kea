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
            LazyVStack(alignment: .leading, spacing: 16) {
                TodayMasthead(itemCount: store.items.count, companyCount: Set(store.items.map(\.symbol)).count)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() }
        }
        .navigationTitle("Today")
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleDisplayMode(.inline)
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
        if store.mode == .demo { SampleBanner() }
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
            TodayEmptyState(symbol: "building.columns", title: "Choose companies to follow", message: "Today shows research and filing notices for the companies you follow. Following needs no brokerage account or holdings.", actionTitle: "Choose companies") { router.show(.companies) }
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

struct TodayMasthead: View {
    let itemCount: Int
    let companyCount: Int
    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize: CGFloat = 76
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let now = Date.now
        VStack(alignment: .leading, spacing: 10) {
            Wordmark()
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(now.formatted(.dateTime.day()))
                    .font(.system(size: numeralSize, weight: .thin))
                    .monospacedDigit()
                    .tracking(-2)
                    .foregroundStyle(Palette.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Kicker(text: now.formatted(.dateTime.weekday(.wide)), tint: Palette.accent)
                    Kicker(text: now.formatted(.dateTime.month(.wide).year()))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(now.formatted(date: .complete, time: .omitted))

            Text("Today's reading").font(.serif(.largeTitle)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if itemCount > 0 {
                Text("\(itemCount) \(itemCount == 1 ? "item" : "items") across \(companyCount) \(companyCount == 1 ? "company" : "companies")")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .monospacedDigit()
            }
        }
        .padding(.top, 6)
    }
}

struct ConnectedStatusView: View {
    @EnvironmentObject private var store: ResearchStore
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Palette.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Kicker(text: "Connected · manual refresh", tint: Palette.accent)
                Text(detail).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text(URL(string: store.server)?.host ?? store.server).font(.mono(.caption2)).foregroundStyle(Palette.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.accentWash, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if store.phase == .loading { return "Checking for published items…" }
        if case .failed = store.phase {
            let last = store.lastSuccessAt.map { " Last successful check: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""
            return "The latest refresh failed.\(last)"
        }
        if let generated = store.generatedAt, store.retained == nil {
            return "Feed assembled \(ResearchDate.displayWithTime(generated)). Live coverage is SEC filing metadata unless an item says otherwise."
        }
        return "Live coverage is SEC filing metadata unless an item says otherwise."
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
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Today couldn't be refreshed", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(Palette.caution)
            Text(message).font(.subheadline).foregroundStyle(Palette.ink)
            Text("No sample content was substituted. Saved research is still available offline.").font(.footnote).foregroundStyle(Palette.muted)
            HStack(spacing: 10) {
                Button("Try again") { store.refresh() }.buttonStyle(PrimaryButtonStyle())
                Button("Connection") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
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
                        .lineLimit(3)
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
            Text(brief.companyName).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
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
        Badge(text: brief.kindLabel, symbol: brief.kindSymbol, tint: Palette.accent).accessibilityHidden(true)
    }

    private var ageText: some View {
        Text(ResearchDate.age(brief.publishedAt)).font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
            .lineLimit(1).fixedSize()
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

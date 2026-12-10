//
//  PrivateWatchlistViews.swift
//  Kea
//
//  The watchlist on Today when an owner server is connected. `PrivateWatchlistSelection` is the followed
//  companies (symbol + CIK) saved in UserDefaults (`kea.today.privateWatchlist.v1`); with nothing saved it
//  falls back to the desk's priority companies. Also: sort and arrangement options, `CompanyFollowing`,
//  the follow button for bundled listings, the watchlist section and its editor. The same selection
//  scopes filing alerts (KeaApp.alertScope) and news.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import Foundation

/// The reader's followed companies, in their manual order.
struct PrivateWatchlistSelection: Codable, Equatable {
    static let storageKey = "kea.today.privateWatchlist.v1"
    struct CompanyID: Codable, Hashable {
        let symbol: String
        let cik: String
        init(_ company: ResearchCompany) { symbol = company.symbol; cik = company.cik }
    }
    var companies: [CompanyID]

    static func isActive(connected: Bool, mode: FeedMode?) -> Bool {
        connected && mode != .demo
    }

    /// An absent preference uses the desk's original watchlist. A saved empty selection stays empty.
    static func load(_ data: Data, defaults: [ResearchCompany]) -> Self {
        (try? JSONDecoder().decode(Self.self, from: data)) ?? .init(companies: defaults.map(CompanyID.init))
    }

    /// A relisted ticker belongs to its new issuer only after the reader explicitly follows it.
    mutating func toggle(_ company: ResearchCompany, in directory: [ResearchCompany]) {
        let key = CompanyID(company)
        guard directory.contains(where: { CompanyID($0) == key }) else { return }
        if companies.contains(key) {
            companies.removeAll { $0 == key }
        } else {
            companies.append(key)
        }
    }

    func resolved(in directory: [ResearchCompany]) -> [ResearchCompany] {
        var seen: Set<CompanyID> = []
        return companies.compactMap { key in
            guard seen.insert(key).inserted else { return nil }
            return directory.first { CompanyID($0) == key }
        }
    }
}

/// How the Today watchlist is shown. Only the display order changes; the saved selection
/// and its manual order are never rewritten.
enum WatchlistSort: String, CaseIterable, Identifiable {
    case manual, latestPeriod, quarterlyGrowth
    static let storageKey = "kea.today.watchlistSort.v1"
    var id: Self { self }

    var title: String {
        switch self {
        case .manual: "Your order"
        case .latestPeriod: "Latest"
        case .quarterlyGrowth: "Growth"
        }
    }

    var summary: String {
        switch self {
        case .manual: "Latest reported revenue · your order"
        case .latestPeriod: "Latest reported revenue · newest period first"
        case .quarterlyGrowth: "Latest reported revenue · highest comparable quarterly growth first"
        }
    }
}

/// Ranks the rows Today has already loaded. Each row reports the figure it shows, tagged with
/// the private session and exact listing that loaded it; nothing here reads a backend.
enum WatchlistArrangement {
    struct Key: Hashable {
        let session: UUID
        let company: PrivateWatchlistSelection.CompanyID
    }

    struct Entry: Equatable {
        /// Nil once loading finished without a figure.
        let revenue: WatchlistRevenue?
        let loaded: Bool
    }

    enum Group: Equatable { case ranked, other }

    struct Row: Identifiable, Equatable {
        let company: ResearchCompany
        let group: Group
        var id: String { company.symbol + "|" + company.cik }
    }

    /// A genuine comparable-quarter year-over-year change, as `WatchlistRevenue` already supports.
    static func quarterlyGrowth(_ revenue: WatchlistRevenue?) -> Decimal? {
        guard let revenue, revenue.period == .quarter, let change = revenue.change, !change.isNaN else { return nil }
        return change
    }

    /// Every followed company appears exactly once. Manual order breaks every tie and orders the
    /// unranked group, so the result is stable as rows load, refresh or are unfollowed.
    static func arrange(_ companies: [ResearchCompany], by sort: WatchlistSort,
                        entries: [Key: Entry], session: UUID) -> [Row] {
        var seen = Set<PrivateWatchlistSelection.CompanyID>()
        let unique = companies.filter { seen.insert(.init($0)).inserted }
        func revenue(_ company: ResearchCompany) -> WatchlistRevenue? {
            entries[Key(session: session, company: .init(company))]?.revenue
        }
        switch sort {
        case .manual:
            return unique.map { Row(company: $0, group: .ranked) }
        case .latestPeriod:
            let indexed = unique.enumerated().map { (index: $0.offset, company: $0.element, end: revenue($0.element)?.end) }
            let dated = indexed.filter { $0.end != nil }.sorted { $0.end! == $1.end! ? $0.index < $1.index : $0.end! > $1.end! }
            let undated = indexed.filter { $0.end == nil }
            return dated.map { Row(company: $0.company, group: .ranked) } + undated.map { Row(company: $0.company, group: .other) }
        case .quarterlyGrowth:
            let indexed = unique.enumerated().map { (index: $0.offset, company: $0.element, growth: quarterlyGrowth(revenue($0.element))) }
            let ranked = indexed.filter { $0.growth != nil }
                .sorted { $0.growth! == $1.growth! ? $0.index < $1.index : $0.growth! > $1.growth! }
            let other = indexed.filter { $0.growth == nil }
            return ranked.map { Row(company: $0.company, group: .ranked) } + other.map { Row(company: $0.company, group: .other) }
        }
    }

    /// Title for the unranked group under a sort, or nil when the sort has none.
    static func otherTitle(for sort: WatchlistSort) -> String? {
        switch sort {
        case .manual: nil
        case .latestPeriod: "No verified period yet"
        case .quarterlyGrowth: "Not ranked by quarterly growth"
        }
    }

    static func otherDetail(for sort: WatchlistSort) -> String? {
        switch sort {
        case .manual: nil
        case .latestPeriod: "Still loading, or no reported revenue is available."
        case .quarterlyGrowth: "Monthly or annual figures, quarters without a comparable prior-year quarter, and companies still loading."
        }
    }

    /// Keeps only entries for the current session and still-followed listings.
    static func pruned(_ entries: [Key: Entry], session: UUID, companies: [ResearchCompany]) -> [Key: Entry] {
        let followed = Set(companies.map(PrivateWatchlistSelection.CompanyID.init))
        return entries.filter { $0.key.session == session && followed.contains($0.key.company) }
    }
}

#if canImport(UIKit)
import SwiftUI

/// Rows report the figure they already show; the section ranks with it.
struct WatchlistRankPreference: PreferenceKey {
    static let defaultValue: [WatchlistArrangement.Key: WatchlistArrangement.Entry] = [:]
    static func reduce(value: inout [WatchlistArrangement.Key: WatchlistArrangement.Entry],
                       nextValue: () -> [WatchlistArrangement.Key: WatchlistArrangement.Entry]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Company list, switcher and detail resolve Follow from the same desk as Today.
@MainActor
struct CompanyFollowing: DynamicProperty {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @AppStorage(PrivateWatchlistSelection.storageKey) private var data = Data()

    var usesPrivateDesk: Bool { PrivateWatchlistSelection.isActive(connected: owner.isConnected, mode: store.mode) }
    var directory: [ResearchCompany] { usesPrivateDesk ? owner.companies : store.companies }

    var followedSymbols: Set<String> {
        guard usesPrivateDesk else { return store.symbols }
        return Set(PrivateWatchlistSelection.load(data, defaults: owner.priorityCompanies)
            .resolved(in: owner.companies).map(\.symbol))
    }

    func isFollowing(_ company: ResearchCompany) -> Bool {
        guard usesPrivateDesk else { return store.isFollowing(company.symbol) }
        let selection = PrivateWatchlistSelection.load(data, defaults: owner.priorityCompanies)
        return selection.companies.contains(.init(company))
    }

    func toggle(_ company: ResearchCompany) {
        guard usesPrivateDesk else { store.toggleCompany(company); return }
        var current = PrivateWatchlistSelection.load(data, defaults: owner.priorityCompanies)
        current.toggle(company, in: owner.companies)
        if let bytes = try? JSONEncoder().encode(current) { data = bytes }
    }
}

/// Follow/unfollow for a bundled (included) SEC listing, stored on this device in `IncludedListingWatchlist`.
struct IncludedListingWatchButton: View {
    let listing: SECListing
    @AppStorage(IncludedListingWatchlist.storageKey) private var data = Data()

    var body: some View {
        let followed = IncludedListingWatchlist.listings(from: data).contains { $0.id == listing.id }
        Button {
            if let next = IncludedListingWatchlist.setting(listing, followed: !followed, in: data) { data = next }
        } label: {
            Label(followed ? "Following on this iPhone" : "Follow on this iPhone",
                  systemImage: followed ? "checkmark" : "plus")
                .font(.kea(.subheadline, weight: .semibold))
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.focus)
        .accessibilityIdentifier("company.included.follow")
        .accessibilityAddTraits(followed ? .isSelected : [])
    }
}

/// The watchlist section on Today: header, sort control, rows supplied by the caller, and the editor.
struct PrivateWatchlistSection<Rows: View>: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(PrivateWatchlistSelection.storageKey) private var data = Data()
    /// Display preference only, stored apart from the followed selection and its order.
    @AppStorage(WatchlistSort.storageKey) private var sortRaw = WatchlistSort.manual.rawValue
    @State private var editing = false
    @State private var entries: [WatchlistArrangement.Key: WatchlistArrangement.Entry] = [:]
    let watch: OwnerFilingWatch?
    let browse: () -> Void
    /// Rows in display order; rows in the `.other` group follow every ranked row.
    @ViewBuilder let rows: ([WatchlistArrangement.Row], WatchlistSort) -> Rows

    private var companies: [ResearchCompany] {
        PrivateWatchlistSelection.load(data, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }
    private var sort: WatchlistSort { WatchlistSort(rawValue: sortRaw) ?? .manual }

    var body: some View {
        let arranged = WatchlistArrangement.arrange(companies, by: sort, entries: entries, session: owner.sessionID)
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Today watchlist", trailing: ("Edit", { editing = true }))
            if companies.isEmpty {
                Text("Add a company to see its reported revenue here.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                if companies.count > 1 { sortControl }
                Text(sort.summary).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if sort == .quarterlyGrowth, !arranged.contains(where: { $0.group == .ranked }) {
                    let loading = companies.contains { entries[.init(session: owner.sessionID, company: .init($0))]?.loaded != true }
                    Text(loading ? "Ranking as reported figures load…" : "No followed company has a comparable quarterly growth figure yet.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }
            rows(arranged, sort)
            Button("Browse all companies", action: browse)
                .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
        }
        .onPreferenceChange(WatchlistRankPreference.self) { reported in
            entries = WatchlistArrangement.pruned(reported, session: owner.sessionID, companies: companies)
        }
        .onChange(of: owner.sessionID) { _, session in
            entries = WatchlistArrangement.pruned(entries, session: session, companies: companies)
        }
        .sheet(isPresented: $editing) {
            WatchlistEditor(directory: owner.companies, defaults: owner.priorityCompanies, selected: companies,
                            monitored: watch.map { Array(Set($0.issuers.flatMap(\.symbols))).sorted() }) { saved in
                if let bytes = try? JSONEncoder().encode(saved) { data = bytes }
                editing = false
            }.id(owner.sessionID)
        }
        .onChange(of: owner.sessionID) { _, _ in editing = false }
    }

    @ViewBuilder private var sortControl: some View {
        let picker = Picker("Sort watchlist", selection: $sortRaw) {
            ForEach(WatchlistSort.allCases) { option in Text(option.title).tag(option.rawValue) }
        }
        Group {
            if typeSize.isAccessibilitySize {
                picker.pickerStyle(.menu).tint(Palette.accent)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
        .accessibilityIdentifier("today.watch.sort")
        .padding(.bottom, 4)
    }
}

/// Choose and reorder followed companies from the owner registry.
private struct WatchlistEditor: View {
    @Environment(\.dismiss) private var dismiss
    let directory: [ResearchCompany]
    let defaults: [ResearchCompany]
    let monitored: [String]?
    let save: (PrivateWatchlistSelection) -> Void
    @State private var selected: [ResearchCompany]
    @State private var search = ""

    init(directory: [ResearchCompany], defaults: [ResearchCompany], selected: [ResearchCompany], monitored: [String]?,
         save: @escaping (PrivateWatchlistSelection) -> Void) {
        self.directory = directory
        self.defaults = defaults
        self.monitored = monitored
        self.save = save
        _selected = State(initialValue: selected)
    }
    private var available: [ResearchCompany] {
        let added = Set(selected.map(PrivateWatchlistSelection.CompanyID.init))
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return directory.filter {
            !added.contains(.init($0)) && (term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.symbol.localizedCaseInsensitiveContains(term))
        }.sorted { $0.symbol < $1.symbol }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(selected) { company in
                        HStack {
                            identity(company)
                            Spacer()
                            Button("Remove") { selected.removeAll { $0 == company } }
                                .buttonStyle(.borderless).font(.kea(.footnote)).accessibilityLabel("Remove \(company.symbol)")
                        }
                    }
                    .onMove { selected.move(fromOffsets: $0, toOffset: $1) }
                    if selected.isEmpty { Text("Your Today watchlist is empty.").foregroundStyle(Palette.muted) }
                } header: { Text("On Today") } footer: {
                    if let monitored, !monitored.isEmpty {
                        Text("The filing monitor covers \(monitored.joined(separator: ", ")). Editing Today changes the companies shown on this device.")
                    } else {
                        Text("This list controls Today on this device. Check Updates for filing monitor coverage.")
                    }
                }
                Section("Add companies") {
                    ForEach(available) { company in
                        Button { selected.append(company) } label: {
                            HStack {
                                identity(company)
                                Spacer()
                                Text("Add").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Add \(company.displayName), \(company.symbol)")
                    }
                    if available.isEmpty { Text(search.isEmpty ? "All available companies added." : "No matching companies.").foregroundStyle(Palette.muted) }
                }
                Button("Restore default companies") { selected = defaults }
                    .disabled(selected == defaults)
            }
            .searchable(text: $search, prompt: "Find a company to add")
            .scrollContentBackground(.hidden)
            .canvasBackground()
            .navigationTitle("Edit Today watchlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(.init(companies: selected.map(PrivateWatchlistSelection.CompanyID.init))) }
                }
                if selected.count > 1 { ToolbarItem(placement: .bottomBar) { EditButton() } }
            }
        }
    }

    private func identity(_ company: ResearchCompany) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(company.symbol).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(company.displayName).font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }
}
#endif

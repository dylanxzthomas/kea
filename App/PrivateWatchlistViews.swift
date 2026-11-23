import Foundation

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

#if canImport(UIKit)
import SwiftUI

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

struct PrivateWatchlistSection<Rows: View>: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @AppStorage(PrivateWatchlistSelection.storageKey) private var data = Data()
    @State private var editing = false
    let watch: OwnerFilingWatch?
    let browse: () -> Void
    @ViewBuilder let rows: ([ResearchCompany]) -> Rows

    private var companies: [ResearchCompany] {
        PrivateWatchlistSelection.load(data, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Today watchlist", trailing: ("Edit", { editing = true }))
            if companies.isEmpty {
                Text("Add a company to see its reported revenue here.").font(.footnote).foregroundStyle(Palette.muted)
            } else {
                Text("Latest reported revenue").font(.footnote).foregroundStyle(Palette.muted)
            }
            rows(companies)
            Button("Browse all companies", action: browse)
                .font(.footnote.weight(.semibold)).frame(minHeight: 44)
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
}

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
                                .buttonStyle(.borderless).font(.footnote).accessibilityLabel("Remove \(company.symbol)")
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
                                Text("Add").font(.footnote.weight(.semibold)).foregroundStyle(Palette.focus)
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
            Text(company.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            Text(company.displayName).font(.footnote).foregroundStyle(Palette.muted)
        }
    }
}
#endif

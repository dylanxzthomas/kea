import SwiftUI

struct SavedView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Saved").font(.serif(.largeTitle)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    Text("Snapshots kept on this device with the sources, dates and labels you read. They open offline and are never rewritten by later versions.")
                        .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    if let warning = store.persistenceWarning {
                        NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution).padding(.top, 6)
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if store.saved.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "bookmark").font(.title).foregroundStyle(Palette.accent).accessibilityHidden(true)
                        Text("Nothing saved yet").font(.serif(.title3)).foregroundStyle(Palette.ink)
                        Text("Open any brief and tap the bookmark. You'll keep that exact version — its facts, readings and evidence — even if the feed changes or you're offline.")
                            .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Button("Go to Today") { router.show(.today) }.buttonStyle(SecondaryButtonStyle())
                    }
                    .surface(padding: 20)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
            } else {
                Section {
                    ForEach(store.saved) { snapshot in
                        Button { router.push(.savedBrief(snapshot.id)) } label: {
                            SavedRow(snapshot: snapshot, hasNewerVersion: hasDifferentVersion(snapshot))
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { store.remove(snapshot) } label: { Label("Remove", systemImage: "bookmark.slash") }
                        }
                        .contextMenu {
                            Button { router.push(.company(snapshot.brief.symbol)) } label: { Label("Open \(snapshot.brief.companyName)", systemImage: "building.columns") }
                            Button(role: .destructive) { store.remove(snapshot) } label: { Label("Remove from Saved", systemImage: "bookmark.slash") }
                        }
                        .accessibilityAction(named: "Remove from Saved") { store.remove(snapshot) }
                        .accessibilityAction(named: "Open company") { router.push(.company(snapshot.brief.symbol)) }
                    }
                } header: {
                    Kicker(text: "\(store.saved.count) saved")
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: 18, bottom: 5, trailing: 18))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Saved")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .overlay(alignment: .bottom) { undoBar }
        .animation(.default, value: store.recentlyRemoved?.id)
    }

    private func hasDifferentVersion(_ snapshot: SavedSnapshot) -> Bool {
        guard let current = store.currentBrief(snapshot.id) else { return false }
        return current != snapshot.brief
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = store.recentlyRemoved {
            HStack(spacing: 12) {
                Text("Removed “\(removed.brief.title)”").font(.footnote).lineLimit(1).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Button("Undo") { store.undoRemove() }.font(.footnote.weight(.bold)).frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: removed.id) {
                try? await Task.sleep(for: .seconds(8))
                if store.recentlyRemoved?.id == removed.id { store.dismissUndo() }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

struct SavedRow: View {
    let snapshot: SavedSnapshot
    let hasNewerVersion: Bool

    var body: some View {
        let brief = snapshot.brief
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TickerChip(symbol: brief.symbol)
                Text(brief.companyName).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                CoverageBadge(brief: brief)
            }
            Text(brief.title).font(.serif(.title3, weight: .medium)).foregroundStyle(Palette.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { meta }
                VStack(alignment: .leading, spacing: 4) { meta }
            }
            if hasNewerVersion {
                Badge(text: "A different version is in Today", symbol: "arrow.triangle.branch", tint: Palette.accent, fill: Palette.accentWash)
            }
        }
        .surface()
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the saved version")
    }

    @ViewBuilder private var meta: some View {
        Label(snapshot.savedAt.map { "Saved \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Saved (date not recorded)", systemImage: "bookmark.fill")
            .font(.caption).foregroundStyle(Palette.muted).lineLimit(1).fixedSize()
        Label("Published \(ResearchDate.display(snapshot.brief.publishedAt))", systemImage: "calendar")
            .font(.caption).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1).fixedSize()
    }
}

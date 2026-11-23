import SwiftUI

struct SavedView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List {
            Section {
                NavigationLink { OwnerSavedList() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Private research").font(.headline).foregroundStyle(Palette.ink)
                        Text(owner.saved.count == 1 ? "1 saved brief" : "\(owner.saved.count) saved briefs")
                            .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("saved.privateResearch")
                .accessibilityHint("Opens the exact versions saved from your private desk")

                NavigationLink(value: Route.notebook) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Company notes").font(.headline).foregroundStyle(Palette.ink)
                        Text("Your theses and supporting evidence")
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("saved.notebook")
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Palette.hairline)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))

            if let warning = store.persistenceWarning {
                Section {
                    NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if store.saved.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No public or sample saves").font(.display(.title3)).foregroundStyle(Palette.ink)
                        Text("Bookmark a brief in the public or sample feed to read that version offline.")
                            .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Button("Find something to read") { router.today = []; router.show(.today) }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .background(Palette.accent, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 20)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            } else {
                Section {
                    ForEach(store.saved) { snapshot in
                        Button { router.push(.savedBrief(snapshot.id)) } label: {
                            SavedRow(snapshot: snapshot, hasNewerVersion: hasDifferentVersion(snapshot))
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { store.remove(snapshot) } label: { Label("Remove", systemImage: "bookmark.slash") }
                                // The app-wide ink tint turned this into a white button with a white glyph in dark mode.
                                .tint(.red)
                        }
                        .contextMenu {
                            Button("Open \(snapshot.brief.companyName)") { router.push(.company(snapshot.brief.symbol)) }
                            Button(role: .destructive) { store.remove(snapshot) } label: { Label("Remove from Saved", systemImage: "bookmark.slash") }
                        }
                        .accessibilityAction(named: "Remove from Saved") { store.remove(snapshot) }
                        .accessibilityAction(named: "Open company") { router.push(.company(snapshot.brief.symbol)) }
                        .listRowSeparator(.visible)
                        .listRowSeparatorTint(Palette.hairline)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                } header: {
                    Kicker(text: "Public and sample · \(store.saved.count)")
                }
                .listSectionSeparator(.hidden, edges: .top)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Saved")
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
        .animation(Motion.animation(Motion.select, reduceMotion: reduceMotion), value: store.recentlyRemoved?.id)
    }

    private func hasDifferentVersion(_ snapshot: SavedSnapshot) -> Bool {
        guard let current = store.currentBrief(snapshot.id) else { return false }
        return current != snapshot.brief
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = store.recentlyRemoved {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text("Removed “\(removed.brief.title)”").font(.footnote).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Undo") {
                        withMotion(reduceMotion: reduceMotion) { store.undoRemove() }
                        AccessibilityNotification.Announcement("Restored to Saved").post()
                    }.font(.footnote.weight(.bold)).frame(minWidth: 44, minHeight: 44)
                    Button { store.dismissUndo() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Dismiss removal notice")
                }
            }
            .padding(.horizontal, 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 10)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .task(id: "\(removed.id)-\(voiceOverEnabled)") {
                guard !voiceOverEnabled else { return }
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                if store.recentlyRemoved?.id == removed.id { store.dismissUndo() }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

struct SavedRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let snapshot: SavedSnapshot
    let hasNewerVersion: Bool

    var body: some View {
        let brief = snapshot.brief
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 5) {
                metaLine([brief.symbol, brief.companyName, snapshot.savedAt.map { "Saved \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Saved · date not recorded"], emphasizeFirst: true)
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Text(brief.title).font(.headline).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                // FlowLayout sizes children unwrapped; at AX sizes stack them so the date can wrap.
                let badges = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(FlowLayout(spacing: 10))
                badges {
                    CoverageBadge(brief: brief)
                    Text("Published \(ResearchDate.display(brief.publishedAt))").font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                if hasNewerVersion {
                    Label("Today has a different version", systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.semibold)).foregroundStyle(Palette.focus)
                }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).padding(.top, 14).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens the saved version")
    }

    private var accessibilityText: String {
        [snapshot.brief.isDemo ? "Fictional sample" : snapshot.brief.coverageLabel,
         snapshot.brief.companyName, snapshot.brief.title,
         snapshot.savedAt.map { "Saved \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Saved date not recorded",
         "Published \(ResearchDate.display(snapshot.brief.publishedAt))",
         hasNewerVersion ? "A different version is in Today" : nil]
            .compactMap { $0 }.joined(separator: ". ")
    }
}

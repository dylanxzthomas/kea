//
//  SavedViews.swift
//  Kea
//
//  The Saved screen (`SavedView`: saved public and sample briefs with offline search) and `SavedRow`.
//  Data comes from ResearchStore and OwnerResearchStore saves. Note: `SavedView` is not instantiated
//  anywhere in the app now that Saved has no tab (see `AppTab.saved`); it looks like dead code.
//  Design: docs/ui/today-and-updates.md
//

import SwiftUI

/// Saved briefs with a search field. Not currently presented by any route or tab.
struct SavedView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Local to this screen; never stored or sent anywhere.
    @State private var query = ""
    /// A private result opens in the same isolated reader as Privately saved.
    @State private var privateStart: OwnerWorkspaceStart?

    private var searching: Bool { !SavedResearchSearch.words(query).isEmpty }

    /// Only what each Saved row may already show. Private titles come from the store's access guard.
    private var candidates: [SavedResearchSearch.Candidate] {
        let publicSaves = store.saved.map { snapshot in
            SavedResearchSearch.saved(id: snapshot.id, symbol: snapshot.brief.symbol, company: snapshot.brief.companyName,
                                      title: snapshot.brief.title, isSample: snapshot.brief.isDemo, savedAt: snapshot.savedAt)
        }
        let privateSaves = owner.saved.map { snapshot in
            SavedResearchSearch.privateSave(versionID: snapshot.id, symbol: snapshot.draft.company.symbol,
                                            savedCompany: snapshot.draft.company.name,
                                            availableTitle: owner.availableSavedDraft(snapshot.id)?.draft.title,
                                            directoryName: store.company(snapshot.draft.company.symbol)?.name, savedAt: snapshot.savedAt)
        }
        return privateSaves + publicSaves
    }

    var body: some View {
        List {
            Section {
                NavigationLink { OwnerSavedList() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Private research").font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text(owner.saved.count == 1 ? "1 saved brief" : "\(owner.saved.count) saved briefs")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("saved.privateResearch")
                .accessibilityHint("Opens the exact versions saved from your private desk")

                NavigationLink(value: Route.notebook) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Company notes").font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text("Your theses and supporting evidence")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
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

            if searching {
                searchResults
            } else if store.saved.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No public or sample saves").font(.display(.title3)).foregroundStyle(Palette.ink)
                        Text("Bookmark a brief in the public or sample feed to read that version offline.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Button("Find something to read") { router.today = []; router.show(.today) }
                            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.onAccent)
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
                    ForEach(store.saved) { snapshot in publicRow(snapshot) }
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
        .keaTabTitle("Saved")
        .searchable(text: $query, prompt: "Ticker, company or saved title")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .fullScreenCover(item: $privateStart) { OwnerWorkspaceView(start: $0) }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
        .animation(Motion.animation(Motion.select, reduceMotion: reduceMotion), value: store.recentlyRemoved?.id)
    }

    private func publicRow(_ snapshot: SavedSnapshot) -> some View {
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

    @ViewBuilder private var searchResults: some View {
        let found = SavedResearchSearch.results(query, in: candidates)
        let privateFound = found.filter { $0.kind.isPrivate }
        let publicFound = found.compactMap { candidate in
            candidate.kind.isPrivate ? nil : store.saved.first { $0.id == candidate.versionID }
        }
        if found.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("No saved research matches “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”")
                        .font(.display(.title3)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    Text("Search covers tickers, company names and saved titles on this device. A private save you can’t open right now matches by ticker or company only.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Clear search") { query = "" }
                        .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("saved.search.clear")
                }
                .padding(.vertical, 20)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
        if !privateFound.isEmpty {
            Section {
                ForEach(privateFound) { candidate in privateRow(candidate) }
            } header: {
                Kicker(text: "Private · \(privateFound.count)")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
        if !publicFound.isEmpty {
            Section {
                ForEach(publicFound) { snapshot in publicRow(snapshot) }
            } header: {
                Kicker(text: "Public and sample · \(publicFound.count)")
            }
            .listSectionSeparator(.hidden, edges: .top)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        }
    }

    @ViewBuilder private func privateRow(_ candidate: SavedResearchSearch.Candidate) -> some View {
        if candidate.kind == .privateBrief {
            Button {
                // Checked again at the tap, exactly as Privately saved does.
                privateStart = OwnerSavedList.start(candidate.versionID, in: owner)
            } label: {
                PrivateSavedSearchRow(candidate: candidate)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this exact saved version of \(candidate.symbol) in your private workspace, also when not connected")
            .accessibilityIdentifier("saved.search.private.\(candidate.symbol)")
        } else {
            // No saved title or text, and nothing opens. Removal stays in Private research.
            PrivateSavedSearchRow(candidate: candidate)
                .accessibilityHint("This saved version can’t be shown now. Manage it in Private research.")
        }
    }

    private func hasDifferentVersion(_ snapshot: SavedSnapshot) -> Bool {
        guard let current = store.currentBrief(snapshot.id) else { return false }
        return current != snapshot.brief
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = store.recentlyRemoved {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text("Removed “\(removed.brief.title)”").font(.kea(.footnote)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Undo") {
                        withMotion(reduceMotion: reduceMotion) { store.undoRemove() }
                        AccessibilityNotification.Announcement("Restored to Saved").post()
                    }.font(.kea(.footnote, weight: .bold)).frame(minWidth: 44, minHeight: 44)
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

/// One saved brief row, flagged when the feed holds a different version of it.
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
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Text(brief.title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                // FlowLayout sizes children unwrapped; at AX sizes stack them so the date can wrap.
                let badges = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(FlowLayout(spacing: 10))
                badges {
                    CoverageBadge(brief: brief)
                    Text("Published \(ResearchDate.display(brief.publishedAt))").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                if hasNewerVersion {
                    Label("Today has a different version", systemImage: "arrow.triangle.branch")
                        .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 14).accessibilityHidden(true)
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

/// A private search result. The lock and “Private research” label keep it distinct from public saves.
struct PrivateSavedSearchRow: View {
    let candidate: SavedResearchSearch.Candidate

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Label("Private research · review not verified", systemImage: "lock.fill")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                Text(candidate.title ?? "Saved version unavailable").font(.kea(.headline))
                    .foregroundStyle(candidate.title == nil ? Palette.muted : Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Text([candidate.symbol, candidate.company].compactMap { $0 }.joined(separator: " · "))
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if let savedAt = candidate.savedAt {
                    Text("Saved \(savedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            if candidate.kind == .privateBrief {
                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint)
                    .padding(.top, 14).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Private research", candidate.title ?? "Saved version unavailable", candidate.symbol, candidate.company,
                             candidate.savedAt.map { "Saved \($0.formatted(date: .abbreviated, time: .shortened))" }]
            .compactMap { $0 }.joined(separator: ". "))
    }
}

//
//  SettingsViews.swift
//  Kea
//
//  The Settings tab and side panel. `SettingsView` gathers identity, account, invite, analyst, feed
//  source, private desk, appearance, help, privacy and data, and (DEBUG) developer galleries. Also defines
//  the side-panel presentation (`keaSidePanel`, `settingsPanel`, with a FOUNDATION lifecycle block
//  extracted by test scripts), shared settings building blocks, `ConnectionView` (public feed server)
//  and recorded-balance controls. Reads ResearchStore, OwnerResearchStore, AccountStore and UserDefaults.
//  Design: docs/ui/settings.md
//  Design: docs/design/ios-app.md
//

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Presentation

// BEGIN FOUNDATION SETTINGS LIFECYCLE
/// The actual panel state. A delayed callback may mutate it only for its own
/// transition, even when a later close/reopen happens to have the same Boolean.
private struct SettingsPanelLifecycle {
    private enum Phase { case hidden, entering, visible, leaving, suspended }
    private var phase = Phase.hidden
    private var transition = UUID()
    private(set) var mounted = false
    private(set) var arrived = false

    mutating func appear(presented: Bool) {
        transition = UUID()
        mounted = presented; arrived = presented
        phase = presented ? .visible : .hidden
    }

    mutating func beginEntry() -> UUID {
        transition = UUID()
        mounted = true; phase = .entering
        return transition
    }

    /// Called inside the entry animation; true grants one panel-focus notification.
    mutating func arrive(_ identity: UUID, presented: Bool) -> Bool {
        guard identity == transition, phase == .entering, presented else { return false }
        arrived = true; phase = .visible
        return true
    }

    mutating func beginExit() -> UUID {
        transition = UUID()
        phase = mounted ? .leaving : .hidden
        return transition
    }

    /// Called inside the exit animation, after its identity has been established.
    mutating func depart(_ identity: UUID) {
        guard identity == transition, phase == .leaving else { return }
        arrived = false
    }

    /// Only the latest exit can remove the interaction shield or return focus.
    mutating func completeExit(_ identity: UUID, presented: Bool) -> Bool {
        guard identity == transition, phase == .leaving, mounted, !presented else { return false }
        mounted = false; arrived = false; phase = .hidden
        return true
    }

    mutating func disappear() {
        transition = UUID()
        // A covering presentation can hide the host temporarily. Invalidate its
        // callbacks without dismantling Settings' own navigation/modal state.
        phase = .suspended
    }
}
// END FOUNDATION SETTINGS LIFECYCLE

/// Settings enters from the trailing edge as a full-height panel in the app's own visual
/// language, and leaves the same way. It is not a system sheet. With Reduce Motion it fades.
/// VoiceOver treats it as modal; the escape gesture closes it.
private struct KeaSidePanel<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let panel: (@escaping () -> Void) -> Panel
    let didDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Mount off screen before the slide, retaining the shield until this exit completes.
    @State private var lifecycle = SettingsPanelLifecycle()
    @State private var entryTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        ZStack {
            content
                // The screen beneath takes no touches, keys or focus from the first frame of the
                // entrance to the last frame of the exit. Hiding it from accessibility alone
                // is not an interaction shield.
                .allowsHitTesting(!lifecycle.mounted)
                .disabled(lifecycle.mounted)
                .accessibilityHidden(lifecycle.mounted)
            if lifecycle.mounted {
                panel { isPresented = false }
                    .background(Palette.canvas.ignoresSafeArea())
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Palette.hairline).frame(width: 1).ignoresSafeArea().accessibilityHidden(true)
                    }
                    // Reduce Motion: no travel, a fade only.
                    .visualEffect { [arrived = lifecycle.arrived, reduceMotion] view, proxy in
                        view.offset(x: arrived || reduceMotion ? 0 : proxy.size.width + 1)
                    }
                    .opacity(lifecycle.arrived || !reduceMotion ? 1 : 0)
                    .zIndex(1)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { isPresented = false }
            }
        }
        .onAppear {
            cancelEntry()
            lifecycle.appear(presented: isPresented)
        }
        .onDisappear {
            cancelEntry()
            lifecycle.disappear()
        }
        .onChange(of: isPresented) { _, shown in shown ? enter() : leave() }
    }

    private var motion: Animation { reduceMotion ? Motion.fade : .snappy(duration: 0.32) }

    private func enter() {
        cancelEntry()
        let identity = lifecycle.beginEntry()
        entryTask = Task { @MainActor in
            // One frame for the panel to be built and laid out off screen.
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            guard !Task.isCancelled else { return }
            let focused = withAnimation(motion) { lifecycle.arrive(identity, presented: isPresented) }
            guard focused else { return }
            entryTask = nil
            // Move VoiceOver into the panel.
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    private func leave() {
        cancelEntry()
        let identity = lifecycle.beginExit()
        withAnimation(motion) { lifecycle.depart(identity) } completion: {
            guard lifecycle.completeExit(identity, presented: isPresented) else { return }
            didDismiss()
            // Return VoiceOver only after this exact exit, never an older one.
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    private func cancelEntry() {
        entryTask?.cancel()
        entryTask = nil
    }
}

extension View {
    /// Presents Settings as a panel from the trailing edge over this view.
    func settingsPanel(isPresented: Binding<Bool>) -> some View {
        keaSidePanel(isPresented: isPresented) { close in SettingsView(close: close) }
    }

    /// Presents any panel from the trailing edge; `panel` receives a close action.
    func keaSidePanel<Panel: View>(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void = {},
                                  @ViewBuilder panel: @escaping (@escaping () -> Void) -> Panel) -> some View {
        modifier(KeaSidePanel(isPresented: isPresented, panel: panel, didDismiss: onDismiss))
    }
}

/// Title bar with a close button used at the top of side panels.
struct KeaPanelBar: View {
    let title: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                Image(systemName: "arrow.left")
                    .font(.kea(.subheadline, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Palette.surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(title)")
            .accessibilityIdentifier("kea.panel.close")
            Text(title).font(.display(.title3, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 6).readableWidth()
        .background(Palette.canvas.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Hairline() }
    }
}

// MARK: - Building blocks

/// A titled group of rows on the canvas: no grouped inset boxes.
struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            // One card per section. The last row's hairline is pushed past the card's edge and clipped,
            // so every divider inside a card is the same inset line.
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.bottom, -1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline.opacity(0.6), lineWidth: 1))
            if let footer {
                Text(footer).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One settings row: symbol, title, and a trailing value, check or chevron. Rows are separated
/// by a hairline and are at least 52 points tall.
struct SettingsRow: View {
    enum Trailing: Equatable { case none, chevron, check, value(String) }
    let title: String
    var symbol: String?
    var trailing: Trailing = .none
    var tint: Color = Palette.ink
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                // Decorative, at a fixed size: a scaled symbol in a fixed column ran into the title
                // at accessibility sizes.
                KeaSymbol(name: symbol, size: 14).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint == Palette.ink ? Palette.ink : tint)
                    .frame(width: 30, height: 30)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(title).font(.kea(.body)).foregroundStyle(tint)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if case .value(let value) = trailing {
                    Text(value).font(.kea(.subheadline)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch trailing {
            case .chevron:
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
            case .check:
                Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).accessibilityHidden(true)
            default:
                EmptyView()
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
        .contentShape(Rectangle())
    }
}

// MARK: - Settings

/// Lets the reader delete on-device recorded (or statement) brokerage balances, with confirmation.
private struct RecordedBalancesSettings: View {
    var statements = false
    @State private var hasRecordings = false
    @State private var confirm = false
    @State private var result: String?
    private var journal: RecordedBrokerageBalances {
        statements ? .statementsOnDevice : .onDevice
    }
    private var kind: String { statements ? "statement balances" : "recorded balances" }
    private var identifier: String { statements ? "settings.statementBalances" : "settings.recordedBalances" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasRecordings {
                if confirm {
                    Text(statements ? "Delete the statement balances for every account on this iPhone?"
                                    : "Delete the recorded balances for every account on this iPhone and stop future recording?")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    Button("Delete all \(kind)", role: .destructive) { remove() }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("\(identifier).confirm")
                    Button("Cancel") { confirm = false }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button { confirm = true } label: {
                        SettingsRow(title: "Remove \(kind)", symbol: "trash", tint: Palette.caution)
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("\(identifier).remove")
                }
            }
            if let result { Text(result).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
        }
        .task { hasRecordings = journal.hasRecordings }
    }

    private func remove() {
        do {
            try journal.eraseAll()
            hasRecordings = false
            confirm = false
            result = statements ? "Statement balances were removed from this iPhone." : "Recorded balances were removed from this iPhone."
            let change = statements ? RecordedBrokerageBalances.statementsChanged : RecordedBrokerageBalances.recordingsChanged
            NotificationCenter.default.post(name: change, object: nil)
        } catch {
            result = "Some \(kind) couldn’t be removed. Try again."
        }
    }
}

/// The Settings screen, shown as its own tab (`isTab`) or as a side panel (`close`).
struct SettingsView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @AppStorage("appearance") private var appearance = AppAppearance.dark.rawValue
    @SceneStorage("research.navigation") private var navigationData: Data?
    @State private var confirmReset = false
    @State private var showExport = false
    @State private var exportDocument: ReadingDataDocument?
    @State private var dataControlError: String?
    @State private var dataControlStatus: String?
    /// Closes the panel. Settings is not a system presentation, so `dismiss` does not apply.
    var close: () -> Void = {}
    /// Settings is a tab: no back control, and choosing a source moves to Today instead of closing.
    var isTab = false

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(get: { AppAppearance(rawValue: appearance) ?? .dark }, set: { appearance = $0.rawValue })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    KeaSettingsIdentity()
                    KeaAccountSettings()
                    KeaInviteCard()
                    KeaAnalystSettings()
                    source
                    OwnerSettingsSection()
                    SettingsSection(title: "Appearance") {
                        TextTabs(options: [(AppAppearance.dark, "Dark"), (.light, "Light"), (.system, "Match system")], selection: appearanceBinding)
                            .accessibilityLabel("Theme")
                        Text("Dark is the default.").font(.kea(.footnote)).foregroundStyle(Palette.muted).padding(.top, 8)
                    }
                    KeaSupportSettings()
                    SettingsSection(title: "Help") {
                        NavigationLink { SupportHelpView() } label: {
                            SettingsRow(title: "Help & support", symbol: "questionmark.circle", trailing: .chevron)
                        }
                        .buttonStyle(RowPressStyle())
                    }
                    SettingsSection(title: "Privacy and data") {
                        NavigationLink { KeaDataNotesView() } label: {
                            SettingsRow(title: "How Kea uses your data", symbol: "hand.raised", trailing: .chevron)
                        }
                        .buttonStyle(RowPressStyle())
                        KeaAnalyticsToggleRow()
                        RecordedBalancesSettings()
                        RecordedBalancesSettings(statements: true)
                    }
                    readingData
                    #if DEBUG
                    SettingsSection(title: "Developer", footer: "Synthetic fixtures and fictional local numbers, labeled and read-only. Nothing here touches saved data, follows or the server. Debug builds only.") {
                        NavigationLink { StatePreviewGallery() } label: {
                            SettingsRow(title: "Contract state previews", symbol: "testtube.2", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                        NavigationLink { KeaCharacterSheet() } label: {
                            SettingsRow(title: "Kea character sheet", symbol: "kea.bird", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                        NavigationLink { AnalystMemoPreviewGallery() } label: {
                            SettingsRow(title: "Analyst memos (test output)", symbol: "text.document", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                        NavigationLink { FinancialNumberMotionPreview() } label: {
                            SettingsRow(title: "Number motion preview", symbol: "textformat.123", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                        NavigationLink { OwnerWorkspacePreviewGallery() } label: {
                            SettingsRow(title: "Private desk states (synthetic)", symbol: "lock.doc", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                        NavigationLink { MarketPreviewGallery() } label: {
                            SettingsRow(title: "Price chart states (synthetic)", symbol: "chart.xyaxis.line", trailing: .chevron)
                        }.buttonStyle(RowPressStyle())
                    }
                    #endif
                    VStack(alignment: .leading, spacing: 4) {
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
                        Text("Version \(version) · Build \(build)")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                        Text("Kea helps you read research. Nothing here is investment advice.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 0).padding(.bottom, 40)
                .readableWidth()
            }
            .canvasBackground()
            .safeAreaInset(edge: .top, spacing: 0) { if !isTab { backBar } }
            .toolbar(.hidden, for: .navigationBar)
            // An alert, not a popover dialog: destructive confirmation keeps an explicit way out.
            .alert("Reset reading data on this device?", isPresented: $confirmReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive, action: resetReadingData)
            } message: {
                Text("This removes followed companies, saved snapshots, reading history, source settings, downloaded feed cache and preserved unreadable reading copies from this app. Earlier exports, server research and device backups are not removed. Theme is kept.")
            }
            .fileExporter(isPresented: $showExport, document: exportDocument, contentType: .json, defaultFilename: "Kea-reading-data") { result in
                exportDocument = nil
                switch result {
                case .success:
                    dataControlStatus = "Reading data was exported to the destination you selected."
                    dataControlError = nil
                case .failure:
                    dataControlError = "Reading data was not exported. You can try again."
                    dataControlStatus = nil
                }
            }
        }
        .tint(Palette.accent)
        .trackScreen("settings")
    }

    /// The way out is where the panel came from: a back control at the leading edge. It stays
    /// pinned on an opaque bar, so it is always reachable and nothing scrolls under the status bar.
    private var backBar: some View {
        HStack {
            Button(action: close) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.kea(.body, weight: .semibold))
                    Text("Back").font(.kea(.body))
                }
                .foregroundStyle(Palette.ink)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The spoken name contains the visible word, so Voice Control's "Tap Back" works.
            .accessibilityLabel("Back")
            .accessibilityHint("Closes Settings and returns to where you were")
            .accessibilityInputLabels(["Back", "Close Settings"])
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .readableWidth()
        .background(Palette.canvas.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Hairline() }
        // A pinned control: it grows with text size, but not so far that it crowds the content.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var header: some View {
        Text("Settings").font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
            .padding(.top, isTab ? 12 : 0)
            .accessibilityAddTraits(.isHeader)
    }

    private var source: some View {
        SettingsSection(title: "Research source",
                        footer: "Switching sources clears loaded items so samples and connected research never mix. Saved items are kept with their labels.") {
            SettingsRow(title: "Current source", trailing: .value(store.mode?.label ?? "Not chosen"))
                .accessibilityElement(children: .combine)
            Button {
                store.exploreSamples()
                close()
            } label: {
                SettingsRow(title: store.mode == .demo ? "Using fictional samples" : "Use fictional samples", symbol: "flask",
                            trailing: store.mode == .demo ? .check : .none)
            }
            .buttonStyle(RowPressStyle())
            .disabled(store.mode == .demo)
            .accessibilityValue(store.mode == .demo ? "Current source" : "")
            NavigationLink { ConnectionView(onConnected: { close() }) } label: {
                SettingsRow(title: "Connect research", symbol: "point.3.connected.trianglepath.dotted", trailing: .chevron)
            }
            .buttonStyle(RowPressStyle())
        }
    }

    private var readingData: some View {
        SettingsSection(title: "Your reading data",
                        footer: "Export includes follows, saved research, reading history and source settings. Reset removes those local records, the downloaded feed cache and app-owned recovery copies. It does not delete server research, earlier exports or device backups. Theme is kept.") {
            NavigationLink { LocalReadingDataView() } label: {
                SettingsRow(title: "Review local reading data", symbol: "doc.text.magnifyingglass", trailing: .chevron)
            }
            .buttonStyle(RowPressStyle())
            Button(action: prepareReadingDataExport) {
                SettingsRow(title: "Export reading data", symbol: "square.and.arrow.up")
            }
            .buttonStyle(RowPressStyle())
            Button { confirmReset = true } label: {
                SettingsRow(title: "Reset local reading data", symbol: "trash", tint: Palette.caution)
            }
            .buttonStyle(RowPressStyle())
            if let dataControlError {
                NoticeView(text: dataControlError, symbol: "exclamationmark.triangle", tone: .caution).padding(.top, 6)
            }
            if let dataControlStatus {
                NoticeView(text: dataControlStatus, symbol: "checkmark.circle").padding(.top, 6)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
    }

    private func prepareReadingDataExport() {
        dataControlError = nil
        dataControlStatus = nil
        do {
            exportDocument = ReadingDataDocument(data: try store.exportLocalReadingData())
            showExport = true
        } catch {
            dataControlError = "Reading data could not be prepared for export. Nothing was shared."
        }
    }

    private func resetReadingData() {
        exportDocument = nil
        showExport = false
        dataControlStatus = nil
        dataControlError = nil
        do {
            try store.resetLocalReadingData()
            navigationData = nil
            router.today = []; router.companies = []; router.saved = []
            router.show(.today)
            close()
        } catch {
            dataControlError = error.localizedDescription
        }
    }
}

/// Export-only UI: writing occurs through the destination the user selects.
/// No temporary copy or external destination is chosen automatically by the app.
private struct ReadingDataDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Read-only view of what ResearchStore keeps on this device: followed companies, saves and reads.
private struct LocalReadingDataView: View {
    @EnvironmentObject private var store: ResearchStore

    var body: some View {
        Form {
            Section("Followed companies (\(store.symbols.count))") {
                if store.symbols.isEmpty { Text("No companies followed.").foregroundStyle(.secondary) }
                ForEach(store.followedCompanies) { company in
                    LabeledContent(company.name, value: company.symbol)
                }
            }
            Section("Saved snapshots (\(store.saved.count))") {
                if store.saved.isEmpty { Text("No saved research.").foregroundStyle(.secondary) }
                ForEach(store.saved) { snapshot in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(snapshot.brief.title)
                        Text(snapshot.brief.isDemo ? "Fictional sample snapshot" : "Connected research snapshot")
                            .font(.kea(.caption)).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Reading history (\(store.reads.count))") {
                if store.reads.isEmpty { Text("No reading history.").foregroundStyle(.secondary) }
                ForEach(store.reads.keys.sorted(), id: \.self) { id in
                    if let record = store.reads[id] {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(store.currentBrief(id)?.title ?? store.savedSnapshot(id)?.brief.title ?? "Research record")
                            Text(id).font(.kea(.caption2)).foregroundStyle(.secondary).textSelection(.enabled)
                            Text("Last opened: \(record.lastOpenedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.kea(.caption)).foregroundStyle(.secondary)
                            Text("Evidence passages opened: \(record.viewedEvidence.count)")
                                .font(.kea(.caption)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Source settings") {
                LabeledContent("Mode", value: store.mode?.label ?? "Not chosen")
                Text(store.server).textSelection(.enabled)
                Text("The export includes this server address. A connected server may separately retain requests; local reset does not delete its records.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
            Section {
                Text("Export covers the current readable state shown here. Downloaded feed cache, preserved unreadable recovery files, theme and scene-navigation settings are not exported. Reset also removes the app-owned cache and recovery files. Backups and prior exports are not controlled by this app.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Local reading data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Enter a public research feed server address and switch ResearchStore to connected mode.
struct ConnectionView: View {
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var error: String?
    var showCancel = false
    var onConnected: (() -> Void)?

    var body: some View {
        Form {
            Section {
                Text("Connect a research server").font(.display(.title2))
                Text("For development. On a simulator, the local address reaches a server on this Mac. A physical iPhone needs a hosted HTTPS address.")
                    .font(.kea(.subheadline)).foregroundStyle(.secondary)
            }
            Section("Server address") {
                TextField("https://your-research-server.com", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.mono(.body, weight: .regular))
                Text("HTTPS is required except on localhost or 127.0.0.1.").font(.kea(.caption)).foregroundStyle(.secondary)
            }
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").font(.kea(.subheadline)).foregroundStyle(Palette.caution) }
            }
            Section {
                Button("Load connected research") {
                    do {
                        try store.configure(address: address, mode: .live)
                        if let onConnected { onConnected() } else { dismiss() }
                    } catch { self.error = error.localizedDescription }
                }
                .fontWeight(.semibold)
            } footer: {
                Text("Errors stay visible. Samples are never substituted for a failed connection. Nothing runs in the background.")
            }
        }
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Connection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { if address.isEmpty { address = store.server } }
    }
}


// MARK: - Kea identity and data notes

/// The top of Settings: which Kea this is. Linked portfolio and analyst are the two ways to use it.
private struct KeaSettingsIdentity: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AnalystAvatar(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Kea").font(.display(.title3)).foregroundStyle(KeaBrand.ice)
                    Text(owner.isConnected ? "Private server connected" : "Not connected to a Kea server")
                        .font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                mode(title: "Portfolio", detail: linked ? "Brokerage linked" : "Link a brokerage", symbol: "chart.pie", active: linked) {
                    router.portfolio = []; router.show(.portfolio)
                }
                mode(title: "Analyst", detail: callsDetail, symbol: "kea.bird", active: true) {
                    router.analyst = []; router.show(.analyst)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField(cornerRadius: 22)
    }

    private var linked: Bool { owner.recentBrokeragePortfolio != nil }
    private var callsDetail: String {
        let count = analyst.desk?.companies.count ?? 0
        return count == 0 ? "Ask Kea anything" : "\(count) \(count == 1 ? "call" : "calls") on the desk"
    }

    private func mode(title: String, detail: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                KeaSymbol(name: symbol, size: 15).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(active ? AnalystStyle.ice : KeaBrand.welcomeMuted)
                Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.ice)
                Text(detail).font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted).lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(AnalystStyle.edge.opacity(active ? 0.45 : 0.2), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// What used to be three walls of text in Settings, one tap away.
struct KeaDataNotesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("How Kea uses your data").font(.display(size: 28, weight: .light)).foregroundStyle(Palette.ink)
                group("Sources", [
                    "Kea's analysis cites the filings, calls and news it read. Every source stays one tap away under the memo.",
                    "Company pages show reported SEC figures, each linked to its original filing. Only sample mode's figures are fictional."
                ])
                group("Brokerage and market data", [
                    "Portfolio uses a read-only brokerage connection. Each account shows when its positions and cash were synced.",
                    "Market quotes have their own source and time."
                ])
                group("Privacy", [
                    "Reading preferences and saved snapshots are stored on this iPhone. Connected requests send company symbols to your Kea server.",
                    "Talking to Kea sends your message and the related research to your server and its AI provider.",
                    "No app account is created. Device backups and earlier exports are outside these controls."
                ])
            }
            .padding(20)
            .readableWidth()
        }
        .canvasBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            .surface()
        }
    }
}


/// The analyst's running costs and its character, for the owner.
private struct KeaAnalystSettings: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    @State private var confirmClear = false

    var body: some View {
        SettingsSection(title: "Analyst", footer: "New analyses draw on the research budget set on your Kea server. Published calls cost nothing to read or discuss beyond a small chat allowance.") {
            SettingsRow(title: "Research budget left", symbol: "dollarsign.circle",
                        trailing: .value(analyst.desk?.budget?.remainingUsd.map { String(format: "$%.2f", $0) } ?? "—"))
            SettingsRow(title: "Cost per analysis", symbol: "gauge.with.dots.needle.50percent",
                        trailing: .value(analyst.desk?.budget?.perAnalysisUsdEstimate.map { String(format: "about $%.2f", $0) } ?? "—"))
            Button { router.analyst = [.analystCalls]; router.show(.analyst) } label: {
                SettingsRow(title: "Calls on the desk", symbol: "list.bullet.rectangle", trailing: .value("\(analyst.desk?.companies.count ?? 0)"))
            }
            .buttonStyle(RowPressStyle())
            NavigationLink { KeaCharacterSheet() } label: {
                SettingsRow(title: "Meet Kea", symbol: "kea.bird", trailing: .chevron)
            }
            .buttonStyle(RowPressStyle())
            Button { confirmClear = true } label: {
                SettingsRow(title: "Clear conversation", symbol: "bubble.left.and.exclamationmark.bubble.right", tint: Palette.caution)
            }
            .buttonStyle(RowPressStyle())
            .confirmationDialog("Clear your conversation with Kea?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear conversation", role: .destructive) { analyst.clearConversation() }
            } message: {
                Text("Calls and memos stay. Only the messages on this iPhone are removed.")
            }
        }
    }
}


// MARK: - Account, support and analytics

/// The signed-in account: who you are, sign out, and delete everything.
private struct KeaAccountSettings: View {
    @ObservedObject private var account = KeaAccountHooks.shared
    @State private var confirmDelete = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        SettingsSection(title: "Account", footer: account.isSignedIn
                        ? "Deleting your account removes your profile, answers, watchlists and feedback from Kea's servers. It can't be undone."
                        : nil) {
            if account.isSignedIn {
                SettingsRow(title: account.email ?? "Signed in", symbol: "person.crop.circle", trailing: .value("Signed in"))
                    .accessibilityElement(children: .combine)
                Button {
                    working = true
                    Task { await account.signOut?(); working = false }
                } label: {
                    SettingsRow(title: "Sign out", symbol: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(RowPressStyle())
                .disabled(working || account.signOut == nil)
                Button { confirmDelete = true } label: {
                    SettingsRow(title: "Delete my account", symbol: "trash", tint: Palette.caution)
                }
                .buttonStyle(RowPressStyle())
                .disabled(working || account.deleteAccount == nil)
                if let problem {
                    NoticeView(text: problem, symbol: "exclamationmark.triangle", tone: .caution).padding(.vertical, 8)
                }
            } else {
                SettingsRow(title: "Not signed in", symbol: "person.crop.circle.badge.questionmark",
                            trailing: .value(KeaConfig.shared.accountsEnabled ? "" : "Accounts not set up"))
            }
        }
        // An alert, not a dialog: deleting needs an explicit way out.
        .alert("Delete your Kea account?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("Your profile, answers, watchlists and feedback are removed from Kea's servers and you're signed out. This can't be undone.")
        }
    }

    private func delete() {
        working = true
        problem = nil
        Task {
            do {
                try await account.deleteAccount?()
                KeaAnalytics.shared.track("account_deleted")
                KeaAnalyticsSetup.postHog?.discardQueue()
                KeaAnalytics.shared.reset()
            } catch {
                problem = "Kea couldn't delete the account just now. Check your connection and try again."
            }
            working = false
        }
    }
}

/// Report a problem or send an idea, from anywhere in Settings.
private struct KeaSupportSettings: View {
    var body: some View {
        SettingsSection(title: "Support", footer: "You can also shake your iPhone anywhere in Kea to report a problem.") {
            Button { FeedbackCenter.shared.open(kind: .bug, source: "settings") } label: {
                SettingsRow(title: "Report a problem", symbol: "ladybug", trailing: .chevron)
            }
            .buttonStyle(RowPressStyle())
            Button { FeedbackCenter.shared.open(kind: .idea, source: "settings") } label: {
                SettingsRow(title: "Suggest an idea", symbol: "lightbulb", trailing: .chevron)
            }
            .buttonStyle(RowPressStyle())
        }
    }
}

/// Product analytics on or off. Off stops sending and clears anything waiting on this iPhone.
private struct KeaAnalyticsToggleRow: View {
    @State private var enabled = KeaAnalyticsConsent.isEnabled
    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share usage analytics").font(.kea(.body)).foregroundStyle(Palette.ink)
                Text("Which screens you use and how long, to improve Kea. Never what you type or your amounts.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Palette.focus)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { Hairline() }
        .onChange(of: enabled) { _, value in KeaAnalyticsSetup.setEnabled(value) }
    }
}

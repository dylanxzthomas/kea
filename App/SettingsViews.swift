import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = AppAppearance.dark.rawValue
    @SceneStorage("research.navigation") private var navigationData: Data?
    @State private var confirmReset = false
    @State private var showExport = false
    @State private var exportDocument: ReadingDataDocument?
    @State private var dataControlError: String?
    @State private var dataControlStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Current source", value: store.mode?.label ?? "Not chosen")
                    Button {
                        store.exploreSamples()
                        dismiss()
                    } label: {
                        HStack {
                            Label(store.mode == .demo ? "Using fictional samples" : "Use fictional samples", systemImage: "flask")
                            Spacer(minLength: 8)
                            if store.mode == .demo {
                                Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                        }
                    }
                    .disabled(store.mode == .demo)
                    .accessibilityValue(store.mode == .demo ? "Current source" : "")
                    NavigationLink { ConnectionView(onConnected: { dismiss() }) } label: {
                        Label("Connect research", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                } header: {
                    Text("Research source")
                } footer: {
                    Text("Switching sources clears loaded items so samples and connected research never mix. Saved items are kept with their labels.")
                }

                OwnerSettingsSection()

                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }

                Section("Help") {
                    NavigationLink { SupportHelpView() } label: {
                        Label("Help & support", systemImage: "questionmark.circle")
                    }
                }

                Section("Coverage in this build") {
                    Text("Each item identifies whether it covers filing metadata or source excerpts. Open the evidence to inspect the source, dates and coverage. Source statements, interpretations and calculated comparisons are labeled separately.")
                    Text("Connected briefs can include selected year-over-year comparisons. Full company financial tables and overviews remain fictional examples.")
                }
                .font(.subheadline).foregroundStyle(.secondary)

                Section("Not in this build") {
                    Label("Alerts and background monitoring", systemImage: "bell.slash")
                    Label("Stock prices, ratings and estimates", systemImage: "chart.line.downtrend.xyaxis")
                    Label("Trading or brokerage connections", systemImage: "xmark.circle")
                    Label("Ask-a-question", systemImage: "text.bubble")
                }
                .font(.subheadline).foregroundStyle(.secondary)

                Section("Privacy") {
                    Text("Reading preferences and saved snapshots are stored locally. Connected requests send selected company symbols to the research service. Sample mode works without a server.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("No app account is created. Device backups and copies you previously exported are outside these local controls.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }

                Section {
                    NavigationLink { LocalReadingDataView() } label: {
                        Label("Review local reading data", systemImage: "doc.text.magnifyingglass")
                    }
                    Button(action: prepareReadingDataExport) {
                        Label("Export reading data", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("Reset local reading data", systemImage: "trash")
                    }
                    if let dataControlError {
                        Text(dataControlError).font(.footnote).foregroundStyle(Palette.caution)
                    }
                    if let dataControlStatus {
                        Text(dataControlStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Your reading data")
                } footer: {
                    Text("Export includes follows, saved research, reading history and source settings. Reset removes those local records, the downloaded feed cache and app-owned recovery copies. It does not delete server research, earlier exports or device backups. Theme is kept.")
                }

                #if DEBUG
                Section {
                    NavigationLink { StatePreviewGallery() } label: {
                        Label("Contract state previews", systemImage: "testtube.2")
                    }
                    NavigationLink { FinancialNumberMotionPreview() } label: {
                        Label("Number motion preview", systemImage: "textformat.123")
                    }
                    NavigationLink { OwnerWorkspacePreviewGallery() } label: {
                        Label("Private desk states (synthetic)", systemImage: "lock.doc")
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Synthetic fixtures and fictional local numbers, labeled and read-only. Nothing here touches saved data, follows or the server. Debug builds only.")
                }
                #endif

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    Text("Research is a working name. Nothing here is investment advice.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            // An alert, not a popover dialog: on current iOS the dialog anchors to the row and
            // shows no visible Cancel. Destructive confirmation keeps an explicit way out.
            .alert("Reset reading data on this device?", isPresented: $confirmReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive, action: resetReadingData)
            } message: {
                Text("This removes followed companies, saved snapshots, reading history, source settings, downloaded feed cache and preserved unreadable reading copies from this app. Earlier exports, server research and device backups are not removed. Theme is kept.")
            }
            .fileExporter(isPresented: $showExport, document: exportDocument, contentType: .json, defaultFilename: "Research-reading-data") { result in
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
            router.showSettings = false
            dismiss()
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
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Reading history (\(store.reads.count))") {
                if store.reads.isEmpty { Text("No reading history.").foregroundStyle(.secondary) }
                ForEach(store.reads.keys.sorted(), id: \.self) { id in
                    if let record = store.reads[id] {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(store.currentBrief(id)?.title ?? store.savedSnapshot(id)?.brief.title ?? "Research record")
                            Text(id).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                            Text("Last opened: \(record.lastOpenedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("Evidence passages opened: \(record.viewedEvidence.count)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Source settings") {
                LabeledContent("Mode", value: store.mode?.label ?? "Not chosen")
                Text(store.server).textSelection(.enabled)
                Text("The export includes this server address. A connected server may separately retain requests; local reset does not delete its records.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Text("Export covers the current readable state shown here. Downloaded feed cache, preserved unreadable recovery files, theme and scene-navigation settings are not exported. Reset also removes the app-owned cache and recovery files. Backups and prior exports are not controlled by this app.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Local reading data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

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
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Server address") {
                TextField("https://your-research-server.com", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.mono(.body, weight: .regular))
                Text("HTTPS is required except on localhost or 127.0.0.1.").font(.caption).foregroundStyle(.secondary)
            }
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Palette.caution) }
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

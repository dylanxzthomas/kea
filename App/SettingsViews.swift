import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = AppAppearance.system.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Current source", value: store.mode?.label ?? "Not chosen")
                    Button {
                        store.exploreSamples()
                        dismiss()
                    } label: {
                        Label("Use fictional samples", systemImage: "flask")
                    }
                    .disabled(store.mode == .demo)
                    NavigationLink { ConnectionView(onConnected: { dismiss() }) } label: {
                        Label("Connected server (development)", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                } header: {
                    Text("Research source")
                } footer: {
                    Text("Switching sources clears loaded items so samples and connected research never mix. Saved items are kept with their labels.")
                }

                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }

                Section("Coverage in this build") {
                    Text("Connected coverage is SEC filing metadata: the app knows a filing exists, not what it says. Items say so when that's the case. Facts and interpretations are labeled separately, and each claim links to its source.")
                    Text("Company overviews and financial evidence appear only as clearly fictional examples until their sourced service exists.")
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
                    Text("Following, saved snapshots and reading positions stay on this device. A connected server receives the symbols you follow. Sample mode works without a server.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }

                #if DEBUG
                Section {
                    NavigationLink { StatePreviewGallery() } label: {
                        Label("Contract state previews", systemImage: "testtube.2")
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Synthetic wire fixtures from contracts/fixtures, labeled and read-only. Debug builds only.")
                }
                #endif

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    Text("Research is a working name. Nothing here is investment advice.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .canvasBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
    }
}

struct ConnectionView: View {
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var error: String?
    var onConnected: (() -> Void)?

    var body: some View {
        Form {
            Section {
                Text("Connect a research server").font(.serif(.title2))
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
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Connection")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if address.isEmpty { address = store.server } }
    }
}

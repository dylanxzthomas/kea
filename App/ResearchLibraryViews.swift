import SwiftUI

struct ResearchWatchlistView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var search = ""
    private var filtered: [ResearchCompany] {
        store.companies.filter { search.isEmpty || $0.symbol.localizedCaseInsensitiveContains(search) || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Follow the business.").font(.system(size: 30, weight: .regular, design: .serif))
                        Text("Select companies for your research feed. This build tracks source updates, not share prices.").font(.subheadline).foregroundStyle(ResearchStyle.muted).lineSpacing(3)
                    }.padding(.vertical, 12)
                }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                Section("Available companies") {
                    ForEach(filtered) { company in
                        HStack(spacing: 14) {
                            NavigationLink { ResearchCompanyView(company: company) } label: {
                                VStack(alignment: .leading, spacing: 5) { Text(company.symbol).font(.system(.headline, design: .monospaced)); Text(company.name).font(.subheadline).foregroundStyle(ResearchStyle.muted) }
                            }
                            Button { store.toggleCompany(company) } label: {
                                Image(systemName: store.symbols.contains(company.symbol) ? "checkmark.circle.fill" : "plus.circle").font(.title2).foregroundStyle(ResearchStyle.green)
                            }.buttonStyle(.borderless).accessibilityLabel(store.symbols.contains(company.symbol) ? "Unfollow \(company.name)" : "Follow \(company.name)")
                        }.padding(.vertical, 7)
                    }
                }
            }.scrollContentBackground(.hidden).background(ResearchStyle.paper).navigationTitle("Watchlist").searchable(text: $search, prompt: "Find a company")
        }
    }
}

struct ResearchCompanyView: View {
    @EnvironmentObject private var store: ResearchStore
    let company: ResearchCompany
    private var briefs: [ResearchBrief] { store.items.filter { $0.symbol == company.symbol } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(company.symbol).font(.system(.subheadline, design: .monospaced).weight(.bold)).foregroundStyle(ResearchStyle.green)
                Text(company.name).font(.system(size: 40, weight: .regular, design: .serif))
                Button { store.toggleCompany(company) } label: { Label(store.symbols.contains(company.symbol) ? "Following" : "Follow company", systemImage: store.symbols.contains(company.symbol) ? "checkmark" : "plus") }.buttonStyle(.borderedProminent)
                Text("Company research").font(.system(size: 25, weight: .regular, design: .serif))
                if let mode = store.mode { ModeBadge(mode: mode) }
                if briefs.isEmpty {
                    NoticeView(text: "No briefs loaded for this company. Follow it and refresh the reading feed. Research coverage depends on the connected sources.", symbol: "doc.text")
                }
                ForEach(briefs) { brief in NavigationLink { ResearchDetailView(brief: brief) } label: { ResearchBriefCard(brief: brief) }.buttonStyle(.plain) }
            }.padding(22)
        }.background(ResearchStyle.paper).navigationTitle(company.symbol).navigationBarTitleDisplayMode(.inline)
    }
}

struct ResearchSavedView: View {
    @EnvironmentObject private var store: ResearchStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("For a second read.").font(.system(size: 33, weight: .regular, design: .serif))
                    Text("Saved on this device, with the sources and dates you read.").font(.subheadline).foregroundStyle(ResearchStyle.muted)
                    if let warning = store.persistenceWarning { NoticeView(text: warning) }
                    if store.saved.isEmpty { ContentUnavailableView("Keep the useful pieces", systemImage: "bookmark", description: Text("Open a brief and tap the bookmark to save it here. Samples remain labeled when saved.")) }
                    ForEach(store.saved) { brief in NavigationLink { ResearchDetailView(brief: brief) } label: { ResearchBriefCard(brief: brief) }.buttonStyle(.plain) }
                }.padding(22)
            }.background(ResearchStyle.paper).navigationTitle("Saved")
        }
    }
}

struct ResearchSettingsView: View {
    @EnvironmentObject private var store: ResearchStore
    var body: some View {
        NavigationStack {
            List {
                Section("Reading experience") {
                    HStack { Text("Current feed"); Spacer(); Text(store.mode?.label ?? "Not connected").foregroundStyle(.secondary) }
                    NavigationLink("Research connection") { ResearchConnectionView() }
                    Button("Explore fictional samples") { store.exploreSamples() }
                }
                Section("This build") {
                    Text("An early investing research reader. Sources and publication dates stay attached to each brief. Facts and interpretations are labeled separately.").font(.subheadline).foregroundStyle(.secondary)
                    Text("Coverage is incomplete. A filing's presence does not mean its full contents were analyzed. This app does not show stock prices, execute trades or provide buy/sell ratings.").font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Privacy") {
                    Text("Watchlists and saved briefs are stored locally. Connected mode sends selected company symbols to your configured research server. Sample mode works without a server.").font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Later") {
                    Text("Prediction-market alerts are a possible future feature. They are not connected or available in this build.").font(.subheadline).foregroundStyle(.secondary)
                }
            }.scrollContentBackground(.hidden).background(ResearchStyle.paper).navigationTitle("Settings")
        }
    }
}

struct ResearchConnectionView: View {
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text("Connect your research source").font(.system(size: 28, weight: .regular, design: .serif))
                Text("This prototype reads from a research server. Use a hosted HTTPS address on your iPhone. The local address works with the simulator on the same Mac.").font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Server address") {
                TextField("https://your-research-server.com", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("HTTPS is required outside localhost or 127.0.0.1.").font(.caption).foregroundStyle(.secondary)
            }
            if let error { Section { Text(error).font(.subheadline).foregroundStyle(.red) } }
            Section {
                Button("Load connected feed") {
                    do { try store.configure(address: address, mode: .live); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.fontWeight(.semibold)
                Button("Use fictional samples instead") { store.exploreSamples(); dismiss() }
            } footer: {
                Text("A source error will remain visible. Samples are never substituted for a failed connected feed. No continuous monitoring or alerts are running.")
            }
        }.navigationTitle("Connection").navigationBarTitleDisplayMode(.inline).onAppear { address = store.server }
    }
}

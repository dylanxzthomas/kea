import SwiftUI

/// First launch: welcome → choose companies → choose a research source.
struct OnboardingView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var step = 0
    @State private var showConnection = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack {
                        Wordmark()
                        Spacer()
                        Text("\(step + 1) / 3").font(.mono(.caption)).foregroundStyle(Palette.muted)
                            .accessibilityLabel("Step \(step + 1) of 3")
                    }
                    switch step {
                    case 0: welcome
                    case 1: chooseCompanies
                    default: chooseSource
                    }
                }
                .padding(22)
                .readableWidth(600)
            }
            .canvasBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showConnection) {
                NavigationStack { ConnectionView() }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Understand the companies you follow.")
                .font(.serif(.largeTitle)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Read what changed, see the evidence behind it, and keep facts apart from interpretation.")
                .font(.body).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 16) {
                principle("building.columns", "Follow companies, not prices", "No holdings, brokerage or quotes needed.")
                principle("text.quote", "Every claim shows its source", "Tap a citation to inspect the evidence, then return to your place.")
                principle("arrow.left.and.right", "Readings, side by side", "Constructive and cautious interpretations are labeled — never presented as facts or forecasts.")
            }
            .surface(padding: 20)
            Button { step = 1 } label: { Label("Choose companies", systemImage: "arrow.right") }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var chooseCompanies: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose companies").font(.serif(.largeTitle)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text("A small, curated set is supported in this build. Change it anytime in Companies.")
                .font(.subheadline).foregroundStyle(Palette.muted)
            ForEach(store.companies) { company in
                HStack(spacing: 14) {
                    Text(company.symbol).font(.mono(.subheadline, weight: .bold)).foregroundStyle(Palette.ink)
                        .frame(width: 58, height: 48)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                    Text(company.name).font(.headline).foregroundStyle(Palette.ink)
                    Spacer()
                    FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name, compact: true) { store.toggleCompany(company) }
                }
                .surface(padding: 12)
            }
            Button { step = 2 } label: { Label(store.symbols.isEmpty ? "Skip for now" : "Continue with \(store.symbols.count)", systemImage: "arrow.right") }
                .buttonStyle(PrimaryButtonStyle())
            Button("Back") { step = 0 }.frame(maxWidth: .infinity).frame(minHeight: 44)
        }
    }

    private var chooseSource: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Pick a research source").font(.serif(.largeTitle)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
                Badge(text: "Recommended to explore", symbol: "flask", tint: Palette.sample, fill: Palette.sampleWash)
                Text("Fictional samples").font(.serif(.title3)).foregroundStyle(Palette.ink)
                Text("Invented scenarios that show the full reading flow — briefs, evidence, company pages. Labeled everywhere, including when saved. No real company information.")
                    .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Button { store.exploreSamples() } label: { Label("Explore fictional samples", systemImage: "arrow.right") }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .surface(padding: 20)
            VStack(alignment: .leading, spacing: 12) {
                Text("Connected server").font(.serif(.title3)).foregroundStyle(Palette.ink)
                Text("Development only. Live coverage is SEC filing metadata — the app knows a filing exists, not what it says.")
                    .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Button("Connect a server") { showConnection = true }.buttonStyle(SecondaryButtonStyle())
            }
            .surface(padding: 20)
            Text("No prices, ratings, trading or alerts in this build.").font(.caption).foregroundStyle(Palette.muted)
            Button("Back") { step = 1 }.frame(maxWidth: .infinity).frame(minHeight: 44)
        }
    }

    private func principle(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Palette.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                Text(detail).font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

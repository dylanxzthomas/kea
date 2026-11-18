import SwiftUI

enum ResearchStyle {
    static let green = Color(red: 0.10, green: 0.29, blue: 0.23)
    static let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
    static let ink = Color(red: 0.12, green: 0.16, blue: 0.14)
    static let muted = Color(red: 0.41, green: 0.44, blue: 0.41)
    static let gold = Color(red: 0.83, green: 0.68, blue: 0.32)
}

struct ResearchRootView: View {
    var body: some View {
        TabView {
            ResearchFeedView().tabItem { Label("Read", systemImage: "text.alignleft") }
            ResearchWatchlistView().tabItem { Label("Watchlist", systemImage: "list.star") }
            ResearchSavedView().tabItem { Label("Saved", systemImage: "bookmark") }
            ResearchSettingsView().tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
        }
    }
}

struct ResearchFeedView: View {
    @EnvironmentObject private var store: ResearchStore
    @State private var kind = "All"
    @State private var showConnection = false
    private let filters = ["All", "Filing", "Earnings", "Company update"]

    private var filtered: [ResearchBrief] { store.items.filter { kind == "All" || $0.kindLabel == kind } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    masthead
                    if store.mode == nil {
                        welcome
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("The reading list.").font(.system(size: 34, weight: .regular, design: .serif))
                            Text("Company updates, with room for both sides.").font(.subheadline).foregroundStyle(ResearchStyle.muted)
                        }
                        if let mode = store.mode { ModeBadge(mode: mode) }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(filters, id: \.self) { filter in
                                    Button { kind = filter } label: {
                                        Text(filter).font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 9)
                                            .background(kind == filter ? ResearchStyle.green : .white, in: Capsule())
                                            .foregroundStyle(kind == filter ? .white : ResearchStyle.ink)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        if let warning = store.persistenceWarning { NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark") }
                        ForEach(store.warnings, id: \.self) { NoticeView(text: $0) }
                        if store.isLoading { HStack { ProgressView(); Text("Gathering your reading…").foregroundStyle(ResearchStyle.muted) }.padding(.vertical, 20) }
                        if let error = store.errorMessage {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("The feed couldn't connect.").font(.headline)
                                Text(error).font(.subheadline).foregroundStyle(ResearchStyle.muted)
                                HStack {
                                    Button("Try again") { store.refresh() }.buttonStyle(.borderedProminent)
                                    Button("Connection") { showConnection = true }.buttonStyle(.bordered)
                                }
                            }.cardSurface()
                        }
                        if !store.isLoading && store.errorMessage == nil && filtered.isEmpty {
                            ContentUnavailableView(store.symbols.isEmpty ? "Choose your companies" : "Nothing in this section yet", systemImage: "doc.text.magnifyingglass", description: Text(store.symbols.isEmpty ? "Add companies in Watchlist to personalize your reading." : "Newly available source updates will appear here when you refresh. This prototype does not monitor continuously."))
                        }
                        ForEach(filtered) { brief in
                            NavigationLink { ResearchDetailView(brief: brief) } label: { ResearchBriefCard(brief: brief) }.buttonStyle(.plain)
                        }
                        if let date = store.generatedAt {
                            Text("Feed assembled \(ResearchDate.display(date)). Pull to request an update.").font(.caption).foregroundStyle(ResearchStyle.muted)
                        }
                    }
                }.padding(22)
            }
            .background(ResearchStyle.paper)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { store.refresh() }
            .sheet(isPresented: $showConnection) { NavigationStack { ResearchConnectionView() } }
        }
    }

    private var masthead: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                Circle().fill(ResearchStyle.gold).frame(width: 9, height: 9)
                Text("research").font(.system(size: 25, weight: .semibold, design: .serif)).tracking(-0.7)
            }
            Spacer()
            Text("EARLY BUILD").font(.system(size: 9, weight: .bold)).tracking(1.6).foregroundStyle(ResearchStyle.muted)
        }.foregroundStyle(ResearchStyle.ink).padding(.bottom, 12)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 26) {
            Image(systemName: "text.book.closed").font(.system(size: 40, weight: .light)).foregroundStyle(ResearchStyle.green).padding(.top, 16)
            Text("A clearer view of\nthe companies\nyou follow.").font(.system(size: 42, weight: .regular, design: .serif)).tracking(-1.3).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("Read source-backed updates. Keep the facts separate from the interpretation. Save what deserves another look.").font(.body).foregroundStyle(ResearchStyle.muted).lineSpacing(5)
            VStack(spacing: 12) {
                Button { store.exploreSamples() } label: {
                    HStack { Text("Explore sample research"); Spacer(); Image(systemName: "arrow.right") }.font(.subheadline.weight(.semibold)).padding(17).background(ResearchStyle.green, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
                }.buttonStyle(.plain)
                Button("Connect a research feed") { showConnection = true }.font(.subheadline.weight(.medium)).padding(12)
            }
            Text("Samples are fictional and clearly labeled. A connected feed requires your research server. No stock prices or trading in this build.").font(.caption).foregroundStyle(ResearchStyle.muted).lineSpacing(3)
        }.foregroundStyle(ResearchStyle.ink)
    }
}

struct ResearchBriefCard: View {
    @EnvironmentObject private var store: ResearchStore
    let brief: ResearchBrief

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(brief.symbol).font(.system(.caption, design: .monospaced).weight(.bold)).padding(.horizontal, 10).padding(.vertical, 6).background(ResearchStyle.paper, in: RoundedRectangle(cornerRadius: 6))
                Text(brief.companyName).font(.caption).foregroundStyle(ResearchStyle.muted)
                Spacer(minLength: 4)
                if store.isSaved(brief) { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(ResearchStyle.green) }
            }
            Text(brief.title).font(.system(size: 25, weight: .regular, design: .serif)).tracking(-0.4).fixedSize(horizontal: false, vertical: true)
            Text(brief.summary).font(.subheadline).foregroundStyle(ResearchStyle.muted).lineSpacing(4).lineLimit(4)
            HStack(spacing: 6) {
                Text(brief.isDemo ? "FICTIONAL SAMPLE" : brief.kindLabel.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1)
                Spacer()
                Text(ResearchDate.display(brief.publishedAt)).font(.caption)
                Image(systemName: "arrow.up.right").font(.caption.weight(.medium))
            }.foregroundStyle(ResearchStyle.green)
            if !brief.isDemo { Text(brief.coverageLabel).font(.caption2).foregroundStyle(ResearchStyle.muted) }
        }.foregroundStyle(ResearchStyle.ink).cardSurface()
    }
}

struct ResearchDetailView: View {
    @EnvironmentObject private var store: ResearchStore
    let brief: ResearchBrief

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack { Text(brief.symbol).font(.system(.subheadline, design: .monospaced).weight(.bold)); Text(brief.companyName).foregroundStyle(ResearchStyle.muted); Spacer() }
                Text(brief.title).font(.system(size: 36, weight: .regular, design: .serif)).tracking(-0.9).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Published \(ResearchDate.display(brief.publishedAt))")
                    Text("Retrieved \(ResearchDate.display(brief.retrievedAt))")
                }.font(.caption).foregroundStyle(ResearchStyle.muted)
                NoticeView(text: brief.coverageExplanation, symbol: brief.isDemo ? "flask" : "info.circle")
                Text(brief.summary).font(.body).lineSpacing(6)
                if !brief.facts.isEmpty { claimSection("What the source says", subtitle: brief.isDemo ? "FICTIONAL INPUTS" : "FACTS", claims: brief.facts) }
                if !brief.bullCase.isEmpty { claimSection("The constructive view", subtitle: "INTERPRETATION · NOT A FORECAST", claims: brief.bullCase) }
                if !brief.bearCase.isEmpty { claimSection("The risks to consider", subtitle: "INTERPRETATION · NOT A FORECAST", claims: brief.bearCase) }
                if !brief.watchNext.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        sectionTitle("Worth watching next")
                        ForEach(Array(brief.watchNext.enumerated()), id: \.offset) { index, text in
                            HStack(alignment: .top, spacing: 12) { Text(String(format: "%02d", index + 1)).font(.system(.caption, design: .monospaced)).foregroundStyle(ResearchStyle.green); Text(text).font(.subheadline).lineSpacing(4) }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 16) {
                    sectionTitle("Go to the source")
                    ForEach(brief.sources) { source in
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(source.id)  /  \(source.title)").font(.subheadline.weight(.semibold))
                            Text(source.excerpt).font(.subheadline).foregroundStyle(ResearchStyle.muted).lineSpacing(4).textSelection(.enabled)
                            Text("Published \(ResearchDate.display(source.publishedAt)) · Retrieved \(ResearchDate.display(source.retrievedAt))").font(.caption2).foregroundStyle(ResearchStyle.muted)
                            if brief.isDemo {
                                Text("Fictional source text for demonstration. No actual company document is represented.").font(.caption).foregroundStyle(ResearchStyle.muted)
                            } else if let url = URL(string: source.url), url.scheme == "https" {
                                Link(destination: url) { Label("Read original source", systemImage: "arrow.up.right") }.font(.subheadline.weight(.medium))
                                Text(source.url).font(.caption2).foregroundStyle(ResearchStyle.muted).textSelection(.enabled)
                            }
                        }.cardSurface()
                    }
                }
                Text("Research helps frame questions; it does not determine what you should buy or sell. Check the complete original source before making decisions.").font(.caption).foregroundStyle(ResearchStyle.muted).lineSpacing(3)
            }.padding(22)
        }.background(ResearchStyle.paper)
            .navigationTitle(brief.isDemo ? "Sample brief" : brief.kindLabel).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { store.toggleSaved(brief) } label: { Image(systemName: store.isSaved(brief) ? "bookmark.fill" : "bookmark") }.accessibilityLabel(store.isSaved(brief) ? "Remove saved brief" : "Save brief") } }
    }

    private func sectionTitle(_ text: String) -> some View { Text(text).font(.system(size: 26, weight: .regular, design: .serif)).tracking(-0.4) }

    private func claimSection(_ title: String, subtitle: String, claims: [ResearchClaim]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(subtitle).font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(ResearchStyle.green)
            sectionTitle(title)
            ForEach(Array(claims.enumerated()), id: \.offset) { _, claim in
                VStack(alignment: .leading, spacing: 8) {
                    Text(claim.text).font(.body).lineSpacing(5)
                    Text("Source: \(claim.evidenceIds.joined(separator: ", "))").font(.caption).foregroundStyle(ResearchStyle.muted)
                }
            }
        }.padding(.vertical, 4)
    }
}

struct ModeBadge: View {
    let mode: FeedMode
    var body: some View {
        Label(mode == .demo ? "Fictional samples · no live data" : "Connected research · on-demand updates", systemImage: mode == .demo ? "flask" : "point.3.connected.trianglepath.dotted")
            .font(.caption.weight(.medium)).foregroundStyle(ResearchStyle.green)
    }
}

struct NoticeView: View {
    let text: String
    var symbol = "info.circle"
    var body: some View {
        HStack(alignment: .top, spacing: 10) { Image(systemName: symbol).padding(.top, 2); Text(text).lineSpacing(3) }
            .font(.caption).foregroundStyle(ResearchStyle.muted).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(ResearchStyle.green.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(ResearchStyle.ink.opacity(0.05), lineWidth: 1))
    }
}

extension View { func cardSurface() -> some View { modifier(CardSurface()) } }

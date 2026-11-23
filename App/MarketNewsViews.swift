import Foundation

enum MarketNewsTopic: String, CaseIterable, Codable, Identifiable {
    case earnings = "Earnings"
    case operations = "Operations"
    case outlook = "Outlook"
    var id: Self { self }
}

struct MarketStory: Identifiable, Equatable {
    let id: String
    let symbol: String
    let topic: MarketNewsTopic
    let headline: String
    let body: String
    let date: Date
    let publisher: String
    var original: URL? = nil
}

struct MarketNewsRule: Codable, Equatable, Identifiable {
    /// nil symbol follows the reader's current watchlist.
    let symbol: String?
    let topic: MarketNewsTopic?
    var id: String { "\(symbol ?? "*")|\(topic?.rawValue ?? "*")" }

    func matches(_ story: MarketStory, watched: Set<String>) -> Bool {
        (symbol.map { story.symbol == $0 } ?? watched.contains(story.symbol))
        && (topic == nil || story.topic == topic)
    }
}

protocol MarketNewsProvider {
    var isSample: Bool { get }
    var name: String { get }
    func stories() async throws -> [MarketStory]
}

struct SampleMarketNews: MarketNewsProvider {
    let isSample = true
    let name = "Kea sample newsroom"

    func stories() async throws -> [MarketStory] {
        let calendar = Calendar(identifier: .gregorian)
        let base = Date(timeIntervalSince1970: 1_798_500_000)
        let articles: [(String, MarketNewsTopic, String, String)] = [
            ("NVDA", .earnings, "What to look for in a data-center earnings release",
             "In this fictional release, a chipmaker reports higher data-center sales and a lower gross margin. The two measures tell different parts of the story. A reader can compare sales with the same quarter a year earlier, then check whether the margin reflects a change in product mix or a temporary launch cost."),
            ("TSM", .operations, "Reading monthly chip sales alongside quarterly results",
             "A fictional monthly update shows a jump in shipments after a customer delayed orders in the previous month. Comparing both months with the same months last year helps distinguish a timing shift from sustained demand. Monthly sales alone reveal little about profitability."),
            ("AAPL", .outlook, "What a change in product mix could mean for guidance",
             "In this example, the mix shifts toward premium devices while total unit shipments hold steady. The next question is whether the higher average price offsets production costs. Turn to the outlook and gross-margin discussion before drawing a conclusion."),
            ("GOOG", .earnings, "Cloud growth and the cost of adding capacity",
             "In this scenario cloud sales grow and capital spending rises. The income statement shows current profitability while the cash-flow statement shows the cash needed to expand capacity. Comparing both makes the tradeoff visible."),
            ("ANT", .operations, "A capacity agreement raises two research questions",
             "An invented infrastructure agreement lets a model developer reserve additional compute. The payment schedule and minimum commitments determine how quickly the agreement affects cash. An announcement of capacity alone would not establish future revenue."),
            ("MSFT", .outlook, "Separating bookings from recognized revenue",
             "In this example customers sign multiyear contracts during the quarter. The full contract value may enter bookings while revenue is recognized over time. An investor can look for contract duration and cancellation terms before comparing the two."),
        ]
        return articles.enumerated().map { index, article in
            MarketStory(id: "sample-news-\(article.0)", symbol: article.0, topic: article.1, headline: article.2,
                        body: article.3, date: calendar.date(byAdding: .day, value: -index, to: base) ?? base, publisher: name)
        }
    }
}

#if canImport(UIKit)
import SwiftUI

struct MarketNewsEntry: View {
    var provider: any MarketNewsProvider = SampleMarketNews()
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("News & alerts").font(.headline).foregroundStyle(Palette.ink)
                    Text(provider.isSample ? "Explore sample articles and watchlist alerts" : "Read articles and watchlist alerts").font(.footnote).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .sheet(isPresented: $showing) { MarketNewsDesk(provider: provider) }
    }
}

private struct MarketNewsDesk: View {
    let provider: any MarketNewsProvider
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var articles: [MarketStory] = []
    @State private var loading = true
    @State private var failed = false
    @State private var latestRequest: UUID?
    @State private var alertTab = false
    @State private var filter = "All companies"
    @State private var editing = false
    @State private var ruleSymbol = ""
    @State private var ruleTopic: MarketNewsTopic?
    @AppStorage("kea.market-news.sample.rules") private var sampleRules = Data()
    @AppStorage("kea.market-news.live.rules") private var liveRules = Data()

    private var watched: Set<String> {
        owner.isConnected ? Set(owner.priorityCompanies.map(\.symbol)) : store.symbols
    }
    private var symbols: [String] { Set(articles.map(\.symbol)).union(watched).sorted() }
    private var rules: [MarketNewsRule] {
        (try? JSONDecoder().decode([MarketNewsRule].self, from: provider.isSample ? sampleRules : liveRules)) ?? []
    }
    private var visible: [MarketStory] {
        articles.filter { story in
            if alertTab { return rules.contains { $0.matches(story, watched: watched) } }
            if filter == "My watchlist" { return watched.contains(story.symbol) }
            return filter == "All companies" || story.symbol == filter
        }.sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if provider.isSample { Text("Sample news · Fictional articles").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted) }
                    Picker("News view", selection: $alertTab) {
                        Text("Articles").tag(false)
                        Text("In-app alerts").tag(true)
                    }.pickerStyle(.segmented)
                    if alertTab {
                        Button("Manage alert rules (\(rules.count))") { editing = true }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Picker("Companies", selection: $filter) {
                            Text("All companies").tag("All companies")
                            Text("My watchlist").tag("My watchlist")
                            ForEach(symbols, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.menu)
                    }
                    if loading { ProgressView("Loading articles") }
                    else if failed { Button("Couldn't load news. Try again") { Task { await reload() } } }
                    else if visible.isEmpty {
                        Text(alertTab ? (rules.isEmpty ? "Add a rule to see matching stories here." : "No stories match your rules yet.") : "No articles for this selection.")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    ForEach(visible) { story in
                        NavigationLink {
                            MarketArticleView(story: story, isSample: provider.isSample)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(story.symbol) · \(story.topic.rawValue)").font(.footnote).foregroundStyle(Palette.muted)
                                Text(story.headline).font(.headline).foregroundStyle(Palette.ink)
                                Text(story.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Palette.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(RowPressStyle())
                        Hairline()
                    }
                }.padding(20).readableWidth()
            }
            .canvasBackground()
            .navigationTitle("News & alerts")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await reload() }
            .refreshable { await reload() }
            .sheet(isPresented: $editing) { ruleEditor }
        }
    }

    private var ruleEditor: some View {
        NavigationStack {
            List {
                Section("New alert rule") {
                    Picker("Company", selection: $ruleSymbol) {
                        Text("My watchlist").tag("")
                        ForEach(symbols, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Topic", selection: $ruleTopic) {
                        Text("Any topic").tag(nil as MarketNewsTopic?)
                        ForEach(MarketNewsTopic.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    let rule = MarketNewsRule(symbol: ruleSymbol.isEmpty ? nil : ruleSymbol, topic: ruleTopic)
                    Button(rules.contains(rule) ? "Rule already added" : "Add rule") { save(rules + [rule]) }
                        .disabled(rules.contains(rule))
                }
                Section("Saved rules") {
                    ForEach(rules) { rule in
                        HStack {
                            Text("\(rule.symbol ?? "My watchlist") · \(rule.topic?.rawValue ?? "Any topic")")
                            Spacer()
                            Button("Remove") { save(rules.filter { $0 != rule }) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("In-app alert rules")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { editing = false } } }
        }
    }

    private func save(_ rules: [MarketNewsRule]) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        if provider.isSample { sampleRules = data } else { liveRules = data }
    }

    @MainActor private func reload() async {
        let request = UUID()
        latestRequest = request
        do {
            let result = try await provider.stories()
            guard latestRequest == request, !Task.isCancelled else { return }
            articles = result
            failed = false
        } catch {
            guard latestRequest == request, !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

private struct MarketArticleView: View {
    let story: MarketStory
    let isSample: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(isSample ? "Sample article · Fictional" : story.publisher).font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                Text(story.headline).font(.display(.title2)).foregroundStyle(Palette.ink)
                Text("\(story.publisher) · \(story.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote).foregroundStyle(Palette.muted)
                Text(story.body).font(.body).foregroundStyle(Palette.ink)
                if let url = story.original, url.scheme == "https" { Link("Read original article", destination: url) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }.canvasBackground().navigationTitle(story.symbol).navigationBarTitleDisplayMode(.inline)
    }
}
#endif

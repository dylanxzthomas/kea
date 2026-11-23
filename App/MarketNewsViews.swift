import Foundation

enum MarketNewsTopic: String, CaseIterable, Codable, Identifiable {
    case earnings = "Earnings"
    case operations = "Operations"
    case outlook = "Outlook"
    case filings = "Filings"
    case companyNews = "Company news"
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
    var exhibit: URL?
    var publication: String?
    var briefVersion: String?
    var timestampKind: IssuerHeadlineReceipt.Headline.TimestampKind? = nil
    var publicationLabel: String {
        if let timestampKind {
            let dateLabel = date.formatted(date: .abbreviated, time: .shortened)
            return "\(timestampKind == .updated ? "Updated" : "Published") \(dateLabel)"
        }
        if let publication, publication.count == 10 { return publication }
        return date.formatted(date: .abbreviated, time: publication == nil ? .omitted : .shortened)
    }
}

struct MarketNewsSnapshot {
    let stories: [MarketStory]
    var coverage: [IssuerHeadlineReceipt.Source] = []
    var disclosuresUnavailable = false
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
    func snapshot() async throws -> MarketNewsSnapshot
}

struct SampleMarketNews: MarketNewsProvider {
    let isSample = true
    let name = "Kea sample newsroom"

    func snapshot() async throws -> MarketNewsSnapshot {
        let calendar = Calendar(identifier: .gregorian)
        let base = Date(timeIntervalSince1970: 1_795_021_200) // November 18, 2026, 17:00 UTC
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
        let stories = articles.enumerated().map { index, article in
            MarketStory(id: "sample-news-\(article.0)", symbol: article.0, topic: article.1, headline: article.2,
                        body: article.3, date: calendar.date(byAdding: .day, value: -index, to: base) ?? base, publisher: name)
        }
        return MarketNewsSnapshot(stories: stories)
    }
}

/// Private filings are already retained by the monitor. Opening the news reader never
/// starts generation. The reader links to a ready brief through its normal validated route.
struct IssuerDisclosureNews: MarketNewsProvider {
    let isSample = false
    let name = "Issuer sources"
    let load: @MainActor () async throws -> MarketNewsSnapshot

    func snapshot() async throws -> MarketNewsSnapshot { try await load() }

    static func headlines(from receipt: IssuerHeadlineReceipt?) -> [MarketStory] {
        receipt?.items.compactMap { headline in
            guard let date = OwnerFilingCheckValidator.timestamp(headline.timestamp) else { return nil }
            return MarketStory(id: "news:\(headline.url.absoluteString)", symbol: headline.symbol, topic: .companyNews,
                               headline: headline.title, body: "", date: date, publisher: headline.publisher,
                               original: headline.url, timestampKind: headline.timestampKind)
        } ?? []
    }

    static func stories(from watch: OwnerFilingWatch, companies: [ResearchCompany], now: Date) throws -> [MarketStory] {
        try watch.validate(companies: companies, now: now)
        var items = watch.items
        if let monthly = watch.retainedMonthlyItem(now: now), !items.contains(where: { $0.eventId == monthly.eventId }) {
            items.append(monthly)
        }
        return items.compactMap { item in
            guard let issuer = companies.first(where: { $0.symbol == item.symbol }),
                  let url = URL(string: item.sourceUrl),
                  let date = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true) else { return nil }
            let topic: MarketNewsTopic
            let title: String
            let body: String
            var exhibit: URL?
            if let month = item.verifiedMonthlyRevenue(now: now) {
                topic = .earnings
                title = "Monthly revenue report"
                body = "For the month ended \(month.currentEnd), reported sales were TWD \(month.currentTWD.formatted(.number))."
            } else if let quarter = item.verifiedRevenue(now: now) {
                topic = .earnings
                title = "Quarterly earnings release"
                exhibit = quarter.exhibit
                let currency = quarter.currency.map { "\($0) " } ?? ""
                let change = (quarter.changePercent / 100).formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
                body = "For the quarter ended \(quarter.current.periodEnd), reported revenue was \(currency)\(quarter.current.amountMillions.formatted(.number)) million, \(change) year over year."
            } else {
                switch (item.form, item.noticeKind) {
                case (_, .earningsRelease): (topic, title) = (.earnings, "Earnings release")
                case (_, .acquisitionOrDisposition): (topic, title) = (.operations, "Acquisition or disposition report")
                case (_, .directorOrOfficerNotice): (topic, title) = (.operations, "Director or officer notice")
                case ("10-Q", _): (topic, title) = (.earnings, "Quarterly report")
                case ("10-K", _), ("20-F", _): (topic, title) = (.earnings, "Annual report")
                default: (topic, title) = (.filings, "Form \(item.form)")
                }
                body = "\(issuer.name) filed Form \(item.form) with the SEC."
            }
            return MarketStory(id: item.eventId, symbol: item.symbol, topic: topic, headline: "\(item.symbol) · \(title)",
                               body: body, date: date, publisher: issuer.name, original: url,
                               exhibit: exhibit, publication: item.publishedAt, briefVersion: item.status == .ready ? item.versionId : nil)
        }
    }
}

#if canImport(UIKit)
import SwiftUI

struct MarketNewsEntry: View {
    var provider: (any MarketNewsProvider)?
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    private var source: any MarketNewsProvider {
        if let provider { return provider }
        guard owner.isConnected, store.mode != .demo else { return SampleMarketNews() }
        let session = owner.sessionID
        return IssuerDisclosureNews {
            guard session == owner.sessionID, owner.isConnected else { throw CancellationError() }
            async let watch = try? owner.readFilingWatch()
            async let headlines = try? owner.readIssuerHeadlines()
            let (monitor, newsroom) = await (watch, headlines)
            guard session == owner.sessionID, owner.isConnected else { throw CancellationError() }
            let disclosures = monitor.flatMap { try? IssuerDisclosureNews.stories(from: $0, companies: owner.companies, now: Date()) }
            guard disclosures != nil || newsroom != nil else { throw OwnerFilingCheckError.unavailable }
            return MarketNewsSnapshot(stories: (disclosures ?? []) + IssuerDisclosureNews.headlines(from: newsroom),
                                      coverage: newsroom?.sources ?? [], disclosuresUnavailable: disclosures == nil)
        }
    }
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("News & alerts").font(.headline).foregroundStyle(Palette.ink)
                    Text(source.isSample ? "Explore sample articles and watchlist alerts" : "Company news, SEC filings and alert rules").font(.footnote).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .sheet(isPresented: $showing) { MarketNewsDesk(provider: source).id(owner.sessionID) }
        .onChange(of: owner.sessionID) { _, _ in showing = false }
        .onChange(of: store.mode) { _, _ in showing = false }
    }
}

private struct MarketNewsDesk: View {
    let provider: any MarketNewsProvider
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot = MarketNewsSnapshot(stories: [])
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
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()

    private var watched: Set<String> {
        if provider.isSample { return store.symbols }
        let companies = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
        return Set(companies.map(\.symbol))
    }
    private var articles: [MarketStory] { snapshot.stories }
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
                    Text(provider.isSample ? "Sample news · Fictional articles" : provider.name).font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                    Picker("News view", selection: $alertTab) {
                        Text(provider.isSample || !snapshot.coverage.isEmpty ? "Articles" : "Disclosures").tag(false)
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
                                Text(story.timestampKind == nil ? "\(story.symbol) · \(story.topic.rawValue)" : "\(story.symbol) · \(story.publisher)")
                                    .font(.footnote).foregroundStyle(Palette.muted)
                                Text(story.headline).font(.headline).foregroundStyle(Palette.ink)
                                Text(story.publicationLabel).font(.caption).foregroundStyle(Palette.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(RowPressStyle())
                        Hairline()
                    }
                    if !alertTab, snapshot.disclosuresUnavailable { coverageNotice("SEC filing updates are temporarily unavailable.") }
                    if !alertTab {
                        ForEach(snapshot.coverage.filter { $0.status != .available }, id: \.symbol) { source in
                            coverageNotice(source.status == .stale
                                           ? "Showing earlier \(source.publisher) headlines."
                                           : "\(source.publisher) headlines are temporarily unavailable.")
                        }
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

    private func coverageNotice(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.muted)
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
            let result = try await provider.snapshot()
            guard latestRequest == request, !Task.isCancelled else { return }
            snapshot = result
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
    @State private var workspace: OwnerWorkspaceStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(isSample ? "Sample article · Fictional" : (story.publication != nil ? "Issuer disclosure · SEC" : story.publisher)).font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                Text(story.headline).font(.display(.title2)).foregroundStyle(Palette.ink)
                Text("\(story.publisher) · \(story.publicationLabel)")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if !story.body.isEmpty { Text(story.body).font(.body).foregroundStyle(Palette.ink) }
                if let version = story.briefVersion {
                    Button("Read Kea brief") { workspace = OwnerWorkspaceStart(route: .draft(symbol: story.symbol, versionID: version, preferSaved: false)) }.buttonStyle(SecondaryButtonStyle())
                }
                if let exhibit = story.exhibit, exhibit != story.original {
                    Link("Read earnings exhibit", destination: exhibit)
                }
                if let url = story.original, url.scheme == "https" {
                    Link(story.publication != nil ? "Read original SEC filing" : "Read original article", destination: url)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }.canvasBackground().navigationTitle(story.symbol).navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
    }
}
#endif

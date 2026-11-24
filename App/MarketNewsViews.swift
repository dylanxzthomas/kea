import Foundation

enum MarketNewsTopic: String, CaseIterable, Codable, Identifiable {
    case earnings = "Earnings"
    case operations = "Operations"
    case outlook = "Outlook"
    case filings = "Filings"
    case companyNews = "Company news"
    var id: Self { self }
}

struct MarketStory: Identifiable, Hashable {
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
    var otherListings: Set<String> = []
    var listedSymbols: Set<String> { otherListings.union([symbol]) }
    var publicationLabel: String {
        if let timestampKind {
            let dateLabel = date.formatted(date: .abbreviated, time: .shortened)
            return "\(timestampKind == .updated ? "Updated" : "Published") \(dateLabel)"
        }
        if let publication, publication.count == 10 { return publication }
        return date.formatted(date: .abbreviated, time: publication == nil ? .omitted : .shortened)
    }
}

/// Stores identities only. SEC accession and publisher URL retain their original source
/// identity even if two publishers use the same headline or a title changes later.
struct MarketStoryReads {
    enum Scope: String, Codable { case sample, live }
    struct Identity: Hashable, Codable {
        let story: String
        let source: String
        init(_ item: MarketStory) {
            story = item.id
            source = item.original?.absoluteString ?? item.publisher
        }
    }
    private struct Storage: Codable { let scope: Scope; let recent: [Identity] }
    static let capacity = 512
    let scope: Scope
    private var recent: [Identity]
    private(set) var seen: Set<Identity>

    init(data: Data, scope: Scope) {
        self.scope = scope
        let saved = try? JSONDecoder().decode(Storage.self, from: data)
        recent = saved?.scope == scope ? Array((saved?.recent ?? []).prefix(Self.capacity)) : []
        seen = Set(recent)
    }
    func isRead(_ story: MarketStory) -> Bool { seen.contains(Identity(story)) }

    /// The first element is the most recent (or newest matching alert for a bulk action).
    mutating func mark(_ stories: [MarketStory]) {
        var unique: Set<Identity> = []
        let ordered = (stories.map(Identity.init) + recent).filter { unique.insert($0).inserted }
        recent = Array(ordered.prefix(Self.capacity))
        seen = Set(recent)
    }
    func encoded() throws -> Data { try JSONEncoder().encode(Storage(scope: scope, recent: recent)) }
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
        (symbol.map { story.listedSymbols.contains($0) } ?? !watched.isDisjoint(with: story.listedSymbols))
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

    static func newsroom(for company: ResearchCompany) -> URL? {
        switch (company.symbol, company.cik) {
        case ("ANT", "0002130357"):
            return URL(string: "https://investor.anthropic.com/news-and-events/news/default.aspx")
        case ("TSM", "0001046179"):
            return URL(string: "https://pr.tsmc.com/english/latest-news")
        default:
            return nil
        }
    }

    static func headlines(from receipt: IssuerHeadlineReceipt?, companies: [ResearchCompany] = []) -> [MarketStory] {
        receipt?.items.compactMap { headline in
            guard let date = OwnerFilingCheckValidator.timestamp(headline.timestamp) else { return nil }
            let issuer = companies.first { $0.symbol == headline.symbol }
            let aliases = companies.filter { $0.cik == issuer?.cik && $0.symbol != headline.symbol }.map(\.symbol)
            return MarketStory(id: "news:\(headline.url.absoluteString)", symbol: headline.symbol, topic: .companyNews,
                               headline: headline.title, body: "", date: date, publisher: headline.publisher,
                               original: headline.url, timestampKind: headline.timestampKind, otherListings: Set(aliases))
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

struct CompanyIssuerHeadlinesSection: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var loaded: (key: Key, stories: [MarketStory], stale: Bool)?

    private struct Key: Equatable {
        let ticker: String
        let cik: String
        let session: UUID
    }

    private var key: Key? {
        guard owner.isConnected, IssuerHeadlineReceipt.publisherSymbol(for: company, in: owner.companies) != nil else {
            return nil
        }
        return Key(ticker: company.symbol, cik: company.cik, session: owner.sessionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let loaded, loaded.key == key, !loaded.stories.isEmpty {
                SectionHeader(title: "Company news")
                ForEach(loaded.stories) { story in
                    NavigationLink {
                        MarketArticleView(story: story, isSample: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(story.headline).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text("\(story.publisher) · \(story.publicationLabel)")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("company.issuerHeadline")
                    Hairline()
                }
                if loaded.stale {
                    Text("Showing earlier headlines while the publisher feed is unavailable.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
        }
        .task(id: key) {
            guard let requested = key else { return }
            let receipt = try? await owner.readIssuerHeadlines(for: company)
            guard !Task.isCancelled, requested == key else { return }
            guard let receipt else { loaded = nil; return }
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            let stories = IssuerDisclosureNews.headlines(from: receipt, companies: owner.companies)
                .filter { $0.listedSymbols.contains(company.symbol) && $0.date >= cutoff }
                .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
            loaded = (requested, Array(stories.prefix(2)), receipt.sources.contains { $0.status == .stale })
        }
    }
}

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
            return MarketNewsSnapshot(stories: (disclosures ?? []) + IssuerDisclosureNews.headlines(from: newsroom, companies: owner.companies),
                                      coverage: newsroom?.sources ?? [], disclosuresUnavailable: disclosures == nil)
        }
    }
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("News & alerts").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text(source.isSample ? "Explore sample articles and watchlist alerts" : "Company news, SEC filings and alert rules").font(.kea(.footnote)).foregroundStyle(Palette.muted)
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
    @State private var unreadOnly = false
    @State private var openedStory: MarketStory?
    @AppStorage("kea.market-news.sample.read.v1") private var sampleRead = Data()
    @AppStorage("kea.market-news.live.read.v1") private var liveRead = Data()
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
    private var symbols: [String] { Set(articles.flatMap(\.listedSymbols)).union(watched).sorted() }
    private var rules: [MarketNewsRule] {
        (try? JSONDecoder().decode([MarketNewsRule].self, from: provider.isSample ? sampleRules : liveRules)) ?? []
    }
    private var reads: MarketStoryReads {
        MarketStoryReads(data: provider.isSample ? sampleRead : liveRead, scope: provider.isSample ? .sample : .live)
    }

    private func markRead(_ stories: [MarketStory]) {
        var state = reads
        state.mark(stories)
        guard let data = try? state.encoded() else { return }
        if provider.isSample { sampleRead = data } else { liveRead = data }
    }

    var body: some View {
        NavigationStack {
            let state = reads
            let currentRules = rules
            let watchlist = watched
            let sorted = articles.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
            let matches = sorted.filter { item in currentRules.contains { $0.matches(item, watched: watchlist) } }
            let unread = matches.filter { !state.isRead($0) }
            let visible = alertTab ? (unreadOnly ? unread : matches) : sorted.filter { story in
                filter == "All companies" || (filter == "My watchlist" ? !watchlist.isDisjoint(with: story.listedSymbols) : story.listedSymbols.contains(filter))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(provider.isSample ? "Sample news · Fictional articles" : provider.name).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                    Picker("News view", selection: $alertTab) {
                        Text(provider.isSample || !snapshot.coverage.isEmpty ? "Articles" : "Disclosures").tag(false)
                        Text("In-app alerts").tag(true)
                    }.pickerStyle(.segmented)
                    if alertTab {
                        FilingAlertSetting(sampleMode: provider.isSample, connected: owner.isConnected)
                        Picker("Alert status", selection: $unreadOnly) {
                            Text("All (\(matches.count))").tag(false)
                            Text("Unread (\(unread.count))").tag(true)
                        }.pickerStyle(.segmented)
                        if !unread.isEmpty {
                            Button("Mark all read") { markRead(matches) }.font(.kea(.footnote, weight: .semibold))
                        }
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
                        Text(alertTab ? (rules.isEmpty ? "Add a rule to see matching stories here." : (unreadOnly && !matches.isEmpty ? "You’ve read all matching alerts." : "No stories match your rules yet.")) : "No articles for this selection.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                    ForEach(visible) { story in
                        Button { openedStory = story } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(story.timestampKind == nil ? "\(story.symbol) · \(story.topic.rawValue)" : "\(story.symbol) · \(story.publisher)")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                                Text(story.headline).font(.kea(.headline)).foregroundStyle(Palette.ink)
                                if alertTab && !state.isRead(story) {
                                    Text("Unread").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                                }
                                Text(story.publicationLabel).font(.kea(.caption)).foregroundStyle(Palette.muted)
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
            .navigationDestination(item: $openedStory) { story in
                MarketArticleView(story: story, isSample: provider.isSample)
                    .onAppear { markRead([story]) }
            }
            .navigationTitle("News & alerts")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await reload() }
            .refreshable { await reload() }
            .sheet(isPresented: $editing) { ruleEditor }
        }
    }

    private func coverageNotice(_ text: String) -> some View {
        Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted)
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
                Text(isSample ? "Sample article · Fictional" : (story.publication != nil ? "Issuer disclosure · SEC" : story.publisher)).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                Text(story.headline).font(.display(.title2)).foregroundStyle(Palette.ink)
                Text("\(story.publisher) · \(story.publicationLabel)")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if !story.body.isEmpty { Text(story.body).font(.kea(.body)).foregroundStyle(Palette.ink) }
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

//
//  MarketNewsViews.swift
//  Kea
//
//  Company news and in-app news alerts. Models (`MarketStory`, `MarketNewsRule`, read-state
//  `MarketStoryReads`) and providers: `SampleMarketNews` (fictional, sample mode), `IncludedIssuerNews`
//  (hand-checked issuer releases bundled in code) and `IssuerDisclosureNews` (owner server filing watch
//  plus issuer newsroom headlines). Views: the News & alerts sheet (`MarketNewsEntry` -> `MarketNewsDesk`),
//  `RecentIssuerNews` (Updates, Portfolio) and `CompanyIssuerHeadlinesSection` (company pages).
//  Read state and alert rules live in UserDefaults (`kea.market-news.*`), split by sample/live.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import Foundation

// MARK: - Models

/// The topic a story is filed under; also the topic filter of a `MarketNewsRule`.
enum MarketNewsTopic: String, CaseIterable, Codable, Identifiable {
    case earnings = "Earnings"
    case operations = "Operations"
    case outlook = "Outlook"
    case filings = "Filings"
    case companyNews = "Company news"
    var id: Self { self }
}

/// One news item from any provider: an issuer release, an SEC filing turned into a headline, or a
/// sample article. `listedSymbols` includes other tickers of the same issuer so watchlist matching
/// works across share classes; `briefVersion` links a ready owner brief, `transactionID` a deal page.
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
    var isIncluded = false
    var callReplay: URL? = nil
    var transactionID: String? = nil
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
    /// Keeps the newest 512 read identities; older ones fall off, so very old stories can read as unread again.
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

/// What a provider returns. `coverage` lists per-publisher feed status; `disclosuresUnavailable` is
/// set when the owner filing watch could not be read; `includedOnly` when only bundled items are shown.
struct MarketNewsSnapshot {
    let stories: [MarketStory]
    var coverage: [IssuerHeadlineReceipt.Source] = []
    var disclosuresUnavailable = false
    var includedOnly = false
}

/// An in-app alert rule: stories match by symbol (or the current watchlist when nil) and optional topic.
/// Stored as JSON arrays in `kea.market-news.sample.rules` / `kea.market-news.live.rules`.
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

// MARK: - Providers

/// A source of news for the desk. `isSample` switches labels, read-state scope and rule storage.
protocol MarketNewsProvider {
    var isSample: Bool { get }
    var name: String { get }
    func snapshot() async throws -> MarketNewsSnapshot
}

/// Issuer announcements bundled in the app (checked by hand; see the `releases` comment for the date).
/// Shown when no owner server is connected and used to fill gaps for publishers the server did not check.
/// Only https links and publication times not in the future become stories.
enum IncludedIssuerNews {
    static let transactionAnnouncement = CorporateTransaction.crowdStrikeAnnouncementURL
    private static let issuerCIKs: [String: String] = [
        "AAPL": "0000320193", "ADSK": "0000769397", "ALAB": "0001736297", "AMAT": "0000006951", "ANET": "0001596532",
        "ANT": "0002130357", "ARM": "0001973239", "CLS": "0001030894", "CRDO": "0001807794",
        "CRWD": "0001535527", "GOOG": "0001652044", "GOOGL": "0001652044",
        "LRCX": "0000707549", "MRVL": "0001835632", "MU": "0000723125", "NVDA": "0001045810", "PLTR": "0001321655",
        "TSM": "0001046179", "WDAY": "0001327811", "ZS": "0001713683",
    ]

    private struct Release {
        let symbol: String
        let publication: String
        let publisher: String
        let title: String
        let summary: String
        let original: String
        var topic: MarketNewsTopic = .companyNews
        var otherListings: Set<String> = []
        var callReplay: String? = nil

        func story(now: Date) -> MarketStory? {
            guard let date = OwnerFilingCheckValidator.timestamp(publication, dateAllowed: true), date <= now,
                  let url = URL(string: original), url.scheme == "https" else { return nil }
            let replay = callReplay.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            return MarketStory(id: "news:\(url.absoluteString)", symbol: symbol, topic: topic,
                               headline: title, body: summary, date: date, publisher: publisher,
                               original: url, publication: publication, timestampKind: publication.count == 10 ? nil : .published,
                               otherListings: otherListings, isIncluded: true, callReplay: replay)
        }
    }

    /// Dated public announcements checked through November 25, 2026. Summaries describe the issuers’ own releases.
    private static let releases: [Release] = [
        .init(symbol: "WDAY", publication: "2026-11-24T21:01:00Z", publisher: "Workday Newsroom",
              title: "Workday raises its full-year subscription outlook",
              summary: "Workday reported October-quarter revenue of $2.705 billion, including $2.532 billion from subscriptions. It raised its full-year subscription revenue outlook.",
              original: "https://newsroom.workday.com/2026-11-24-Workday-Announces-Fiscal-2027-Third-Quarter-Financial-Results",
              topic: .earnings,
              callReplay: "https://investor.workday.com/news-and-events/investor-relations-events/event-details/2026/Workday-Q3-FY27-Earnings-Conference-Call-2026-4Gf9087TEJ/default.aspx"),
        .init(symbol: "ADSK", publication: "2026-11-24T21:00:00Z", publisher: "Autodesk Investor Relations",
              title: "Autodesk raises its full-year revenue outlook",
              summary: "Autodesk reported $2.16 billion of October-quarter revenue and GAAP diluted earnings of $2.68 per share. Management cited demand in construction and emerging markets.",
              original: "https://investors.autodesk.com/news-releases/news-release-details/autodesk-inc-announces-fiscal-2027-third-quarter-results",
              topic: .earnings),
        .init(symbol: "WDAY", publication: "2026-11-23T14:15:00Z", publisher: "Workday Newsroom",
              title: "Workday completes its acquisition of C1.ai",
              summary: "Workday described C1.ai as adding identity and access controls for employees and AI agents.",
              original: "https://newsroom.workday.com/2026-11-23-Workday-Completes-Acquisition-of-C1-ai"),
        .init(symbol: "CRWD", publication: "2026-11-23", publisher: "CrowdStrike Investor Relations",
              title: "CrowdStrike agrees to acquire Zscaler",
              summary: "The companies agreed to an all-stock deal valued at about $43.9 billion based on CrowdStrike’s November 20 closing price. The agreement sets an exchange ratio of 1.135 CrowdStrike shares per Zscaler share. Closing requires approvals and other conditions.",
              original: transactionAnnouncement,
              otherListings: ["ZS"]),
        .init(symbol: "CRWD", publication: "2026-11-23", publisher: "CrowdStrike Investor Relations",
              title: "CrowdStrike reports 28% revenue growth",
              summary: "CrowdStrike reported $1.58 billion of October-quarter revenue, including $1.50 billion from subscriptions. The issuer replaced its December 1 results call with the November 23 earnings and transaction call.",
              original: "https://ir.crowdstrike.com/news-releases/news-release-details/crowdstrike-reports-third-quarter-fiscal-year-2027-financial",
              topic: .earnings,
              callReplay: "https://ir.crowdstrike.com/events/event-details/crowdstrike-fiscal-third-quarter-2027-results-conference-call"),
        .init(symbol: "ARM", publication: "2026-11-23", publisher: "Arm Newsroom",
              title: "Arm CEO agrees to stay through 2033",
              summary: "Rene Haas will also become a SoftBank Group vice chairman on December 1. Arm said parts of his retention agreement require shareholder approval.",
              original: "https://newsroom.arm.com/news/arm-ceo-rene-haas-long-term-commitment-to-lead-companys-next-phase-of-growth"),
        .init(symbol: "ANT", publication: "2026-11-20", publisher: "Anthropic",
              title: "Anthropic closes its IPO",
              summary: "Anthropic said its IPO closed at $83 per Class A share, including the underwriters’ full option. The shares began Nasdaq trading under ANT on November 19.",
              original: "https://www.anthropic.com/news/ipo-close"),
        .init(symbol: "MU", publication: "2026-11-19", publisher: "Micron Investor Relations",
              title: "Micron sets December 17 for its fiscal Q1 call",
              summary: "Micron scheduled its fiscal first-quarter earnings call for December 17 at 2:30 p.m. Mountain Time and said a replay would be available through its investor site.",
              original: "https://investors.micron.com/news/press-release/2026/Micron-Technology-to-Report-Fiscal-First-Quarter-Results-on-December-17-2026/default.aspx"),
        .init(symbol: "GOOG", publication: "2026-11-18", publisher: "News from Google",
              title: "Google starts rolling out Gemini 4 Neon",
              summary: "Google said the model had begun rolling out through the Gemini API and in selected paid consumer and business products.",
              original: "https://blog.google/innovation-and-ai/models-and-research/gemini-models/introducing-gemini-4-neon/",
              otherListings: ["GOOGL"]),
        .init(symbol: "NVDA", publication: "2026-11-17", publisher: "NVIDIA Newsroom",
              title: "NVIDIA says its first Vera Rubin systems have shipped",
              summary: "NVIDIA confirmed the shipment in its fiscal third-quarter release. The same release reports Data Center revenue of $107.6 billion, up 110% from a year earlier.",
              original: "https://nvidianews.nvidia.com/news/nvidia-announces-financial-results-for-third-quarter-fiscal-2027/"),
        .init(symbol: "AAPL", publication: "2026-11-13", publisher: "Apple Newsroom",
              title: "Apple begins selling HomeView",
              summary: "Apple said the Siri-enabled home display went on sale in select countries. The company listed its U.S. starting price at $299.",
              original: "https://www.apple.com/newsroom/2026/11/apple-homeview-available-today/"),
        .init(symbol: "TSM", publication: "2026-11-10", publisher: "TSMC Newsroom",
              title: "TSMC publishes October sales",
              summary: "TSMC reported consolidated October revenue of approximately TWD 586.89 billion. The company reported 59.7% growth from October 2025.",
              original: "https://pr.tsmc.com/english/news/3349"),
        .init(symbol: "ALAB", publication: "2026-11-16", publisher: "Astera Labs Investor Relations",
              title: "Hyve will offer Astera Labs’ Orion hardware",
              summary: "Hyve plans to add Orion compute boards and fabric hardware to its Apex server platform. The companies expect the systems to become available in the first quarter of 2027.",
              original: "https://ir.asteralabs.com/news-releases/news-release-details/hyve-solutions-and-astera-labs-collaborate-bring-ai-inference",
              topic: .operations),
        .init(symbol: "ALAB", publication: "2026-11-03", publisher: "Astera Labs Investor Relations",
              title: "Scorpio switches become Astera Labs’ largest product line",
              summary: "Astera Labs reported about $584.9 million in September-quarter revenue and $0.99 in GAAP diluted earnings per share. Revenue increased 154% from a year earlier, and the company credited volume production for Scorpio’s growth.",
              original: "https://ir.asteralabs.com/news-releases/news-release-details/astera-labs-reports-third-quarter-2026-financial-results",
              topic: .earnings,
              callReplay: "https://ir.asteralabs.com/events/event-details/astera-labs-third-quarter-2026-earnings-call"),
        .init(symbol: "AMAT", publication: "2026-11-12", publisher: "Applied Materials Investor Relations",
              title: "Applied Materials reports 53% quarterly revenue growth",
              summary: "Revenue reached $10.41 billion for the quarter ended October 25. Applied Materials reported a 50.4% GAAP gross margin and $3.40 in GAAP earnings per share.",
              original: "https://ir.appliedmaterials.com/news-releases/news-release-details/applied-materials-announces-fourth-quarter-and-fiscal-year-2026",
              topic: .earnings,
              callReplay: "https://ir.appliedmaterials.com/events/event-details/q4-2026-applied-materials-earnings-conference-call"),
        .init(symbol: "CRDO", publication: "2026-11-17", publisher: "Credo Investor Relations",
              title: "Credo and Marvell settle cable patent dispute",
              summary: "Credo said the agreement concerns patents for active electrical cables. The companies also agreed to resolve pending patent challenges at the U.S. Patent and Trademark Office. They kept the terms confidential.",
              original: "https://investors.credosemi.com/news-events/news/news-details/2026/Credo-Reaches-Settlement-in-Patent-Dispute/default.aspx",
              otherListings: ["MRVL"]),
        .init(symbol: "ANET", publication: "2026-11-17", publisher: "Arista Networks Investor Relations",
              title: "Arista adds networking hardware for AI inference across sites",
              summary: "Arista introduced R4 routing and optical transport equipment designed to connect separate data centers. It said most of the new systems were available at launch, with the 7020HR4 due in early 2027.",
              original: "https://investors.arista.com/Communications/Press-Releases-and-Events/Press-Release-Detail/2026/Arista-Announces-New-Etherlink-Offerings-for-Distributed-Inferencing/default.aspx",
              topic: .operations),
        .init(symbol: "LRCX", publication: "2026-11-05", publisher: "Lam Research Investor Relations",
              title: "Lam Research authorizes up to $25 billion in buybacks",
              summary: "The authorization adds to the earlier repurchase program. Lam also declared a $0.33 quarterly dividend per common share, payable January 6 to shareholders of record December 2.",
              original: "https://investor.lamresearch.com/2026-11-05-Lam-Research-Corporation-Announces-25-Billion-Share-Repurchase-Authorization-and-Declares-Quarterly-Dividend"),
        .init(symbol: "PLTR", publication: "2026-11-05", publisher: "AmeriLife Newsroom",
              title: "AmeriLife brings Palantir to insurance distribution",
              summary: "AmeriLife said the agreement brings Foundry and AIP to its insurance and retirement distribution businesses. It described Crump Life Insurance Services as the first deployment in production.",
              original: "https://amerilife.com/newsroom/technology/amerilife-and-palantir-announce-enterprise-partnership-to-bring-ai-driven-transformation-to-insurance-and-retirement-distribution"),
        .init(symbol: "PLTR", publication: "2026-11-05", publisher: "Changshin",
              title: "Changshin plans to use Palantir in footwear production",
              summary: "Changshin said it will use Foundry and AIP to connect design and development decisions with factory operations and production feedback.",
              original: "https://www.changshininc.com/pr/news/%EC%B0%BD%EC%8B%A0-%ED%8C%94%EB%9E%80%ED%8B%B0%EC%96%B4%EC%99%80-%ED%8C%8C%ED%8A%B8%EB%84%88%EC%8B%AD-%EC%B2%B4%EA%B2%B0-ai-%EA%B8%B0%EB%B0%98-%EC%8B%A0%EB%B0%9C-%EC%A0%9C%EC%A1%B0-%ED%98%81/",
              topic: .operations),
        .init(symbol: "CLS", publication: "2026-10-30", publisher: "Celestica Investor Relations",
              title: "Celestica gets approval to buy back up to 3.13 million shares",
              summary: "The Toronto Stock Exchange accepted a program covering about 2.5% of public float. Celestica can choose how many shares to repurchase between November 3, 2026 and November 2, 2027.",
              original: "https://corporate.celestica.com/news-releases/news-release-details/celestica-announces-tsx-acceptance-normal-course-issuer-bid-4"),
    ]

    static func matchingRelease(symbol: String, url: URL, asOf date: Date) -> MarketStory? {
        releases.first { $0.symbol == symbol && $0.original == url.absoluteString }?.story(now: date)
    }

    static func stories(now: Date, transactions: [CorporateTransaction] = []) -> [MarketStory] {
        var stories = releases.compactMap { $0.story(now: now) }
        if let index = stories.firstIndex(where: { $0.original?.absoluteString == transactionAnnouncement }) {
            stories[index].transactionID = CorporateTransaction.crowdStrikeID
        }
        let additions = transactions.compactMap { item -> MarketStory? in
            guard item.id != CorporateTransaction.crowdStrikeID,
                  let date = OwnerFilingCheckValidator.timestamp(item.announcedOn, dateAllowed: true), date <= now else { return nil }
            return .init(id: item.id, symbol: item.buyer.symbol, topic: .companyNews, headline: item.title,
                         body: "", date: date, publisher: "Joint issuer announcement", original: item.buyer.exhibitUrl,
                         publication: item.announcedOn, otherListings: [item.target.symbol], isIncluded: true, transactionID: item.id)
        }
        return (stories + additions).enumerated().sorted { first, next in
            first.element.date == next.element.date ? first.offset < next.offset : first.element.date > next.element.date
        }.map(\.element)
    }

    /// Up to `limit` bundled stories from the last 30 days (UTC days) touching a watched symbol.
    static func recent(watched: Set<String>, now: Date, limit: Int = 2, transactions: [CorporateTransaction] = [],
                       excludingTransactions: Set<String> = []) -> [MarketStory] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard limit > 0, !watched.isEmpty,
              let earliest = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) else { return [] }
        return Array(stories(now: now, transactions: transactions).filter {
            $0.date >= earliest && !watched.isDisjoint(with: $0.listedSymbols)
                && ($0.transactionID.map { !excludingTransactions.contains($0) } ?? true)
        }.prefix(limit))
    }

    /// Bundled stories for one company, only when its symbol and CIK match the known issuer list.
    static func recent(for company: ResearchCompany, now: Date) -> [MarketStory] {
        guard issuerCIKs[company.symbol] == company.cik else { return [] }
        return recent(watched: [company.symbol], now: now, excludingTransactions: [CorporateTransaction.crowdStrikeID])
    }
}

/// Six fictional explainer articles dated back from November 18, 2026, for sample mode.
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

    /// Hard-coded investor-relations newsroom URLs, matched on symbol and CIK together.
    static func newsroom(for company: ResearchCompany) -> URL? {
        switch (company.symbol, company.cik) {
        case ("ANET", "0001596532"):
            return URL(string: "https://investors.arista.com/Communications/Press-Releases-and-Events/default.aspx")
        case ("ANT", "0002130357"):
            return URL(string: "https://investor.anthropic.com/news-and-events/news/default.aspx")
        case ("ARM", "0001973239"):
            return URL(string: "https://newsroom.arm.com/")
        case ("CLS", "0001030894"):
            return URL(string: "https://corporate.celestica.com/news-releases")
        case ("PLTR", "0001321655"):
            return URL(string: "https://www.palantir.com/newsroom/press-releases/")
        case ("TSM", "0001046179"):
            return URL(string: "https://pr.tsmc.com/english/latest-news")
        case ("WDAY", "0001327811"):
            return URL(string: "https://newsroom.workday.com/press-releases")
        default:
            return nil
        }
    }

    /// Turns the owner server's issuer-headline receipt into stories, using bundled release copy when the
    /// same URL is known. Included-transaction announcements are skipped (they have their own page).
    static func headlines(from receipt: IssuerHeadlineReceipt?, companies: [ResearchCompany] = []) -> [MarketStory] {
        let publishers = IssuerHeadlineReceipt.publisherDirectory(companies)
        return receipt?.items.compactMap { headline in
            guard let date = OwnerFilingCheckValidator.timestamp(headline.timestamp),
                  !CorporateTransaction.isIncludedAnnouncement(headline.url) else { return nil }
            let issuer = publishers.first { $0.symbol == headline.symbol }
            let aliases = publishers.filter { $0.cik == issuer?.cik && $0.symbol != headline.symbol }.map(\.symbol)
            let release = IncludedIssuerNews.matchingRelease(symbol: headline.symbol, url: headline.url, asOf: date)
            return MarketStory(id: "news:\(headline.url.absoluteString)", symbol: headline.symbol, topic: release?.topic ?? .companyNews,
                               headline: release?.headline ?? headline.title, body: release?.body ?? "", date: date,
                               publisher: headline.publisher, original: headline.url, timestampKind: headline.timestampKind,
                               otherListings: Set(aliases).union(release?.otherListings ?? []), callReplay: release?.callReplay)
        } ?? []
    }

    /// Turns validated filing-watch items into stories. Verified monthly or quarterly revenue gets a
    /// figure line; other filings are labeled by notice kind or form. Throws if the watch fails validation.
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
                case (_, .materialAgreement): (topic, title) = (.operations, "Material agreement")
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

// MARK: - Views

/// "Company news" on a company page: up to two stories, bundled first, then live issuer headlines from
/// the last 30 days (owner server only). Notes when the publisher feed is stale.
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
        let included = IncludedIssuerNews.recent(for: company, now: .now)
        let live = loaded.flatMap { $0.key == key ? $0 : nil }
        let originals = Set(included.compactMap(\.original))
        let distinct = (live?.stories ?? []).filter { $0.original.map { !originals.contains($0) } ?? true }
        let stories = (included + distinct).sorted { ($0.date, $0.id) > ($1.date, $1.id) }.prefix(2)
        VStack(alignment: .leading, spacing: 9) {
            if !stories.isEmpty {
                SectionHeader(title: "Company news")
                ForEach(Array(stories)) { story in
                    NavigationLink {
                        MarketArticleView(story: story, isSample: false)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(story.headline).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text("\(story.publisher) · \(ResearchDate.display(story.publicationLabel))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.kea(.caption2)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("company.issuerHeadline")
                    Hairline()
                }
                if live?.stale == true {
                    Text("Showing earlier headlines while the publisher feed is unavailable.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
        }
        .task(id: key) {
            guard let requested = key else { loaded = nil; return }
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

/// The "News & alerts" row on Today and Updates that opens `MarketNewsDesk` as a sheet. Picks the
/// provider: sample in demo mode, bundled-only when disconnected, otherwise owner filing watch plus
/// newsroom headlines with bundled items for unchecked publishers. Closes on session or mode change.
struct MarketNewsEntry: View {
    var provider: (any MarketNewsProvider)?
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedWatchlist = Data()
    private var source: any MarketNewsProvider {
        if let provider { return provider }
        if store.mode == .demo { return SampleMarketNews() }
        if !owner.isConnected { return IssuerDisclosureNews { includedSnapshot() } }
        let session = owner.sessionID
        return IssuerDisclosureNews {
            guard session == owner.sessionID, owner.isConnected else { throw CancellationError() }
            async let watch = try? owner.readFilingWatch()
            async let newsroomRead = try? owner.readIssuerHeadlines()
            let (monitor, newsroom) = await (watch, newsroomRead)
            guard session == owner.sessionID, owner.isConnected else { throw CancellationError() }
            let disclosures = monitor.flatMap { try? IssuerDisclosureNews.stories(from: $0, companies: owner.companies, now: Date()) }
            if disclosures == nil && newsroom == nil { return includedSnapshot() }
            let headlines = IssuerDisclosureNews.headlines(from: newsroom, companies: owner.companies)
            let checked = Set(newsroom?.sources.filter { $0.status == .available }.map(\.symbol) ?? [])
            let current = (disclosures ?? []) + headlines
            let reported = Set(current.map(\.id))
            let archive = IncludedIssuerNews.stories(now: .now, transactions: CorporateTransaction.included).filter {
                ($0.transactionID != nil || !checked.contains($0.symbol)) && !reported.contains($0.id)
                    && ($0.original.map { direct in !current.contains { $0.original == direct } } ?? true)
            }
            let exact = IncludedListingWatchlist.listings(from: includedWatchlist)
            let listedFilings = includedFilings(companies: [], listings: exact, now: .now).filter { !reported.contains($0.id) }
            return MarketNewsSnapshot(stories: current + archive + listedFilings,
                                      coverage: newsroom?.sources ?? [], disclosuresUnavailable: disclosures == nil)
        }
    }

    private func includedSnapshot(now: Date = .now) -> MarketNewsSnapshot {
        let exact = IncludedListingWatchlist.listings(from: includedWatchlist)
        let filings = includedFilings(companies: store.companies, listings: exact, now: now)
        let stories = IncludedIssuerNews.stories(now: now, transactions: CorporateTransaction.included)
        return MarketNewsSnapshot(stories: stories + filings, includedOnly: true)
    }

    private func includedFilings(companies: [ResearchCompany], listings: [SECListing], now: Date) -> [MarketStory] {
        InvestorDigest.recentIncluded(companies: companies, listings: listings, now: now).compactMap { report in
            guard let url = report.source, let date = OwnerFilingCheckValidator.timestamp(report.day, dateAllowed: true) else { return nil }
            let figures = report.figures.map { snapshot in
                ([snapshot.period] + snapshot.lines.map { line in
                    [line.label, line.current, line.change].compactMap { $0 }.joined(separator: " · ")
                }).joined(separator: "\n")
            }
            let aliases = companies.filter { $0.cik == report.company.cik }.map(\.symbol)
                + listings.filter { $0.cik == report.company.cik }.map(\.symbol)
            return MarketStory(id: report.id, symbol: report.company.symbol, topic: report.title == "Reported earnings" ? .earnings : .filings,
                               headline: report.title, body: figures ?? "", date: date, publisher: "SEC EDGAR",
                               original: url, publication: report.day, otherListings: Set(aliases).subtracting([report.company.symbol]), isIncluded: true)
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

/// A collapsible list of recent issuer news for a set of symbols (Updates, Portfolio), sharing live
/// read state with the desk.
struct RecentIssuerNews: View {
    let symbols: Set<String>
    let detail: String
    var issuers: Set<String> = []
    var excludingTransactions: Set<String> = []
    var collapsedByDefault = false
    @EnvironmentObject private var owner: OwnerResearchStore
    @AppStorage("kea.market-news.live.read.v1") private var read = Data()
    @State private var opened: MarketStory?
    @State private var headlineRead: (scope: Scope, stories: [MarketStory])?
    @State private var showStories = false

    private struct Scope: Equatable {
        let session: UUID
        let issuers: Set<String>
    }

    private var scope: Scope? {
        guard owner.isConnected, !issuers.isEmpty else { return nil }
        return .init(session: owner.sessionID, issuers: issuers)
    }

    private var stories: [MarketStory] {
        let now = Date.now
        let included = IncludedIssuerNews.recent(watched: symbols, now: now, transactions: CorporateTransaction.included,
                                                  excludingTransactions: excludingTransactions)
        guard let headlineRead, headlineRead.scope == scope else { return included }
        let activePublishers = Set(IssuerHeadlineReceipt.publisherDirectory(owner.companies).compactMap { issuer in
            issuers.contains(issuer.cik) ? issuer.symbol : nil
        })
        let recent = headlineRead.stories.filter { $0.date >= now.addingTimeInterval(-30 * 86_400)
            && activePublishers.contains($0.symbol) }
        let originals = Set(included.compactMap(\.original))
        let merged = included + recent.filter { $0.original.map { !originals.contains($0) } ?? false }
        return Array(merged.sorted { ($0.date, $0.id) > ($1.date, $1.id) }.prefix(2))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !stories.isEmpty {
                if collapsedByDefault {
                    DisclosureGroup("Company news", isExpanded: $showStories) { rows }
                        .font(.kea(.footnote, weight: .semibold)).accessibilityIdentifier("portfolio.changes.news")
                } else {
                    rows
                }
            }
        }
        .task(id: scope) {
            guard let scope else { headlineRead = nil; return }
            let receipt = try? await owner.readIssuerHeadlines(issuers: scope.issuers)
            guard !Task.isCancelled, scope == self.scope, let receipt else { return }
            headlineRead = (scope, IssuerDisclosureNews.headlines(from: receipt, companies: owner.companies))
        }
    }

    private var rows: some View {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Company news", detail: detail)
                ForEach(stories) { story in
                    Button { open(story) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(story.headline).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text("\(story.symbol) · \(story.publisher) · \(ResearchDate.display(story.publicationLabel))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.kea(.caption2)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    Hairline()
                }
            }
            .sheet(item: $opened) { story in
                NavigationStack {
                    MarketArticleView(story: story, isSample: false)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) { Button("Done") { opened = nil } }
                        }
                }
            }
    }

    private func open(_ story: MarketStory) {
        var state = MarketStoryReads(data: read, scope: .live)
        state.mark([story])
        if let encoded = try? state.encoded() { read = encoded }
        opened = story
    }
}

/// The news sheet: an Articles/Disclosures tab with a company filter, and an In-app alerts tab that
/// lists stories matching the saved rules (optionally unread only) and lets the reader edit rules.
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
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedWatchlist = Data()

    private var watched: Set<String> {
        if provider.isSample { return store.symbols }
        let exact = IncludedListingWatchlist.listings(from: includedWatchlist).map(\.symbol)
        guard owner.isConnected else { return store.symbols.union(exact) }
        let companies = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
        return Set(companies.map(\.symbol)).union(exact)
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
                    Text(provider.isSample ? "Sample news · Fictional articles" : snapshot.includedOnly ? "Included issuer releases and SEC filings" : provider.name)
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                    Picker("News view", selection: $alertTab) {
                        Text(provider.isSample || snapshot.includedOnly || !snapshot.coverage.isEmpty ? "Articles" : "Disclosures").tag(false)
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
                                Text(story.topic == .companyNews ? "\(story.symbol) · \(story.publisher)" : "\(story.symbol) · \(story.topic.rawValue)")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                                Text(story.headline).font(.kea(.headline)).foregroundStyle(Palette.ink)
                                if alertTab && !state.isRead(story) {
                                    Text("Unread").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                                }
                                Text(story.isIncluded ? "Included · \(story.publicationLabel)" : story.publicationLabel)
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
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

/// One story. Included corporate transactions open their deal page instead of the article.
private struct MarketArticleView: View {
    let story: MarketStory
    let isSample: Bool
    @State private var workspace: OwnerWorkspaceStart?
    private var isSECDisclosure: Bool { story.id.hasPrefix("sec:") }

    var body: some View {
        if !isSample, let id = story.transactionID, CorporateTransaction.included.contains(where: { $0.id == id }) {
            CorporateTransactionPage(id: id)
        } else {
            article
        }
    }

    private var article: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(isSample ? "Sample article · Fictional" : (isSECDisclosure ? "Issuer disclosure · SEC" : story.publisher))
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                Text(story.headline).font(.display(.title2)).foregroundStyle(Palette.ink)
                Text("\(story.publisher) · \(story.publicationLabel)")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if !story.body.isEmpty { Text(story.body).font(.kea(.body)).foregroundStyle(Palette.ink) }
                if let version = story.briefVersion {
                    Button("Read Kea brief") { workspace = OwnerWorkspaceStart(route: .draft(symbol: story.symbol, versionID: version, preferSaved: false)) }.buttonStyle(SecondaryButtonStyle())
                }
                if let exhibit = story.exhibit, exhibit != story.original {
                    SafariLinkButton(title: "Read earnings exhibit", url: exhibit, prominent: false)
                }
                if let replay = story.callReplay {
                    SafariLinkButton(title: "Open earnings call replay", url: replay, prominent: false)
                }
                if let url = story.original, url.scheme == "https" {
                    SafariLinkButton(title: isSECDisclosure ? "Read original SEC filing" : "Read original article", url: url, prominent: false)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }.canvasBackground().navigationTitle(story.symbol).navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
    }
}
#endif

import Foundation

@main struct MarketNewsCheck {
    static func main() async throws {
        let provider = SampleMarketNews()
        let stories = try await provider.snapshot().stories
        precondition(provider.isSample && Set(stories.map(\.id)).count == stories.count)
        precondition(stories.allSatisfy { !$0.body.isEmpty && !$0.publisher.isEmpty && $0.original == nil })
        let watchRule = MarketNewsRule(symbol: nil, topic: .earnings)
        let explicit = MarketNewsRule(symbol: "TSM", topic: nil)
        let watchlist: Set<String> = ["AAPL", "TSM", "NVDA"]
        precondition(stories.filter { watchRule.matches($0, watched: watchlist) }.map(\.symbol) == ["NVDA"])
        precondition(stories.filter { explicit.matches($0, watched: []) }.map(\.symbol) == ["TSM"])
        precondition(stories.filter { watchRule.matches($0, watched: ["GOOG"]) }.map(\.symbol) == ["GOOG"])
        let all = MarketNewsRule(symbol: nil, topic: nil)
        precondition(Set(stories.filter { all.matches($0, watched: watchlist) }.map(\.symbol)) == watchlist)
        precondition(!stories.contains { all.matches($0, watched: []) })
        let rules = [explicit, watchRule, all]
        let stored = try JSONEncoder().encode(rules)
        let restored = try JSONDecoder().decode([MarketNewsRule].self, from: stored)
        precondition(restored == rules && Set(restored.map(\.id)).count == rules.count)
        try verifyReadAlerts(stories)
        try verifyDisclosureProjection()
        try verifyIssuerHeadlines()
        try verifySharedIssuerHeadline()
        try verifyAdditionalIssuerHeadlines()
        verifyListedIssuerHeadlines()
        verifyOfficialNewsroomRoutes()
        verifyIncludedReleases()
        try verifySoftwareReleases()
        print("Sample rules, persistence, issuer disclosure sources and live topic matching passed.")
    }

    private static func verifyListedIssuerHeadlines() {
        let lookup = IssuerHeadlineReceipt.listedPublishers
        precondition(Set(lookup.map(\.symbol)) == ["ADSK", "CRDO", "CRWD", "DELL", "IREN", "WDAY", "ZS"])
        for company in lookup {
            precondition(IssuerHeadlineReceipt.publisherSymbol(for: company, in: []) == company.symbol)
            let mismatched = ResearchCompany(symbol: company.symbol, name: company.name, cik: "0000320193")
            precondition(IssuerHeadlineReceipt.publisherSymbol(for: mismatched, in: [mismatched]) == nil)
        }
        let url = URL(string: CorporateTransaction.crowdStrikeAnnouncementURL)!
        let bytes = try! Data(contentsOf: URL(filePath: "App/IncludedFinancials/corporate-transaction.json"))
        let now = ISO8601DateFormatter().date(from: "2026-11-25T01:00:00Z")!
        let deal = CorporateTransaction.decode(bytes, now: now)!
        precondition(CorporateTransaction.isIncludedAnnouncement(url, transactions: [deal]))
        precondition(!CorporateTransaction.isIncludedAnnouncement(url, transactions: []))
    }

    private static func verifyIncludedReleases() {
        let clock = ISO8601DateFormatter()
        let reports = IncludedIssuerNews.stories(now: clock.date(from: "2026-11-24T12:00:00Z")!)
            .filter { $0.symbol != "WDAY" }
        precondition(reports.map(\.symbol) == ["CRWD", "CRWD", "ARM", "ANT", "MU", "GOOG", "NVDA", "CRDO", "ANET", "ALAB", "AAPL", "AMAT", "TSM", "LRCX", "PLTR", "PLTR", "ALAB", "CLS"])
        precondition(Set(reports.map(\.id)).count == 18 && reports.allSatisfy { $0.original?.scheme == "https" })
        let ipo = reports.first { $0.symbol == "ANT" }
        precondition(ipo?.original?.absoluteString == "https://www.anthropic.com/news/ipo-close")
        precondition(ipo?.publicationLabel == "2026-11-20" && ipo?.topic == .companyNews)
        precondition(reports[0].listedSymbols == ["CRWD", "ZS"] && reports[1].topic == .earnings
                     && reports[1].listedSymbols == ["CRWD"]
                     && reports[1].callReplay?.absoluteString == "https://ir.crowdstrike.com/events/event-details/crowdstrike-fiscal-third-quarter-2027-results-conference-call")
        let watch = MarketNewsRule(symbol: nil, topic: .companyNews)
        precondition(reports.filter { watch.matches($0, watched: ["GOOGL"]) }.map(\.symbol) == ["GOOG"])
        precondition(reports.filter { watch.matches($0, watched: ["ZS"]) }.map(\.id) == [reports[0].id])
        let now = clock.date(from: "2026-11-24T12:00:00Z")!
        let astera = ResearchCompany(symbol: "ALAB", name: "Astera Labs", cik: "0001736297")
        let releases = IncludedIssuerNews.recent(for: astera, now: now)
        precondition(releases.map(\.topic) == [.operations, .earnings] && releases[1].callReplay != nil)
        precondition(IncludedIssuerNews.recent(for: .init(symbol: astera.symbol, name: astera.name, cik: "0000320193"), now: now).isEmpty)
        for (symbol, cik, publisherHost) in [
            ("ANET", "0001596532", "investors.arista.com"),
            ("ARM", "0001973239", "newsroom.arm.com"),
            ("CLS", "0001030894", "corporate.celestica.com"),
        ] {
            let company = ResearchCompany(symbol: symbol, name: symbol, cik: cik)
            let stories = IncludedIssuerNews.recent(for: company, now: now)
            precondition(stories.count == 1 && stories.first?.original?.host() == publisherHost)
            precondition(IssuerDisclosureNews.newsroom(for: company)?.host() == publisherHost)
            let unrelated = ResearchCompany(symbol: symbol, name: symbol, cik: astera.cik)
            precondition(IncludedIssuerNews.recent(for: unrelated, now: now).isEmpty)
            precondition(IssuerDisclosureNews.newsroom(for: unrelated) == nil)
        }
        precondition(IncludedIssuerNews.recent(watched: ["MRVL"], now: now).first?.listedSymbols == ["CRDO", "MRVL"])
        precondition(IncludedIssuerNews.recent(watched: ["ZS"], now: now).map(\.id) == [reports[0].id])
        precondition(IncludedIssuerNews.recent(watched: ["ZS"], now: now, excludingTransactions: [CorporateTransaction.crowdStrikeID]).isEmpty)
        precondition(IncludedIssuerNews.recent(watched: ["CRWD"], now: now, excludingTransactions: [CorporateTransaction.crowdStrikeID]).map(\.id) == [reports[1].id])
        precondition(IncludedIssuerNews.recent(watched: ["CRWD"], now: now, limit: 1).count == 1)
        let landBytes = try! Data(contentsOf: URL(filePath: "App/IncludedFinancials/corporate-transaction-eaglerock.json"))
        let landNow = clock.date(from: "2026-11-25T01:00:00Z")!
        let land = CorporateTransaction.decode(landBytes, now: landNow)!
        let follow = IncludedIssuerNews.recent(watched: ["EROK", "TPL"], now: landNow, transactions: [land])
        precondition(follow.count == 1 && follow[0].transactionID == land.id)
        precondition(follow[0].original == land.buyer.exhibitUrl && follow[0].listedSymbols == ["TPL", "EROK"])
        precondition(IncludedIssuerNews.recent(watched: ["EROK"], now: landNow, transactions: [land], excludingTransactions: [land.id]).isEmpty)
        let palantir = ResearchCompany(symbol: "PLTR", name: "Palantir", cik: "0001321655")
        let customerNews = IncludedIssuerNews.recent(for: palantir, now: now)
        precondition(customerNews.map(\.publicationLabel) == ["2026-11-05", "2026-11-05"])
        precondition(customerNews.map { $0.original?.host() } == ["amerilife.com", "www.changshininc.com"])
        precondition(IssuerDisclosureNews.newsroom(for: palantir)?.host() == "www.palantir.com")
        precondition(IncludedIssuerNews.recent(for: .init(symbol: "PLTR", name: "Other issuer", cik: astera.cik), now: now).isEmpty)
        precondition(IncludedIssuerNews.recent(watched: ["CRWD"], now: clock.date(from: "2026-12-24T00:00:00Z")!).isEmpty)
        let beforeIPO = IncludedIssuerNews.stories(now: clock.date(from: "2026-11-19T15:00:00Z")!)
        precondition(beforeIPO.first?.symbol == "MU" && !beforeIPO.contains { ["ANT", "CRWD"].contains($0.symbol) })
    }

    private static func verifySoftwareReleases() throws {
        let clock = ISO8601DateFormatter()
        let workday = ResearchCompany(symbol: "WDAY", name: "Workday", cik: "0001327811")
        let autodesk = ResearchCompany(symbol: "ADSK", name: "Autodesk", cik: "0000769397")
        let before = clock.date(from: "2026-11-24T20:59:59Z")!
        let after = clock.date(from: "2026-11-24T21:01:00Z")!
        precondition(IncludedIssuerNews.recent(for: autodesk, now: before).isEmpty)
        precondition(IncludedIssuerNews.recent(for: workday, now: before).map(\.topic) == [.companyNews])
        let stories = IncludedIssuerNews.recent(watched: ["WDAY", "ADSK"], now: after, limit: 3)
        precondition(stories.map(\.symbol) == ["WDAY", "ADSK", "WDAY"])
        precondition(stories.map(\.topic) == [.earnings, .earnings, .companyNews])
        precondition(stories.allSatisfy { $0.isIncluded && $0.timestampKind == .published })
        precondition(stories[0].callReplay?.host() == "investor.workday.com")
        precondition(stories[1].original?.host() == "investors.autodesk.com")
        precondition(stories[2].original?.lastPathComponent == "2026-11-23-Workday-Completes-Acquisition-of-C1-ai")
        precondition(IssuerDisclosureNews.newsroom(for: workday)?.absoluteString == "https://newsroom.workday.com/press-releases")
        precondition(IncludedIssuerNews.recent(for: .init(symbol: "ADSK", name: "Autodesk", cik: workday.cik), now: after).isEmpty)
        let stamp = "2026-11-24T21:01:00Z"
        let data: [String: Any] = ["schema_version": "issuer-news-v1", "sources": [
            ["symbol": "WDAY", "publisher": "Workday Newsroom", "feed_url": "https://newsroom.workday.com/press-releases?pagetemplate=rss",
             "status": "available", "retrieved_at": stamp],
        ], "items": [
            ["symbol": "WDAY", "publisher": "Workday Newsroom", "title": "Workday Announces Fiscal 2027 Third Quarter Financial Results",
             "url": stories[0].original!.absoluteString, "timestamp": stamp, "timestamp_kind": "published"],
        ]]
        let receipt = try ResearchJSON.decoder.decode(IssuerHeadlineReceipt.self, from: JSONSerialization.data(withJSONObject: data))
        try receipt.validate(requested: ["WDAY"], now: after)
        let fresh = IssuerDisclosureNews.headlines(from: receipt)
        precondition(fresh.count == 1 && fresh[0].id == stories[0].id && fresh[0].topic == .earnings && !fresh[0].isIncluded)
        precondition(fresh[0].body == stories[0].body && fresh[0].callReplay == stories[0].callReplay)
    }

    private static func verifyOfficialNewsroomRoutes() {
        let anthropic = ResearchCompany(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357")
        let tsmc = ResearchCompany(symbol: "TSM", name: "Taiwan Semiconductor", cik: "0001046179")
        precondition(IssuerDisclosureNews.newsroom(for: anthropic)?.absoluteString ==
                     "https://investor.anthropic.com/news-and-events/news/default.aspx")
        precondition(IssuerDisclosureNews.newsroom(for: tsmc)?.absoluteString == "https://pr.tsmc.com/english/latest-news")
        precondition(IssuerDisclosureNews.newsroom(for: .init(symbol: "ANT", name: "Other", cik: tsmc.cik)) == nil)
        precondition(IssuerDisclosureNews.newsroom(for: .init(symbol: "OTHER", name: anthropic.name, cik: anthropic.cik)) == nil)
        precondition(IssuerDisclosureNews.headlines(from: nil).isEmpty)
    }

    private static func verifyReadAlerts(_ sample: [MarketStory]) throws {
        let watched: Set<String> = ["NVDA", "TSM"]
        let anyTopic = MarketNewsRule(symbol: nil, topic: nil)
        let matches = sample.filter { anyTopic.matches($0, watched: watched) }
        var state = MarketStoryReads(data: Data(), scope: .sample)
        precondition(matches.count == 2 && !state.isRead(matches[0]))
        state.mark([matches[0]])
        precondition(matches.filter { !state.isRead($0) }.map(\.id) == [matches[1].id])
        state.mark(matches)
        state.mark([matches[0]])
        let bytes = try state.encoded()
        let restored = MarketStoryReads(data: bytes, scope: .sample)
        precondition(restored.seen.count == 2 && matches.allSatisfy(restored.isRead))
        precondition(sample.filter { !anyTopic.matches($0, watched: watched) }.allSatisfy { !restored.isRead($0) })
        precondition(MarketStoryReads(data: bytes, scope: .live).seen.isEmpty)
        var live = MarketStoryReads(data: Data(), scope: .live)
        func story(_ id: String, source: String, title: String = "Repeated title") -> MarketStory {
            .init(id: id, symbol: "AAPL", topic: .companyNews, headline: title, body: "",
                  date: Date(timeIntervalSince1970: 0), publisher: "Issuer", original: URL(string: source))
        }
        let filing = story("sec:123", source: "https://www.sec.gov/Archives/document.htm")
        let article = story("news:123", source: "https://example.com/one")
        live.mark([article, filing])
        precondition(live.isRead(story("news:123", source: "https://example.com/one", title: "Updated title")))
        precondition(!live.isRead(story("news:123", source: "https://example.com/two")))
        let liveBytes = try live.encoded()
        precondition(MarketStoryReads(data: liveBytes, scope: .sample).seen.isEmpty)
        precondition(MarketStoryReads(data: liveBytes, scope: .live).isRead(filing))
        let batch = (0...MarketStoryReads.capacity).map { story("news:\($0)", source: "https://example.com/\($0)") }
        live.mark(batch)
        precondition(live.seen.count == MarketStoryReads.capacity && live.isRead(batch[0]) && !live.isRead(batch.last!))
        precondition(MarketStoryReads(data: Data("invalid".utf8), scope: .live).seen.isEmpty)
        print("Read alerts survived serialization, filtered matching stories, isolated sample/live and source IDs, and capped history.")
    }

    private static func verifyIssuerHeadlines() throws {
        let url = "https://www.apple.com/au/newsroom/2026/11/sample-release/"
        let stamp = "2026-11-23T12:00:00Z"
        let now = ISO8601DateFormatter().date(from: stamp)!
        func projection(url: String) throws -> IssuerHeadlineReceipt {
            let data: [String: Any] = ["schema_version": "issuer-news-v1", "sources": [
                ["symbol": "AAPL", "publisher": "Apple Newsroom Australia", "feed_url": "https://www.apple.com/au/newsroom/rss-feed.rss",
                 "status": "available", "retrieved_at": stamp],
                ["symbol": "NVDA", "publisher": "NVIDIA Newsroom", "feed_url": "https://nvidianews.nvidia.com/cats/press_release.xml",
                 "status": "unavailable", "retrieved_at": "2026-11-21T12:00:00Z"],
            ], "items": [
                ["symbol": "AAPL", "publisher": "Apple Newsroom Australia", "title": "Example publisher headline", "url": url,
                 "timestamp": "2026-11-20T00:00:00Z", "timestamp_kind": "updated"],
            ]]
            let receipt = try ResearchJSON.decoder.decode(IssuerHeadlineReceipt.self, from: JSONSerialization.data(withJSONObject: data))
            try receipt.validate(requested: ["AAPL", "NVDA"], now: now)
            return receipt
        }
        let stories = IssuerDisclosureNews.headlines(from: try projection(url: url))
        precondition(stories.count == 1 && stories[0].body.isEmpty && stories[0].original?.absoluteString == url)
        precondition(stories[0].topic == .companyNews && stories[0].publicationLabel.hasPrefix("Updated "))
        do {
            _ = try projection(url: url + "?redirect=1")
            preconditionFailure("An unverified original publisher URL was accepted")
        } catch OwnerResearchError.invalidResponse { }
    }

    private static func verifySharedIssuerHeadline() throws {
        let url = "https://blog.google/innovation-and-ai/products/gemini-app/sample-release/"
        let stamp = "2026-11-23T12:00:00Z"
        let date = ISO8601DateFormatter().date(from: stamp)!
        let alphabet = ResearchCompany(symbol: "GOOG", name: "Alphabet C", cik: "0001652044")
        let otherClass = ResearchCompany(symbol: "GOOGL", name: "Alphabet A", cik: alphabet.cik)
        let unrelated = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
        let data: [String: Any] = ["schema_version": "issuer-news-v1", "sources": [
            ["symbol": "GOOG", "publisher": "News from Google", "feed_url": "https://blog.google/rss/",
             "status": "available", "retrieved_at": stamp],
        ], "items": [
            ["symbol": "GOOG", "publisher": "News from Google", "title": "Example company headline", "url": url,
             "timestamp": stamp, "timestamp_kind": "published"],
        ]]
        let receipt = try ResearchJSON.decoder.decode(IssuerHeadlineReceipt.self, from: JSONSerialization.data(withJSONObject: data))
        try receipt.validate(requested: ["GOOG"], now: date)
        let stories = IssuerDisclosureNews.headlines(from: receipt, companies: [alphabet, otherClass, unrelated])
        precondition(stories.count == 1 && stories[0].listedSymbols == ["GOOG", "GOOGL"] && stories[0].original?.absoluteString == url)
        precondition(MarketNewsRule(symbol: "GOOGL", topic: .companyNews).matches(stories[0], watched: []))
        precondition(MarketNewsRule(symbol: nil, topic: nil).matches(stories[0], watched: ["GOOGL"]))
        precondition(!MarketNewsRule(symbol: "NVDA", topic: .companyNews).matches(stories[0], watched: []))
        precondition(IssuerDisclosureNews.headlines(from: receipt, companies: [otherClass])[0].listedSymbols == ["GOOG"])
        precondition(IssuerHeadlineReceipt.publisherSymbol(for: otherClass, in: [alphabet, otherClass]) == "GOOG")
        precondition(IssuerHeadlineReceipt.publisherSymbol(for: otherClass, in: [alphabet, unrelated]) == nil)
        precondition(IssuerHeadlineReceipt.publisherSymbol(for: .init(symbol: "GOOGL", name: "Wrong issuer", cik: unrelated.cik),
                                                           in: [alphabet, otherClass, unrelated]) == nil)
    }

    private static func verifyAdditionalIssuerHeadlines() throws {
        let stamp = "2026-11-23T12:00:00Z"
        let now = ISO8601DateFormatter().date(from: stamp)!
        for (ticker, publisher, feed, link) in [
            ("MSFT", "Microsoft Source", "https://news.microsoft.com/source/feed/",
             "https://blogs.windows.com/windowsexperience/2026/11/20/fixture/"),
            ("META", "Meta Newsroom", "https://about.fb.com/news/feed/",
             "https://about.fb.com/news/2026/11/fixture/"),
            ("IREN", "IREN Investor Relations", "https://iren.gcs-web.com/rss/news-releases.xml",
             "https://iren.gcs-web.com/news-releases/news-release-details/iren-reports-q1-fy27-results")
        ] {
            func receipt(link: String) throws -> IssuerHeadlineReceipt {
                let data: [String: Any] = ["schema_version": "issuer-news-v1", "sources": [
                    ["symbol": ticker, "publisher": publisher, "feed_url": feed, "status": "available", "retrieved_at": stamp]
                ], "items": [
                    ["symbol": ticker, "publisher": publisher, "title": "Published fixture", "url": link,
                     "timestamp": stamp, "timestamp_kind": "published"]
                ]]
                let value = try ResearchJSON.decoder.decode(IssuerHeadlineReceipt.self, from: JSONSerialization.data(withJSONObject: data))
                try value.validate(requested: [ticker], now: now)
                return value
            }
            let story = IssuerDisclosureNews.headlines(from: try receipt(link: link))
            precondition(story.map(\.symbol) == [ticker] && story[0].original?.absoluteString == link && story[0].body.isEmpty)
            precondition((try? receipt(link: link + "?tracking=1")) == nil)
        }
    }

    private static func verifyDisclosureProjection() throws {
        let symbol = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
        let eventID = "sec:0000320193:0000320193-26-000001"
        let source = "https://www.sec.gov/Archives/edgar/data/320193/000032019326000001/report.htm"
        let timestamp = "2026-09-12T03:01:02Z"
        func project(_ sourceURL: String) throws -> [MarketStory] {
            let receipt: [String: Any] = [
                "schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": timestamp,
                "issuers": [["cik": symbol.cik, "symbols": ["AAPL"], "state": "quiet", "checked_at": timestamp]],
                "items": [["symbol": "AAPL", "event_id": eventID, "form": "10-Q", "published_at": timestamp,
                           "source_url": sourceURL, "status": "filing_available"]]
            ]
            let data = try JSONSerialization.data(withJSONObject: receipt)
            let watch = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: data)
            return try IssuerDisclosureNews.stories(from: watch, companies: [symbol], now: ISO8601DateFormatter().date(from: timestamp)!)
        }
        let projected = try project(source)
        precondition(projected.count == 1)
        let story = projected[0]
        precondition(story.id == eventID && story.symbol == symbol.symbol && story.publication == timestamp)
        precondition(story.original?.absoluteString == source && story.briefVersion == nil && story.publisher == symbol.name)
        precondition(MarketNewsRule(symbol: nil, topic: .earnings).matches(story, watched: ["AAPL"]))
        precondition(!MarketNewsRule(symbol: nil, topic: .outlook).matches(story, watched: ["AAPL"]))
        do {
            _ = try project("https://example.com/news")
            preconditionFailure("Mismatched source escaped the filing validator")
        } catch OwnerResearchError.invalidResponse { }
    }
}

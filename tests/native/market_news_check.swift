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
        try verifyDisclosureProjection()
        try verifyIssuerHeadlines()
        print("Sample rules, persistence, issuer disclosure sources and live topic matching passed.")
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

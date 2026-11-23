import Foundation

@main struct MarketNewsCheck {
    static func main() async throws {
        let provider = SampleMarketNews()
        let stories = try await provider.stories()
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
        print("Sample rules, persistence, issuer disclosure sources and live topic matching passed.")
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

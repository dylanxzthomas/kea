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
        print("Sample article identity, rule filtering, watchlist changes and persistence passed.")
    }
}

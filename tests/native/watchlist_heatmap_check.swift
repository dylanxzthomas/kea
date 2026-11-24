import Foundation

/// Authored checks for the Today watchlist heatmap (CLAUDE-109): same-market-day scope, order, intensity,
/// unpriced names, spoken labels and legend. No provider or network.
@main enum WatchlistHeatmapCheck {
    static let iso = ISO8601DateFormatter()
    static func quote(_ ticker: String, _ percent: String?, at time: String?, feed: String = "Example feed",
                      availability: MarketSnapshot.Availability = .available) -> MarketSnapshot {
        MarketSnapshot(ticker: ticker, currency: "USD", range: .day, feed: feed, asOf: time.flatMap(iso.date(from:)), asOfText: time,
                       session: nil, price: try! MarketDecimal("100.00"), change: nil, changePercent: percent.map { try! MarketDecimal($0) },
                       points: [], availability: availability)
    }

    static func main() {
        let companies = [("NVDA", "NVIDIA"), ("AAPL", "Apple"), ("TSM", "TSMC"), ("GOOG", "Alphabet Class C"), ("AMD", "AMD"), ("MSFT", "Microsoft")]
            .map { (symbol: $0.0, name: $0.1) }
        let quotes = [
            quote("NVDA", "2.35", at: "2026-11-23T20:59:00Z"),
            quote("AAPL", "-1.20", at: "2026-11-23T20:58:00Z"),
            quote("TSM", "7.80", at: "2026-11-23T20:55:00Z"),
            quote("GOOG", "0", at: "2026-11-23T20:50:00Z"),
            quote("AMD", "4.10", at: "2026-11-20T20:59:00Z"),                       // previous market day
            quote("MSFT", nil, at: nil, availability: .unavailable(reason: nil)),     // no price
        ]
        let map = WatchlistHeatmap.map(quotes: quotes, companies: companies)
        precondition(map.tiles.map(\.symbol) == ["TSM", "NVDA", "GOOG", "AAPL"], "largest gain first, loss last: \(map.tiles.map(\.symbol))")
        precondition(map.unpriced == ["AMD", "MSFT"], "another market day or no price is named, not shown flat")
        precondition(map.asOf == iso.date(from: "2026-11-23T20:59:00Z") && map.feed == "Example feed")
        precondition(map.tiles.map(\.direction) == [.up, .up, .flat, .down])
        precondition(map.tiles[0].intensity == 1, "7.8% exceeds the 5% full scale")
        precondition(abs(map.tiles[1].intensity - (0.2 + 0.8 * 2.35 / 5)) < 1e-9)
        precondition(map.tiles[2].intensity == 0.2, "no move still shows the floor")
        precondition(map.tiles.first { $0.symbol == "NVDA" }?.name == "NVIDIA")
        // A quote for a symbol outside the watchlist never appears.
        let stray = WatchlistHeatmap.map(quotes: [quote("INTC", "3.00", at: "2026-11-23T20:59:00Z")], companies: companies)
        precondition(stray.tiles.isEmpty && stray.asOf == nil && stray.feed == nil && stray.unpriced.count == companies.count)
        precondition(WatchlistHeatmap.map(quotes: [], companies: []).tiles.isEmpty)
        // A tie keeps a stable order.
        let tie = WatchlistHeatmap.map(quotes: [quote("NVDA", "1.00", at: "2026-11-23T20:59:00Z"), quote("AAPL", "1.00", at: "2026-11-23T20:59:00Z")],
                                       companies: companies)
        precondition(tie.tiles.map(\.symbol) == ["AAPL", "NVDA"])

        let locale = Locale(identifier: "en_US")
        precondition(WatchlistHeatmap.percentText(Decimal(string: "2.35")!, locale: locale) == "+2.35%")
        precondition(WatchlistHeatmap.percentText(Decimal(string: "-1.2")!, locale: locale) == "-1.20%")
        precondition(WatchlistHeatmap.spoken(map.tiles[1], locale: locale) == "NVIDIA, NVDA, up 2.35% since previous close")
        precondition(WatchlistHeatmap.spoken(map.tiles[3], locale: locale) == "Apple, AAPL, down 1.20% since previous close")
        precondition(WatchlistHeatmap.spoken(map.tiles[2], locale: locale) == "Alphabet Class C, GOOG, unchanged since previous close")
        precondition(WatchlistHeatmap.legend(unpriced: []) == "Equal tiles. Color shows each move since the previous close, full at ±5%.")
        precondition(WatchlistHeatmap.legend(unpriced: ["AMD", "MSFT"]).hasSuffix("Not priced for this market day: AMD, MSFT."))
        print("Watchlist heatmap checks passed; authored quotes, no network.")
    }
}

import Foundation

@main enum PriceAlertsCheck {
    static func main() throws {
        let us = Locale(identifier: "en_US")
        precondition(PriceAlertRule.parseUSD("120.000125", locale: us) == Decimal(string: "120.000125"))
        precondition(PriceAlertRule.parseUSD("2,35", locale: Locale(identifier: "de_DE")) == Decimal(string: "2.35"))
        for bad in ["-2", "0", "", "NaN", "3.2foo", "2.1234567", "1000000001", "1e+3"] {
            precondition(PriceAlertRule.parseUSD(bad, locale: us) == nil)
        }
        let snap = SampleMarketSeries.snapshot(symbol: "AAPL", range: .day)
        var rule = PriceAlertRule(id: UUID(), symbol: "AAPL", direction: .above, threshold: snap.price!.value, enabled: true)
        let t = SampleMarketSeries.end
        precondition(rule.evaluate(snap, at: t) == .matched)
        rule.direction = .below
        precondition(rule.evaluate(snap, at: t) == .matched)
        rule.threshold -= 1
        precondition(rule.evaluate(snap, at: t) == .outside)
        precondition(rule.evaluate(snap, at: t.addingTimeInterval(901)) == .oldQuote)
        precondition(rule.evaluate(snap, at: t.addingTimeInterval(-1)) == .awaiting)
        precondition(rule.evaluate(nil, at: t) == .awaiting)
        precondition(rule.evaluate(SampleMarketSeries.snapshot(symbol: "TSM", range: .day), at: t) == .awaiting)
        precondition(rule.evaluate(SampleMarketSeries.snapshot(symbol: "AAPL", range: .week), at: t) == .awaiting)
        func snapshot(currency: String, feed: String?, availability: MarketSnapshot.Availability = .available) -> MarketSnapshot {
            .init(ticker: snap.ticker, currency: currency, range: .day, feed: feed, asOf: t, asOfText: snap.asOfText,
                  session: nil, price: snap.price, change: nil, changePercent: nil, points: [], availability: availability)
        }
        precondition(rule.evaluate(snapshot(currency: "TWD", feed: "Test"), at: t) == .awaiting)
        precondition(rule.evaluate(snapshot(currency: "USD", feed: " "), at: t) == .awaiting)
        precondition(rule.evaluate(snapshot(currency: "USD", feed: "Test", availability: .notConfigured), at: t) == .awaiting)
        let listing = SECListing(symbol: "AAPL", name: "Apple Inc.", cik: "0000320193", exchange: "Nasdaq")
        let otherVenue = SECListing(symbol: "AAPL", name: listing.name, cik: listing.cik, exchange: "NYSE")
        var venueRule = PriceAlertRule(id: UUID(), symbol: rule.symbol, direction: .above,
                                      threshold: snap.price!.value, enabled: true, listing: listing)
        precondition(venueRule.valid && venueRule.quoteKey != rule.quoteKey)
        precondition(venueRule.evaluate(snap, at: t, listing: listing) == .matched)
        precondition(venueRule.evaluate(snap, at: t, listing: otherVenue) == .awaiting)
        precondition(venueRule.evaluate(snap, at: t) == .awaiting)
        precondition(rule.evaluate(snap, at: t, listing: listing) == .awaiting)
        let venueBytes = try JSONEncoder().encode(StoredPriceAlerts(rules: [venueRule]))
        precondition(StoredPriceAlerts.read(venueBytes)?.rules == [venueRule])
        let sameTickerOtherVenue = PriceAlertRule(id: UUID(), symbol: "AAPL", direction: .above,
                                               threshold: 125, enabled: true, listing: otherVenue)
        let otherCompany = PriceAlertRule(id: UUID(), symbol: "NVDA", direction: .above, threshold: 125, enabled: false)
        let scopes = StoredPriceAlerts(rules: [rule, venueRule, sameTickerOtherVenue, otherCompany])
        precondition(scopes.visible(symbol: nil, listing: nil) == scopes.rules)
        precondition(scopes.visible(symbol: "AAPL", listing: nil) == [rule])
        precondition(scopes.visible(symbol: nil, listing: listing) == [venueRule])
        precondition(scopes.visible(symbol: nil, listing: otherVenue) == [sameTickerOtherVenue])
        precondition(scopes.visible(symbol: "NVDA", listing: nil) == [otherCompany])
        precondition(scopes.visible(symbol: "TSM", listing: nil).isEmpty)
        venueRule.symbol = "TSM"
        precondition(!venueRule.valid)
        rule.enabled = false
        precondition(rule.evaluate(snap, at: t) == .paused)
        var list = StoredPriceAlerts.read(Data())!
        precondition(list.put(rule))
        let encoded = try JSONEncoder().encode(list)
        precondition(StoredPriceAlerts.read(encoded)?.rules == [rule])
        rule.threshold = 50
        rule.enabled = true
        precondition(list.put(rule) && list.rules == [rule])
        rule.threshold = 0
        precondition(!list.put(rule))
        precondition(StoredPriceAlerts.read(Data([0xff])) == nil)
        list.rules.removeAll()
        precondition(list.rules.isEmpty)
        print("Price alert checks passed for thresholds, currency, timestamp, stale source, persistence and editing.")
    }
}

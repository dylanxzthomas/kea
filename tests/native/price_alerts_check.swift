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
        precondition(rule.evaluate(SampleMarketSeries.snapshot(symbol: "AAPL", range: .week), at: t) == .outside)
        let barsOnly = MarketSnapshot(ticker: "AAPL", currency: "USD", range: .week, feed: "Test", asOf: nil,
                                      asOfText: nil, session: nil, price: nil, change: nil, changePercent: nil,
                                      points: snap.points, availability: .available)
        precondition(rule.evaluate(barsOnly, at: t) == .awaiting, "a historical chart point is not a current trade")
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
        let plan = PriceAlertReadPlan([rule, rule, venueRule, sameTickerOtherVenue, otherCompany])
        precondition(plan.directorySymbols == ["AAPL"] && plan.exactListings == [listing, otherVenue])
        precondition(plan.listingRequests.count == 1 && plan.listingRequests[0].map(\.exchange) == ["Nasdaq", "NYSE"])
        let request = plan.listingRequests[0][0]
        let correct = SECListingQuoteReceipt.Quote(held: request, listing: listing, snapshot: snap)
        let wrongIssuer = SECListing(symbol: listing.symbol, name: "Different issuer", cik: "0000000001", exchange: listing.exchange)
        let wrong = SECListingQuoteReceipt.Quote(held: request, listing: wrongIssuer, snapshot: snap)
        precondition(plan.matchingListingQuotes([request.id: correct]) == [venueRule.quoteKey: snap])
        precondition(plan.matchingListingQuotes([request.id: wrong]).isEmpty)
        let ambiguousRequest = PriceAlertRule(id: UUID(), symbol: rule.symbol, direction: .above, threshold: 125, enabled: true, listing: wrongIssuer)
        precondition(PriceAlertReadPlan([venueRule, ambiguousRequest]).listingRequests.flatMap { $0 }.count == 1)
        let many = (1...18).map { index in
            let another = SECListing(symbol: "QA\(index)", name: "Test listing \(index)", cik: "0000000001", exchange: "Nasdaq")
            return PriceAlertRule(id: UUID(), symbol: another.symbol, direction: .above, threshold: 125, enabled: true, listing: another)
        }
        precondition(PriceAlertReadPlan(many).listingRequests.map(\.count) == [10, 8])
        let checked: [String: PriceAlertCheckResult] = [venueRule.quoteKey: .init(checkedAt: t, quote: snap),
                                                       rule.quoteKey: .init(checkedAt: t, quote: nil),
                                                       otherCompany.quoteKey: .init(checkedAt: t.addingTimeInterval(2), quote: nil)]
        let summary = PriceAlertCheckResult.summarize(scopes.rules, checks: checked, now: t)
        precondition(summary.active == 3 && summary.matches == 1 && summary.lastChecked == t)
        let stale = PriceAlertCheckResult.summarize(scopes.rules, checks: checked, now: t.addingTimeInterval(901))
        precondition(stale.matches == 0 && stale.lastChecked == t, "an aged quote remains a checked time, with no current match")
        let observation = PriceAlertCheckResult.fromAppQuote(snap, listing: listing, rules: scopes, at: t)!
        precondition(observation.key == venueRule.quoteKey && observation.result.origin == .appQuote)
        let observed = PriceAlertCheckResult.summarize(scopes.rules, checks: [observation.key: observation.result], now: t)
        precondition(observed.matches == 1 && observed.lastSeen == t && observed.lastChecked == nil)
        precondition(PriceAlertCheckResult.fromAppQuote(snap, listing: wrongIssuer, rules: scopes, at: t) == nil)
        precondition(PriceAlertCheckResult.fromAppQuote(snap, listing: listing, rules: scopes, at: t.addingTimeInterval(901)) == nil)
        precondition(PriceAlertCheckResult.fromAppQuote(snap, listing: nil, rules: .init(rules: [otherCompany]), at: t) == nil)
        precondition(!observation.result.shouldReplace(checked[venueRule.quoteKey]!, at: t), "a repeat read preserves the explicit check")
        precondition(checked[venueRule.quoteKey]!.shouldReplace(observation.result, at: t))
        let unavailable = PriceAlertCheckResult(checkedAt: t.addingTimeInterval(10), quote: nil)
        precondition(!unavailable.shouldReplace(observation.result, at: t.addingTimeInterval(10)), "a temporary failure preserves the fresh trade")
        precondition(unavailable.shouldReplace(observation.result, at: t.addingTimeInterval(901)), "an expired quote can yield to an unavailable outcome")
        precondition(request.exactListing(in: [otherVenue, listing]) == listing)
        precondition(request.exactListing(in: [otherVenue]) == nil)
        precondition(request.exactListing(in: [wrongIssuer, listing]) == nil, "two candidates on the held venue are ambiguous")
        let classB = SECListing(symbol: "BRK-B", name: "Test class B", cik: "0000000002", exchange: "NYSE")
        let classA = SECListing(symbol: "BRK-A", name: "Test class A", cik: classB.cik, exchange: "NYSE")
        let heldClass = HeldSECListing(symbol: "BRK.B", exchange: "NYSE")
        precondition(heldClass.exactListing(in: [classA, classB]) == classB)
        precondition(heldClass.exactListing(in: [classA]) == nil, "class A is not a substitute for class B")
        let longer = SECListing(symbol: "EXACT12345678901234", name: "Test listed stock", cik: "0000000001", exchange: "Nasdaq")
        let widerRule = PriceAlertRule(id: UUID(), symbol: longer.symbol, direction: .above, threshold: 125, enabled: true, listing: longer)
        precondition(widerRule.valid && widerRule.quoteKey == longer.id)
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
        print("Price alert checks passed for thresholds, currency, timestamp, exact batched quotes, stale matches, persistence and editing.")
    }
}

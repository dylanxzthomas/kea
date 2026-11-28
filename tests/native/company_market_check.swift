import Foundation

// Authored-fixture checks for App/CompanyMarket.swift against the confirmed contract
// (GET /owner/v1/market/{ticker}). Every payload is hand-written SYNTHETIC TEST DATA;
// none is a price for any company.

@main
struct CompanyMarketCheck {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passed = 0

    static func check(_ condition: Bool, _ name: String) {
        if condition { passed += 1 } else { failures += 1; print("FAIL: \(name)") }
    }

    static func payload(_ fields: String) -> Data { Data("{\(fields)}".utf8) }
    static let head = #""ticker":"NVDA","currency":"USD","range":"1M","session":null"#
    static let feed = #""feed":"Synthetic test feed""#
    static let snapshot = #""as_of":"2026-11-20T21:00:00Z","price":104.5,"change":4.5,"change_percent":4.5"#
    static let noSnapshot = #""as_of":null,"price":null,"change":null,"change_percent":null"#
    static let points = #""points":[{"time":"2026-11-18T21:00:00Z","price":100.1},{"time":"2026-11-19T21:00:00Z","price":101.5},{"time":"2026-11-20T21:00:00Z","price":99.875}]"#

    static func decodes(_ data: Data, symbol: String = "NVDA", range: MarketRange = .month) -> MarketSnapshot? {
        try? MarketSnapshotValidator.decode(data, symbol: symbol, range: range)
    }

    static func rejects(_ data: Data, _ expected: MarketDataError, symbol: String = "NVDA", range: MarketRange = .month) -> Bool {
        do { _ = try MarketSnapshotValidator.decode(data, symbol: symbol, range: range); return false }
        catch let error as MarketDataError { return error == expected }
        catch { return false }
    }

    static func main() {
        let us = Locale(identifier: "en_US")
        checkPortfolioPriceChanges()

        let sampleUSD = SampleMarketSeries.snapshot(symbol: "NVDA", range: .day)
        for range in MarketRange.allCases {
            let series = SampleMarketSeries.snapshot(symbol: "NVDA", range: range)
            check(series == SampleMarketSeries.snapshot(symbol: "nvda", range: range), "stable sample for \(range)")
            check(series.price == sampleUSD.price && series.change == sampleUSD.change, "stable headline across ranges")
            check(series.price == series.points.last?.price && series.asOf == series.points.last?.time, "quote matches last point")
            check(series.points.count > 10 && zip(series.points, series.points.dropFirst()).allSatisfy { $0.time < $1.time }, "scrubbable ascending dates")
        }
        check(sampleUSD.price != SampleMarketSeries.snapshot(symbol: "TSM", range: .day).price, "company-specific prices")

        // Available: latest trade vs. previous close, plus chart points, all JSON numbers.
        let full = decodes(payload(#"\#(head),"status":"available",\#(feed),\#(snapshot),\#(points)"#))
        check(full != nil, "valid response decodes")
        check(full?.price?.value == Decimal(string: "104.5"), "price is exact")
        check(full?.change?.value == Decimal(string: "4.5") && full?.changePercent?.value == Decimal(string: "4.5"), "change and percent kept as delivered")
        check(full?.asOf != nil && full?.feed == "Synthetic test feed", "trade time and feed kept")
        check(full?.session == nil, "null session stays absent, nothing inferred")
        check(full?.points.count == 3 && full?.points[2].price.value == Decimal(string: "99.875"), "points exact")
        check(full?.hasDisplayablePrice == true, "available response is displayable")
        let fullMove = full?.chartMove(through: 2)
        check(fullMove.map { MarketFormat.percent($0.percent, locale: us) } == "-0.22%",
              "chart change uses displayed bars even when the latest trade rose")
        check(fullMove.map { MarketFormat.money($0.amount, currency: "USD", signed: true, locale: us) } == "-$0.225",
              "full chart preserves the price precision of its two observations")
        let selectedMove = full?.chartMove(through: 1)
        check(selectedMove?.amount.value == Decimal(string: "1.4")
              && selectedMove.map { MarketFormat.percent($0.percent, locale: us) } == "+1.40%",
              "a selected observation compares with the same chart start, independent of the latest quote")
        let startMove = full?.chartMove(through: 0)
        check(startMove?.amount.value == 0 && startMove.map { MarketFormat.percent($0.percent, locale: us) } == "0.00%",
              "the first observation has neutral zero movement")
        check(full?.chartMove(through: -1) == nil && full?.chartMove(through: 3) == nil, "invalid selections have no move")
        check(full.map { MarketFormat.money($0.price!, currency: "USD", locale: us) } == "$104.50", "money shows two decimals")
        check(MarketFormat.money(try! MarketDecimal("99.875"), currency: "USD", locale: us) == "$99.875", "money keeps delivered precision")
        check(full.map { MarketFormat.money($0.change!, currency: "USD", signed: true, locale: us) } == "+$4.50", "signed positive change")
        check(MarketFormat.money(try! MarketDecimal("-0.225"), currency: "USD", signed: true, locale: us) == "-$0.225", "signed negative change")
        check(full.map { MarketFormat.percent($0.changePercent!, locale: us) } == "+4.50%", "percent in percent units")
        let split = MarketFormat.splitFraction("$1,234.56", locale: us)
        check(split.whole == "$1,234" && split.fraction == ".56", "fraction split for display weight")
        check(MarketFormat.splitFraction("¥1,234", locale: us).fraction == "", "no fraction stays whole")
        check(MarketFormat.splitFraction("1.234,56 €", locale: Locale(identifier: "de_DE")) == ("1.234", ",56 €"), "locale decimal separator")
        check(MarketFormat.session("regular") == "Regular session", "stated session label")
        check(MarketFormat.session(nil) == nil, "absent session stays absent")

        // Chart without a latest trade, and a latest trade without chart points.
        let chartOnly = decodes(payload(#"\#(head),"status":"available",\#(feed),\#(noSnapshot),\#(points)"#))
        check(chartOnly?.price == nil && chartOnly?.points.count == 3 && chartOnly?.hasDisplayablePrice == true, "chart alone is displayable")
        check(chartOnly?.chartMove(through: 2) == fullMove, "chart change does not depend on a latest trade")
        let snapshotOnly = decodes(payload(#"\#(head),"status":"available",\#(feed),\#(snapshot),"points":[]"#))
        check(snapshotOnly?.price != nil && snapshotOnly?.points.isEmpty == true && snapshotOnly?.hasDisplayablePrice == true, "latest trade alone is displayable")
        check(snapshotOnly?.chartMove(through: 0) == nil, "latest trade alone does not imply a chart change")
        let refresh = #""as_of":"2026-11-20T21:15:00Z","price":105.5,"change":5.5,"change_percent":5.5"#
        let quoteRefresh = decodes(payload(#"\#(head),"status":"available",\#(feed),\#(refresh),"points":[]"#))
        let retained = full.flatMap { quoteRefresh?.retainingChart(from: $0) }
        check(retained?.points == full?.points && retained?.asOf == quoteRefresh?.asOf && retained?.price?.value == Decimal(string: "105.5"),
              "retaining bars preserves their date while using the independently verified newer quote")
        check(retained?.chartMove(through: 2) == fullMove && retained?.changePercent?.value == Decimal(string: "5.5"),
              "retained bars and refreshed quote keep separate comparison bases")
        check(full.flatMap { $0.retainingChart(from: $0) } == nil, "a refresh with bars always keeps its own chart")
        let otherFeed = decodes(payload(#"\#(head),"status":"available","feed":"Another feed",\#(refresh),"points":[]"#))
        check(full.flatMap { otherFeed?.retainingChart(from: $0) } == nil, "a changed feed never reuses earlier bars")
        let dayHead = head.replacingOccurrences(of: "\"1M\"", with: "\"1D\"")
        let dayChart = decodes(payload(#"\#(dayHead),"status":"available",\#(feed),\#(snapshot),\#(points)"#), range: .day)
        let sameDay = decodes(payload(#"\#(dayHead),"status":"available",\#(feed),\#(refresh),"points":[]"#), range: .day)
        let nextDay = decodes(payload(#"\#(dayHead),"status":"available",\#(feed),\#(refresh.replacingOccurrences(of: "2026-11-20", with: "2026-11-23")),"points":[]"#), range: .day)
        check(dayChart.flatMap { sameDay?.retainingChart(from: $0) } != nil, "a same-day quote can retain a temporary intraday gap")
        check(dayChart.flatMap { nextDay?.retainingChart(from: $0) } == nil, "a new market day must not inherit yesterday's intraday chart")
        check(full.flatMap { sameDay?.retainingChart(from: $0) } == nil, "never retain bars from another range")
        let empty = decodes(payload(#"\#(head),"status":"available",\#(feed),\#(noSnapshot),"points":[]"#))
        check(empty?.hasDisplayablePrice == false, "nothing priced is not displayable")

        // A price without its trade time is dropped; a change without its price is dropped.
        let untimed = decodes(payload(#"\#(head),"status":"available",\#(feed),"as_of":null,"price":104.5,"change":4.5,"change_percent":4.5,\#(points)"#))
        check(untimed?.price == nil && untimed?.change == nil && untimed?.changePercent == nil, "untimed price and change dropped")
        check(untimed?.points.count == 3, "chart kept when the price is dropped")
        let orphanChange = decodes(payload(#"\#(head),"status":"available",\#(feed),"as_of":"2026-11-20T21:00:00Z","price":null,"change":1.0,"change_percent":1.0,\#(points)"#))
        check(orphanChange?.change == nil && orphanChange?.asOf == nil, "change without price dropped")

        // not_configured and unavailable keep nothing priced.
        let notConfigured = decodes(payload(#"\#(head),"status":"not_configured","feed":null,\#(noSnapshot),"points":[]"#))
        check(notConfigured?.availability == .notConfigured && notConfigured?.hasDisplayablePrice == false, "not configured decodes as its own state")
        let unavailable = decodes(payload(#"\#(head),"status":"unavailable",\#(feed),\#(snapshot),\#(points)"#))
        check(unavailable?.availability == .unavailable(reason: nil), "unavailable state")
        check(unavailable?.price == nil && unavailable?.points.isEmpty == true, "unavailable drops any priced fields")

        // Rejections: never repaired, never shown.
        let ok = #""status":"available",\#(feed),\#(snapshot),\#(points)"#
        check(rejects(payload(#"\#(head),\#(ok)"#), .mismatchedTicker, symbol: "AAPL"), "other ticker rejected")
        check(rejects(payload(#"\#(head),\#(ok)"#), .mismatchedRange, range: .day), "other range rejected")
        check(rejects(payload(head.replacingOccurrences(of: "\"USD\"", with: "\"usd\"") + "," + ok), .invalidCurrency), "bad currency rejected")
        check(rejects(payload(#"\#(head),"status":"available","feed":null,\#(snapshot),\#(points)"#), .missingFeed), "priced data without a feed rejected")
        check(rejects(payload(#"\#(head),"status":"available","feed":"  ",\#(noSnapshot),\#(points)"#), .missingFeed), "blank feed rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),"as_of":"2026-11-20","price":1,"change":null,"change_percent":null,"points":[]"#), .invalidTimestamp), "date-only as_of rejected")
        check(rejects(payload(#"\#(head),"status":"stale",\#(feed),\#(noSnapshot),"points":[]"#), .invalidStatus), "unknown status rejected")
        check(decodes(payload(#"\#(head),\#(feed),\#(snapshot),\#(points)"#)) == nil, "missing status rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),\#(noSnapshot),"points":[{"time":"2026-11-19T21:00:00Z","price":1},{"time":"2026-11-18T21:00:00Z","price":2}]"#), .invalidPoints), "descending points rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),\#(noSnapshot),"points":[{"time":"2026-11-19T21:00:00Z","price":1},{"time":"2026-11-19T21:00:00Z","price":2}]"#), .invalidPoints), "duplicate times rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),\#(noSnapshot),"points":[{"time":"2026-11-19T21:00:00Z","price":0}]"#), .invalidPoints), "zero point price rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),"as_of":"2026-11-20T21:00:00Z","price":-3,"change":null,"change_percent":null,"points":[]"#), .invalidNumber), "negative price rejected")
        check(rejects(payload(#"\#(head),"status":"available",\#(feed),"as_of":"2026-11-20T21:00:00Z","price":"1e3","change":null,"change_percent":null,"points":[]"#), .invalidNumber), "exponent text rejected")

        // Scrub: nearest genuine point, ties to the earlier one, empty is nil.
        if let snapshot = full {
            let p = snapshot.points
            check(MarketScrub.nearestIndex(to: p[0].time.addingTimeInterval(-9_999), in: p) == 0, "before first → first")
            check(MarketScrub.nearestIndex(to: p[2].time.addingTimeInterval(9_999), in: p) == 2, "after last → last")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(30_000), in: p) == 1, "nearer to middle → middle")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(43_200), in: p) == 1, "exact tie → earlier")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(50_000), in: p) == 2, "nearer to last → last")
            let comparison = p.map { MarketBenchmark.Point(time: $0.time, stockChange: 0, benchmarkChange: 0) }
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(43_200), in: comparison, time: \.time) == 1,
                  "benchmark chart uses the same tie policy")
            let extremes = MarketScrub.extremes(p)
            check(extremes?.low.price.value == Decimal(string: "99.875") && extremes?.high.price.value == Decimal(string: "101.5"), "extremes are genuine points")
        }
        check(MarketScrub.nearestIndex(to: .now, in: []) == nil, "no points → no selection")

        // Time label carries its zone.
        let chicago = TimeZone(identifier: "America/Chicago")!
        let label = MarketFormat.instant(MarketSnapshotValidator.instant("2026-11-20T21:00:00Z")!, range: .day, timeZone: chicago, locale: us)
        check(label.hasPrefix("Nov 20, 2026") && label.hasSuffix("CST"), "instant label has date and zone: \(label)")

        print("Company market checks: \(passed) passed, \(failures) failed. Authored synthetic data only.")
        exit(failures == 0 ? 0 : 1)
    }

    static func checkPortfolioPriceChanges() {
        func quote(_ ticker: String, _ day: String, price: String = "100", change: String = "2",
                   currency: String = "USD") -> MarketSnapshot {
            let data = payload(#""ticker":"\#(ticker)","currency":"\#(currency)","range":"1D","status":"available","feed":"Authored IEX","as_of":"\#(day)","price":\#(price),"change":\#(change),"points":[]"#)
            return decodes(data, symbol: ticker, range: .day)!
        }
        func held(_ ticker: String, shares: Decimal, quote: MarketSnapshot?, venue: String = "XNAS") -> PortfolioPriceChanges.Holding {
            .init(id: ticker + "@" + venue, symbol: ticker, shares: shares, quote: quote)
        }
        let latest = "2026-11-23T21:00:00Z"
        let alpha = quote("GOOG", latest)
        let apple = quote("AAPL", latest, change: "-1.25")
        let values = PortfolioPriceChanges.estimate([
            held("GOOG", shares: 5, quote: alpha), held("GOOG", shares: -2, quote: alpha),
            held("AAPL", shares: 4, quote: apple),
            held("GOOGL", shares: 1, quote: quote("GOOGL", latest, change: "0.5")),
            held("NVDA", shares: 20, quote: quote("NVDA", "2026-11-20T21:00:00Z")),
            held("TSM", shares: 4, quote: quote("TSM", latest, currency: "CAD")),
            held("AMZN", shares: 1, quote: quote("NVDA", latest))
        ])
        check(values?.marketDay == "2026-11-23", "same Eastern market day")
        check(values?.impact == 1.5 && values?.included == 4, "exact net day move at current shares")
        check(values?.drivers.map(\.symbol) == ["GOOG", "AAPL", "GOOGL"], "distinct share classes ordered by absolute impact")
        check(values?.drivers.map(\.amount) == [6, -5, 0.5], "short shares and declining price contributions are signed")
        check(values?.drivers.map(\.openingExposure) == [686, 405, 99.5] && values?.openingExposure == 1190.5,
              "the denominator includes only covered lots and uses absolute short exposure")
        let short = PortfolioPriceChanges.estimate([held("GOOG", shares: -2, quote: alpha)])
        check(short?.impact == -4 && short?.openingExposure == 196, "rising quotes produce losses against positive short exposure")
        check(values?.drivers.first?.feed == "Authored IEX", "quote attribution stays on the contributing stock")
        check(PortfolioPriceChanges.estimate([
            held("NVDA", shares: 5, quote: quote("NVDA", "2026-11-20T21:00:00Z")),
            held("AAPL", shares: 1, quote: quote("AAPL", latest, change: "null"))
        ]) == nil, "never promotes stale prices when current prior close is missing")
        check(PortfolioPriceChanges.estimate([
            held("AAPL", shares: 5, quote: apple), held("AAPL", shares: 6, quote: quote("AAPL", latest))
        ]) == nil, "conflicting copies of the same venue quote do not count")
    }
}

import Foundation

// Authored-fixture checks for App/CompanyMarket.swift. Every payload is hand-written
// SYNTHETIC TEST DATA under fictional values; none is a price for any company.

@main
struct CompanyMarketCheck {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passed = 0

    static func check(_ condition: Bool, _ name: String) {
        if condition { passed += 1 } else { failures += 1; print("FAIL: \(name)") }
    }

    static func payload(_ fields: String) -> Data { Data("{\(fields)}".utf8) }
    static let head = #""ticker":"NVDA","currency":"USD","range":"1M","feed":"Synthetic test feed","as_of":"2026-11-20T21:00:00Z","session":"regular""#
    static let points = #""points":[{"time":"2026-11-18T21:00:00Z","price":"100.10"},{"time":"2026-11-19T21:00:00Z","price":101.5},{"time":"2026-11-20T21:00:00Z","price":"99.875"}]"#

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

        // Available response: exact values, string and number forms, ascending points.
        let full = decodes(payload(#"\#(head),"status":"available","price":"99.875","change":"-0.225","change_percent":"-0.22",\#(points)"#))
        check(full != nil, "valid response decodes")
        check(full?.price?.value == Decimal(string: "99.875"), "price is exact")
        check(full?.price?.scale == 3, "price keeps its delivered precision")
        check(full?.points.count == 3, "all points kept")
        check(full?.points[1].price.value == Decimal(string: "101.5"), "JSON number read through its exact text")
        check(full?.hasDisplayablePrice == true, "available response is displayable")
        check(full.map { MarketFormat.money($0.price!, currency: "USD", locale: us) } == "$99.875", "money keeps three decimals")
        check(full.map { MarketFormat.money($0.change!, currency: "USD", signed: true, locale: us) } == "-$0.225", "signed negative change")
        check(full.map { MarketFormat.percent($0.changePercent!, locale: us) } == "-0.22%", "percent in percent units")
        check(MarketFormat.money(try! MarketDecimal("12"), currency: "USD", signed: true, locale: us) == "+$12.00", "signed positive change, two decimals minimum")
        let split = MarketFormat.splitFraction("$1,234.56", locale: us)
        check(split.whole == "$1,234" && split.fraction == ".56", "fraction split for display weight")
        check(MarketFormat.splitFraction("¥1,234", locale: us).fraction == "", "no fraction stays whole")
        check(MarketFormat.splitFraction("1.234,56 €", locale: Locale(identifier: "de_DE")) == ("1.234", ",56 €"), "locale decimal separator")
        check(MarketFormat.session("after_hours") == "After hours", "session label")
        check(MarketFormat.session(nil) == nil, "absent session stays absent")

        // Honest unavailable answer keeps nothing priced.
        let unavailable = decodes(payload(#"\#(head),"status":"unavailable","reason":"No licensed history","price":"5",\#(points)"#))
        check(unavailable?.hasDisplayablePrice == false, "unavailable is not displayable")
        check(unavailable?.price == nil && unavailable?.points.isEmpty == true, "unavailable drops any priced fields")
        check(unavailable?.availability == .unavailable(reason: "No licensed history"), "unavailable reason kept")

        // A change without its price is dropped; a chart without a price is still genuine.
        let chartOnly = decodes(payload(#"\#(head),"change":"1.00",\#(points)"#))
        check(chartOnly?.change == nil && chartOnly?.price == nil, "change without price dropped")
        check(chartOnly?.hasDisplayablePrice == true, "points alone are displayable")
        let empty = decodes(payload(#"\#(head),"status":"available","points":[]"#))
        check(empty?.hasDisplayablePrice == false, "no price and no points is not displayable")

        // Rejections: never repaired, never shown.
        check(rejects(payload(#"\#(head),\#(points)"#), .mismatchedTicker, symbol: "AAPL"), "other ticker rejected")
        check(rejects(payload(#"\#(head),\#(points)"#), .mismatchedRange, range: .day), "other range rejected")
        check(rejects(payload(head.replacingOccurrences(of: "\"USD\"", with: "\"usd\"") + "," + points), .invalidCurrency), "bad currency rejected")
        check(rejects(payload(head.replacingOccurrences(of: "Synthetic test feed", with: " ") + "," + points), .missingFeed), "blank feed rejected")
        check(rejects(payload(head.replacingOccurrences(of: "2026-11-20T21:00:00Z", with: "2026-11-20") + "," + points), .invalidTimestamp), "date-only as_of rejected")
        check(rejects(payload(#"\#(head),"status":"stale""#), .invalidStatus), "unknown status rejected")
        check(rejects(payload(#"\#(head),"points":[{"time":"2026-11-19T21:00:00Z","price":"1"},{"time":"2026-11-18T21:00:00Z","price":"2"}]"#), .invalidPoints), "descending points rejected")
        check(rejects(payload(#"\#(head),"points":[{"time":"2026-11-19T21:00:00Z","price":"1"},{"time":"2026-11-19T21:00:00Z","price":"2"}]"#), .invalidPoints), "duplicate times rejected")
        check(rejects(payload(#"\#(head),"points":[{"time":"2026-11-19T21:00:00Z","price":"0"}]"#), .invalidPoints), "zero point price rejected")
        check(rejects(payload(#"\#(head),"price":"-3""#), .invalidNumber), "negative price rejected")
        check(rejects(payload(#"\#(head),"price":"1e3""#), .invalidNumber), "exponent text rejected")
        check(rejects(payload(#"\#(head),"price":"12.5abc""#), .invalidNumber), "malformed number rejected")

        // Scrub: nearest genuine point, ties to the earlier one, empty is nil.
        if let snapshot = full {
            let p = snapshot.points
            check(MarketScrub.nearestIndex(to: p[0].time.addingTimeInterval(-9_999), in: p) == 0, "before first → first")
            check(MarketScrub.nearestIndex(to: p[2].time.addingTimeInterval(9_999), in: p) == 2, "after last → last")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(30_000), in: p) == 1, "nearer to middle → middle")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(43_200), in: p) == 1, "exact tie → earlier")
            check(MarketScrub.nearestIndex(to: p[1].time.addingTimeInterval(50_000), in: p) == 2, "nearer to last → last")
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
}

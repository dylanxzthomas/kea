import Foundation

// Company market data — the decoded, validated shape of one price response.
//
// Expected additive read (owned by the integration/backend lane, not yet confirmed):
//   GET /v1/owner/market/{symbol}?range=1D|1W|1M|3M|1Y
// Nothing here performs a request. A response that fails validation is never shown: the
// screen states that the price couldn't be verified instead. No value is estimated,
// interpolated or carried over from another company, range or feed.

enum MarketRange: String, CaseIterable, Codable, Identifiable, Sendable {
    case day = "1D", week = "1W", month = "1M", quarter = "3M", year = "1Y"

    var id: String { rawValue }

    /// Spoken and written-out label; the compact control shows `rawValue`.
    var spoken: String {
        switch self {
        case .day: "1 day"
        case .week: "1 week"
        case .month: "1 month"
        case .quarter: "3 months"
        case .year: "1 year"
        }
    }
}

/// A decimal from the feed with its exact written form. JSON numbers are read through their
/// shortest round-trip text so `123.45` stays `123.45`.
struct MarketDecimal: Decodable, Equatable, Sendable {
    let value: Decimal
    /// Digits after the decimal point as delivered (never fewer than the feed sent).
    let scale: Int

    init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")) else {
            throw MarketDataError.invalidNumber
        }
        self.value = value
        self.scale = trimmed.split(separator: ".", maxSplits: 1).dropFirst().first?.count ?? 0
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            try self.init(text)
        } else {
            let number = try container.decode(Double.self)
            guard number.isFinite else { throw MarketDataError.invalidNumber }
            try self.init(String(number))
        }
    }

    var double: Double { NSDecimalNumber(decimal: value).doubleValue }
}

enum MarketDataError: Error, Equatable, LocalizedError {
    case invalidNumber
    case mismatchedTicker
    case mismatchedRange
    case invalidCurrency
    case missingFeed
    case invalidTimestamp
    case invalidPoints
    case invalidStatus

    var errorDescription: String? {
        switch self {
        case .mismatchedTicker, .mismatchedRange: "The price response was for a different request."
        default: "The price response couldn't be verified."
        }
    }
}

struct MarketSnapshot: Equatable, Sendable {
    struct Point: Equatable, Sendable, Identifiable {
        let time: Date
        let timeText: String
        let price: MarketDecimal
        var id: Date { time }
    }

    enum Availability: Equatable, Sendable {
        case available
        /// The feed answered honestly that it has nothing to show, optionally saying why.
        case unavailable(reason: String?)
    }

    let ticker: String
    let currency: String
    let range: MarketRange
    let feed: String
    let asOf: Date
    let asOfText: String
    let session: String?
    let price: MarketDecimal?
    let change: MarketDecimal?
    /// Percent units as delivered (1.25 means 1.25 %). To be confirmed with the API owner.
    let changePercent: MarketDecimal?
    let points: [Point]
    let availability: Availability

    var hasDisplayablePrice: Bool {
        if case .unavailable = availability { return false }
        return price != nil || !points.isEmpty
    }
}

/// Wire shape. Field names follow the expected snake_case contract.
private struct MarketWire: Decodable {
    struct Point: Decodable { let time: String; let price: MarketDecimal }
    let ticker: String
    let currency: String
    let range: String
    let feed: String
    let asOf: String
    let session: String?
    let status: String?
    let reason: String?
    let price: MarketDecimal?
    let change: MarketDecimal?
    let changePercent: MarketDecimal?
    let points: [Point]?

    enum CodingKeys: String, CodingKey {
        case ticker, currency, range, feed, session, status, reason, price, change, points
        case asOf = "as_of"
        case changePercent = "change_percent"
    }
}

enum MarketSnapshotValidator {
    static let maximumPoints = 5_000

    /// Decodes and checks one response against the exact request. Throws rather than repair.
    static func decode(_ data: Data, symbol: String, range: MarketRange) throws -> MarketSnapshot {
        let wire = try JSONDecoder().decode(MarketWire.self, from: data)
        guard wire.ticker.uppercased() == symbol.uppercased() else { throw MarketDataError.mismatchedTicker }
        guard wire.range == range.rawValue else { throw MarketDataError.mismatchedRange }
        guard wire.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else { throw MarketDataError.invalidCurrency }
        let feed = wire.feed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feed.isEmpty else { throw MarketDataError.missingFeed }
        guard let asOf = instant(wire.asOf) else { throw MarketDataError.invalidTimestamp }

        let availability: MarketSnapshot.Availability
        switch wire.status?.lowercased() {
        case nil, "available", "ok": availability = .available
        case "unavailable":
            let reason = wire.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            availability = .unavailable(reason: reason?.isEmpty == false ? reason : nil)
        default: throw MarketDataError.invalidStatus
        }

        if case .unavailable = availability {
            // Nothing priced is kept from an unavailable answer.
            return MarketSnapshot(ticker: symbol.uppercased(), currency: wire.currency, range: range, feed: feed,
                                  asOf: asOf, asOfText: wire.asOf, session: wire.session, price: nil, change: nil,
                                  changePercent: nil, points: [], availability: availability)
        }

        let raw = wire.points ?? []
        guard raw.count <= maximumPoints else { throw MarketDataError.invalidPoints }
        var points: [MarketSnapshot.Point] = []
        points.reserveCapacity(raw.count)
        for item in raw {
            guard let time = instant(item.time), item.price.value > 0 else { throw MarketDataError.invalidPoints }
            if let last = points.last, time <= last.time { throw MarketDataError.invalidPoints }
            points.append(.init(time: time, timeText: item.time, price: item.price))
        }
        if let price = wire.price, price.value <= 0 { throw MarketDataError.invalidNumber }
        // A change without the price it describes cannot be read honestly.
        let change = wire.price == nil ? nil : wire.change
        let percent = wire.price == nil ? nil : wire.changePercent
        return MarketSnapshot(ticker: symbol.uppercased(), currency: wire.currency, range: range, feed: feed,
                              asOf: asOf, asOfText: wire.asOf, session: wire.session, price: wire.price,
                              change: change, changePercent: percent, points: points, availability: .available)
    }

    /// Instants only: a date without a time cannot timestamp a price.
    static func instant(_ text: String) -> Date? {
        guard text.count > 10 else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

// MARK: - Presentation helpers (Foundation only, so they can be checked off-device)

enum MarketFormat {
    /// Currency amount with at least two and at most the delivered fraction digits.
    static func money(_ amount: MarketDecimal, currency: String, signed: Bool = false, locale: Locale = .current) -> String {
        let digits = max(2, min(amount.scale, 6))
        var style = Decimal.FormatStyle.Currency(code: currency, locale: locale).precision(.fractionLength(digits))
        if signed { style = style.sign(strategy: .always()) }
        return amount.value.formatted(style)
    }

    /// Splits "$1,234.56" into "$1,234" and ".56" for display weight only. Text without a
    /// decimal separator stays whole.
    static func splitFraction(_ text: String, locale: Locale = .current) -> (whole: String, fraction: String) {
        let separator = locale.decimalSeparator ?? "."
        guard let range = text.range(of: separator, options: .backwards) else { return (text, "") }
        return (String(text[..<range.lowerBound]), String(text[range.lowerBound...]))
    }

    static func percent(_ amount: MarketDecimal, locale: Locale = .current) -> String {
        let digits = max(2, min(amount.scale, 4))
        let style = Decimal.FormatStyle(locale: locale).precision(.fractionLength(digits)).sign(strategy: .always())
        return amount.value.formatted(style) + "%"
    }

    static func session(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "regular", "open": return "Regular session"
        case "pre", "premarket", "pre_market", "pre-market": return "Pre-market"
        case "post", "after_hours", "afterhours", "post_market", "after-hours": return "After hours"
        case "closed": return "Market closed"
        default: return raw.prefix(1).uppercased() + raw.dropFirst().replacingOccurrences(of: "_", with: " ")
        }
    }

    /// One instant with its zone, so a price time is never read as local when it isn't.
    static func instant(_ date: Date, range: MarketRange, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = range == .year ? .none : .short
        let zone = range == .year ? "" : " " + (timeZone.abbreviation(for: date) ?? timeZone.identifier)
        return formatter.string(from: date) + zone
    }
}

enum MarketScrub {
    /// Index of the point closest in time to `date`. Points are strictly ascending.
    static func nearestIndex(to date: Date, in points: [MarketSnapshot.Point]) -> Int? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].time < date { low = mid + 1 } else { high = mid }
        }
        if low > 0, abs(points[low - 1].time.timeIntervalSince(date)) <= abs(points[low].time.timeIntervalSince(date)) {
            return low - 1
        }
        return low
    }

    /// The range's genuine extremes, for the chart scale and the spoken summary.
    static func extremes(_ points: [MarketSnapshot.Point]) -> (low: MarketSnapshot.Point, high: MarketSnapshot.Point)? {
        guard let low = points.min(by: { $0.price.value < $1.price.value }),
              let high = points.max(by: { $0.price.value < $1.price.value }) else { return nil }
        return (low, high)
    }
}

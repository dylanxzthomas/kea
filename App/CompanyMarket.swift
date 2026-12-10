//
//  CompanyMarket.swift
//  Kea
//
//  Company market data, Foundation only: the validated price snapshot (`MarketSnapshot`) from
//  `owner/v1/market` and `owner/v1/quotes`, the benchmark comparison (`MarketBenchmark`),
//  watchlist movers, the price effect on holdings (`PortfolioPriceChanges`), filing markers on the
//  chart and formatting/scrub helpers. Views are in CompanyMarketViews.swift.
//  Design: docs/design/company-research.md
//

import Foundation

// Company market data — the decoded, validated shape of one price response.
//
// Confirmed additive read (integration owner, November 22):
//   GET /owner/v1/market/{ticker}?range=1D|1W|1M|3M|1Y   (same session and origin as Financials)
// status is available | not_configured | unavailable. feed, as_of, session, price, change and
// change_percent are nullable; prices are JSON numbers; change is the latest single-exchange
// trade vs. the previous daily close, independent of the chart range; change_percent is in
// percent units. Chart points and the latest-trade snapshot can each be missing on their own.
// Nothing here performs a request. A response that fails validation is never shown, and no
// value is estimated, interpolated or carried over from another company, range or feed.

/// The chart ranges the market route accepts.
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

/// A decimal from the feed, kept in base 10 through validation and price formatting.
struct MarketDecimal: Decodable, Equatable, Sendable {
    let value: Decimal
    /// Digits after the decimal point as delivered (never fewer than the feed sent).
    let scale: Int

    fileprivate init(cents: Int) {
        self.init(value: Decimal(cents) / 100, scale: 2)
    }

    fileprivate init(value: Decimal, scale: Int) {
        self.value = value
        self.scale = scale
    }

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
            let number = try container.decode(Decimal.self)
            guard !number.isNaN else { throw MarketDataError.invalidNumber }
            try self.init(NSDecimalNumber(decimal: number).stringValue)
        }
    }

    var double: Double { NSDecimalNumber(decimal: value).doubleValue }
}

/// Why a market response was rejected during validation.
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

/// This private desk has no market path for the request (an older server, or a listing whose market
/// identity it can't confirm). Shown as the compact no-price state, never as a failure or a price.
struct MarketPathUnavailable: Error, Equatable {}

/// One validated price response for one ticker and range: latest trade, change against the
/// previous close, chart points and availability.
struct MarketSnapshot: Equatable, Sendable {
    struct Point: Equatable, Sendable, Identifiable {
        let time: Date
        let timeText: String
        let price: MarketDecimal
        var id: Date { time }
    }

    enum Availability: Equatable, Sendable {
        case available
        /// No market feed is set up on the private service: the same compact state as no feed.
        case notConfigured
        /// The feed answered honestly that it has nothing to show, optionally saying why.
        case unavailable(reason: String?)
    }

    let ticker: String
    let currency: String
    let range: MarketRange
    /// Display name of the feed, e.g. "Alpaca IEX". Present whenever anything priced is kept.
    let feed: String?
    /// Time of the latest trade. Present whenever `price` is.
    let asOf: Date?
    let asOfText: String?
    /// Shown only as delivered; open or closed is never inferred from a timestamp.
    let session: String?
    let price: MarketDecimal?
    /// Latest trade vs. the previous daily close. Never tied to the chart range.
    let change: MarketDecimal?
    /// Percent units as delivered (4.5 means 4.5 %).
    let changePercent: MarketDecimal?
    let points: [Point]
    let availability: Availability

    var hasDisplayablePrice: Bool {
        guard availability == .available else { return false }
        return price != nil || !points.isEmpty
    }

    struct ChartMove: Equatable {
        let amount: MarketDecimal
        /// Percent units, measured from the first available bar for this range.
        let percent: Decimal
    }

    func chartMove(through index: Int) -> ChartMove? {
        guard availability == .available, points.count >= 2, points.indices.contains(index),
              let first = points.first else { return nil }
        let selected = points[index]
        guard first.price.value > 0, selected.price.value > 0 else { return nil }
        let amount = selected.price.value - first.price.value
        let percent = amount / first.price.value * 100
        guard !amount.isNaN, !percent.isNaN else { return nil }
        return ChartMove(amount: .init(value: amount, scale: max(first.price.scale, selected.price.scale)), percent: percent)
    }

    func sharesSeries(with prior: Self) -> Bool {
        ticker == prior.ticker && currency == prior.currency && range == prior.range && feed == prior.feed
    }

    /// A quote can update independently of its bars. Never carry an intraday chart into a new exchange day.
    func retainingChart(from prior: Self) -> Self? {
        guard availability == .available, prior.availability == .available, sharesSeries(with: prior),
              price != nil, let asOf, points.isEmpty, prior.points.count >= 2, let last = prior.points.last else { return nil }
        if range == .day {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = MarketFormat.exchangeZone
            guard calendar.isDate(asOf, inSameDayAs: last.time) else { return nil }
        }
        return Self(ticker: ticker, currency: currency, range: range, feed: feed, asOf: asOf, asOfText: asOfText,
                    session: session, price: price, change: change, changePercent: changePercent,
                    points: prior.points, availability: availability)
    }
}

/// A stock's percent change against SPY or QQQ over the same range, paired only on timestamps
/// both series report, from the same feed and currency. Init fails otherwise.
struct MarketBenchmark: Equatable {
    enum Fund: String, CaseIterable, Identifiable {
        case spy = "SPY"
        case qqq = "QQQ"

        var id: String { rawValue }
        var index: String { self == .spy ? "S&P 500" : "Nasdaq-100" }
        var label: String { "\(index) · \(rawValue)" }
    }

    struct Point: Identifiable, Equatable {
        let time: Date
        let stockChange: Decimal
        let benchmarkChange: Decimal
        var id: Date { time }
    }

    let points: [Point]
    let benchmark: Fund

    init?(stock: MarketSnapshot, fund: MarketSnapshot, benchmark: Fund = .spy) {
        guard stock.ticker != benchmark.rawValue, fund.ticker == benchmark.rawValue,
              stock.availability == .available, fund.availability == .available,
              stock.range == fund.range, stock.currency == fund.currency,
              let feed = stock.feed, feed == fund.feed else { return nil }
        let fundPrices = Dictionary(fund.points.map { ($0.time, $0.price.value) }, uniquingKeysWith: { first, _ in first })
        let paired = stock.points.compactMap { point -> (Date, Decimal, Decimal)? in
            guard let fundPrice = fundPrices[point.time] else { return nil }
            return (point.time, point.price.value, fundPrice)
        }
        guard paired.count >= 2, let first = paired.first, first.1 > 0, first.2 > 0 else { return nil }
        self.benchmark = benchmark
        points = paired.map { time, stockPrice, fundPrice in
            Point(time: time, stockChange: (stockPrice / first.1 - 1) * 100,
                  benchmarkChange: (fundPrice / first.2 - 1) * 100)
        }
    }
}

/// Fixed fictional USD prices used by the sample experience. Overlapping ranges share the
/// same price at the same instant. No network, local clock or user's holdings are inputs.
enum SampleMarketSeries {
    static let end = Date(timeIntervalSince1970: 1_743_192_000)
    static func snapshot(symbol: String, range: MarketRange) -> MarketSnapshot {
        let seed = symbol.uppercased().utf8.reduce(17) { ($0 * 31 + Int($1)) % 65_521 }
        let base = Double(2_700 + seed % 24_000)
        let phase = Double(seed % 360) * .pi / 180
        func cents(daysAgo d: Double) -> Int {
            let movement = 0.08 * sin(phase + d / 30) + 0.022 * sin(2 * phase + d / 5)
                + 0.009 * sin(phase + 8 * d) + 0.004 * sin(phase + 91 * d)
            return Int((base * (1 + movement)).rounded())
        }
        let (days, intervals): (Double, Int) = switch range {
        case .day: (6.5 / 24, 78)
        case .week: (7, 56)
        case .month: (30, 60)
        case .quarter: (90, 90)
        case .year: (365, 183)
        }
        let iso = ISO8601DateFormatter()
        let points: [MarketSnapshot.Point] = (0...intervals).map { index in
            let d = days * Double(intervals - index) / Double(intervals)
            let t = end.addingTimeInterval(-d * 86_400)
            return .init(time: t, timeText: iso.string(from: t), price: MarketDecimal(cents: cents(daysAgo: d)))
        }
        let current = cents(daysAgo: 0), previous = cents(daysAgo: 1)
        let delta = current - previous
        let percentHundredths = Int((10_000 * Double(delta) / Double(previous)).rounded())
        return .init(ticker: symbol.uppercased(), currency: "USD", range: range, feed: "Kea fictional sample",
                     asOf: end, asOfText: iso.string(from: end), session: nil,
                     price: MarketDecimal(cents: current), change: MarketDecimal(cents: delta),
                     changePercent: MarketDecimal(cents: percentHundredths), points: points, availability: .available)
    }
}

/// Wire shape. Decoded with snake_case conversion (`as_of` → `asOf`), the same strategy as the
/// private client, so this struct is shared by the client read and the fixture checks.
struct MarketWire: Decodable {
    struct Point: Decodable { let time: String; let price: MarketDecimal }
    let ticker: String
    let currency: String
    let range: String
    let feed: String?
    let asOf: String?
    let session: String?
    let status: String
    let reason: String?
    let price: MarketDecimal?
    let change: MarketDecimal?
    let changePercent: MarketDecimal?
    let points: [Point]?

}

/// A batch of latest USD quotes (market-quote-batch-v1) for several tickers, in request order.
struct MarketQuoteBatch: Decodable {
    let schemaVersion: String
    let quotes: [MarketWire]

    func snapshots(for tickers: [String], now: Date) throws -> [MarketSnapshot] {
        guard schemaVersion == "market-quote-batch-v1", quotes.map(\.ticker) == tickers else { throw MarketDataError.mismatchedTicker }
        return try zip(tickers, quotes).map { ticker, wire in
            guard wire.points?.isEmpty ?? true, wire.currency == "USD" else { throw MarketDataError.invalidPoints }
            let snapshot = try MarketSnapshotValidator.validate(wire, symbol: ticker, range: .day)
            if snapshot.availability == .available {
                guard snapshot.price != nil, let asOf = snapshot.asOf, asOf <= now.addingTimeInterval(300) else { throw MarketDataError.invalidTimestamp }
            }
            return snapshot
        }
    }
}

/// Picks the watchlist's biggest movers (up to 4) by absolute percent change, using only quotes
/// from the newest Eastern-time market day.
enum WatchlistMarketRanking {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func marketDay(_ date: Date) -> String? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Compare latest moves from the same Eastern market day so stale securities stay out of the ranked rows.
    static func movers(_ quotes: [MarketSnapshot]) -> [MarketSnapshot] {
        let priced = quotes.filter { $0.availability == .available && $0.price != nil && $0.changePercent != nil }
        guard let newest = priced.compactMap(\.asOf).max() else { return [] }
        let current = priced.filter { $0.asOf.map { calendar.isDate($0, inSameDayAs: newest) } ?? false }
        return Array(current.sorted { left, right in
            let x = abs(left.changePercent?.value ?? 0), y = abs(right.changePercent?.value ?? 0)
            return x == y ? left.ticker < right.ticker : x > y
        }.prefix(4))
    }
}

/// The effect of each reported price move on today's held shares. Account transfers, trades and
/// fees have independent clocks and are outside a quoted price comparison.
struct PortfolioPriceChanges: Equatable {
    struct Holding {
        let id: String
        let symbol: String
        let shares: Decimal
        let quote: MarketSnapshot?
    }

    struct Driver: Equatable, Identifiable {
        let id: String
        let symbol: String
        let amount: Decimal
        let openingExposure: Decimal
        let trade: Date
        let feed: String
    }

    let marketDay: String
    let impact: Decimal
    let drivers: [Driver]
    let included: Int
    var openingExposure: Decimal { drivers.reduce(.zero) { $0 + $1.openingExposure } }

    static func estimate(_ holdings: [Holding]) -> Self? {
        let priced = holdings.compactMap { holding -> (Holding, MarketSnapshot, Date, String)? in
            guard let quote = holding.quote, quote.currency == "USD", quote.range == .day,
                  quote.availability == .available, (quote.price?.value ?? 0) > 0,
                  quote.ticker.replacingOccurrences(of: ".", with: "-") == holding.symbol.replacingOccurrences(of: ".", with: "-"),
                  let trade = quote.asOf, let day = WatchlistMarketRanking.marketDay(trade) else { return nil }
            return (holding, quote, trade, day)
        }
        guard let day = priced.map({ $0.3 }).max() else { return nil }
        let groups = Dictionary(grouping: priced.filter { $0.3 == day }) { $0.0.id }
        var count = 0
        var drivers: [Driver] = []
        for (id, rows) in groups {
            guard let first = rows.first, let feed = first.1.feed, let price = first.1.price?.value,
                  var move = first.1.change?.value, price - move > 0,
                  rows.allSatisfy({ $0.1 == first.1 && !$0.0.shares.isNaN }) else { continue }
            var shares = rows.reduce(Decimal.zero) { $0 + $1.0.shares }
            var amount = Decimal()
            guard !shares.isNaN, NSDecimalMultiply(&amount, &shares, &move, .plain) == .noError, !amount.isNaN else { continue }
            // Gross exposure keeps the baseline positive for shorts and offsetting lots.
            let grossShares = rows.reduce(Decimal.zero) { $0 + abs($1.0.shares) }
            let openingExposure = grossShares * (price - move)
            drivers.append(.init(id: id, symbol: first.0.symbol, amount: amount, openingExposure: openingExposure,
                                 trade: first.2, feed: feed))
            count += rows.count
        }
        guard !drivers.isEmpty else { return nil }
        let total = drivers.reduce(Decimal.zero) { $0 + $1.amount }
        guard !total.isNaN else { return nil }
        return Self(marketDay: day, impact: total, drivers: drivers.sorted { left, right in
            let a = abs(left.amount), b = abs(right.amount)
            return a == b ? left.id < right.id : a > b
        }, included: count)
    }
}

/// Turns a `MarketWire` into a `MarketSnapshot`, rejecting anything inconsistent.
enum MarketSnapshotValidator {
    /// The service returns 0–650 points per range.
    static let maximumPoints = 650

    /// Decodes and checks one response against the exact request. Throws rather than repair.
    static func decode(_ data: Data, symbol: String, range: MarketRange) throws -> MarketSnapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try validate(try decoder.decode(MarketWire.self, from: data), symbol: symbol, range: range)
    }

    /// Checks one decoded response against the exact request. Throws rather than repair.
    static func validate(_ wire: MarketWire, symbol: String, range: MarketRange) throws -> MarketSnapshot {
        guard wire.ticker.uppercased() == symbol.uppercased() else { throw MarketDataError.mismatchedTicker }
        guard wire.range == range.rawValue else { throw MarketDataError.mismatchedRange }
        guard wire.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else { throw MarketDataError.invalidCurrency }
        let feedText = wire.feed?.trimmingCharacters(in: .whitespacesAndNewlines)
        let feed = feedText?.isEmpty == false ? feedText : nil
        var asOf: Date?
        if let text = wire.asOf {
            guard let date = instant(text) else { throw MarketDataError.invalidTimestamp }
            asOf = date
        }
        let session = wire.session.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }

        let availability: MarketSnapshot.Availability
        switch wire.status {
        case "available": availability = .available
        case "not_configured": availability = .notConfigured
        case "unavailable":
            let reason = wire.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            availability = .unavailable(reason: reason?.isEmpty == false ? reason : nil)
        default: throw MarketDataError.invalidStatus
        }

        guard availability == .available else {
            // Nothing priced is kept from a not-configured or unavailable answer.
            return MarketSnapshot(ticker: symbol.uppercased(), currency: wire.currency, range: range, feed: feed,
                                  asOf: nil, asOfText: nil, session: nil, price: nil, change: nil,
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
        // A latest price is shown only with its trade time; a change only with the price it describes.
        let price = asOf == nil ? nil : wire.price
        let change = price == nil ? nil : wire.change
        let percent = price == nil ? nil : wire.changePercent
        // Every kept number names its feed.
        if (price != nil || !points.isEmpty) && feed == nil { throw MarketDataError.missingFeed }
        return MarketSnapshot(ticker: symbol.uppercased(), currency: wire.currency, range: range, feed: feed,
                              asOf: price == nil ? nil : asOf, asOfText: price == nil ? nil : wire.asOf,
                              session: session, price: price, change: change, changePercent: percent,
                              points: points, availability: .available)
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

/// Price, change, percent and time formatting for market views.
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

    /// Two decimals, the usual precision for a daily move (1.006 → "+1.01%").
    static func percent(_ amount: MarketDecimal, locale: Locale = .current) -> String {
        percent(amount.value, locale: locale)
    }

    static func percent(_ amount: Decimal, locale: Locale = .current) -> String {
        let style = Decimal.FormatStyle(locale: locale).precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))
        return amount.formatted(style) + "%"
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

extension MarketFormat {
    /// Daily bars start at midnight in New York, so their calendar day is read there; shown in
    /// the reader's zone they would land on the previous evening.
    static let exchangeZone = TimeZone(identifier: "America/New_York")!

    /// Label for one chart point: the bar's trading day for daily ranges, the bar's start time
    /// (with zone) for intraday ranges. Kept apart from the last-trade time.
    static func point(_ date: Date, range: MarketRange, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        switch range {
        case .month, .quarter, .year:
            formatter.timeZone = exchangeZone
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return "Close, " + formatter.string(from: date)
        case .day, .week:
            return instant(date, range: .day, timeZone: timeZone, locale: locale)
        }
    }
}

/// A filing drawn on the price chart at the time it was published, linked to the original.
struct MarketFilingMarker: Identifiable, Equatable {
    let id: String
    let label: String
    let publishedAt: String
    let chartTime: Date
    let source: URL

    static func visible(in snapshot: MarketSnapshot, company: ResearchCompany,
                        items: [OwnerFilingWatch.Item], now: Date = Date()) -> [Self] {
        guard snapshot.ticker == company.symbol, let issuer = UInt64(company.cik), issuer > 0,
              let first = snapshot.points.first?.time, let last = snapshot.points.last?.time, first < last else { return [] }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = MarketFormat.exchangeZone
        day.dateFormat = "yyyy-MM-dd"
        let isIntraday = snapshot.range == .day || snapshot.range == .week
        let tradingDays = Dictionary(snapshot.points.map { (day.string(from: $0.time), $0.time) },
                                     uniquingKeysWith: { first, _ in first })
        let prefix = "sec:\(company.cik):"
        var seen = Set<String>()
        let markers = items.compactMap { item -> Self? in
            let accession = String(item.eventId.dropFirst(prefix.count))
            guard item.eventId.hasPrefix(prefix),
                  accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  let published = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true), published <= now,
                  let url = URL(string: item.sourceUrl), url.scheme == "https", url.host == "www.sec.gov",
                  url.path.hasPrefix("/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/"),
                  let title = label(for: item), seen.insert(item.eventId).inserted else { return nil }
            let time: Date?
            if isIntraday {
                time = item.publishedAt.count > 10 && first <= published && published <= last ? published : nil
            } else {
                let filingDay = item.publishedAt.count == 10 ? item.publishedAt : day.string(from: published)
                time = tradingDays[filingDay]
            }
            guard let time else { return nil }
            return .init(id: item.eventId, label: title, publishedAt: item.publishedAt, chartTime: time, source: url)
        }
        return Array(markers.sorted { ($0.chartTime, $0.publishedAt, $0.id) > ($1.chartTime, $1.publishedAt, $1.id) }.prefix(4))
    }

    private static func label(for item: OwnerFilingWatch.Item) -> String? {
        if item.noticeKind == .earningsRelease { return "Earnings release" }
        switch item.form {
        case "10-Q": return "Quarterly report"
        case "10-K", "20-F": return "Annual report"
        default: return nil
        }
    }
}

/// Nearest-point lookup for touch scrubbing on charts.
enum MarketScrub {
    /// Index of the point closest in time to `date`. Points are strictly ascending.
    static func nearestIndex(to date: Date, in points: [MarketSnapshot.Point]) -> Int? {
        nearestIndex(to: date, in: points, time: \.time)
    }

    static func nearestIndex<Point>(to date: Date, in points: [Point], time: KeyPath<Point, Date>) -> Int? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid][keyPath: time] < date { low = mid + 1 } else { high = mid }
        }
        if low > 0, abs(points[low - 1][keyPath: time].timeIntervalSince(date)) <= abs(points[low][keyPath: time].timeIntervalSince(date)) {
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

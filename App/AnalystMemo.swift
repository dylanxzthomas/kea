//
//  AnalystMemo.swift
//  Kea
//
//  `AnalystMemo`: the decoded research memo for one company (rating, cases, reasons, risks,
//  conditions, sources, checks and drivers), read from `owner/v1/analyst-memo` or the Supabase
//  copy. `AnalystMemoFormat` formats its dates, percents and prices for display.
//  Used by AnalystMemoViews, AnalystLedgerViews and AnalystDeskStore.
//  Design: docs/design/analyst.md
//

import Foundation

/// One researched memo for a company, in the shape proposed for the research contract
/// (tasks/GPT-ANALYST-01-WIRING.md on the analyst branch). The rating and every return are
/// calculated by backend code from the analyst's stated cases; nothing here is computed on device
/// except formatting and day counts.
struct AnalystMemo: Decodable, Identifiable, Equatable {
    /// The share price at which the cases would offer this yearly return.
    struct TargetPrice: Decodable, Equatable {
        let target: Double
        let price: Double
    }

    /// A secondary view: the yearly return if the price reached the cases' value within this many years.
    struct HoldingPeriod: Decodable, Equatable, Identifiable {
        let years: Int
        let expectedAnnualReturn: Double
        var id: Int { years }
    }

    struct Claim: Decodable, Equatable {
        let text: String
        let citations: [String]
    }

    struct Condition: Decodable, Equatable, Identifiable {
        let condition: String
        let measure: String
        let threshold: String
        let checkBy: String
        let reportedIn: String?
        var id: String { checkBy + condition }
    }

    struct Case: Decodable, Equatable, Identifiable {
        let name: String
        let weight: Double
        let earningsGrowth: Double
        let returnOnNewInvestment: Double
        let advantageYears: Double
        /// The yearly return today's price offers if this case alone holds.
        let impliedReturn: Double?
        let revenue: String?
        let margin: String?
        let shareCount: String?
        let arithmetic: String?
        let citations: [String]
        var id: String { name }
        var title: String { name.prefix(1).uppercased() + name.dropFirst() }
    }

    struct Consensus: Decodable, Equatable {
        let view: String?
        let differs: Bool
        let how: String
        let citations: [String]
    }

    struct Source: Decodable, Equatable, Identifiable {
        let id: String
        let kind: String
        let document: String?
        let period: String?
        let filed: String?
        let quote: String?
        let claim: String?
        let corroboration: String?
        let urls: [String]?
        var isNews: Bool { kind == "news" }
        var isSingleSource: Bool { isNews && corroboration != "corroborated" }
    }

    struct DocumentRead: Decodable, Equatable, Identifiable {
        let kind: String
        let period: String?
        let filed: String?
        let notes: Int
        var id: String { kind + (period ?? "") }
    }

    struct Checks: Decodable, Equatable {
        let quotesChecked: Int
        let figuresChecked: Int
        let citations: Int
    }

    let ticker: String
    let company: String
    let writtenOn: String
    let sharePrice: Double
    let priceDate: String
    /// The word comes from this company's rank among every covered company, not from a fixed cut-off.
    let label: String
    let rank: Int
    let rankedAmong: Int
    let conviction: String
    let convictionFailedChecks: [String]
    /// The yearly return today's price offers if the cases hold. It assumes no required return.
    let impliedAnnualReturn: Double?
    let requiredReturn: Double
    let buyBelow: Double?
    /// The price at which the cases offer exactly the required return.
    let pricedAboutRightAt: Double?
    let avoidAbove: Double?
    let targetPrices: [TargetPrice]
    let holdingPeriods: [HoldingPeriod]
    let earningsBasis: String
    let earningsPerShareUsed: Double
    let whatThePriceAssumes: String
    let reasons: [Claim]
    let risks: [Claim]
    let changeConditions: [Condition]
    let cases: [Case]
    let competitors: Claim
    let consensus: Consensus
    let singleSourceClaims: [String]
    let sources: [Source]
    let documentsRead: [DocumentRead]
    let checks: Checks
    /// Published-memo extras (analyst-desk-v1). Absent in the earlier test fixtures.
    var thesis: String? = nil
    var business: String? = nil
    var drivers: [Driver]? = nil
    var runsAveraged: Int? = nil
    var runsAgree: Bool? = nil
    var singleRunImpliedReturns: [Double]? = nil
    var crossChecks: CrossChecks? = nil

    /// Code-only valuation checks beside the multiple model: what growth the price needs, and the cash yield.
    struct CrossChecks: Decodable, Equatable {
        let reverseDcfGrowth: Double?
        let ownerEarningsYield: Double?
        let requiredReturn: Double?
        let baseCaseGrowth: Double?
        let agrees: Bool?
        let note: String?
    }

    /// One value driver: what decides the value, what the price assumes about it, and its record.
    struct Driver: Decodable, Equatable, Identifiable {
        struct Point: Decodable, Equatable { let quarterEnd: String; let value: Double }
        let name: String
        let why: String?
        let measure: String?
        let unit: String?
        let latest: String?
        let direction: String?
        let whatThePriceAssumes: String?
        let whatHistoryShows: String?
        let unknowable: Bool?
        let citations: [String]?
        let history: [Point]?
        var id: String { name }
    }

    var id: String { ticker }


    /// The cited sources for one claim, in the order cited, skipping ids the memo does not carry.
    func sources(for citations: [String]) -> [Source] {
        var seen = Set<String>()
        return citations.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return sources.first { $0.id == id }
        }
    }
}

/// Display formatting for memo values. Memo dates are "yyyy-MM-dd" strings read in UTC.
enum AnalystMemoFormat {
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func date(_ string: String) -> Date? { day.date(from: string) }

    /// "Nov 26, 2026" from a plain calendar date; the raw string if it does not parse.
    static func display(_ string: String) -> String {
        guard let date = date(string) else { return string }
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"))
        style.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return date.formatted(style.month(.abbreviated).day().year())
    }

    static func monthAndDay(_ string: String) -> (month: String, day: String)? {
        guard let date = date(string) else { return nil }
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"))
        style.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return (date.formatted(style.month(.abbreviated)).uppercased(), date.formatted(style.day()))
    }

    /// Whole days from one calendar date to another, both read as plain dates.
    static func days(from start: String, to end: String) -> Int? {
        guard let start = date(start), let end = date(end) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: start, to: end).day
    }

    /// "+22%", "−10%", "0%". A true minus sign, never a hyphen.
    static func signedPercent(_ value: Double) -> String {
        let rounded = Int((value * 100).rounded())
        if rounded == 0 { return "0%" }
        return (rounded > 0 ? "+" : "\u{2212}") + "\(abs(rounded))%"
    }

    static func percent(_ value: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f%%", value * 100)
    }

    static func price(_ value: Double) -> String {
        "$" + value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US")))
    }
}

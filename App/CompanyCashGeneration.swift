//
//  CompanyCashGeneration.swift
//  Kea
//
//  Free cash flow margin for the screener (`CashGeneration`), plus the saved screen criteria
//  (`SavedCompanyScreen`, `NamedCompanyScreen`) persisted by the screener. All inputs come from one
//  filing's financial history; nothing is summed across filings.
//  Design: docs/design/company-research.md
//

import Foundation

/// Free cash flow margin for the screener: (operating cash flow − capital expenditure) ÷ revenue.
/// Every input must come from one filing and one interval, in one currency and accounting basis.
/// Nothing is summed, differenced, annualized or carried across filings.
enum CashGeneration: Equatable {
    struct Margin: Equatable {
        let operatingCash: Decimal
        let capitalSpending: Decimal
        let revenue: Decimal
        let periodStart: String
        let periodEnd: String
        let accession: String
        let currency: String
        let basis: String
        /// The original cash flow filing (a primary document when Kea has one, otherwise the filing index).
        let source: URL?
        let sample: Bool

        var freeCash: Decimal { operatingCash - capitalSpending }
        var ratio: Decimal { freeCash / revenue }
    }

    enum Reason: Equatable {
        case revenueNotPositive
        /// A 10-Q cash flow statement covering six or nine months; never divided by one quarter's revenue.
        case multiQuarterCashFlow
        case incomplete
        case noSameFilingCashFlow
        case conflicting
        case notInReport
        case noSampleFigures

        var text: String {
            switch self {
            case .revenueNotPositive: "Revenue isn’t positive, so no margin."
            case .multiQuarterCashFlow: "This filing’s cash flow covers several quarters, so it isn’t divided by one quarter’s revenue."
            case .incomplete: "Operating cash flow and capital expenditure aren’t both filed for this period."
            case .noSameFilingCashFlow: "No cash flow from the same filing and period as revenue."
            case .conflicting: "Same-filing cash flow values disagree, so none is shown."
            case .notInReport: "The latest report has revenue only; no same-filing cash flow."
            case .noSampleFigures: "The sample has no matching cash flow figures for this period."
            }
        }
    }

    case margin(Margin)
    case unavailable(Reason)

    var ratio: Decimal? {
        if case .margin(let margin) = self { return margin.ratio }
        return nil
    }

    var margin: Margin? {
        if case .margin(let margin) = self { return margin }
        return nil
    }

    var reason: Reason? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }

    /// Matches cash flow to one revenue point from the same history.
    init(history: OwnerFinancialHistory, revenue point: OwnerFinancialHistory.Point, currency: String, basis: String,
         period: FinancialHistorySelection.Period) {
        guard let revenue = point.decimal, revenue > 0 else { self = .unavailable(.revenueNotPositive); return }
        struct Candidate { let operating: Decimal; let capex: Decimal; let source: URL? }
        var candidates: [Candidate] = []
        var partial = false
        var cumulative = false

        // Filed cash flow statements: one report carries both lines for one filing and interval.
        let statements = period == .annual
            ? (history.cashFlowStatements?.annual ?? []) + (history.filedCashFlowStatements ?? [])
            : (history.cashFlowStatements?.quarterly ?? [])
        for report in statements where report.accession == point.accession && report.periodEnd == point.periodEnd
            && report.unit == currency && report.accountingBasis == basis {
            guard report.periodStart == point.periodStart else {
                if period == .quarterly && report.periodStart < point.periodStart { cumulative = true }
                continue
            }
            guard let operating = report.amount(.operating), let capex = report.amount(.capitalExpenditure), capex >= 0 else {
                partial = true
                continue
            }
            candidates.append(.init(operating: operating, capex: capex,
                                    source: URL(string: report.documentUrl ?? report.filingUrl)))
        }

        // Company Facts series: both points must match the revenue point exactly.
        func exact(_ id: OwnerFinancialHistory.Metric.ID) -> OwnerFinancialHistory.Point? {
            guard let metric = history.allMetrics.first(where: { $0.id == id && $0.status == .available }),
                  metric.unit == currency, metric.accountingBasis == basis else { return nil }
            return (period == .annual ? metric.annual : metric.quarterly).first {
                $0.accession == point.accession && $0.periodStart == point.periodStart && $0.periodEnd == point.periodEnd
            }
        }
        let operatingPoint = exact(.cashFlow), capexPoint = exact(.capitalExpenditure)
        if let operating = operatingPoint?.decimal, let capex = capexPoint?.decimal, capex >= 0 {
            candidates.append(.init(operating: operating, capex: capex, source: operatingPoint.flatMap { URL(string: $0.filingUrl) }))
        } else if operatingPoint != nil || capexPoint != nil {
            partial = true
        }

        // Prefer a primary filed document over a filing index when both carry the same figures.
        let primary = candidates.first { $0.source.map { !$0.lastPathComponent.contains("-index.") } ?? false }
        guard let first = primary ?? candidates.first else {
            self = .unavailable(cumulative ? .multiQuarterCashFlow : partial ? .incomplete : .noSameFilingCashFlow)
            return
        }
        guard candidates.allSatisfy({ $0.operating == first.operating && $0.capex == first.capex }) else {
            self = .unavailable(.conflicting)
            return
        }
        self = .margin(.init(operatingCash: first.operating, capitalSpending: first.capex, revenue: revenue,
                             periodStart: point.periodStart, periodEnd: point.periodEnd, accession: point.accession,
                             currency: currency, basis: basis, source: first.source, sample: false))
    }

    /// Tickers whose fictional annual sample authors revenue and cash flow lines together.
    static let sampleTickers: Set<String> = ["NVDA", "TSM", "GOOG", "ANT", "COST", "MSFT"]

    /// The sample uses the fictional scorecard statement so both screens agree; other tickers and quarters have none.
    init(sample symbol: String, period: FinancialHistorySelection.Period) {
        guard period == .annual, Self.sampleTickers.contains(symbol),
              let card = CompanyScorecard(sample: symbol, period: period),
              let inputs = card.measures.first(where: { $0.kind == .freeCash })?.cashInputs else {
            self = .unavailable(.noSampleFigures)
            return
        }
        guard card.currentRevenue > 0 else { self = .unavailable(.revenueNotPositive); return }
        self = .margin(.init(operatingCash: inputs.operatingCash, capitalSpending: inputs.capitalSpending, revenue: card.currentRevenue,
                             periodStart: card.end, periodEnd: card.end, accession: "", currency: card.currency, basis: card.basis,
                             source: nil, sample: true))
    }

    static let csvHeader = ["Operating cash flow", "Capital expenditure", "Free cash flow margin percent", "Cash flow source"]

    /// Raw (unescaped) CSV values, appended after the existing columns so older readers keep their positions.
    var csvValues: [String] {
        guard let margin else { return ["", "", "", ""] }
        func number(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }
        return [number(margin.operatingCash), number(margin.capitalSpending), number(margin.ratio * 100),
                margin.sample ? "Fictional sample" : margin.source?.absoluteString ?? ""]
    }
}

/// The figures a saved screen reads. Comparison figures conform in the view file.
protocol ScreenableFigures {
    var growth: Decimal? { get }
    var operatingMargin: Decimal? { get }
    var freeCashMargin: Decimal? { get }
}

/// Screener criteria: period, minimum revenue growth, operating margin and free cash flow margin
/// (whole percents, nil means not applied) and the sort order.
struct SavedCompanyScreen: Codable, Equatable {
    enum Sort: String, CaseIterable, Codable {
        case ticker = "Ticker", growth = "Revenue growth", margin = "Operating margin", freeCash = "Free cash flow margin"
    }

    var period: FinancialHistorySelection.Period = .annual
    var growth: Int? = 10
    var margin: Int? = nil
    /// Absent in screens saved before cash generation; decodes to nil so they keep their prior results.
    var cashMargin: Int? = nil
    var sort: Sort = .growth

    var usesCashGeneration: Bool { cashMargin != nil || sort == .freeCash }

    /// A missing value fails only a minimum the screen actually applies.
    func includes(_ figures: (any ScreenableFigures)?) -> Bool {
        func meets(_ floor: Int?, value: Decimal?) -> Bool {
            guard let floor else { return true }
            return value.map { $0 >= Decimal(floor) / 100 } ?? false
        }
        return meets(growth, value: figures?.growth) && meets(margin, value: figures?.operatingMargin)
            && meets(cashMargin, value: figures?.freeCashMargin)
    }

    func sortValue(_ figures: (any ScreenableFigures)?) -> Decimal? {
        switch sort {
        case .ticker: nil
        case .growth: figures?.growth
        case .margin: figures?.operatingMargin
        case .freeCash: figures?.freeCashMargin
        }
    }
}

/// A screen the user saved under a name.
struct NamedCompanyScreen: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name = ""
    var criteria = SavedCompanyScreen()

    static func library(from data: Data) -> [Self] {
        if let screens = try? JSONDecoder().decode([Self].self, from: data) { return screens }
        guard let legacy = try? JSONDecoder().decode(SavedCompanyScreen.self, from: data) else { return [] }
        return [Self(id: "legacy-my-screen", name: "My screen", criteria: legacy)]
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func hasDuplicateName(in screens: [Self]) -> Bool {
        screens.contains { $0.id != id && $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }
    }
}

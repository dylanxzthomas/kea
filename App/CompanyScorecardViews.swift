//
//  CompanyScorecardViews.swift
//  Kea
//
//  `CompanyScorecard`: revenue growth and margins anchored on one revenue period, all from the same
//  filed statement, and `CompanyScorecardView`, which shows them with annual/quarterly selection.
//  Data comes from the company's financial history (`owner/v1/financials` or bundled).
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// A company scorecard uses one revenue period as its anchor. Margin numerators must
/// come from the same statement. Revenue growth may use a separately filed prior year.
struct CompanyScorecard {
    struct Measure: Identifiable {
        enum Kind: String, CaseIterable {
            case growth = "Revenue growth"
            case gross = "Gross margin"
            case profit = "Operating margin"
            case cash = "Operating cash flow margin"
            case freeCash = "Free cash flow margin"
            var method: String {
                switch self {
                case .growth: "Change in reported revenue divided by prior-year revenue."
                case .gross: "Gross profit divided by revenue for the same period."
                case .profit: "Operating income divided by revenue for the same period."
                case .cash: "Cash from operations divided by revenue for the same period."
                case .freeCash: "Operating cash flow less cash paid to acquire property, plant and equipment, divided by revenue."
                }
            }
        }
        let kind: Kind
        let numerator: Decimal?
        let denominator: Decimal?
        var cashInputs: (operatingCash: Decimal, capitalSpending: Decimal)? = nil
        var id: Kind { kind }
        var ratio: Decimal? {
            guard let numerator, let denominator, denominator > 0 else { return nil }
            return numerator / denominator
        }
    }

    let period: String
    let end: String
    let currency: String
    let basis: String
    let currentRevenue: Decimal
    let priorRevenue: Decimal?
    let priorPeriod: String?
    let measures: [Measure]
    let filing: URL?
    let priorFiling: URL?

    init?(history: OwnerFinancialHistory, for company: ResearchCompany, period selection: FinancialHistorySelection.Period) {
        guard history.symbol == company.symbol, history.cik == company.cik,
              let sales = history.reportedRevenue(period: selection), sales.status == .available,
              let current = (selection == .annual ? sales.annual : sales.quarterly).first,
              let revenue = current.decimal, let currency = sales.unit, let basis = sales.accountingBasis else { return nil }
        self.currency = currency
        self.basis = basis
        period = "\(current.periodStart) – \(current.periodEnd)"
        end = current.periodEnd
        currentRevenue = revenue
        filing = URL(string: current.filingUrl)
        let matched = sales.yearOverYear(quarterly: selection == .quarterly).flatMap { pair in
            pair.prior.filedAt < current.filedAt || pair.prior.accession == current.accession ? pair.prior : nil
        }
        priorPeriod = matched.map { "\($0.periodStart) – \($0.periodEnd)" }
        priorRevenue = matched?.decimal
        priorFiling = matched.flatMap { URL(string: $0.filingUrl) }
        let rows = history.statements(for: selection).first {
            $0.revenue.accession == current.accession && $0.revenue.periodStart == current.periodStart
                && $0.revenue.periodEnd == current.periodEnd && $0.currency == currency && $0.basis == basis
        }?.rows
        func amount(_ metric: OwnerFinancialHistory.Metric.ID) -> Decimal? {
            rows?.first { $0.metric == metric }?.amount
        }
        let auditedCash = history.filedCashFlowStatements?.first {
            $0.accession == current.accession && $0.periodStart == current.periodStart && $0.periodEnd == current.periodEnd
                && $0.documentUrl == current.filingUrl && $0.unit == currency && $0.accountingBasis == basis
        }
        let cash = auditedCash == nil ? amount(.cashFlow) : auditedCash?.amount(.operating)
        let capex = auditedCash == nil ? amount(.capitalExpenditure) : auditedCash?.amount(.capitalExpenditure)
        measures = Self.measures(revenue: revenue, prior: priorRevenue, gross: amount(.grossProfit),
                                 operating: amount(.operatingIncome), cash: cash, capex: capex)
    }

    init?(supplemental report: CompanyLatestReport?, period selection: FinancialHistorySelection.Period) {
        guard let report, report.quarterly == (selection == .quarterly) else { return nil }
        end = report.current.end
        period = "\(report.current.start) – \(end)"
        basis = report.basis
        currency = report.currency
        filing = report.current.filingURL
        priorFiling = report.prior?.filingURL
        currentRevenue = report.current.amount
        priorPeriod = report.prior.map { "\($0.start) – \($0.end)" }
        priorRevenue = report.prior?.amount
        measures = Self.measures(revenue: currentRevenue, prior: priorRevenue, gross: nil, operating: nil, cash: nil, capex: nil)
    }

    init?(sample symbol: String, period selection: FinancialHistorySelection.Period) {
        let metrics = SampleCompanyProfile.metrics(selection == .annual ? .year : .quarter, symbol: symbol)
        guard let sales = metrics.first(where: { $0.id == "revenue" }),
              let income = metrics.first(where: { $0.id == "operating-income" }) else { return nil }
        // Independent fictional statement line items in the same units as the sample income statement.
        let annual: [String: (cash: Decimal, gross: Decimal, capex: Decimal)] = [
            "NVDA": (112, 285, 26), "TSM": (87, 163, 64), "GOOG": (92, 225, 58),
            "ANT": (-16, 22, 9), "COST": (18, 41, 5), "MSFT": (106, 282, 74)
        ]
        let inputs = selection == .annual ? annual[symbol] ?? (cash: 92, gross: 180, capex: 17)
                                          : (cash: 24, gross: 51, capex: 7)
        end = sales.currentPeriod
        period = sales.currentPeriod
        currency = sales.unit
        basis = "Fictional statement"
        currentRevenue = sales.current
        priorPeriod = sales.priorPeriod
        priorRevenue = sales.prior
        filing = nil
        priorFiling = nil
        measures = Self.measures(revenue: sales.current, prior: sales.prior, gross: inputs.gross,
                                 operating: income.current, cash: inputs.cash, capex: inputs.capex)
    }

    private static func measures(revenue: Decimal, prior: Decimal?, gross: Decimal?, operating: Decimal?,
                                 cash: Decimal?, capex: Decimal?) -> [Measure] {
        var freeCash = Measure(kind: .freeCash, numerator: nil, denominator: revenue)
        if let cash, let capex, capex >= 0 {
            freeCash = Measure(kind: .freeCash, numerator: cash - capex, denominator: revenue,
                               cashInputs: (operatingCash: cash, capitalSpending: capex))
        }
        return [
            Measure(kind: .growth, numerator: prior.map { revenue - $0 }, denominator: prior),
            Measure(kind: .gross, numerator: gross, denominator: revenue),
            Measure(kind: .profit, numerator: operating, denominator: revenue),
            Measure(kind: .cash, numerator: cash, denominator: revenue),
            freeCash
        ]
    }
}

#if canImport(UIKit)
import SwiftUI

/// The scorecard screen for one company, with a sample preview toggle.
struct CompanyScorecardView: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @State private var period = FinancialHistorySelection.Period.annual
    @State private var preview = false
    @State private var retry = 0
    @State private var loaded: (request: Request, history: OwnerFinancialHistory?, supplemental: CompanyLatestReport?)?

    private struct Request: Equatable {
        var company: ResearchCompany
        var session: UUID
        var attempt: Int
    }
    private var sample: Bool { preview || store.mode == .demo }
    private var request: Request? {
        guard !sample, owner.isConnected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        return Request(company: company, session: owner.sessionID, attempt: retry)
    }
    private var card: CompanyScorecard? {
        if sample { return CompanyScorecard(sample: company.symbol, period: period) }
        guard let request, loaded?.request == request else { return nil }
        let primary = loaded?.history.flatMap { CompanyScorecard(history: $0, for: company, period: period) }
        if let other = CompanyScorecard(supplemental: loaded?.supplemental, period: period), other.end > (primary?.end ?? "") { return other }
        return primary
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(company.displayName).font(.kea(.headline)).foregroundStyle(Palette.ink)
                if sample {
                    SampleBanner(text: "Fictional statement amounts for \(company.symbol).")
                    if preview && store.mode != .demo { Button("Return to reported figures") { preview = false } }
                }
                Picker("Reporting period", selection: $period) {
                    ForEach(FinancialHistorySelection.Period.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if let card {
                    Text("\(card.period) · \(card.basis)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    ForEach(card.measures) { measure in
                        Hairline()
                        VStack(alignment: .leading, spacing: 6) {
                            Text(measure.kind.rawValue).font(.kea(.headline)).foregroundStyle(Palette.ink)
                            if let ratio = measure.ratio {
                                let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1))
                                let figure = measure.kind == .growth
                                    ? ratio.formatted(style.sign(strategy: .always(includingZero: false)))
                                    : ratio.formatted(style)
                                Text(figure).font(.display(.title2)).monospacedDigit()
                                    .foregroundStyle(measure.kind == .growth ? ChangeTint.forFraction(ratio) : Palette.ink)
                                DisclosureGroup("Calculation") {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(measure.kind.method)
                                        if measure.kind == .growth, let prior = card.priorRevenue {
                                            if let priorPeriod = card.priorPeriod { Text("Prior period · \(priorPeriod)") }
                                            Text("(\(card.currentRevenue.formatted()) − \(prior.formatted())) ÷ \(prior.formatted())")
                                        } else if let inputs = measure.cashInputs, let revenue = measure.denominator {
                                            Text("(\(inputs.operatingCash.formatted()) − \(inputs.capitalSpending.formatted())) ÷ \(revenue.formatted())")
                                        } else if let top = measure.numerator, let bottom = measure.denominator {
                                            Text("\(top.formatted()) ÷ \(bottom.formatted())")
                                        }
                                        Text(card.currency)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.font(.kea(.footnote)).foregroundStyle(Palette.muted).tint(Palette.focus)
                            } else {
                                Text(measure.kind == .growth ? "No comparable prior-year revenue." : "Comparable inputs unavailable for this period.")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    if let url = card.filing { CompactSECFilingLink(title: "Current SEC filing", url: url) }
                    if let prior = card.priorFiling, prior != card.filing { CompactSECFilingLink(title: "Prior-year SEC filing", url: prior) }
                } else if request != nil && loaded?.request != request {
                    ProgressView("Reading financial statements")
                } else {
                    Text("Reported \(period.rawValue.lowercased()) figures are unavailable for this company.").foregroundStyle(Palette.muted)
                    if request != nil { Button("Try again") { retry += 1 } }
                    Button("Explore sample scorecard") { preview = true }.buttonStyle(SecondaryButtonStyle())
                    if let url = company.edgarURL { CompactSECFilingLink(title: "Browse original SEC filings", url: url) }
                }
            }.padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Fundamentals").navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            guard let current = request else { loaded = nil; return }
            async let history = try? owner.readFinancialHistory(for: company)
            let supplemental = await owner.supplementalReport(for: company)
            let reported = await history
            guard !Task.isCancelled, current == request else { return }
            loaded = (current, reported, supplemental)
        }
    }
}
#endif

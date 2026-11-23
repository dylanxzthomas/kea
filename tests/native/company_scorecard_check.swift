import Foundation

@main struct ScorecardCheck {
    static func main() throws {
        let apple = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
        let current = "0000320193-26-000002", previous = "0000320193-25-000001"
        func point(_ value: String, _ year: String, _ accession: String) -> OwnerFinancialHistory.Point {
            let filedYear = Int(year)! + 1
            return .init(value: value, periodStart: "\(year)-01-01", periodEnd: "\(year)-12-31", form: "10-K",
                         filedAt: "\(filedYear)-02-10", accession: accession,
                         filingUrl: "https://www.sec.gov/Archives/edgar/data/320193/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.html")
        }
        func metric(_ id: OwnerFinancialHistory.Metric.ID, _ points: [OwnerFinancialHistory.Point], unit: String = "USD", basis: String = "US GAAP") -> OwnerFinancialHistory.Metric {
            .init(id: id, label: id.label, status: points.isEmpty ? .unavailable : .available, accountingBasis: points.isEmpty ? nil : basis,
                  taxonomy: points.isEmpty ? nil : "us-gaap", concept: points.isEmpty ? nil : [.grossProfit: "GrossProfit", .capitalExpenditure: "PaymentsToAcquirePropertyPlantAndEquipment"][id] ?? "Example", unit: points.isEmpty ? nil : unit,
                  annual: points, quarterly: [])
        }
        func history(_ prior: String = "100", cashAccession: String = "0000320193-26-000002") -> OwnerFinancialHistory {
            .init(schemaVersion: "financial-history-v1", symbol: apple.symbol, cik: apple.cik, status: .available,
                  sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json", retrievedAt: "2026-03-14T12:00:00Z",
                  metrics: [metric(.revenue, [point("125", "2025", current), point(prior, "2024", previous)]),
                            metric(.operatingIncome, [point("-25", "2025", current)]), metric(.netIncome, []),
                            metric(.cashFlow, [point("50", "2025", cashAccession)])])
        }
        var numbers = history()
        let gross = metric(.grossProfit, [point("75", "2025", current)])
        let capex = metric(.capitalExpenditure, [point("20", "2025", current)])
        numbers.supplementalMetrics = [gross, capex]
        try numbers.validate(for: apple)
        let live = CompanyScorecard(history: numbers, for: apple, period: .annual)!
        precondition(live.measures.map(\.ratio) == [Decimal(string: "0.25"), Decimal(string: "0.6"), Decimal(string: "-0.2"), Decimal(string: "0.4"), Decimal(string: "0.24")])
        precondition(live.filing != live.priorFiling && live.filing?.host == "www.sec.gov" && live.currency == "USD")
        precondition(CompanyScorecard(history: numbers, for: apple, period: .quarterly) == nil)
        precondition(CompanyScorecard(history: history("0"), for: apple, period: .annual)?.measures[0].ratio == nil)
        func measure(_ values: OwnerFinancialHistory, _ kind: CompanyScorecard.Measure.Kind) -> CompanyScorecard.Measure? {
            CompanyScorecard(history: values, for: apple, period: .annual)?.measures.first { $0.kind == kind }
        }
        precondition(measure(history(cashAccession: previous), .cash)?.ratio == nil)
        precondition(measure(history(), .gross)?.ratio == nil && measure(history(), .freeCash)?.ratio == nil)
        precondition(measure(numbers, .freeCash)?.cashInputs?.capitalSpending == 20)
        for variant in [metric(.capitalExpenditure, [point("20", "2025", previous)]),
                        metric(.capitalExpenditure, [point("20", "2024", current)]),
                        metric(.capitalExpenditure, [point("20", "2025", current)], unit: "TWD"),
                        metric(.capitalExpenditure, [point("20", "2025", current)], basis: "IFRS"),
                        metric(.capitalExpenditure, [point("-20", "2025", current)])] {
            var bad = numbers
            bad.supplementalMetrics = [gross, variant]
            precondition(measure(bad, .gross)?.ratio == Decimal(string: "0.6") && measure(bad, .freeCash)?.ratio == nil)
        }
        var samePeriodLoss = numbers
        samePeriodLoss.supplementalMetrics = [gross, metric(.capitalExpenditure, [point("75", "2025", current)])]
        precondition(measure(samePeriodLoss, .freeCash)?.ratio == Decimal(string: "-0.2"))
        let sample = CompanyScorecard(sample: "ANT", period: .annual)!
        precondition(sample.filing == nil && sample.priorFiling == nil)
        precondition(sample.measures.map(\.ratio) == [18 / Decimal(50), 22 / Decimal(68), -8 / Decimal(68), -16 / Decimal(68), -25 / Decimal(68)])
        print("Scorecard checked for periods, exact ratios, loss-making companies, original sources, zero denominators and same-filing inputs.")
    }
}

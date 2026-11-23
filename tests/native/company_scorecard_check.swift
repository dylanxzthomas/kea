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
        func metric(_ id: OwnerFinancialHistory.Metric.ID, _ points: [OwnerFinancialHistory.Point]) -> OwnerFinancialHistory.Metric {
            .init(id: id, label: id.label, status: points.isEmpty ? .unavailable : .available, accountingBasis: points.isEmpty ? nil : "US GAAP",
                  taxonomy: points.isEmpty ? nil : "us-gaap", concept: points.isEmpty ? nil : "Example", unit: points.isEmpty ? nil : "USD",
                  annual: points, quarterly: [])
        }
        func history(_ prior: String = "100", cashAccession: String = "0000320193-26-000002") -> OwnerFinancialHistory {
            .init(schemaVersion: "financial-history-v1", symbol: apple.symbol, cik: apple.cik, status: .available,
                  sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json", retrievedAt: "2026-03-14T12:00:00Z",
                  metrics: [metric(.revenue, [point("125", "2025", current), point(prior, "2024", previous)]),
                            metric(.operatingIncome, [point("-25", "2025", current)]), metric(.netIncome, []),
                            metric(.cashFlow, [point("50", "2025", cashAccession)])])
        }
        let numbers = history()
        try numbers.validate(for: apple)
        let live = CompanyScorecard(history: numbers, for: apple, period: .annual)!
        precondition(live.measures.map(\.ratio) == [Decimal(string: "0.25"), Decimal(string: "-0.2"), Decimal(string: "0.4")])
        precondition(live.filing != live.priorFiling && live.filing?.host == "www.sec.gov" && live.currency == "USD")
        precondition(CompanyScorecard(history: numbers, for: apple, period: .quarterly) == nil)
        precondition(CompanyScorecard(history: history("0"), for: apple, period: .annual)?.measures[0].ratio == nil)
        precondition(CompanyScorecard(history: history(cashAccession: previous), for: apple, period: .annual)?.measures[2].ratio == nil)
        let sample = CompanyScorecard(sample: "ANT", period: .annual)!
        precondition(sample.filing == nil && sample.priorFiling == nil)
        precondition(sample.measures.map(\.ratio) == [18 / Decimal(50), -8 / Decimal(68), -16 / Decimal(68)])
        print("Scorecard checked for periods, exact ratios, loss-making companies, original sources, zero denominators and same-filing inputs.")
    }
}

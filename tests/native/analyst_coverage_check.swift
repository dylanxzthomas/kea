import Foundation

@main struct AnalystCheck {
    static func main() async throws {
        let apple = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
        let panel = SampleAnalystCoverage.example(for: apple)
        let actuals = SampleAnalystCoverage.actuals()
        precondition(panel.isSample && panel.symbol == "AAPL" && panel.cik == apple.cik)
        let differences = zip(panel.history, actuals).map { $0.difference(from: $1) }
        precondition(differences == [Decimal(10) / 100, -5 / Decimal(100), Decimal.zero])
        precondition(panel.upcoming?.revision == 6 / Decimal(100))
        let expected = panel.history[0]
        func actual(basis: String = "Example GAAP", currency: String = "USD", end: String = "2025-09-30",
                    filed: String = "2025-11-03") -> CoverageEarningsPoint {
            .init(start: expected.periodStart, end: end, value: 0, currency: currency, basis: basis, filed: filed, filing: nil)
        }
        precondition(expected.difference(from: actual(basis: "Non-GAAP")) == nil)
        precondition(expected.difference(from: actual(currency: "TWD")) == nil)
        precondition(expected.difference(from: actual(end: "2025-12-31")) == nil)
        precondition(expected.difference(from: actual(filed: "2025-10-28")) == nil)
        precondition(expected.difference(from: actual(filed: expected.asOf)) == nil)
        precondition(actuals.allSatisfy { $0.filing == nil })
        let filing = "https://www.sec.gov/Archives/edgar/data/320193/000032019325000001/0000320193-25-000001-index.html"
        let row = OwnerFinancialHistory.Point(value: "-0.33", periodStart: "2025-01-01", periodEnd: "2025-03-31", form: "10-Q",
                                              filedAt: "2025-05-05", accession: "0000320193-25-000001", filingUrl: filing)
        let eps = OwnerFinancialHistory.Metric(id: .dilutedEPS, label: "Diluted EPS", status: .available, accountingBasis: "US GAAP",
                                              taxonomy: "us-gaap", concept: "EarningsPerShareDiluted", unit: "USD/shares", annual: [], quarterly: [row])
        let history = OwnerFinancialHistory(schemaVersion: "financial-history-v1", symbol: apple.symbol, cik: apple.cik, status: .available,
                       sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json", retrievedAt: "2025-06-01T12:00:00Z",
                       metrics: OwnerFinancialHistory.Metric.ID.core.map {
                           .init(id: $0, label: $0.label, status: .unavailable, accountingBasis: nil, taxonomy: nil, concept: nil, unit: nil, annual: [], quarterly: [])
                       }, supplementalMetrics: [eps])
        let projected = CoverageEarningsPoint.reported(in: history, for: apple)
        precondition(projected.count == 1 && projected.first?.value == -33 / Decimal(100))
        precondition(projected.first?.filing?.absoluteString == filing && projected.first?.currency == "USD")
        precondition(CoverageEarningsPoint.reported(in: history, for: .init(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")).isEmpty)
        precondition(CoverageEarningsPoint.reported(in: nil, for: apple).isEmpty)
        let issuerReports = ResearchCompany.initial.flatMap(IssuerEarningsPeriod.forCompany)
        precondition(issuerReports.count == 15 && issuerReports.allSatisfy { ResearchDate.parse($0.eventDate) != nil && !$0.documents.isEmpty })
        precondition(issuerReports.flatMap(\.documents).allSatisfy { $0.url.scheme == "https" && $0.url.query == nil })
        precondition(IssuerEarningsPeriod.forCompany(.init(symbol: "AAPL", name: "Other company", cik: "0000000001")).isEmpty)
        let publicApple = CoveredEPSExhibit.latest(in: nil, company: apple, now: ResearchDate.parse("2026-11-23")!)
        precondition(publicApple?.report.current.end == "2026-09-26" && publicApple?.report.current.amount == Decimal(210) / 100)
        precondition(publicApple?.report.currency == nil && publicApple?.report.exhibit.host == "www.sec.gov")
        precondition(CoveredEPSExhibit.latest(in: nil, company: apple, now: ResearchDate.parse("2026-11-01")!) == nil)
        print("EPS history, filing identity, matched consensus differences, loss quarters and date/period/basis/currency mismatch checks passed.")
    }
}

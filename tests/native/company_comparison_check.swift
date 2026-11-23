
@main enum CompanyComparisonCheck {
    typealias Point = OwnerFinancialHistory.Point

    private static func metric(_ id: OwnerFinancialHistory.Metric.ID, _ series: [Point], unit: String) -> OwnerFinancialHistory.Metric {
        .init(id: id, label: id.label, status: .available, accountingBasis: "US GAAP",
              taxonomy: "us-gaap", concept: id.rawValue, unit: unit, annual: series, quarterly: [])
    }

    private static func results(incomeUnit: String, incomeAccession: String = "r2") -> ComparisonFigures? {
        func point(_ amount: String, year: Int, accession: String) -> Point {
            .init(value: amount, periodStart: "\(year)-01-01", periodEnd: "\(year)-12-31", form: "10-K",
                  filedAt: "\(year + 1)-03-01", accession: accession, filingUrl: "https://www.sec.gov/example/")
        }
        let sales = metric(.revenue, [point("125", year: 2025, accession: "r2"), point("100", year: 2024, accession: "r1")], unit: "USD")
        let income = metric(.operatingIncome, [point("-25", year: 2025, accession: incomeAccession)], unit: incomeUnit)
        let received = OwnerFinancialHistory(schemaVersion: "financial-history-v1", symbol: "AAPL", cik: "0000320193",
                                            status: .available, sourceUrl: "", retrievedAt: nil, metrics: [sales, income])
        precondition(ComparisonFigures(history: received, quarterly: true) == nil)
        return ComparisonFigures(history: received, quarterly: false)
    }

    static func main() {
        let available = results(incomeUnit: "USD")!
        precondition(available.growth == Decimal(1) / 4 && available.operatingMargin == Decimal(-1) / 5)
        precondition(ComparisonFilter.growth.includes(available) && !ComparisonFilter.profitable.includes(available))
        precondition(results(incomeUnit: "TWD")?.operatingMargin == nil)
        precondition(results(incomeUnit: "USD", incomeAccession: "other")?.operatingMargin == nil)
        precondition(!ComparisonFilter.growth.includes(nil) && !ComparisonFilter.profitable.includes(nil))
        let sample = ComparisonFigures(sample: SampleCompanyProfile.metrics(.year, symbol: "ANT"), symbol: "ANT", period: .annual)!
        precondition(sample.filing == nil && sample.growth == Decimal(36) / 100 && sample.operatingMargin! < 0)
        let second = ComparisonFigures(sample: SampleCompanyProfile.metrics(.year, symbol: "COST"), symbol: "COST", period: .annual)!
        precondition(second.growth! < 0 && second.operatingMargin! > 0)
        let screen = SavedCompanyScreen(period: .quarterly, growth: 25, margin: -20, sort: .margin)
        precondition(screen.includes(available) && screen.includes(sample) && !screen.includes(nil) && !screen.includes(second))
        precondition(screen.sortValue(available) == available.operatingMargin)
        let csv = CompanyComparisonExport.csv(period: .annual, sample: false, rows: [("AAPL", available), ("=EXAMPLE", nil)])
        precondition(csv.contains("\"AAPL\",\"Annual\",\"2025-12-31\",\"USD\",\"US GAAP\",125,25,-20,"))
        precondition(csv.contains("\"https://www.sec.gov/example/\",\"Reported figures\""))
        precondition(csv.contains("\"'=EXAMPLE\",\"Annual\""))
        let fictional = CompanyComparisonExport.csv(period: .quarterly, sample: true, rows: [("ANT", sample)])
        precondition(fictional.contains("\"Fictional sample\""))
        let stored = try! JSONEncoder().encode(screen)
        precondition(try! JSONDecoder().decode(SavedCompanyScreen.self, from: stored) == screen)
        let migrated = NamedCompanyScreen.library(from: stored)
        precondition(migrated.count == 1 && migrated[0].name == "My screen" && migrated[0].criteria == screen)
        precondition(NamedCompanyScreen.library(from: stored) == migrated, "A legacy record must keep a stable selection ID")
        let secondScreen = NamedCompanyScreen(name: " Annual margin ", criteria: .init(period: .annual, growth: nil, margin: 15, sort: .ticker))
        precondition(secondScreen.trimmedName == "Annual margin" && !secondScreen.hasDuplicateName(in: migrated))
        let screens = migrated + [secondScreen]
        let roundTrip = NamedCompanyScreen.library(from: try! JSONEncoder().encode(screens))
        precondition(roundTrip == screens && roundTrip[0].id != roundTrip[1].id)
        let duplicate = NamedCompanyScreen(name: " MY SCREEN ")
        precondition(duplicate.hasDuplicateName(in: screens) && !migrated[0].hasDuplicateName(in: screens))
        precondition(NamedCompanyScreen.library(from: Data()).isEmpty)
        print("Stock screening, saved-screen migration and comparison projection passed.")
    }
}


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
        epsChecks()
        print("Stock screening, saved-screen migration, comparison projection and per-company diluted EPS passed.")
    }

    // MARK: CLAUDE-71 diluted EPS in Compare

    static let nvda = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")

    static func filing(_ accession: String) -> String {
        "https://www.sec.gov/Archives/edgar/data/1045810/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.html"
    }

    static func annual(_ value: String, start: String, end: String, accession: String, url: String? = nil) -> Point {
        .init(value: value, periodStart: start, periodEnd: end, form: "10-K", filedAt: String(Int(end.prefix(4))! + 1) + "-02-25",
              accession: accession, filingUrl: url ?? filing(accession))
    }

    static func history(eps: [Point]?, epsQuarterly: [Point] = [], basis: String = "US GAAP", unit: String = "USD/shares",
                        symbol: String = "NVDA", cik: String = "0001045810") -> OwnerFinancialHistory {
        let sales = OwnerFinancialHistory.Metric(id: .revenue, label: "Revenue", status: .available, accountingBasis: "US GAAP", taxonomy: "us-gaap",
                                                 concept: "Revenues", unit: "USD", annual: [
                                                    annual("130497000000", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000023"),
                                                    annual("60922000000", start: "2023-01-30", end: "2024-01-28", accession: "0001045810-24-000029")],
                                                 quarterly: [])
        let dilutedEPS = eps.map {
            OwnerFinancialHistory.Metric(id: .dilutedEPS, label: "Diluted EPS", status: .available, accountingBasis: basis, taxonomy: "us-gaap",
                                         concept: "EarningsPerShareDiluted", unit: unit, annual: $0, quarterly: epsQuarterly)
        }
        return OwnerFinancialHistory(schemaVersion: "financial-history-v2", symbol: symbol, cik: cik, status: .available,
                                     sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK\(cik).json", retrievedAt: "2026-11-23T12:00:00Z",
                                     metrics: [sales], supplementalMetrics: dilutedEPS.map { [$0] })
    }

    static func epsChecks() {
        let current = annual("2.94", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000023")
        let prior = annual("1.19", start: "2023-01-30", end: "2024-01-28", accession: "0001045810-24-000029")

        // Same filing as the revenue: bound to the exact interval, prior-year change from the same series.
        let same = ComparisonFigures(history: history(eps: [current, prior]), quarterly: false, company: nvda)!
        guard case .success(let eps) = same.eps else { preconditionFailure("EPS for the displayed period") }
        precondition(eps.periodStart == "2024-01-29" && eps.periodEnd == "2025-01-26" && eps.value == Decimal(string: "2.94"))
        precondition(eps.currency == "USD" && eps.unit == "USD per diluted share" && eps.basis == "US GAAP")
        precondition(eps.prior?.periodEnd == "2024-01-28" && eps.prior?.change == Decimal(string: "1.75") && eps.prior?.value == Decimal(string: "1.19"))
        precondition(eps.prior?.source.absoluteString == filing("0001045810-24-000029"))
        precondition(same.epsSource == nil, "same filing as revenue: no separate link")

        // From a separate validated statement: its own original link.
        let separate = annual("2.94", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000031")
        let split = ComparisonFigures(history: history(eps: [separate, prior]), quarterly: false, company: nvda)!
        precondition(split.epsSource?.absoluteString == filing("0001045810-25-000031"))

        // Missing fields stay explicit while the other figures remain.
        let none = ComparisonFigures(history: history(eps: nil), quarterly: false, company: nvda)!
        precondition(none.eps == .failure(.notReported) && none.revenue == 130497000000 && none.growth != nil)
        let otherPeriod = ComparisonFigures(history: history(eps: [prior]), quarterly: false, company: nvda)!
        precondition(otherPeriod.eps == .failure(.noMatchingPeriod), "never shows another period's EPS")
        let shifted = annual("2.94", start: "2024-01-28", end: "2025-01-26", accession: "0001045810-25-000023")
        precondition(ComparisonFigures(history: history(eps: [shifted]), quarterly: false, company: nvda)!.eps == .failure(.noMatchingPeriod),
                     "the exact fiscal interval, not just the end date")
        let restated = annual("2.95", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000040")
        precondition(ComparisonFigures(history: history(eps: [current, restated]), quarterly: false, company: nvda)!.eps == .failure(.conflicting))
        let repeated = annual("2.94", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000041")
        if case .success = ComparisonFigures(history: history(eps: [current, repeated]), quarterly: false, company: nvda)!.eps {} else {
            preconditionFailure("identical repeats aren't a conflict")
        }
        let offSite = annual("2.94", start: "2024-01-29", end: "2025-01-26", accession: "0001045810-25-000023", url: "https://example.com/eps.htm")
        precondition(ComparisonFigures(history: history(eps: [offSite]), quarterly: false, company: nvda)!.eps == .failure(.noMatchingPeriod))
        precondition(ComparisonFigures(history: history(eps: [current], unit: "USD"), quarterly: false, company: nvda)!.eps == .failure(.notReported))

        // No comparable prior: none, two disagreeing, or a different duration.
        guard case .success(let alone) = ComparisonFigures(history: history(eps: [current]), quarterly: false, company: nvda)!.eps else { preconditionFailure() }
        precondition(alone.prior == nil)
        let disagreeing = annual("1.20", start: "2023-01-30", end: "2024-01-28", accession: "0001045810-24-000050")
        guard case .success(let ambiguous) = ComparisonFigures(history: history(eps: [current, prior, disagreeing]), quarterly: false, company: nvda)!.eps
        else { preconditionFailure() }
        precondition(ambiguous.prior == nil)
        let stub = annual("0.40", start: "2023-10-30", end: "2024-01-28", accession: "0001045810-24-000060")
        guard case .success(let short) = ComparisonFigures(history: history(eps: [current, stub]), quarterly: false, company: nvda)!.eps else { preconditionFailure() }
        precondition(short.prior == nil, "a quarter isn't a prior year")
        // Loss per share keeps an absolute change.
        let loss = annual("-0.50", start: "2023-01-30", end: "2024-01-28", accession: "0001045810-24-000029")
        guard case .success(let recovered) = ComparisonFigures(history: history(eps: [current, loss]), quarterly: false, company: nvda)!.eps else { preconditionFailure() }
        precondition(recovered.prior?.change == Decimal(string: "3.44"))

        // A different basis stays visible; another listing's receipt isn't bound.
        guard case .success(let ifrs) = ComparisonFigures(history: history(eps: [current], basis: "IFRS"), quarterly: false, company: nvda)!.eps else { preconditionFailure() }
        precondition(ifrs.basis == "IFRS")
        let amd = ResearchCompany(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488")
        precondition(ComparisonFigures(history: history(eps: [current]), quarterly: false, company: amd)!.eps == .failure(.otherListing))
        precondition(ComparisonFigures(history: history(eps: [current], cik: "0000000001"), quarterly: false, company: nvda)!.eps == .failure(.otherListing))

        // Supplemental report figures and samples say why there's no EPS; samples stay fictional.
        let sample = ComparisonFigures(sample: SampleCompanyProfile.metrics(.year, symbol: "NVDA"), symbol: "NVDA", period: .annual)!
        precondition(sample.eps == .failure(.sample))

        // CSV: EPS value, unit, basis, comparable prior, original source and note; columns line up.
        let csv = CompanyComparisonExport.csv(period: .annual, sample: false, rows: [("NVDA", same), ("XYZ", none), ("ABC", nil)])
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        precondition(lines[0].hasSuffix("Diluted EPS,EPS unit,EPS accounting basis,EPS prior-year period end,EPS prior-year value,EPS prior-year change per share,EPS original source,EPS prior-year original source,EPS note"))
        precondition(lines[1].hasSuffix("2.94,\"USD per diluted share\",\"US GAAP\",\"2024-01-28\",1.19,1.75,\"\(filing("0001045810-25-000023"))\",\"\(filing("0001045810-24-000029"))\",\"\""))
        precondition(lines[2].hasSuffix(",,,,,,,,\"No diluted EPS in this company's SEC data.\""))
        precondition(lines[3].hasSuffix(",,,,,,,,\"No figures\""))
        let fields = lines.map(csvFields)
        precondition(Set(fields.map(\.count)).count == 1, "every row has the header's columns")
        let fictional = CompanyComparisonExport.csv(period: .annual, sample: true, rows: [("NVDA", sample)])
        precondition(fictional.contains("\"Fictional sample\"") && fictional.contains("\"The fictional sample has no EPS.\""))
    }

    /// Minimal RFC 4180 field count for one line.
    static func csvFields(_ line: String) -> [String] {
        var fields: [String] = [], current = "", quoted = false
        var iterator = Array(line).makeIterator()
        var pending: Character? = nil
        while let character = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if character == "\"" {
                    if let next = iterator.next() { if next == "\"" { current.append("\"") } else { quoted = false; pending = next } }
                    else { quoted = false }
                } else { current.append(character) }
            } else if character == "\"" { quoted = true }
            else if character == "," { fields.append(current); current = "" }
            else { current.append(character) }
        }
        fields.append(current)
        return fields
    }
}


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
        growthChecks()
        print("Stock screening, saved-screen migration, comparison projection, per-company diluted EPS and quarterly revenue growth history passed.")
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

        let tsmURL = URL(string: "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/tsm-fixture.htm")!
        let tsmCurrent = CompanyLatestReport.Period(start: "2026-07-01", end: "2026-09-30", amount: 147_000_000, filingURL: tsmURL)
        let tsmPrior = CompanyLatestReport.Period(start: "2025-07-01", end: "2025-09-30", amount: 100_000_000, filingURL: tsmURL)
        let tsmEPS = OwnerFilingWatch.VerifiedEPS(current: .init(end: tsmCurrent.end, amount: 29),
                                                   prior: .init(end: tsmPrior.end, amount: 17), currency: "TWD", exhibit: tsmURL)
        var tsm = CompanyLatestReport(current: tsmCurrent, prior: tsmPrior, quarterly: true, currency: "TWD", basis: "Taiwan-endorsed IAS 34",
                                      form: "6-K", filedAt: "2026-11-13", change: nil, accession: "0001046179-26-000801", dilutedEPS: tsmEPS)
        let supplemental = ComparisonFigures(report: tsm)
        guard case .success(let ordinary) = supplemental.eps else { preconditionFailure("Filed TWD EPS for the supplemental quarter") }
        precondition(ordinary.unit == "TWD per diluted ordinary share" && ordinary.prior?.change == 12 && ordinary.source == tsmURL)
        tsm.dilutedEPS = .init(current: tsmEPS.current, prior: tsmEPS.prior, currency: "USD", exhibit: tsmURL)
        precondition(ComparisonFigures(report: tsm).eps == .failure(.notInReport))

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

    // MARK: CLAUDE-73 quarterly revenue growth history

    static func quarter(_ value: String, _ start: String, _ end: String, accession: String, url: String? = nil) -> Point {
        .init(value: value, periodStart: start, periodEnd: end, form: "10-Q", filedAt: end, accession: accession,
              filingUrl: url ?? "https://www.sec.gov/Archives/edgar/data/1045810/\(accession)/q.htm")
    }

    static func quarterlyHistory(_ points: [Point], symbol: String = "NVDA", cik: String = "0001045810", unit: String = "USD") -> OwnerFinancialHistory {
        let sales = OwnerFinancialHistory.Metric(id: .revenue, label: "Revenue", status: .available, accountingBasis: "US GAAP", taxonomy: "us-gaap",
                                                 concept: "Revenues", unit: unit, annual: [], quarterly: points)
        return OwnerFinancialHistory(schemaVersion: "financial-history-v2", symbol: symbol, cik: cik, status: .available,
                                     sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK\(cik).json", retrievedAt: "2026-11-23T12:00:00Z",
                                     metrics: [sales])
    }

    /// Calendar quarters ending Mar/Jun/Sep/Dec; `values[year]` holds four quarterly revenues.
    static func calendarQuarters(_ values: [Int: [String]]) -> [Point] {
        let bounds = [("01-01", "03-31"), ("04-01", "06-30"), ("07-01", "09-30"), ("10-01", "12-31")]
        return values.flatMap { year, amounts in
            amounts.enumerated().map { index, amount in
                quarter(amount, "\(year)-\(bounds[index].0)", "\(year)-\(bounds[index].1)", accession: "acc-\(year)-q\(index + 1)")
            }
        }.sorted { $0.periodEnd > $1.periodEnd }   // receipts list the newest period first
    }

    static func growthChecks() {
        let locale = Locale(identifier: "en_US")
        let base: [Int: [String]] = [2023: ["90", "95", "100", "105"], 2024: ["100", "110", "120", "130"],
                                     2025: ["120", "140", "160", "180"], 2026: ["150", "182", "216"]]
        guard let growth = QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(base)), company: nvda) else { preconditionFailure("growth") }
        // Most recent eight comparable quarters, oldest first, each with its exact prior-year quarter.
        precondition(growth.points.count == QuarterlyRevenueGrowth.limit && growth.currency == "USD" && growth.basis == "US GAAP")
        precondition(growth.points.first?.end == "2024-12-31" && growth.points.last?.end == "2026-09-30")
        let latest = growth.points.last!
        precondition(latest.start == "2026-07-01" && latest.priorStart == "2025-07-01" && latest.priorEnd == "2025-09-30")
        precondition(latest.revenue == 216 && latest.priorRevenue == 160 && latest.percent == 35)
        precondition(latest.filing.absoluteString.hasSuffix("acc-2026-q3/q.htm") && latest.priorFiling.absoluteString.hasSuffix("acc-2025-q3/q.htm"))
        // Did growth accelerate? 2026 Q2 +30% → Q3 +35%.
        guard let trend = growth.trend else { preconditionFailure("trend") }
        precondition(trend.trend == .accelerated && trend.previous.percent == 30 && trend.latest.percent == 35)
        precondition(QuarterlyRevenueGrowth.percentText(trend.latest.percent, locale: locale) == "+35.0%")
        var slower = base; slower[2026] = ["150", "182", "200"]
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(slower)), company: nvda)?.trend?.trend == .slowed)
        var level = base; level[2026] = ["150", "182", "208"]
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(level)), company: nvda)?.trend?.trend == .unchanged)

        // Missing prior-year quarter: that point is missing and the trend needs consecutive quarters.
        let gap = calendarQuarters(base).filter { $0.periodEnd != "2025-06-30" }
        let gapped = QuarterlyRevenueGrowth.make(from: quarterlyHistory(gap), company: nvda)!
        precondition(!gapped.points.contains { $0.end == "2026-06-30" } && !gapped.points.contains { $0.end == "2025-06-30" })
        precondition(gapped.trend == nil, "Q3 2026 vs a missing Q2 2026 point: no trend")
        // Year-to-date (six- and nine-month) facts never count as standalone quarters.
        // (With prior-year year-to-date facts too, so a mistaken YTD pairing would surface as an extra point.)
        let ytd = calendarQuarters(base) + [quarter("332", "2026-01-01", "2026-06-30", accession: "ytd"), quarter("548", "2026-01-01", "2026-09-30", accession: "ytd9"),
                                            quarter("260", "2025-01-01", "2025-06-30", accession: "ytd-prior"), quarter("420", "2025-01-01", "2025-09-30", accession: "ytd9-prior")]
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(ytd), company: nvda) == growth)
        // Conflicting values for one interval: missing, both as a current quarter and as a prior.
        let conflict = calendarQuarters(base) + [quarter("161", "2025-07-01", "2025-09-30", accession: "restated")]
        let conflicted = QuarterlyRevenueGrowth.make(from: quarterlyHistory(conflict), company: nvda)!
        precondition(!conflicted.points.contains { $0.end == "2025-09-30" || $0.end == "2026-09-30" })
        let repeated = calendarQuarters(base) + [quarter("160", "2025-07-01", "2025-09-30", accession: "repeat")]
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(repeated), company: nvda)?.points.count == growth.points.count, "identical repeats aren't conflicts")
        // Two candidate priors (a shifted 52/53-week quarter alongside the calendar one): missing.
        let ambiguous = calendarQuarters(base) + [quarter("158", "2025-06-28", "2025-09-27", accession: "shifted")]
        precondition(!QuarterlyRevenueGrowth.make(from: quarterlyHistory(ambiguous), company: nvda)!.points.contains { $0.end == "2026-09-30" })
        // Zero prior or negative revenue: no percentage.
        var zero = base; zero[2025] = ["120", "140", "0", "180"]
        precondition(!QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(zero)), company: nvda)!.points.contains { $0.end == "2026-09-30" })
        // Exact listing and SEC sources only.
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(base), cik: "0000000001"), company: nvda) == nil)
        let amd = ResearchCompany(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488")
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(calendarQuarters(base)), company: amd) == nil)
        let offSite = calendarQuarters(base).map { $0.periodEnd == "2026-09-30"
            ? quarter("216", "2026-07-01", "2026-09-30", accession: "x", url: "https://example.com/q.htm") : $0 }
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory(offSite), company: nvda)?.points.last?.end == "2026-06-30")
        precondition(QuarterlyRevenueGrowth.make(from: quarterlyHistory([]), company: nvda) == nil)

        // Different fiscal calendars stay on their own real dates; nothing is aligned.
        let fiscal = [quarter("100", "2025-04-28", "2025-07-27", accession: "f1"), quarter("150", "2026-04-27", "2026-07-26", accession: "f2"),
                      quarter("120", "2025-07-28", "2025-10-26", accession: "f3"), quarter("180", "2026-07-27", "2026-10-25", accession: "f4")]
        let other = QuarterlyRevenueGrowth.make(from: quarterlyHistory(fiscal), company: nvda)!
        precondition(other.points.map(\.end) == ["2026-07-26", "2026-10-25"] && other.points.map(\.percent) == [50, 50] && other.trend?.trend == .unchanged)
        let selected = other.point(nearest: OwnerFilingCheckValidator.timestamp("2026-10-01", dateAllowed: true)!)
        precondition(selected?.end == "2026-10-25", "touch selection picks a real quarter end")

        // Wired into the comparison figures: quarterly only, from the same receipt; reports and samples have none.
        let figures = ComparisonFigures(history: quarterlyHistory(calendarQuarters(base)), quarterly: true, company: nvda)!
        precondition(figures.quarterlyGrowth == growth && figures.period == "2026-09-30")
        let annualSales = OwnerFinancialHistory.Metric(id: .revenue, label: "Revenue", status: .available, accountingBasis: "US GAAP", taxonomy: "us-gaap",
                                                       concept: "Revenues", unit: "USD",
                                                       annual: [annual("700", start: "2025-01-01", end: "2025-12-31", accession: "a1")], quarterly: calendarQuarters(base))
        let both = OwnerFinancialHistory(schemaVersion: "financial-history-v2", symbol: "NVDA", cik: "0001045810", status: .available,
                                         sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK0001045810.json", retrievedAt: nil, metrics: [annualSales])
        precondition(ComparisonFigures(history: both, quarterly: false, company: nvda)?.quarterlyGrowth == nil)
        precondition(ComparisonFigures(sample: SampleCompanyProfile.metrics(.quarter, symbol: "NVDA"), symbol: "NVDA", period: .quarterly)?.quarterlyGrowth == nil)
    }
}

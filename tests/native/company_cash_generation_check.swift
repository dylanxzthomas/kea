import Foundation

/// Foundation check for the screener's same-filing free cash flow margin. Authored figures only; no network.
@main enum CompanyCashGenerationCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    typealias History = OwnerFinancialHistory
    typealias Report = History.CashFlowStatements.Report
    static let issuer = "320193"
    static let a = "0000320193-24-000123", b = "0000320193-23-000106"

    static func index(_ accession: String, cik: String = issuer, ext: String = "html") -> String {
        "https://www.sec.gov/Archives/edgar/data/\(cik)/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.\(ext)"
    }

    static func point(_ value: String, _ start: String, _ end: String, accession: String = a, form: String = "10-K") -> History.Point {
        .init(value: value, periodStart: start, periodEnd: end, form: form, filedAt: "2024-11-01", accession: accession, filingUrl: index(accession))
    }

    static func metric(_ id: History.Metric.ID, unit: String = "USD", basis: String = "US GAAP",
                       annual: [History.Point] = [], quarterly: [History.Point] = []) -> History.Metric {
        .init(id: id, label: id.label, status: .available, accountingBasis: basis, taxonomy: basis == "IFRS" ? "ifrs-full" : "us-gaap",
              concept: "Concept", unit: unit, annual: annual, quarterly: quarterly)
    }

    static func report(_ start: String, _ end: String, accession: String = a, form: String = "10-K", unit: String = "USD",
                       basis: String = "US GAAP", values: [String: String], document: String? = nil, cik: String = issuer) -> Report {
        .init(periodStart: start, periodEnd: end, form: form, filedAt: "2024-11-01", accession: accession,
              filingUrl: index(accession, cik: cik, ext: document == nil ? "html" : "htm"), unit: unit, accountingBasis: basis,
              values: values, documentUrl: document)
    }

    static func history(revenue: History.Metric, extra: [History.Metric] = [], annual: [Report] = [], quarterly: [Report] = [],
                        filed: [Report]? = nil) -> History {
        let core = History.Metric.ID.core.map { id in
            id == .revenue ? revenue : extra.first { $0.id == id }
                ?? .init(id: id, label: id.label, status: .unavailable, accountingBasis: nil, taxonomy: nil, concept: nil, unit: nil, annual: [], quarterly: [])
        }
        let supplemental = extra.filter { !History.Metric.ID.core.contains($0.id) }
        return History(schemaVersion: "financial-history-v1", symbol: "AAPL", cik: "0000320193", status: .available,
                       sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json", retrievedAt: "2024-11-02T00:00:00Z",
                       metrics: core, supplementalMetrics: supplemental.isEmpty ? nil : supplemental,
                       cashFlowStatements: .init(annual: annual, quarterly: quarterly), filedCashFlowStatements: filed)
    }

    static func cash(_ history: History, quarterly: Bool = false, unit: String = "USD", basis: String = "US GAAP") -> CashGeneration {
        let sales = history.metrics[0]
        return CashGeneration(history: history, revenue: (quarterly ? sales.quarterly : sales.annual)[0], currency: unit, basis: basis,
                              period: quarterly ? .quarterly : .annual)
    }

    struct Figures: ScreenableFigures {
        var growth: Decimal?
        var operatingMargin: Decimal?
        var freeCashMargin: Decimal?
    }

    static func main() {
        let fy = ("2023-10-01", "2024-09-28")
        let revenue = metric(.revenue, annual: [point("391035000000", fy.0, fy.1)])
        let statement = report(fy.0, fy.1, values: ["operating": "118254000000", "capital_expenditure": "9447000000", "investing": "2935000000"])

        // Annual: one 10-K statement with both lines.
        let annual = cash(history(revenue: revenue, annual: [statement]))
        let expected = (Decimal(string: "118254000000")! - Decimal(string: "9447000000")!) / Decimal(string: "391035000000")!
        check(annual.ratio == expected, "same-filing free cash flow margin")
        check(annual.margin?.operatingCash == Decimal(string: "118254000000") && annual.margin?.capitalSpending == Decimal(string: "9447000000"), "exact as-filed inputs")
        check(annual.margin?.source?.absoluteString == index(a) && annual.margin?.sample == false, "original filing carried")
        check(annual.margin?.accession == a && annual.margin?.periodStart == fy.0 && annual.margin?.periodEnd == fy.1, "filing identity recorded")

        // Revenue must be positive.
        check(cash(history(revenue: metric(.revenue, annual: [point("0", fy.0, fy.1)]), annual: [statement])) == .unavailable(.revenueNotPositive), "zero revenue")
        check(cash(history(revenue: metric(.revenue, annual: [point("-5", fy.0, fy.1)]), annual: [statement])) == .unavailable(.revenueNotPositive), "negative revenue")

        // Same filing, interval, currency and basis or nothing.
        let other = report(fy.0, fy.1, accession: b, values: statement.values)
        check(cash(history(revenue: revenue, annual: [other])) == .unavailable(.noSameFilingCashFlow), "another filing is not matched")
        check(cash(history(revenue: revenue, annual: [report("2023-09-24", fy.1, values: statement.values)])) == .unavailable(.noSameFilingCashFlow), "another interval is not matched")
        check(cash(history(revenue: revenue, annual: [report(fy.0, "2024-09-30", values: statement.values)])) == .unavailable(.noSameFilingCashFlow), "another period end is not matched")
        check(cash(history(revenue: revenue, annual: [report(fy.0, fy.1, unit: "TWD", values: statement.values)])) == .unavailable(.noSameFilingCashFlow), "another currency is not matched")
        check(cash(history(revenue: revenue, annual: [report(fy.0, fy.1, basis: "IFRS", values: statement.values)])) == .unavailable(.noSameFilingCashFlow), "another basis is not matched")
        check(cash(history(revenue: revenue)) == .unavailable(.noSameFilingCashFlow), "no cash flow at all")
        check(cash(history(revenue: revenue, annual: [report(fy.0, fy.1, values: ["operating": "118254000000"])])) == .unavailable(.incomplete), "missing capital expenditure")
        check(cash(history(revenue: revenue, annual: [report(fy.0, fy.1, values: ["capital_expenditure": "9447000000"])])) == .unavailable(.incomplete), "missing operating cash flow")
        check(cash(history(revenue: revenue, annual: [report(fy.0, fy.1, values: ["operating": "1", "capital_expenditure": "-2"])])) == .unavailable(.incomplete), "negative capital expenditure rejected")
        check(cash(history(revenue: revenue, quarterly: [statement])) == .unavailable(.noSameFilingCashFlow), "annual revenue never reads quarterly statements")

        // Quarterly: a six-month 10-Q statement is never divided by one quarter's revenue.
        let q2 = ("2024-03-31", "2024-06-29"), q = "0000320193-24-000081"
        let quarterRevenue = metric(.revenue, quarterly: [point("85777000000", q2.0, q2.1, accession: q, form: "10-Q")])
        let sixMonths = report("2023-12-31", q2.1, accession: q, form: "10-Q", values: ["operating": "62585000000", "capital_expenditure": "6539000000"])
        check(cash(history(revenue: quarterRevenue, quarterly: [sixMonths]), quarterly: true) == .unavailable(.multiQuarterCashFlow), "year-to-date cash flow not divided")
        let threeMonths = report(q2.0, q2.1, accession: q, form: "10-Q", values: ["operating": "28858000000", "capital_expenditure": "2151000000"])
        check(cash(history(revenue: quarterRevenue, quarterly: [threeMonths]), quarterly: true).ratio
              == (Decimal(28858000000) - 2151000000) / 85777000000, "single-quarter statement matches")
        check(cash(history(revenue: quarterRevenue, annual: [threeMonths]), quarterly: true) == .unavailable(.noSameFilingCashFlow), "quarterly revenue never reads annual statements")

        // Company Facts series as a fallback: both points exact or nothing.
        let ocf = metric(.cashFlow, annual: [point("118254000000", fy.0, fy.1)])
        let capex = metric(.capitalExpenditure, annual: [point("9447000000", fy.0, fy.1)])
        check(cash(history(revenue: revenue, extra: [ocf, capex])).ratio == expected, "metric pair from the same filing")
        check(cash(history(revenue: revenue, extra: [ocf])) == .unavailable(.incomplete), "operating cash alone is incomplete")
        check(cash(history(revenue: revenue, extra: [ocf, metric(.capitalExpenditure, annual: [point("9447000000", fy.0, fy.1, accession: b)])])) == .unavailable(.incomplete), "capex from another filing")
        check(cash(history(revenue: revenue, extra: [ocf, metric(.capitalExpenditure, unit: "TWD", annual: [point("9447000000", fy.0, fy.1)])])) == .unavailable(.incomplete), "capex in another currency")
        check(cash(history(revenue: revenue, extra: [ocf, capex], annual: [statement])).ratio == expected, "statement and series agree")
        let disagree = report(fy.0, fy.1, values: ["operating": "118000000000", "capital_expenditure": "9447000000"])
        check(cash(history(revenue: revenue, extra: [ocf, capex], annual: [disagree])) == .unavailable(.conflicting), "disagreeing same-filing values")

        // An original filed statement keeps its primary document as the source.
        let tsmAccession = "0001628280-26-025362", directory = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/"
        let tsmRevenue = metric(.revenue, unit: "TWD", basis: "IFRS", annual: [point("3809054000000", "2025-01-01", "2025-12-31", accession: tsmAccession, form: "20-F")])
        let original = report("2025-01-01", "2025-12-31", accession: tsmAccession, form: "20-F", unit: "TWD", basis: "IFRS",
                              values: ["operating": "2276000000000", "capital_expenditure": "1271000000000"],
                              document: directory + "tsm-20251231.htm", cik: "1046179")
        let tsm = cash(history(revenue: tsmRevenue, filed: [original]), unit: "TWD", basis: "IFRS")
        check(tsm.margin?.source?.absoluteString == directory + "tsm-20251231.htm" && tsm.margin?.currency == "TWD", "primary document carried")
        check(cash(history(revenue: tsmRevenue, filed: [original]), unit: "USD", basis: "IFRS") == .unavailable(.noSameFilingCashFlow), "no currency conversion")
        let facts = report("2025-01-01", "2025-12-31", accession: tsmAccession, form: "20-F", unit: "TWD", basis: "IFRS",
                           values: original.values, cik: "1046179")
        let both = cash(history(revenue: tsmRevenue, annual: [facts], filed: [original]), unit: "TWD", basis: "IFRS")
        check(both.margin?.source?.absoluteString == directory + "tsm-20251231.htm", "primary document preferred over the filing index")

        // CSV columns, appended after the existing ones.
        check(CashGeneration.csvHeader == ["Operating cash flow", "Capital expenditure", "Free cash flow margin percent", "Cash flow source"], "CSV header")
        check(annual.csvValues == ["118254000000", "9447000000", NSDecimalNumber(decimal: expected * 100).stringValue, index(a)], "CSV values and source")
        check(CashGeneration.unavailable(.multiQuarterCashFlow).csvValues == ["", "", "", ""], "unavailable CSV values are blank, not zero")

        // Fictional sample: only where revenue and cash flow are authored together.
        for symbol in CashGeneration.sampleTickers.sorted() {
            let sample = CashGeneration(sample: symbol, period: .annual)
            let card = CompanyScorecard(sample: symbol, period: .annual)!
            check(sample.ratio == card.measures.first { $0.kind == .freeCash }?.ratio, "\(symbol) sample agrees with the sample scorecard")
            check(sample.margin?.sample == true && sample.margin?.source == nil && sample.csvValues[3] == "Fictional sample", "\(symbol) sample labelled")
        }
        check(CashGeneration(sample: "ANT", period: .annual).ratio.map { $0 < 0 } == true, "a sample with negative free cash flow")
        check(CashGeneration(sample: "NVDA", period: .quarterly) == .unavailable(.noSampleFigures), "no quarterly sample cash flow")
        check(CashGeneration(sample: "AAPL", period: .annual) == .unavailable(.noSampleFigures), "no sample cash flow for unauthored tickers")

        // Saved screens from before this change keep their behavior.
        let legacy = #"{"period":"Annual","growth":10,"sort":"Revenue growth"}"#
        let old = try? JSONDecoder().decode(SavedCompanyScreen.self, from: Data(legacy.utf8))
        check(old == SavedCompanyScreen(period: .annual, growth: 10, margin: nil, cashMargin: nil, sort: .growth), "legacy criteria decode without a cash minimum")
        check(old?.usesCashGeneration == false, "legacy screen doesn't read cash")
        let noCash = Figures(growth: 0.12, operatingMargin: 0.3, freeCashMargin: nil)
        check(old?.includes(noCash) == true && old?.includes(Figures(growth: 0.05)) == false, "legacy screen filters as before")
        let library = #"[{"id":"s1","name":"Growth","criteria":{"period":"Quarterly","growth":5,"margin":0,"sort":"Operating margin"}}]"#
        let screens = NamedCompanyScreen.library(from: Data(library.utf8))
        check(screens.count == 1 && screens[0].criteria.cashMargin == nil && screens[0].criteria.sort == .margin && screens[0].criteria.period == .quarterly, "legacy library decodes")
        check(NamedCompanyScreen.library(from: Data(legacy.utf8)).first?.id == "legacy-my-screen", "single legacy screen still migrates")
        let encoded = (try? JSONEncoder().encode(SavedCompanyScreen())).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!encoded.contains("cashMargin"), "screens without a cash minimum encode as before")

        // A cash minimum excludes missing margins; sorting alone never does.
        let minimum = SavedCompanyScreen(growth: nil, cashMargin: 10, sort: .ticker)
        check(minimum.includes(Figures(freeCashMargin: 0.2)) && minimum.includes(Figures(freeCashMargin: 0.1)), "meets the minimum")
        check(!minimum.includes(Figures(freeCashMargin: 0.09)) && !minimum.includes(noCash) && !minimum.includes(nil), "below or unavailable is excluded")
        let sorted = SavedCompanyScreen(growth: nil, sort: .freeCash)
        check(sorted.includes(noCash) && sorted.includes(nil) && sorted.sortValue(noCash) == nil, "sorting keeps companies without figures")
        check(sorted.usesCashGeneration && sorted.sortValue(Figures(freeCashMargin: 0.2)) == 0.2, "sort reads free cash flow margin")
        let round = (try? JSONEncoder().encode(minimum)).flatMap { try? JSONDecoder().decode(SavedCompanyScreen.self, from: $0) }
        check(round == minimum, "cash minimum round trips")

        print("Company cash generation checks passed: \(passed) assertions (same-filing margin, interval/currency/basis matching, multi-quarter cash flow, series fallback, conflicts, sources, CSV, sample, saved screen compatibility).")
    }
}

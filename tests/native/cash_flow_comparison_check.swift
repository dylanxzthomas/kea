import Foundation

/// Foundation check for the same-company cash flow comparison. Authored reports only;
/// no network, providers or quotes.
@main enum CashFlowComparisonCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    typealias C = CashFlowComparison
    typealias Report = OwnerFinancialHistory.CashFlowStatements.Report
    static let en = Locale(identifier: "en_US")

    static func report(_ start: String, _ end: String, values: [String: String], form: String = "10-K",
                       filed: String? = nil, issuer: String = "320193", accession: String? = nil,
                       unit: String = "USD", basis: String = "US GAAP", document: String? = nil,
                       retrieved: String? = nil) -> Report {
        let accession = accession ?? "0000\(issuer.prefix(6))-\(end.dropFirst(2).prefix(2))-\(end.replacingOccurrences(of: "-", with: "").suffix(6))"
        let path = accession.replacingOccurrences(of: "-", with: "")
        return Report(periodStart: start, periodEnd: end, form: form, filedAt: filed ?? end, accession: accession,
                      filingUrl: "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(path)/\(accession)-index.html",
                      unit: unit, accountingBasis: basis, values: values, documentUrl: document, retrievedAt: retrieved)
    }

    static func row(_ rows: [C.Row], _ line: C.Line) -> C.Row? { rows.first { $0.line == line } }

    static func main() {
        verifyTSMCOriginalFiling()
        verifyMergedHistory()
        verifyWeekBasedYears()
        verifyInterim()
        verifyMismatches()
        verifyOnePeriodAndMissingRows()
        verifyText()
        print("Cash flow comparison check passed: \(passed) assertions.")
    }

    /// Standalone TSMC 20-F receipt: three periods from one filing, through the root `cashFlows(for:depth:)`.
    static func verifyTSMCOriginalFiling() {
        let accession = "0001628280-26-025362"
        let directory = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/"
        func filed(_ year: String, _ values: [String: String]) -> Report {
            Report(periodStart: "\(year)-01-01", periodEnd: "\(year)-12-31", form: "20-F", filedAt: "2026-04-16",
                   accession: accession, filingUrl: directory + "\(accession)-index.htm", unit: "TWD",
                   accountingBasis: "IFRS", values: values, documentUrl: directory + "tsm-20251231.htm",
                   retrievedAt: "2026-05-01T12:30:00Z")
        }
        let reports = [
            filed("2025", ["operating": "110.25", "investing": "-12", "financing": "-9", "capital_expenditure": "44", "dividends_paid": "10.5"]),
            filed("2024", ["operating": "102.50", "investing": "-15", "financing": "-9", "capital_expenditure": "40"]),
            filed("2023", ["operating": "90", "investing": "-10", "financing": "-8", "capital_expenditure": "30"]),
        ]
        let history = OwnerFinancialHistory(schemaVersion: "financial-history-v1", symbol: "TSM", cik: "0001046179",
                                            status: .available, sourceUrl: "", retrievedAt: nil, metrics: [],
                                            filedCashFlowStatements: reports)
        let shown = history.cashFlows(for: .annual, depth: .recent)
        guard let selection = C.select(shown, currentEnd: nil, priorEnd: nil), let prior = selection.prior else {
            return check(false, "TSMC selection exists")
        }
        check(selection.current.periodEnd == "2025-12-31", "latest period is the default current")
        check(prior.periodEnd == "2024-12-31", "year-ago 20-F period is the default prior")
        check(selection.priors.map(\.periodEnd) == ["2024-12-31", "2023-12-31"], "both earlier fiscal years are comparable")
        check(C.issuer(selection.current) == 1_046_179, "issuer read from the SEC path")
        check(C.source(selection.current)?.absoluteString == directory + "tsm-20251231.htm", "exact filed document for current")
        check(C.source(prior) == C.source(selection.current), "both columns cite the same filed document")
        check(C.duration(selection.current) == .year, "fiscal year duration")

        let rows = C.rows(current: selection.current, prior: prior)
        check(rows.map(\.line) == [.reported(.operating), .reported(.investing), .reported(.financing),
                                   .reported(.capitalExpenditure), .reported(.dividendsPaid), .freeCashFlow],
              "rows in statement order; repurchases absent from both are skipped")
        let operating = row(rows, .reported(.operating))!
        check(operating.current == .init(amount: Decimal(string: "110.25")!, fractionDigits: 2), "published current value")
        check(operating.prior == .init(amount: Decimal(string: "102.50")!, fractionDigits: 2), "published prior value")
        check(operating.difference == Decimal(string: "7.75"), "operating difference")
        check(C.change(operating, locale: en) == "+7.75 · +7.6%", "operating change text")

        let investing = row(rows, .reported(.investing))!
        check(investing.difference == 3 && investing.percent == nil, "negative baseline keeps signed difference, no percent")
        check(C.change(investing, locale: en) == "+3", "investing change has no percentage")

        let financing = row(rows, .reported(.financing))!
        check(financing.difference == 0 && C.change(financing, locale: en) == "0", "unchanged value shows unsigned zero")

        let capex = row(rows, .reported(.capitalExpenditure))!
        check(capex.line.isOutlay && capex.difference == 4, "more capital spending is a positive change")
        check(C.change(capex, locale: en) == "+4 · +10.0%", "spending change text")

        let dividends = row(rows, .reported(.dividendsPaid))!
        check(dividends.current != nil && dividends.prior == nil, "dividends only in the current column")
        check(dividends.difference == nil && dividends.percent == nil && C.change(dividends, locale: en) == nil,
              "no difference without both values")

        let free = row(rows, .freeCashFlow)!
        check(free.current?.amount == Decimal(string: "66.25") && free.prior?.amount == Decimal(string: "62.50"),
              "free cash flow calculated within each filing")
        check(free.fractionDigits == 2 && free.difference == Decimal(string: "3.75"), "free cash flow difference")
        check(C.change(free, locale: en) == "+3.75 · +6.0%", "free cash flow change text")

        let older = C.select(shown, currentEnd: nil, priorEnd: "2023-12-31")!
        check(older.prior?.periodEnd == "2023-12-31", "investor can choose an older prior")
        let chosen = C.select(shown, currentEnd: "2024-12-31", priorEnd: "2024-12-31")!
        check(chosen.current.periodEnd == "2024-12-31" && chosen.prior?.periodEnd == "2023-12-31",
              "same period cannot be its own prior; falls back to the earlier one")
        check(C.select(shown, currentEnd: "2023-12-31", priorEnd: nil)?.prior == nil, "earliest period has no prior")
        check(C.select(shown, currentEnd: "2019-12-31", priorEnd: nil)?.current.periodEnd == "2025-12-31",
              "unknown current falls back to latest")
    }

    /// A 20-F original receipt next to an older Company Facts period from another filing.
    static func verifyMergedHistory() {
        let directory = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/"
        let original = Report(periodStart: "2025-01-01", periodEnd: "2025-12-31", form: "20-F", filedAt: "2026-04-16",
                              accession: "0001628280-26-025362", filingUrl: directory + "0001628280-26-025362-index.htm",
                              unit: "TWD", accountingBasis: "IFRS", values: ["operating": "110"],
                              documentUrl: directory + "tsm-20251231.htm", retrievedAt: "2026-05-01T12:30:00Z")
        let facts = report("2022-01-01", "2022-12-31", values: ["operating": "77"], form: "20-F",
                           filed: "2023-04-01", issuer: "1046179", accession: "0001046179-23-000001",
                           unit: "TWD", basis: "IFRS")
        let history = OwnerFinancialHistory(schemaVersion: "financial-history-v1", symbol: "TSM", cik: "0001046179",
                                            status: .available, sourceUrl: "", retrievedAt: nil, metrics: [],
                                            cashFlowStatements: .init(annual: [facts], quarterly: []),
                                            filedCashFlowStatements: [original])
        let selection = C.select(history.cashFlows(for: .annual, depth: .recent), currentEnd: nil, priorEnd: nil)!
        check(selection.prior?.periodEnd == "2022-12-31", "no year-ago period: most recent comparable is used")
        check(C.source(selection.prior!)?.absoluteString == facts.filingUrl, "prior cites its own filing index")
        check(C.source(selection.current) != C.source(selection.prior!), "columns cite different filings")
        check(row(C.rows(current: selection.current, prior: selection.prior), .reported(.operating))?.difference == 33,
              "cross-filing difference")
    }

    /// 52/53-week fiscal years stay comparable; a gap over a week does not.
    static func verifyWeekBasedYears() {
        let current = report("2024-09-30", "2025-09-28", values: ["operating": "100"])   // 364 days
        let prior = report("2023-09-25", "2024-09-29", values: ["operating": "90"])      // 371 days
        check(C.days(current) == 364 && C.days(prior) == 371, "inclusive day counts")
        check(C.comparable(current: current, prior: prior), "53-week prior year is comparable")
        let selection = C.select([prior, current], currentEnd: nil, priorEnd: nil)!
        check(selection.current.periodEnd == "2025-09-28" && selection.prior?.periodEnd == "2024-09-29",
              "unordered input still defaults to latest and year-ago")
        let long = report("2023-09-24", "2024-09-29", values: ["operating": "90"])       // 372 days
        check(!C.comparable(current: current, prior: long), "eight-day difference is not comparable")
        let leap = report("2024-01-01", "2024-12-31", values: ["operating": "1"])
        let plain = report("2025-01-01", "2025-12-31", values: ["operating": "2"])
        check(C.comparable(current: plain, prior: leap), "leap-year calendar years are comparable")
    }

    /// Year-to-date interim statements compare only with equal-length intervals.
    static func verifyInterim() {
        let reports = [
            report("2026-01-01", "2026-06-30", values: ["operating": "60"], form: "10-Q"),
            report("2026-01-01", "2026-03-31", values: ["operating": "25"], form: "10-Q"),
            report("2025-10-01", "2025-12-31", values: ["operating": "28"], form: "10-Q"),
            report("2025-01-01", "2025-09-30", values: ["operating": "80"], form: "10-Q"),
            report("2025-01-01", "2025-06-30", values: ["operating": "50"], form: "10-Q"),
            report("2025-01-01", "2025-03-31", values: ["operating": "20"], form: "10-Q"),
        ]
        let half = C.select(reports, currentEnd: nil, priorEnd: nil)!
        check(C.duration(half.current) == .half, "six-month year-to-date current")
        check(half.priors.map(\.periodEnd) == ["2025-06-30"], "only the earlier six-month report is comparable")
        check(half.prior?.periodEnd == "2025-06-30", "six-month default prior")
        let quarter = C.select(reports, currentEnd: "2026-03-31", priorEnd: nil)!
        check(quarter.priors.map(\.periodEnd) == ["2025-12-31", "2025-03-31"], "three-month priors exclude 6 and 9 months")
        check(quarter.prior?.periodEnd == "2025-03-31", "year-ago quarter preferred over the sequential one")
        check(C.select(reports, currentEnd: "2026-03-31", priorEnd: "2025-12-31")!.prior?.periodEnd == "2025-12-31",
              "investor can choose the sequential quarter")
        check(C.select(reports, currentEnd: "2026-03-31", priorEnd: "2025-06-30")!.prior?.periodEnd == "2025-03-31",
              "a stale non-comparable prior falls back to the default")
        check(C.select(reports, currentEnd: "2025-09-30", priorEnd: nil)!.prior == nil, "nine months with no earlier match")
        let fourteenWeeks = report("2025-06-29", "2025-10-04", values: ["operating": "1"], form: "10-Q")  // 98 days
        let thirteenWeeks = report("2024-06-30", "2024-09-28", values: ["operating": "1"], form: "10-Q")  // 91 days
        check(C.comparable(current: fourteenWeeks, prior: thirteenWeeks), "14-week and 13-week quarters are comparable")
        let edge = report("2025-01-01", "2025-04-15", values: ["operating": "1"], form: "10-Q")           // 105 days
        let unusual = report("2024-01-01", "2024-04-19", values: ["operating": "1"], form: "10-Q")        // 110 days
        check(C.days(edge) == 105 && C.days(unusual) == 110 && C.duration(unusual) == nil, "edge lengths")
        check(!C.comparable(current: edge, prior: unusual), "an unrecognised interval length never compares")
    }

    static func verifyMismatches() {
        let current = report("2025-01-01", "2025-12-31", values: ["operating": "10"])
        let prior = report("2024-01-01", "2024-12-31", values: ["operating": "9"])
        check(C.comparable(current: current, prior: prior), "baseline match")
        check(!C.comparable(current: prior, prior: current), "prior must be earlier")
        check(!C.comparable(current: current, prior: current), "a period is not its own prior")
        check(!C.comparable(current: current, prior: report("2024-01-01", "2024-12-31", values: ["operating": "9"], unit: "TWD")),
              "currency must match")
        check(!C.comparable(current: current, prior: report("2024-01-01", "2024-12-31", values: ["operating": "9"], basis: "IFRS")),
              "accounting basis must match")
        check(!C.comparable(current: current, prior: report("2024-01-01", "2024-12-31", values: ["operating": "9"], issuer: "789019")),
              "issuer must match")
        check(!C.comparable(current: current, prior: report("2024-07-01", "2025-06-30", values: ["operating": "9"])),
              "overlapping periods are not compared")
        check(!C.comparable(current: current, prior: report("2024-07-01", "2024-12-31", values: ["operating": "9"])),
              "fiscal year does not compare with six months")
        let foreign = Report(periodStart: "2024-01-01", periodEnd: "2024-12-31", form: "10-K", filedAt: "2025-02-01",
                             accession: "0000320193-25-000001", filingUrl: "https://www.sec.gov.example.org/Archives/edgar/data/320193/x",
                             unit: "USD", accountingBasis: "US GAAP", values: ["operating": "9"])
        check(C.issuer(foreign) == nil && C.source(foreign) == nil && !C.comparable(current: current, prior: foreign),
              "non-SEC host has no issuer, source or comparison")
        check(C.day("2025-02-30") == nil && C.day("2025-2-01") == nil && C.day("2025-02-28") != nil, "strict calendar days")
        let earlier = report("2025-01-01", "2025-12-31", values: ["operating": "1"], filed: "2026-02-01")
        let amended = report("2025-01-01", "2025-12-31", values: ["operating": "2"], form: "10-K/A", filed: "2026-05-01",
                             accession: "0000320193-26-000099")
        check(C.ordered([amended, earlier]).map(\.form) == ["10-K/A"] && C.ordered([earlier, amended]).map(\.form) == ["10-K/A"],
              "one report per period, later filing wins")
    }

    static func verifyOnePeriodAndMissingRows() {
        check(C.select([], currentEnd: nil, priorEnd: nil) == nil, "no reports, no comparison")
        let only = report("2025-01-01", "2025-12-31", values: ["operating": "10", "capital_expenditure": "4"])
        let one = C.select([only], currentEnd: nil, priorEnd: nil)!
        check(one.prior == nil && one.priors.isEmpty && one.reports.count == 1, "single period has no prior")
        let rows = C.rows(current: one.current, prior: nil)
        check(rows.map(\.line) == [.reported(.operating), .reported(.capitalExpenditure), .freeCashFlow], "single-column rows")
        check(rows.allSatisfy { $0.prior == nil && $0.difference == nil && $0.percent == nil }, "no differences in one period")

        let current = report("2025-01-01", "2025-12-31", values: ["operating": "10", "capital_expenditure": "4", "repurchases": "3"])
        let prior = report("2024-01-01", "2024-12-31", values: ["operating": "8", "dividends_paid": "1", "repurchases": "0"])
        let pair = C.rows(current: current, prior: prior)
        check(row(pair, .reported(.dividendsPaid))?.current == nil && row(pair, .reported(.dividendsPaid))?.difference == nil,
              "row only in the prior keeps an empty current column")
        check(row(pair, .reported(.capitalExpenditure))?.prior == nil, "row only in the current keeps an empty prior column")
        check(row(pair, .freeCashFlow)?.prior == nil && row(pair, .freeCashFlow)?.difference == nil,
              "free cash flow needs capital expenditure in both filings")
        let buybacks = row(pair, .reported(.repurchases))!
        check(buybacks.difference == 3 && buybacks.percent == nil, "spending from a zero baseline has no percentage")
        check(row(pair, .reported(.investing)) == nil, "line absent from both is skipped")

        let fell = C.rows(current: report("2025-01-01", "2025-12-31", values: ["operating": "-5"]),
                          prior: report("2024-01-01", "2024-12-31", values: ["operating": "10"]))
        check(fell[0].difference == -15 && fell[0].percent == nil, "turning negative keeps the absolute change only")
    }

    static func verifyText() {
        check(C.fractionDigits("120") == 0 && C.fractionDigits("-12.50") == 2, "precision from the published text")
        check(C.amount(Decimal(string: "1234000000")!, digits: 0, locale: en) == "1,234,000,000", "grouped full value")
        check(C.signed(-3, digits: 0, locale: en) == "-3", "negative difference")
        check(C.signed(Decimal(string: "0.001")!, digits: 2, locale: en) == "0.00", "rounds-to-zero has no plus sign")
        check(C.percent(Decimal(string: "-4.04")!, locale: en) == "-4.0%", "negative percentage")
        let big = C.rows(current: report("2025-01-01", "2025-12-31", values: ["capital_expenditure": "30000000000"]),
                         prior: report("2024-01-01", "2024-12-31", values: ["capital_expenditure": "29800000000"]))[0]
        check(C.change(big, locale: en) == "+200,000,000 · +0.7%", "large spending change text")
    }
}

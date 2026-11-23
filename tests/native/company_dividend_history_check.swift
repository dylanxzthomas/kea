import Foundation

/// Foundation check for declared dividend history. Authored points only; no network.
@main enum CompanyDividendHistoryCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    typealias History = DividendDeclarationHistory
    static let cik = "320193"

    static func point(_ value: String, _ start: String, _ end: String, form: String = "10-K", filed: String, accession: String) -> OwnerFinancialHistory.Point {
        let path = accession.replacingOccurrences(of: "-", with: "")
        return .init(value: value, periodStart: start, periodEnd: end, form: form, filedAt: filed, accession: accession,
                     filingUrl: "https://www.sec.gov/Archives/edgar/data/\(cik)/\(path)/\(accession)-index.html")
    }

    static func metric(_ id: OwnerFinancialHistory.Metric.ID, unit: String = "USD/shares", basis: String = "US GAAP",
                       annual: [OwnerFinancialHistory.Point], quarterly: [OwnerFinancialHistory.Point] = []) -> OwnerFinancialHistory.Metric {
        .init(id: id, label: id.label, status: .available, accountingBasis: basis, taxonomy: "us-gaap",
              concept: id == .dilutedEPS ? "EarningsPerShareDiluted" : "CommonStockDividendsPerShareDeclared",
              unit: unit, annual: annual, quarterly: quarterly)
    }

    static func fy(_ year: Int, _ value: String, filed: String, accession: String) -> OwnerFinancialHistory.Point {
        point(value, "\(year - 1)-10-01", "\(year)-09-30", filed: filed, accession: accession)
    }

    static func main() {
        // Existing per-share math and sample periods are unchanged.
        let ratios = PerShareValuation(price: 20, earnings: 2, dividends: 1)
        check(ratios.priceEarnings == 10 && ratios.dividendYield == 0.05 && ratios.payout == 0.5, "per-share ratios")
        check(PerShareValuation(price: 20, earnings: -2, dividends: 0).payout == nil, "no payout on a loss")
        for symbol in ["NVDA", "TSM", "AAPL", "GOOG", "ANT"] {
            let year = SampleDividendYear(symbol: symbol)
            check(year.periods.count == 4 && year.dividends == year.payments.reduce(0, +), "\(symbol) sample periods")
            check((symbol == "ANT") == (year.history == nil), "\(symbol) sample history only when it declares")
        }

        // Latest 10-K restates three years; older years come from older filings (one pre-split).
        let a = "0000320193-24-000123", b = "0000320193-21-000105", c = "0000320193-20-000096"
        let declared = metric(.dividendPerShare, annual: [
            fy(2024, "0.98", filed: "2024-11-01", accession: a),
            fy(2023, "0.94", filed: "2024-11-01", accession: a),
            fy(2022, "0.90", filed: "2024-11-01", accession: a),
            fy(2021, "0.85", filed: "2021-10-29", accession: b),
            fy(2020, "3.2800", filed: "2020-10-30", accession: c)
        ])
        let eps = metric(.dilutedEPS, annual: [
            fy(2024, "6.08", filed: "2024-11-01", accession: a),
            fy(2023, "-1.00", filed: "2024-11-01", accession: a),
            fy(2022, "6.11", filed: "2022-10-28", accession: "0000320193-22-000108"),
            fy(2021, "5.61", filed: "2021-10-29", accession: b)
        ])
        let history = History(dividends: declared, earnings: eps)!
        let years = history.years
        check(years.count == 5 && history.rows.count == 5, "five years, no gaps")
        check(years.map(\.declared.periodEnd) == ["2024-09-30", "2023-09-30", "2022-09-30", "2021-09-30", "2020-09-30"], "newest first")
        check(years[4].declared.asFiled == "3.2800" && years[4].declared.amount == Decimal(string: "3.28"), "as-filed text kept exactly")
        check(years[0].change == .percent((Decimal(string: "0.98")! - Decimal(string: "0.94")!) / Decimal(string: "0.94")! * 100, priorEnd: "2023-09-30"), "same-filing growth")
        check(years[1].change == .percent((Decimal(string: "0.94")! - Decimal(string: "0.90")!) / Decimal(string: "0.90")! * 100, priorEnd: "2022-09-30"), "same-filing growth 2")
        check(years[2].change == .differentFiling(priorEnd: "2021-09-30"), "no growth across filings")
        check(years[3].change == .differentFiling(priorEnd: "2020-09-30"), "no growth across a possible split")
        check(years[4].change == .noPrior, "oldest has no prior")
        check(years[0].payout == .ratio(Decimal(string: "0.98")! / Decimal(string: "6.08")!), "payout from same period and filing")
        check(years[0].earnings?.asFiled == "6.08", "matched EPS receipt")
        check(years[1].payout == .earningsNotPositive, "nonpositive EPS gives no payout")
        check(years[2].payout == .unmatched && years[2].earnings == nil, "EPS from another filing is not matched")
        check(years[3].payout == .ratio(Decimal(string: "0.85")! / Decimal(string: "5.61")!), "older filing payout pairs within that filing")
        check(years[4].payout == .unmatched, "no EPS for oldest year")
        let span = history.span!
        check(span.years == 3 && span.newest.periodEnd == "2024-09-30" && span.oldest.periodEnd == "2022-09-30", "span stays in the newest filing")
        check(span.total == (Decimal(string: "0.98")! / Decimal(string: "0.90")! - 1) * 100, "span total")
        check(abs(span.perYear! - (pow(0.98 / 0.90, 0.5) - 1) * 100) < 1e-9, "compound yearly rate")
        check(!history.singleFiling, "mixed filings flagged")
        check(history.filings.map(\.filing.accession) == [a, b, c] && history.filings[0].periodEnds.count == 3, "filing receipts grouped newest filed first")
        check(history.filings.allSatisfy { $0.filing.url?.hasPrefix("https://www.sec.gov/Archives/edgar/data/320193/") == true }, "receipt URLs kept")

        // Missing years are gaps, never zeros; growth isn't bridged across them.
        let gapped = History(dividends: metric(.dividendPerShare, annual: [
            fy(2024, "1.00", filed: "2024-11-01", accession: a),
            fy(2021, "0.80", filed: "2021-10-29", accession: a)
        ]), earnings: nil)!
        check(gapped.rows.count == 3, "gap row inserted")
        check(gapped.rows[1] == .gap(newerEnd: "2024-09-30", olderEnd: "2021-09-30", missing: 2), "two missing fiscal years")
        check(gapped.years[0].change == .noPrior && gapped.span == nil, "no growth across a gap, even in one filing")
        check(gapped.years.allSatisfy { $0.payout == .unmatched }, "no EPS metric, no payout")

        // Explicitly filed zeros are kept and block a percentage baseline.
        let zero = History(dividends: metric(.dividendPerShare, annual: [
            fy(2024, "0.10", filed: "2024-11-01", accession: a),
            fy(2023, "0", filed: "2024-11-01", accession: a)
        ]), earnings: nil)!
        check(zero.years[1].declared.amount == 0 && zero.years[0].change == .noBaseline(priorEnd: "2023-09-30"), "filed zero kept; no baseline")
        check(zero.span == nil && zero.singleFiling, "no span from a zero start")

        // 52/53-week fiscal years still line up.
        let weeks = History(declared: [
            .init(asFiled: "0.25", amount: 0.25, periodStart: "2023-10-01", periodEnd: "2024-09-28", filing: .init(form: "10-K", filedAt: "2024-11-01", accession: a, url: nil)),
            .init(asFiled: "0.24", amount: 0.24, periodStart: "2022-09-25", periodEnd: "2023-09-30", filing: .init(form: "10-K", filedAt: "2024-11-01", accession: a, url: nil))
        ], unit: "USD/shares", accountingBasis: "US GAAP")
        check(weeks.rows.count == 2 && weeks.span?.years == 2 && weeks.span?.perYear == nil, "week-based years adjacent; no compound rate for two")

        // Unit and basis must match for payout.
        let twdEPS = metric(.dilutedEPS, unit: "TWD/shares", annual: [fy(2024, "6.08", filed: "2024-11-01", accession: a)])
        check(History(dividends: declared, earnings: twdEPS)!.years[0].payout == .unmatched, "different currency per share not matched")
        let ifrsEPS = metric(.dilutedEPS, basis: "IFRS", annual: [fy(2024, "6.08", filed: "2024-11-01", accession: a)])
        check(History(dividends: declared, earnings: ifrsEPS)!.years[0].payout == .unmatched, "different accounting basis not matched")

        // Absent or unavailable metrics are not a history.
        check(History(dividends: nil, earnings: eps) == nil, "no dividend metric")
        check(History(dividends: metric(.dividendPerShare, annual: []), earnings: eps) == nil, "quarterly-only metric has no annual history")
        let unavailable = OwnerFinancialHistory.Metric(id: .dividendPerShare, label: "Dividends declared per share", status: .unavailable,
                                                       accountingBasis: nil, taxonomy: nil, concept: nil, unit: nil, annual: [], quarterly: [])
        check(History(dividends: unavailable, earnings: eps) == nil, "unavailable metric")

        // Quarters: year-over-year only within one 10-Q.
        let q = "0000320193-24-000081", q2 = "0000320193-24-000069", old = "0000320193-23-000064"
        let quarters = History.quarters([
            point("0.25", "2024-03-31", "2024-06-29", form: "10-Q", filed: "2024-08-02", accession: q),
            point("0.24", "2023-04-02", "2023-07-01", form: "10-Q", filed: "2024-08-02", accession: q),
            point("0.25", "2023-12-31", "2024-03-30", form: "10-Q", filed: "2024-05-03", accession: q2),
            point("0.23", "2023-01-01", "2023-04-01", form: "10-Q", filed: "2023-05-05", accession: old)
        ].compactMap(History.Entry.init))
        check(quarters.map(\.declared.periodEnd) == ["2024-06-29", "2024-03-30", "2023-07-01", "2023-04-01"], "quarters newest first")
        check(quarters[0].change == .percent((Decimal(string: "0.25")! - Decimal(string: "0.24")!) / Decimal(string: "0.24")! * 100, priorEnd: "2023-07-01"), "same-10-Q quarter growth")
        check(quarters[1].change == .differentFiling(priorEnd: "2023-04-01"), "cross-filing quarter not compared")
        check(quarters[2].change == .noPrior && quarters[3].change == .noPrior, "no year-earlier quarter")

        // Extended depth keeps ten annual points.
        let ten = metric(.dividendPerShare, annual: (2015...2024).reversed().map { fy($0, "0.\($0 - 2000)", filed: "2024-11-01", accession: a) })
        let long = History(dividends: ten, earnings: nil)!
        check(long.years.count == FinancialHistoryDepth.extended.limit(quarterly: false), "ten-year history")
        check(long.span?.years == 10 && long.singleFiling, "a single-filing run spans all ten years")

        // Fictional sample: same rules, no URLs, separate from real data.
        let sample = SampleDividendYear(symbol: "NVDA").history!
        check(sample.years.count == 5 && sample.span?.years == 3 && !sample.singleFiling, "sample shows a restated run and older filings")
        check(sample.years[2].change == .differentFiling(priorEnd: "2021-12-31"), "sample pre-split year not compared")
        check(sample.years[0].declared.amount == SampleDividendYear(symbol: "NVDA").dividends, "sample newest year matches the sample total")
        check(sample.filings.allSatisfy { $0.filing.url == nil && $0.filing.form.hasPrefix("Sample") }, "sample filings are labeled and link nowhere")
        if case .ratio = sample.years[0].payout {} else { check(false, "sample payout") }

        print("Company dividend history checks passed: \(passed) assertions (same-filing growth, possible splits, gaps, payout matching, quarters, ten-year depth, sample separation).")
    }
}

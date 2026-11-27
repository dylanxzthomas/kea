
// Screener dates, provenance, and exact listing selection across refreshed receipts.
@main struct ScreenerResultPresentationCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        typealias P = ScreenResultPresentation
        let day = ResearchDate.display("2026-05-28")
        check(P.dateLine(metric: .revenueGrowth, period: .quarterly, periodEnd: "2026-05-28", basis: "US GAAP", unit: "USD")
              == "Quarter ended \(day) · US GAAP · USD", "quarterly rows name a standalone quarter")
        check(P.dateLine(metric: .revenueGrowth, period: .annual, periodEnd: "2026-05-28", basis: "IFRS", unit: "EUR")
              == "Fiscal year ended \(day) · IFRS · EUR", "annual rows name a fiscal year, basis and currency as supplied")
        check(P.dateLine(metric: .liabilitiesToAssets, period: .annual, periodEnd: "2026-05-28", basis: "US GAAP", unit: "USD")
              .hasPrefix("As of \(day)"), "balance-sheet ratios keep their as-of date")
        let stamp = "2026-11-24T08:00:00Z", shown = ResearchDate.display("2026-11-24")
        check(P.sourceLabel(.included, asOf: stamp) == "Included SEC screen · \(shown)", "included archive is labeled as included")
        check(P.sourceLabel(.connected, asOf: stamp) == "Connected SEC archive · as of \(shown)", "connected read is labeled as connected")
        check(P.sourceLabel(.previous, asOf: stamp) == "Last verified SEC screen · as of \(shown)", "retained results preserve their date")
        let session = UUID()
        let differentSession = UUID()
        let growth = ScreenResultHistory.Selection(metric: .revenueGrowth, period: .quarterly, criteria: nil, industry: nil)
        let annual = ScreenResultHistory.Selection(metric: .revenueGrowth, period: .annual, criteria: nil, industry: nil)
        let scoped = ScreenResultHistory.Selection(metric: .revenueGrowth, period: .quarterly, criteria: nil, industry: "3674")
        let thresholded = ScreenResultHistory.Selection(metric: .revenueGrowth, period: .quarterly,
                                                       criteria: .init(minimumGrowth: 10, minimumMargin: 10), industry: nil)
        func receipt(_ selection: ScreenResultHistory.Selection, checkedAt: String,
                     rows: [ReportedStockScreenReceipt.Result] = []) -> ReportedStockScreenReceipt {
            .init(schemaVersion: "sec-reported-screen-v2", metric: selection.metric, period: selection.period,
                  catalogRetrievedAt: "2026-11-21T12:00:00Z", asOf: checkedAt, oldestPeriodEnd: "2025-10-01",
                  archivedIssuers: rows.count, consideredIssuers: rows.count, evaluatedListed: rows.count,
                  matched: rows.count, results: rows,
                  criteria: selection.criteria, industryCode: selection.industry)
        }
        var history = ScreenResultHistory()
        check(history.record(receipt(growth, checkedAt: stamp), for: growth, in: session), "store the successful screen")
        check(history.receipt(for: growth, in: differentSession) == nil, "connection isolation")
        check(history.receipt(for: annual, in: session) == nil && history.receipt(for: scoped, in: session) == nil
              && history.receipt(for: thresholded, in: session) == nil, "period, industry and thresholds do not borrow results")
        check(!history.record(receipt(annual, checkedAt: stamp), for: growth, in: session), "reject a response for another screen")
        check(!history.record(receipt(growth, checkedAt: "2026-11-23T08:00:00Z"), for: growth, in: session), "older data cannot replace the last receipt")
        check(history.record(receipt(annual, checkedAt: stamp), for: annual, in: session), "store another exact screen in the same session")
        check(history.receipt(for: growth, in: session)?.asOf == stamp, "preserve a prior selection when switching periods")
        history.selectSession(differentSession)
        check(history.receipt(for: growth, in: session) == nil, "discard the old session's receipts")
        func example(_ symbol: String, issuer: String, market: String = "Nasdaq", percent: String = "25",
                     validSource: Bool = true) -> ReportedStockScreenReceipt.Result {
            let padded = String(repeating: "0", count: 10 - issuer.count) + issuer
            let accession = "\(padded)-26-000010"
            let directory = accession.replacingOccurrences(of: "-", with: "")
            return .init(listing: .init(symbol: symbol, name: "Authored example \(symbol)", cik: padded, exchange: market),
                         basis: "US GAAP", unit: "USD", percent: percent, revenue: "125", operatingIncome: nil,
                         previousRevenue: "100", previousStart: "2025-07-01", previousEnd: "2025-09-30",
                         periodStart: "2026-07-01", periodEnd: "2026-09-30", form: "10-Q", accession: accession,
                         filedAt: "2026-11-04",
                         sourceUrl: validSource ? "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(directory)/\(accession)-index.html" : "",
                         observedAt: "2026-11-21T12:00:00Z", operatingCashFlow: nil, capitalExpenditure: nil, freeCashFlow: nil)
        }
        let one = example("QAONE", issuer: "910000001")
        let secondListing = example("QAONE", issuer: "910000001", market: "NYSE")
        let two = example("QATWO", issuer: "910000002")
        let unrelated = example("QATHREE", issuer: "910000003")
        let brokenSource = example("NOSOURCE", issuer: "910000004", validSource: false)
        let unscoped = receipt(growth, checkedAt: stamp, rows: [one, secondListing, two, brokenSource])
        var selected = ScreenerComparison()
        selected.toggle(one, in: unscoped)
        selected.toggle(secondListing, in: unscoped)
        check(selected.rows(in: unscoped).map(\.id) == [one.id], "same issuer stays ineligible under a different listing")
        selected.toggle(unrelated, in: unscoped)
        selected.toggle(brokenSource, in: unscoped)
        check(selected.rows(in: unscoped).map(\.id) == [one.id], "unseen listings or unlinked figures cannot be selected")
        selected.toggle(two, in: unscoped)
        let refreshedOne = example("QAONE", issuer: "910000001", percent: "20")
        let refreshed = receipt(growth, checkedAt: stamp, rows: [two, refreshedOne])
        check(selected.rows(in: refreshed).map(\.signedRate) == [20, 25], "selection stays ordered and uses the displayed receipt")
        check(selected.rows(in: receipt(scoped, checkedAt: stamp, rows: [secondListing])).isEmpty,
              "a different exchange cannot stand in for the selected listing")
        selected.retainVisible([two.id])
        check(selected.rows(in: refreshed).map(\.id) == [two.id], "absent picks do not reappear on a subsequent refresh")
        selected.toggle(two, in: refreshed)
        check(selected.rows(in: refreshed).isEmpty, "tap again to remove a pick")
        check(P.chosenLine(count: 0, period: .annual) == "Choose two stocks with annual figures."
              && P.chosenLine(count: 1, period: .quarterly) == "1 of 2 chosen · quarterly figures", "selection progress")
        // Shared presets: the same figure wording as the screener, and the same saved settings.
        let en = Locale(identifier: "en_US")
        check(ReportedScreenPreset.figureText(345.7, metric: .revenueGrowth, locale: en) == "+345.7%"
              && ReportedScreenPreset.figureText(-4.1, metric: .revenueGrowth, locale: en) == "-4.1%"
              && ReportedScreenPreset.figureText(0, metric: .revenueGrowth, locale: en) == "0.0%", "growth keeps visible direction")
        check(ReportedScreenPreset.figureText(31.2, metric: .operatingMargin, locale: en) == "31.2%", "margin is a level")
        check(ReportedScreenPreset.figureText(4.1, metric: .operatingMarginChange, locale: en) == "+4.1 pp"
              && ReportedScreenPreset.figureText(-2, metric: .operatingMarginChange, locale: en) == "-2.0 pp", "margin change in points")
        let defaults = UserDefaults(suiteName: "kea.preset.check.\(UUID().uuidString)")!
        ReportedScreenPreset.profitableGrowth.apply(to: defaults)
        check(defaults.string(forKey: "reportedStockScreen.metric") == ReportedScreenMetric.revenueGrowth.rawValue
              && defaults.string(forKey: "reportedStockScreen.period") == ReportedScreenPeriod.quarterly.rawValue
              && defaults.bool(forKey: "reportedStockScreen.filterGrowthAndMargin")
              && defaults.integer(forKey: "reportedStockScreen.minimumGrowth") == 10 && defaults.integer(forKey: "reportedStockScreen.minimumMargin") == 10,
              "profitable growth writes metric, period and both thresholds")
        ReportedScreenPreset.cashGeneration.apply(to: defaults)
        check(defaults.string(forKey: "reportedStockScreen.metric") == ReportedScreenMetric.freeCashFlowMargin.rawValue
              && defaults.string(forKey: "reportedStockScreen.period") == ReportedScreenPeriod.annual.rawValue
              && !defaults.bool(forKey: "reportedStockScreen.filterGrowthAndMargin"), "cash generation is annual and clears thresholds")
        check(ReportedScreenPreset.top(nil, locale: en).isEmpty, "no receipt, no rows")
        print("screener result presentation: \(passed) checks passed")
    }
}

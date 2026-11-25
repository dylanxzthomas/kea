
// Screener result wording: what each date is, which archive the rows come from, and why a
// result can't join a comparison. Labels only; no figure is computed here.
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
        func receipt(_ selection: ScreenResultHistory.Selection, checkedAt: String) -> ReportedStockScreenReceipt {
            .init(schemaVersion: "sec-reported-screen-v4", metric: selection.metric, period: selection.period,
                  catalogRetrievedAt: "2026-11-21T12:00:00Z", asOf: checkedAt, oldestPeriodEnd: "2025-10-01",
                  archivedIssuers: 0, consideredIssuers: 0, evaluatedListed: 0, matched: 0, results: [],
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
        let mu = (id: "0000723125:MU:Nasdaq", cik: "0000723125", symbol: "MU")
        check(P.comparisonNote(symbol: "MU", cik: mu.cik, id: mu.id, chosen: [mu], hasFigures: true, period: .annual) == nil,
              "a chosen result needs no note")
        check(P.comparisonNote(symbol: "CRDO", cik: "0001807794", id: "0001807794:CRDO:Nasdaq", chosen: [mu], hasFigures: true, period: .annual) == nil,
              "a selectable result needs no note")
        check(P.comparisonNote(symbol: "X", cik: "0000000001", id: "0000000001:X:NYSE", chosen: [], hasFigures: false, period: .quarterly)
              == "No included quarterly figures to compare", "missing included figures are named with the period")
        check(P.comparisonNote(symbol: "MU", cik: mu.cik, id: "0000723125:MU:NYSE", chosen: [mu], hasFigures: true, period: .annual)
              == "Same issuer as MU", "a second listing of the chosen issuer is explained")
        check(P.chosenLine(count: 0, period: .annual) == "Choose two stocks with annual figures."
              && P.chosenLine(count: 1, period: .quarterly) == "1 of 2 chosen · quarterly figures", "selection progress")
        // Shared presets: the same figure wording as the screener, and the same saved settings.
        let en = Locale(identifier: "en_US")
        check(ReportedScreenPreset.figureText(345.7, metric: .revenueGrowth, locale: en) == "345.7%", "percent figure")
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

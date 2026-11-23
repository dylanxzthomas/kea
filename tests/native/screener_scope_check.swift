/// Offline check for the screener's company scope. Synthetic tickers and holdings only; no real
/// user settings, files, network, provider or model call. Compiled by check_screener_scope.py
/// together with the FOUNDATION SCREENER SCOPE block of App/CompanyViews.swift.
@main struct ScreenerScopeCheck {
    static let nvda = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
    static let amd = ResearchCompany(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488")
    static let tsm = ResearchCompany(symbol: "TSM", name: "Taiwan Semiconductor Manufacturing Company Limited", cik: "0001046179")
    static let goog = ResearchCompany(symbol: "GOOG", name: "Alphabet Inc.", cik: "0001652044")
    static let aapl = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
    static let covered = [nvda, amd, tsm, goog, aapl]

    static func symbols(_ resolution: ScreenerScopeResolution) -> [String] { resolution.companies.map(\.symbol) }

    static func main() {
        let following: [(symbol: String, cik: String)] = [("TSM", tsm.cik), ("NVDA", nvda.cik), ("ANT", "0002130357"), ("NVDA", nvda.cik)]
        let core = ScreenerPortfolio(id: "primary", name: "Core", symbols: ["AAPL", "NVDA", "VOO", "GOOGL", "nvda"])
        let empty = ScreenerPortfolio(id: "p2", name: "Ideas", symbols: [])
        let outside = ScreenerPortfolio(id: "p3", name: "Index funds", symbols: ["VOO", "SPY"])
        let portfolios = [core, empty, outside]

        // Stored scope round-trips; unknown or truncated values fall back to All covered.
        for scope in [ScreenerScope.all, .following, .portfolio("primary")] { precondition(ScreenerScope(stored: scope.stored) == scope) }
        precondition(ScreenerScope(stored: "portfolio:") == .all && ScreenerScope(stored: "nonsense") == .all && ScreenerScope(stored: "") == .all)
        precondition(ScreenerScope.storageKey != "kea.comparison.savedScreen" && ScreenerScope.storageKey != "kea.comparison.activeScreen",
                     "scope never shares storage with saved screen criteria")

        // All covered: every covered company, in the covered order.
        let all = ScreenerScopeResolution.resolve(.all, covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(all.state == .all && symbols(all) == ["NVDA", "AMD", "TSM", "GOOG", "AAPL"] && all.emptyMessage == nil && all.outsideNote == nil)

        // Following: exact ticker and CIK, deduplicated, covered order; uncovered follows are counted.
        let followed = ScreenerScopeResolution.resolve(.following, covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(followed.state == .following && symbols(followed) == ["NVDA", "TSM"] && followed.named == 3)
        precondition(followed.outsideCoverage == ["ANT"] && followed.outsideNote == "1 followed company outside comparison coverage: ANT")
        let wrongIssuer = ScreenerScopeResolution.resolve(.following, covered: covered, sample: false,
                                                          following: [("NVDA", "0000000001")], portfolios: portfolios)
        precondition(wrongIssuer.companies.isEmpty && wrongIssuer.outsideCoverage == ["NVDA"], "a ticker with another CIK isn't the covered listing")
        let noFollows = ScreenerScopeResolution.resolve(.following, covered: covered, sample: false, following: [], portfolios: portfolios)
        precondition(noFollows.companies.isEmpty && noFollows.emptyMessage?.hasPrefix("You aren't following") == true)

        // Portfolio with representative overlap: exact tickers only (GOOGL ≠ GOOG, lowercase never matches).
        let owned = ScreenerScopeResolution.resolve(.portfolio("primary"), covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(owned.state == .portfolio(name: "Core") && symbols(owned) == ["NVDA", "AAPL"] && owned.named == 5)
        precondition(owned.outsideCoverage == ["GOOGL", "VOO", "nvda"])
        precondition(owned.outsideNote == "3 holdings outside comparison coverage: GOOGL, VOO, nvda" && owned.emptyMessage == nil)

        // Empty portfolio and a portfolio entirely outside coverage: explicit states, never widened.
        let none = ScreenerScopeResolution.resolve(.portfolio("p2"), covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(none.companies.isEmpty && none.emptyMessage == "Ideas has no holdings yet." && none.outsideNote == nil)
        let funds = ScreenerScopeResolution.resolve(.portfolio("p3"), covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(funds.companies.isEmpty && funds.outsideCoverage == ["SPY", "VOO"])
        precondition(funds.emptyMessage == "None of the 2 holdings in Index funds are in comparison coverage.")

        // Deleted portfolio, unreadable portfolios, still-loading portfolios: nothing listed, nothing widened.
        let deleted = ScreenerScopeResolution.resolve(.portfolio("gone"), covered: covered, sample: false, following: following, portfolios: portfolios)
        precondition(deleted.state == .missingPortfolio && deleted.companies.isEmpty && deleted.emptyMessage?.contains("no longer saved") == true)
        let unreadable = ScreenerScopeResolution.resolve(.portfolio("primary"), covered: covered, sample: false, following: following, portfolios: nil)
        precondition(unreadable.state == .portfoliosUnreadable && unreadable.companies.isEmpty && unreadable.emptyMessage != nil)
        let loading = ScreenerScopeResolution.resolve(.portfolio("primary"), covered: covered, sample: false, following: following,
                                                      portfolios: [], portfoliosLoading: true)
        precondition(loading.state == .loadingPortfolios && loading.companies.isEmpty && loading.emptyMessage == nil)
        // Loading only affects a portfolio scope.
        precondition(ScreenerScopeResolution.resolve(.all, covered: covered, sample: false, following: following, portfolios: [],
                                                     portfoliosLoading: true).companies.count == covered.count)

        // Sample isolation: fictional figures ignore private following and holdings whatever scope is saved.
        let sampleList = [ResearchCompany(symbol: "NVDA", name: "Fictional", cik: "0001045810"), ResearchCompany(symbol: "MSFT", name: "Fictional", cik: "0000789019")]
        for scope in [ScreenerScope.all, .following, .portfolio("primary"), .portfolio("gone")] {
            let sample = ScreenerScopeResolution.resolve(scope, covered: sampleList, sample: true, following: following, portfolios: portfolios)
            precondition(sample.state == .sample && symbols(sample) == ["NVDA", "MSFT"] && sample.outsideCoverage.isEmpty && sample.named == 0)
        }

        // Scope never reorders or removes covered companies outside its own result, and resolving is pure:
        // the same inputs give the same rows every time (stable as the scope changes back and forth).
        for _ in 0..<3 {
            precondition(ScreenerScopeResolution.resolve(.portfolio("primary"), covered: covered, sample: false,
                                                         following: following, portfolios: portfolios) == owned)
        }
        precondition(covered.map(\.symbol) == ["NVDA", "AMD", "TSM", "GOOG", "AAPL"])

        print("Screener scope: all covered, following by exact listing, portfolio overlap by exact ticker, outside-coverage counts, empty/deleted/unreadable/loading portfolios without widening, and sample isolation passed.")
    }
}

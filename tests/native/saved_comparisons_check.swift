
/// Offline check for saved comparisons. Authored listings and figures only: no real settings,
/// positions, network, provider or model call. Compiled by check_saved_comparisons.py with the
/// comparison models of App/CompanyViews.swift (figures, export, screener scope, saved comparisons).
@main enum SavedComparisonsCheck {
    static let nvda = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
    static let amd = ResearchCompany(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488")
    static let avgo = ResearchCompany(symbol: "AVGO", name: "Broadcom", cik: "0001730168")
    static let goog = ResearchCompany(symbol: "GOOG", name: "Alphabet Inc.", cik: "0001652044")
    static let googl = ResearchCompany(symbol: "GOOGL", name: "Alphabet Inc.", cik: "0001652044")
    static let covered = [nvda, amd, avgo, goog, googl]
    static let limit = 4

    static func saved(_ result: Result<[SavedComparison], SavedComparisonLibrary.Issue>) -> [SavedComparison] {
        guard case .success(let library) = result else { preconditionFailure("expected success, got \(result)") }
        return library
    }

    static func issue(_ result: Result<[SavedComparison], SavedComparisonLibrary.Issue>) -> SavedComparisonLibrary.Issue? {
        if case .failure(let issue) = result { return issue }
        return nil
    }

    static func main() {
        // Save NVIDIA, AMD and Broadcom with the quarterly period: exact listings, no figures stored.
        var library = saved(SavedComparisonLibrary.save(name: "  AI chips ", period: .quarterly, tickers: ["NVDA", "AMD", "AVGO", "NVDA"],
                                                        covered: covered, into: [], limit: limit, id: "g1"))
        precondition(library.count == 1 && library[0].name == "AI chips" && library[0].period == .quarterly)
        precondition(library[0].listings == [.init(nvda), .init(amd), .init(avgo)], "duplicates collapse; order kept")

        // Grouped-listing identity: share classes are separate listings, both savable together.
        library = saved(SavedComparisonLibrary.save(name: "Alphabet classes", period: .annual, tickers: ["GOOGL", "GOOG"],
                                                    covered: covered, into: library, limit: limit, id: "g2"))
        precondition(library[1].listings == [.init(googl), .init(goog)] && Set(library[1].listings.map(\.cik)).count == 1)

        // Save rules: name, duplicates, size, covered listings only (nothing guessed).
        precondition(issue(SavedComparisonLibrary.save(name: " ", period: .annual, tickers: ["NVDA", "AMD"], covered: covered, into: library, limit: limit)) == .name)
        precondition(issue(SavedComparisonLibrary.save(name: String(repeating: "x", count: 61), period: .annual, tickers: ["NVDA", "AMD"],
                                                       covered: covered, into: library, limit: limit)) == .name)
        precondition(issue(SavedComparisonLibrary.save(name: "ai CHIPS", period: .annual, tickers: ["NVDA", "AMD"], covered: covered, into: library, limit: limit)) == .duplicateName)
        precondition(issue(SavedComparisonLibrary.save(name: "One", period: .annual, tickers: ["NVDA"], covered: covered, into: library, limit: limit)) == .notEnoughListings)
        precondition(issue(SavedComparisonLibrary.save(name: "Five", period: .annual, tickers: ["NVDA", "AMD", "AVGO", "GOOG", "GOOGL"],
                                                       covered: covered, into: library, limit: limit)) == .tooManyListings)
        precondition(issue(SavedComparisonLibrary.save(name: "Unknown", period: .annual, tickers: ["NVDA", "TSLA"], covered: covered, into: library, limit: limit)) == .unknownListing)
        let ambiguous = covered + [ResearchCompany(symbol: "AMD", name: "Other", cik: "0000000001")]
        precondition(issue(SavedComparisonLibrary.save(name: "Ambiguous", period: .annual, tickers: ["NVDA", "AMD"], covered: ambiguous, into: library, limit: limit)) == .unknownListing)

        // Reopen against current coverage: period restored, exact listings only, missing listings explicit.
        let reopened = library[0].reopen(in: covered)
        precondition(reopened == .init(period: .quarterly, tickers: ["NVDA", "AMD", "AVGO"], unavailable: []))
        let withoutBroadcom = library[0].reopen(in: [nvda, amd, goog])
        precondition(withoutBroadcom.tickers == ["NVDA", "AMD"] && withoutBroadcom.unavailable == [.init(avgo)])
        // GOOGL no longer covered: never swapped for GOOG, which shares its issuer.
        let classes = library[1].reopen(in: [nvda, goog])
        precondition(classes.tickers == ["GOOG"] && classes.unavailable == [.init(googl)])
        // Same ticker, different issuer now: unavailable, not substituted.
        let relisted = library[0].reopen(in: [nvda, amd, ResearchCompany(symbol: "AVGO", name: "Relisted", cik: "0000000002")])
        precondition(relisted.tickers == ["NVDA", "AMD"] && relisted.unavailable == [.init(avgo)])
        precondition(library[0].reopen(in: []).tickers.isEmpty && library[0].reopen(in: []).unavailable.count == 3)

        // Rename and remove.
        library = saved(SavedComparisonLibrary.rename("g1", to: "Accelerators", in: library))
        precondition(library[0].name == "Accelerators" && library[0].listings.count == 3)
        precondition(issue(SavedComparisonLibrary.rename("g1", to: "ALPHABET classes", in: library)) == .duplicateName)
        precondition(issue(SavedComparisonLibrary.rename("g1", to: "", in: library)) == .name)
        precondition(issue(SavedComparisonLibrary.rename("missing", to: "X", in: library)) == .missing)
        precondition(saved(SavedComparisonLibrary.rename("g1", to: "accelerators", in: library))[0].name == "accelerators", "own name may change case")

        // Persistence and relaunch: minimal stored state, round-trip, corrupt entries dropped individually.
        let stored = SavedComparisonLibrary.encode(library)!
        let json = String(decoding: stored, as: UTF8.self)
        for field in ["revenue", "growth", "margin", "figures", "shares", "cost", "position"] {
            precondition(!json.localizedCaseInsensitiveContains("\"\(field)"), "stores no \(field)")
        }
        let relaunched = SavedComparisonLibrary.load(stored, limit: limit)
        precondition(relaunched == library)
        var corrupt = try! JSONSerialization.jsonObject(with: stored) as! [[String: Any]]
        corrupt.append(["id": "bad1", "name": "Bad period", "period": "Weekly", "listings": [["symbol": "NVDA", "cik": "0001045810"]]])
        corrupt.append(["id": "bad2", "name": "Bad CIK", "period": "Annual", "listings": [["symbol": "NVDA", "cik": "45810"]]])
        corrupt.append(["id": "g1", "name": "Duplicate id", "period": "Annual", "listings": [["symbol": "NVDA", "cik": "0001045810"]]])
        corrupt.append(["id": "bad3", "name": "ACCELERATORS", "period": "Annual", "listings": [["symbol": "AMD", "cik": "0000002488"]]])
        corrupt.append(["id": "bad4", "name": "Too many", "period": "Annual", "listings": (1...5).map { ["symbol": "T\($0)", "cik": "000000000\($0)"] }])
        corrupt.append(["unexpected": true])
        let survived = SavedComparisonLibrary.load(try! JSONSerialization.data(withJSONObject: corrupt), limit: limit)
        precondition(survived == library, "invalid entries dropped one by one")
        precondition(SavedComparisonLibrary.load(Data(), limit: limit).isEmpty && SavedComparisonLibrary.load(Data("not json".utf8), limit: limit).isEmpty)
        library = SavedComparisonLibrary.remove("g1", from: library)
        precondition(library.map(\.id) == ["g2"] && SavedComparisonLibrary.load(SavedComparisonLibrary.encode(library)!, limit: limit) == library)

        // Independent of screener scope and saved screens: separate storage, and scope resolution is unaffected.
        precondition(Set([SavedComparison.storageKey, ScreenerScope.storageKey, "kea.comparison.savedScreen", "kea.comparison.activeScreen"]).count == 4)
        let portfolio = ScreenerPortfolio(id: "p", name: "Core", symbols: ["NVDA"])
        let scoped = ScreenerScopeResolution.resolve(.portfolio("p"), covered: covered, sample: false, following: [], portfolios: [portfolio])
        precondition(scoped.companies.map(\.symbol) == ["NVDA"])
        precondition(saved(SavedComparisonLibrary.save(name: "Outside scope", period: .annual, tickers: ["AMD", "AVGO"], covered: covered,
                                                       into: [], limit: limit, id: "g3"))[0].reopen(in: covered).tickers == ["AMD", "AVGO"],
                     "a saved comparison reopens against coverage, not the screener's current scope")

        // CSV export still works for a reopened comparison; unavailable listings aren't exported as rows.
        let csv = CompanyComparisonExport.csv(period: reopened.period, sample: false, rows: withoutBroadcom.tickers.map { (ticker: $0, figures: nil) })
        precondition(csv.contains("\"NVDA\",\"Quarterly\"") && csv.contains("\"AMD\",\"Quarterly\"") && !csv.contains("AVGO"))

        print("Saved comparisons: exact listings and period, share-class identity, explicit unavailable listings without substitution, save/rename/remove rules, minimal persistence across relaunch with lossy recovery, scope independence and CSV export passed.")
    }
}

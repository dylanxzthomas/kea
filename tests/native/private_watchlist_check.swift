import Foundation

@main struct PrivateWatchlistCheck {
    static func main() throws {
        let directory = ResearchCompany.initial
        let symbols = ["NVDA", "ANT", "AAPL", "TSM", "GOOG"]
        let defaults = symbols.compactMap { symbol in directory.first { $0.symbol == symbol } }
        let key: (ResearchCompany) -> PrivateWatchlistSelection.CompanyID = PrivateWatchlistSelection.CompanyID.init
        let initial = PrivateWatchlistSelection.load(Data(), defaults: defaults)
        precondition(initial.resolved(in: directory).map(\.symbol) == symbols)
        precondition(PrivateWatchlistSelection.load(Data("invalid".utf8), defaults: defaults) == initial)
        let empty = PrivateWatchlistSelection(companies: [])
        precondition(PrivateWatchlistSelection.load(tryBytes(empty), defaults: defaults).resolved(in: directory).isEmpty)
        let chosen = ["GOOGL", "GOOG", "MSFT"].compactMap { symbol in directory.first { $0.symbol == symbol } }
        let saved = PrivateWatchlistSelection(companies: chosen.map(key))
        var edited = saved
        edited.companies.removeFirst()
        precondition(saved.resolved(in: directory).map(\.symbol) == ["GOOGL", "GOOG", "MSFT"])
        let loaded = PrivateWatchlistSelection.load(tryBytes(edited), defaults: defaults)
        precondition(loaded.resolved(in: directory).map(\.symbol) == ["GOOG", "MSFT"])
        let relisted = ResearchCompany(symbol: "GOOG", name: "Different issuer", cik: "0000000001")
        precondition(loaded.resolved(in: [relisted, chosen[2]]) == [chosen[2]])
        precondition(PrivateWatchlistSelection(companies: [key(chosen[2]), key(chosen[2])]).resolved(in: directory) == [chosen[2]])
        for mode: FeedMode? in [nil, .live, .demo] {
            precondition(!PrivateWatchlistSelection.isActive(connected: false, mode: mode))
            precondition(PrivateWatchlistSelection.isActive(connected: true, mode: mode) == (mode != .demo))
        }

        var tapped = initial
        for company in defaults { tapped.toggle(company, in: directory) }
        let afterRelaunch = PrivateWatchlistSelection.load(tryBytes(tapped), defaults: defaults)
        precondition(afterRelaunch == empty)
        for company in chosen { tapped.toggle(company, in: directory) }
        precondition(tapped == saved)
        tapped.toggle(relisted, in: directory)
        precondition(tapped == saved)
        tapped.toggle(chosen[0], in: directory)
        precondition(tapped == edited)
        tapped.toggle(chosen[0], in: directory)
        precondition(tapped.resolved(in: directory) == [chosen[1], chosen[2], chosen[0]])
        print("Verified existing defaults, company Follow persistence, last unfollow, ordering, class aliases, exact issuer binding and independent sample/public following.")
    }
    private static func tryBytes(_ value: PrivateWatchlistSelection) -> Data { try! JSONEncoder().encode(value) }
}

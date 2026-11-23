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
        print("Checked default migration, explicit empty, edit/save isolation, order, ticker aliases, exact issuer identity and duplicate suppression.")
    }
    private static func tryBytes(_ value: PrivateWatchlistSelection) -> Data { try! JSONEncoder().encode(value) }
}

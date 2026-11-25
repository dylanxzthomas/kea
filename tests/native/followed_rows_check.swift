
// Signed-out Today's one watchlist: every followed directory company keeps a row (with or without
// a figure), a stock followed both ways appears once, and share classes of one issuer stay apart.
@main struct FollowedRowsCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        let directory = ResearchCompany.initial
        func symbols(_ list: [ResearchCompany]) -> [String] { list.map(\.symbol) }
        // Follow order is the directory's; a ticker with no known issuer is not invented into a row.
        let shown = FollowedRows.companies(following: ["ANT", "NVDA", "GOOG", "GOOGL", "ZZZZ"], directory: directory)
        check(symbols(shown) == directory.map(\.symbol).filter { ["ANT", "NVDA", "GOOG", "GOOGL"].contains($0) },
              "followed directory companies in directory order, unknown ticker skipped")
        check(shown.contains { $0.symbol == "ANT" }, "a company with no included figure keeps its row (selection never consults figures)")
        check(shown.filter { $0.cik == "0001652044" }.count == 2, "GOOG and GOOGL share an issuer and stay separate rows")
        check(FollowedRows.companies(following: [], directory: directory).isEmpty, "nothing followed, no rows")
        let doubled = directory + [directory.first { $0.symbol == "NVDA" }!]
        check(FollowedRows.companies(following: ["NVDA"], directory: doubled).count == 1, "a repeated directory entry is listed once")

        // Exact listings: drop what Followed companies already shows; keep other share classes and exchanges apart.
        let nvda = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
        let googl = SECListing(symbol: "GOOGL", name: "Alphabet Inc.", cik: "0001652044", exchange: "Nasdaq")
        let mu = SECListing(symbol: "MU", name: "MICRON TECHNOLOGY INC", cik: "0000723125", exchange: "Nasdaq")
        let goog = Array(shown.filter { $0.symbol != "GOOGL" })
        let extra = FollowedRows.extraListings([nvda, googl, mu, mu], shown: goog)
        check(extra.map(\.symbol) == ["GOOGL", "MU"], "NVDA followed both ways appears once; GOOGL kept beside GOOG; MU once")
        check(FollowedRows.extraListings([nvda], shown: []).map(\.id) == [nvda.id], "nothing shown above, the exact listing stays")
        print("followed rows: \(passed) checks passed")
    }
}

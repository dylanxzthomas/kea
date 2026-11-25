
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
        // Table order: revenue is never a key; rows without the sorted value go last in followed order.
        typealias F = FollowedRows.Figure
        let figures = [F(symbol: "NVDA", name: "NVIDIA", periodEnd: "2026-10-25", change: 1.032),
                       F(symbol: "PLTR", name: "Palantir Technologies", periodEnd: nil, change: nil),
                       F(symbol: "AAPL", name: "Apple", periodEnd: "2026-09-26", change: 0.151),
                       F(symbol: "TSM", name: "TSMC", periodEnd: "2026-09-30", change: nil),
                       F(symbol: "GOOG", name: "Alphabet Class C", periodEnd: "2026-09-30", change: 0.247)]
        func symbols(_ sort: FollowedRows.Sort) -> [String] { FollowedRows.order(figures, by: sort).map { figures[$0].symbol } }
        check(symbols(.followed) == ["NVDA", "PLTR", "AAPL", "TSM", "GOOG"], "followed order unchanged")
        check(symbols(.company) == ["GOOG", "AAPL", "NVDA", "PLTR", "TSM"], "A to Z by name")
        check(symbols(.change) == ["NVDA", "GOOG", "AAPL", "PLTR", "TSM"], "highest change first; no change last in followed order")
        check(symbols(.period) == ["NVDA", "TSM", "GOOG", "AAPL", "PLTR"], "latest period first; equal dates keep followed order; missing last")
        check(!FollowedRows.Sort.allCases.map(\.title).contains { $0.lowercased().contains("revenue") }, "revenue is not offered as a cross-currency sort")
        check(FollowedRows.topGrowth(figures)?.symbol == "NVDA", "top growth is the largest verified change")
        check(FollowedRows.topGrowth([figures[0], figures[1]]) == nil, "one comparable figure is not a ranking")
        check(FollowedRows.topGrowth([figures[1], figures[3]]) == nil, "no verified change, no card")
        print("followed rows: \(passed) checks passed")
    }
}

import Foundation

/// Offline check for the Today watchlist sorts. Synthetic figures only; no network, provider,
/// stored app data or model call.
@main struct WatchlistResearchSortCheck {
    typealias Key = WatchlistArrangement.Key
    typealias Entry = WatchlistArrangement.Entry

    static let nvda = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
    static let tsm = ResearchCompany(symbol: "TSM", name: "Taiwan Semiconductor Manufacturing Company Limited", cik: "0001046179")
    static let aapl = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
    static let goog = ResearchCompany(symbol: "GOOG", name: "Alphabet Inc.", cik: "0001652044")
    static let ant = ResearchCompany(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357")
    static let msft = ResearchCompany(symbol: "MSFT", name: "Microsoft", cik: "0000789019")
    static let sec = URL(string: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000200/doc.htm")!

    static func revenue(_ period: WatchlistRevenue.Period, _ end: String, _ change: String?) -> WatchlistRevenue {
        .init(period: period, end: end, amount: 1_000_000_000, currency: "USD", change: change.flatMap { Decimal(string: $0) }, source: sec)
    }

    static func key(_ session: UUID, _ company: ResearchCompany) -> Key { .init(session: session, company: .init(company)) }

    static func symbols(_ rows: [WatchlistArrangement.Row]) -> [String] { rows.map(\.company.symbol) }
    static func groups(_ rows: [WatchlistArrangement.Row]) -> [WatchlistArrangement.Group] { rows.map(\.group) }

    static func main() {
        let session = UUID(), other = UUID()
        let followed = [nvda, tsm, aapl, goog, ant, msft]   // saved manual order
        var entries: [Key: Entry] = [
            key(session, nvda): .init(revenue: revenue(.quarter, "2026-10-26", "0.62"), loaded: true),
            key(session, tsm): .init(revenue: revenue(.month, "2026-10-31", "0.30"), loaded: true),     // monthly: never ranked by growth
            key(session, aapl): .init(revenue: revenue(.quarter, "2026-09-26", "0.08"), loaded: true),
            key(session, goog): .init(revenue: revenue(.quarter, "2026-09-30", nil), loaded: true),      // no comparable prior quarter
            key(session, ant): .init(revenue: revenue(.year, "2025-12-31", "1.20"), loaded: true),      // annual: never ranked by growth
            // MSFT hasn't loaded. Entries for another session or another listing are ignored.
            key(other, msft): .init(revenue: revenue(.quarter, "2026-12-31", "9.99"), loaded: true),
            .init(session: session, company: .init(.init(symbol: "MSFT", name: "Impostor", cik: "0000000001"))):
                .init(revenue: revenue(.quarter, "2026-12-31", "9.99"), loaded: true),
        ]

        // Manual: the saved order, unchanged, all in one group.
        let manual = WatchlistArrangement.arrange(followed, by: .manual, entries: entries, session: session)
        precondition(symbols(manual) == ["NVDA", "TSM", "AAPL", "GOOG", "ANT", "MSFT"] && Set(groups(manual)) == [.ranked])

        // Latest period: any verified period by end date; missing dates last in saved order.
        let latest = WatchlistArrangement.arrange(followed, by: .latestPeriod, entries: entries, session: session)
        precondition(symbols(latest) == ["TSM", "NVDA", "GOOG", "AAPL", "ANT", "MSFT"])
        precondition(groups(latest) == [.ranked, .ranked, .ranked, .ranked, .ranked, .other])

        // Quarterly growth: only quarter figures with a comparable change; the rest stay listed, separately.
        let growth = WatchlistArrangement.arrange(followed, by: .quarterlyGrowth, entries: entries, session: session)
        precondition(symbols(growth) == ["NVDA", "AAPL", "TSM", "GOOG", "ANT", "MSFT"])
        precondition(groups(growth) == [.ranked, .ranked, .other, .other, .other, .other])
        precondition(WatchlistArrangement.quarterlyGrowth(revenue(.month, "2026-10-31", "0.30")) == nil)
        precondition(WatchlistArrangement.quarterlyGrowth(revenue(.year, "2025-12-31", "1.2")) == nil)
        precondition(WatchlistArrangement.quarterlyGrowth(revenue(.quarter, "2026-09-30", nil)) == nil)
        precondition(WatchlistArrangement.quarterlyGrowth(.init(period: .quarter, end: "2026-09-30", amount: 1, currency: "USD",
                                                                change: .nan, source: sec)) == nil)
        precondition(WatchlistArrangement.quarterlyGrowth(revenue(.quarter, "2026-09-30", "-0.05")) == Decimal(string: "-0.05"))

        // Every followed company appears exactly once under every sort; source links stay on the rows' own figures.
        for sort in WatchlistSort.allCases {
            let rows = WatchlistArrangement.arrange(followed, by: sort, entries: entries, session: session)
            precondition(rows.count == followed.count && Set(rows.map(\.id)).count == followed.count, "\(sort)")
        }
        precondition(WatchlistArrangement.arrange(followed + [nvda], by: .quarterlyGrowth, entries: entries, session: session).count == followed.count,
                     "a duplicated listing appears once")

        // Ties keep the saved order.
        entries[key(session, aapl)] = .init(revenue: revenue(.quarter, "2026-10-26", "0.62"), loaded: true)
        precondition(symbols(WatchlistArrangement.arrange(followed, by: .quarterlyGrowth, entries: entries, session: session)).prefix(2) == ["NVDA", "AAPL"])
        precondition(symbols(WatchlistArrangement.arrange([aapl, nvda], by: .quarterlyGrowth, entries: entries, session: session)) == ["AAPL", "NVDA"])
        precondition(symbols(WatchlistArrangement.arrange([aapl, nvda], by: .latestPeriod, entries: entries, session: session)) == ["AAPL", "NVDA"])
        entries[key(session, aapl)] = .init(revenue: revenue(.quarter, "2026-09-26", "0.08"), loaded: true)

        // Stable while rows load: nothing loaded keeps the saved order in the unranked group.
        let none = WatchlistArrangement.arrange(followed, by: .quarterlyGrowth, entries: [:], session: session)
        precondition(symbols(none) == symbols(manual) && Set(groups(none)) == [.other])
        let partial = WatchlistArrangement.arrange(followed, by: .quarterlyGrowth,
                                                   entries: [key(session, aapl): entries[key(session, aapl)]!], session: session)
        precondition(symbols(partial) == ["AAPL", "NVDA", "TSM", "GOOG", "ANT", "MSFT"])
        // A finished row with no figure stays unranked, not dropped.
        var unavailable = entries
        unavailable[key(session, msft)] = .init(revenue: nil, loaded: true)
        precondition(WatchlistArrangement.arrange(followed, by: .latestPeriod, entries: unavailable, session: session).last?.company == msft)

        // Same figures on refresh → identical order. Unfollowing keeps everyone else's relative order.
        precondition(WatchlistArrangement.arrange(followed, by: .quarterlyGrowth, entries: entries, session: session) == growth)
        let unfollowed = followed.filter { $0 != aapl }
        precondition(symbols(WatchlistArrangement.arrange(unfollowed, by: .quarterlyGrowth, entries: entries, session: session))
                     == ["NVDA", "TSM", "GOOG", "ANT", "MSFT"])

        // Another private session sees none of these figures until its own rows report.
        let switched = WatchlistArrangement.arrange(followed, by: .quarterlyGrowth, entries: entries, session: other)
        precondition(symbols(switched).first == "MSFT", "other session's own figure only")
        precondition(groups(switched) == [.ranked, .other, .other, .other, .other, .other])

        // Pruning drops other sessions, unfollowed and unregistered listings.
        let pruned = WatchlistArrangement.pruned(entries, session: session, companies: unfollowed)
        precondition(Set(pruned.keys.map(\.company.symbol)) == ["NVDA", "TSM", "GOOG", "ANT"] && pruned.keys.allSatisfy { $0.session == session })

        // Sorting is a separate display preference; the saved selection and its order are untouched.
        precondition(WatchlistSort.storageKey != PrivateWatchlistSelection.storageKey && WatchlistSort(rawValue: "unknown") == nil)
        let selection = PrivateWatchlistSelection(companies: followed.map(PrivateWatchlistSelection.CompanyID.init))
        let before = selection
        _ = WatchlistSort.allCases.map { WatchlistArrangement.arrange(selection.resolved(in: followed), by: $0, entries: entries, session: session) }
        precondition(selection == before && selection.resolved(in: followed) == followed)
        precondition(WatchlistArrangement.otherTitle(for: .manual) == nil && WatchlistArrangement.otherTitle(for: .quarterlyGrowth) != nil)

        print("Watchlist sorts: saved order default, latest period with missing dates last, comparable-quarter growth with a separate unranked group, ties, loading, refresh, unfollow, session isolation and untouched saved selection passed.")
    }
}

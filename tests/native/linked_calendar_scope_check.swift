// Linked accounts → Upcoming reports (CLAUDE-93): the calendar scope built from exact holdings in the
// selected accounts. Positive and negative scope cases; authored receipts only, no network.
@main enum LinkedCalendarScopeCheck {
    static var counter = 0
    static func position(_ ticker: String, kind: String = "stock", mic: String = "XNAS", currency: String = "USD") -> [String: Any] {
        counter += 1
        return ["id": String(format: "00000000-0000-4000-8000-%012d", counter), "kind": kind, "ticker": ticker, "name": ticker,
                "exchange": mic, "quantity": "1", "average_cost": "1", "currency": currency]
    }

    static func accounts(_ groups: [[[String: Any]]?]) throws -> [BrokeragePortfolioReceipt.Account] {
        let rows = groups.enumerated().map { index, positions -> [String: Any] in
            ["id": String(repeating: String(index + 1), count: 64), "name": "Account \(index + 1)", "positions_as_of": "2026-11-20T20:00:00Z",
             "cash_as_of": NSNull(), "positions": positions ?? NSNull(), "cash": NSNull(), "unsupported_positions": 0]
        }
        let receipt = try ResearchJSON.decoder.decode(BrokeragePortfolioReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade",
             "retrieved_at": "2026-11-20T20:00:00Z", "accounts": rows]))
        try receipt.validate(now: BrokerageSample.now)
        return receipt.accounts
    }

    static func main() throws {
        let directory = ResearchCompany.initial
        let priority = OwnerResearchStore.prioritySymbols.compactMap { symbol in directory.first { $0.symbol == symbol } }
        let covered = EarningsCalendarEvent.coveredCompanies(priority: priority, directory: directory)
        let alphabet = directory.first { $0.symbol == "GOOGL" }!.cik
        precondition(covered.contains { $0.cik == alphabet } && covered.contains { $0.symbol == "AAPL" }, "fixture assumes Apple and Alphabet coverage")

        // Positive: exact holdings bind by issuer across accounts.
        let linked = try accounts([
            [position("AAPL"), position("GOOGL"), position("PLTR"), position("VOO", kind: "etf", mic: "XNYS")],
            [position("GOOG"), position("NVDA", currency: "CAD")],
            nil,
            [],
        ])
        let all = EarningsCalendarLinkedScope.linked(linked, title: "All linked accounts", directory: directory)
        precondition(Set(all.held.map(\.symbol)) == ["AAPL", "GOOGL", "GOOG"], "directory holdings bound by exact ticker and issuer")
        precondition(all.unbound == ["NVDA", "PLTR", "VOO"], "a CAD lot, a wider listing and a fund aren't bound to the directory: \(all.unbound)")
        precondition(all.accounts == 4 && all.unreadableAccounts == 1 && all.emptyAccounts == 1)
        let inScope = all.companies(covered: covered)
        precondition(Set(inScope.map(\.cik)) == [directory.first { $0.symbol == "AAPL" }!.cik, alphabet], "only held issuers; NVDA held in CAD stays out")
        precondition(all.coverageNote(covered: covered) == "Without calendar coverage: NVDA, PLTR, VOO.")
        precondition(all.accountNote == "1 account couldn’t be read, so its holdings aren’t included.")
        precondition(all.emptyMessage(covered: covered, sample: false) == nil)

        // Issuer-level: holding only GOOGL reaches Alphabet's calendar sources.
        let googlOnly = EarningsCalendarLinkedScope.linked(try accounts([[position("GOOGL")]]), title: "Account 1", directory: directory)
        precondition(googlOnly.companies(covered: covered).allSatisfy { $0.cik == alphabet } && !googlOnly.companies(covered: covered).isEmpty)

        // Events: only in-scope issuers, one row per event across both held classes.
        let events = EarningsCalendarEvent.issuerSchedule(companies: covered, now: BrokerageSample.now)
        let scoped = EarningsCalendarPortfolioScope.scoped(events, to: inScope)
        let inScopeSymbols = Set(inScope.map(\.symbol))
        precondition(scoped.allSatisfy { inScopeSymbols.contains($0.symbol) }, "no out-of-scope issuer's dates")
        precondition(Set(scoped.map(\.id)).count == scoped.count, "one row per event")
        precondition(!events.contains { !inScopeSymbols.contains($0.symbol) } || scoped.count < events.count, "out-of-scope events are removed")

        // Negative: an unreadable, empty or uncovered scope explains itself and lists nothing.
        let unreadable = EarningsCalendarLinkedScope.linked(try accounts([nil]), title: "Account 1", directory: directory)
        precondition(unreadable.emptyMessage(covered: covered, sample: false) == "This account couldn’t be read, so no holdings are in scope."
                     && unreadable.companies(covered: covered).isEmpty && unreadable.accountNote == nil)
        let empty = EarningsCalendarLinkedScope.linked(try accounts([[]]), title: "Account 1", directory: directory)
        precondition(empty.emptyMessage(covered: covered, sample: false) == "This account has no holdings.")
        let uncovered = EarningsCalendarLinkedScope.linked(try accounts([[position("PLTR"), position("VOO", kind: "etf", mic: "XNYS")]]), title: "Account 1", directory: directory)
        precondition(uncovered.emptyMessage(covered: covered, sample: false) == "None of these holdings have calendar coverage yet."
                     && uncovered.companies(covered: covered).isEmpty)
        precondition(all.emptyMessage(covered: covered, sample: true) == "Linked holdings don’t scope the fictional sample calendar.")
        let ambiguous = EarningsCalendarLinkedScope.linked(try accounts([[position("AAPL")], [position("AAPL", kind: "adr")]]), title: "All", directory: directory)
        precondition(ambiguous.held.isEmpty && ambiguous.unbound == ["AAPL"], "a ticker reported as two instrument types isn't bound")

        let analog = IssuerCalendarReceipt.analog
        let mongoDB = IssuerCalendarReceipt.mongoDB
        let wider = [analog, mongoDB, mongoDB]
        let starting = try accounts([[position("ADI")], [position("MDB")]])
        let selection = EarningsCalendarLinkedScope.Selection.account(starting[0].id)
        let initial = EarningsCalendarLinkedScope.linked(selection.accounts(in: starting), title: "Account 1", directory: [], wider: wider)
        precondition(initial.listings == [analog] && initial.includes(analog) && !initial.includes(mongoDB))
        let replacement = try accounts([[position("MDB")], [position("ADI")]])
        let refreshed = EarningsCalendarLinkedScope.linked(selection.accounts(in: replacement), title: "Account 1", directory: [], wider: wider)
        precondition(refreshed.listings == [mongoDB] && !refreshed.includes(analog))
        let coverage = [ResearchCompany(symbol: mongoDB.symbol, name: mongoDB.name, cik: mongoDB.cik)]
        precondition(refreshed.emptyMessage(covered: coverage, sample: false) == nil && refreshed.coverageNote(covered: coverage) == nil)
        precondition(refreshed.coverageNote(covered: []) == "Without calendar coverage: MDB.")
        let wrongExchange = try accounts([[position("MDB", mic: "XNYS")]])
        let unmatched = EarningsCalendarLinkedScope.linked(wrongExchange, title: "Account 1", directory: [], wider: wider)
        precondition(unmatched.listings.isEmpty && unmatched.unbound == ["MDB"])
        var broken = replacement[0]
        broken.connectionStatus = .needsReconnect
        let brokenScope = EarningsCalendarLinkedScope.linked([broken], title: "Account 1", directory: [], wider: wider)
        precondition(brokenScope.listings.isEmpty && brokenScope.unreadableAccounts == 1)
        precondition(selection.accounts(in: Array(replacement.dropFirst())).isEmpty && selection.accounts(in: []).isEmpty)
        precondition(EarningsCalendarLinkedScope.Selection.all.accounts(in: Array(replacement.dropFirst())).first?.id == replacement[1].id)

        // In memory only: the scope carries tickers and counts, never account IDs, amounts or positions.
        precondition(Mirror(reflecting: all).children.map(\.label) == ["title", "held", "listings", "unbound", "accounts", "unreadableAccounts", "emptyAccounts"])
        let page = EarningsCalendarPage(month: BrokerageSample.now, upcoming: true)
        let saved = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        precondition(!saved.contains("Account") && !saved.contains(String(repeating: "1", count: 64)), "calendar preferences hold no account data")

        print("Linked calendar scope: exact issuer-level holdings across accounts (GOOG/GOOGL), unbound CAD, wider and fund lots, scoped events, unreadable, empty, uncovered, sample and ambiguous scopes, and no account data in calendar preferences passed.")
    }
}

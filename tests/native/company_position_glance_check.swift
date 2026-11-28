import Foundation

/// Company → Your positions glance (CLAUDE-125): what the entry says about linked holdings from the session's
/// verified brokerage read, before the account detail opens. Fictional accounts; offline; no provider request.
@main enum CompanyPositionGlanceCheck {
    typealias Receipt = BrokeragePortfolioReceipt
    static let english = Locale(identifier: "en_US")
    static let directory = ResearchCompany.initial

    static func lot(_ id: String, _ symbol: String, _ exchange: String?, _ quantity: String) -> Receipt.Position {
        .init(id: id, kind: .stock, ticker: symbol, name: symbol, exchange: exchange, quantity: quantity, averageCost: "12.50", currency: "USD")
    }

    static func account(_ id: String, _ positions: [Receipt.Position]?, unsupported: Int = 0,
                        connection: Receipt.Account.ConnectionStatus? = nil) -> Receipt.Account {
        .init(id: id, name: "Example account \(id.uppercased())", positionsAsOf: "2026-11-26T20:00:00Z", cashAsOf: nil,
              positions: positions, cash: nil, unsupportedPositions: unsupported, connectionStatus: connection)
    }

    static func receipt(_ accounts: [Receipt.Account], status: Receipt.Status = .available) -> Receipt {
        .init(schemaVersion: "brokerage-portfolio-v1", status: status, source: "Example brokerage link",
              retrievedAt: "2026-11-26T20:05:00Z", accounts: accounts)
    }

    static func main() {
        let apple = CompanyPositionContext(company: directory.first { $0.symbol == "AAPL" }!)
        let goog = CompanyPositionContext(company: directory.first { $0.symbol == "GOOG" }!)
        let googl = CompanyPositionContext(company: directory.first { $0.symbol == "GOOGL" }!)
        let none = LinkedPortfolioLastReported()

        // MARK: One verified holding: signed quantity and the account, for the exact share class.
        let a = account("a", [lot("1", "GOOG", "XNAS", "-2.5"), lot("2", "GOOGL", "XNAS", "7"), lot("3", "AAPL", "XNAS", "10")])
        let single = goog.linkedGlance(receipt([a]), previous: none, directory: directory)!
        precondition(single.holdings == [.init(name: "Example account A", shares: -2.5, lastReported: false)])
        precondition(single.lines(locale: english) == ["-2.5 shares · Example account A"], "\(single.lines(locale: english))")
        precondition(googl.linkedGlance(receipt([a]), previous: none, directory: directory)!.lines(locale: english)
                     == ["7 shares · Example account A"], "GOOGL is its own share class")
        let oneShare = account("o", [lot("4", "AAPL", "XNAS", "1")])
        precondition(apple.linkedGlance(receipt([oneShare]), previous: none, directory: directory)!.lines(locale: english)
                     == ["1 share · Example account O"])

        // MARK: Several accounts: a combined compact summary, net only when long and short both appear.
        let b = account("b", [lot("5", "GOOG", "XNGS", "3"), lot("6", "GOOG", nil, "1000")])
        let c = account("c", [lot("7", "AAPL", "XNAS", "5")])
        let several = goog.linkedGlance(receipt([a, b, c]), previous: none, directory: directory)!
        precondition(several.holdings.map(\.shares) == [-2.5, 3] && several.accounts == 3 && several.incomplete == 0)
        precondition(several.lines(locale: english) == ["0.5 shares net across 2 brokerage accounts"], "\(several.lines(locale: english))")
        let appleBoth = apple.linkedGlance(receipt([a, b, c]), previous: none, directory: directory)!
        precondition(appleBoth.lines(locale: english) == ["15 shares across 2 brokerage accounts"])
        precondition(goog.linkedGlance(receipt([a, b]), previous: none, directory: directory)!.lines(locale: Locale(identifier: "de_DE"))
                     .first == "0,5 shares net across 2 brokerage accounts", "the quantity follows the reader's locale")

        // MARK: A confirmed empty account says no position; a removed account drops out.
        let empty = account("e", [])
        let emptyGlance = apple.linkedGlance(receipt([empty]), previous: none, directory: directory)!
        precondition(emptyGlance.holdings.isEmpty && emptyGlance.lines(locale: english) == ["No linked position in 1 brokerage account"])
        precondition(apple.linkedGlance(receipt([]), previous: none, directory: directory) == nil, "no linked accounts: nothing to say")
        var previous = LinkedPortfolioLastReported()
        previous.update([a, c])
        previous.update([c])  // account A was removed from the link
        let afterRemoval = goog.linkedGlance(receipt([c]), previous: previous, directory: directory)!
        precondition(afterRemoval.holdings.isEmpty && afterRemoval.lines(locale: english) == ["No linked position in 1 brokerage account"])
        precondition(goog.linkedGlance(receipt([account("a", nil), c]), previous: previous, directory: directory)!.retained == 0,
                     "a removed account's old holdings never come back")

        // MARK: A partial read keeps the right retained lots, labelled, and states the gap.
        var earlier = LinkedPortfolioLastReported()
        earlier.update([a, b])
        let partial = goog.linkedGlance(receipt([account("a", nil), b]), previous: earlier, directory: directory)!
        precondition(partial.holdings == [.init(name: "Example account A", shares: -2.5, lastReported: true),
                                          .init(name: "Example account B", shares: 3, lastReported: false)])
        precondition(partial.incomplete == 1 && partial.retained == 1)
        precondition(partial.lines(locale: english) == ["0.5 shares net across 2 brokerage accounts",
                     "Holdings check incomplete for 1 of 2 brokerage accounts", "Includes last reported holdings"])
        let googlPartial = googl.linkedGlance(receipt([account("a", nil), b]), previous: earlier, directory: directory)!
        precondition(googlPartial.lines(locale: english) == ["7 shares · Example account A",
                     "Holdings check incomplete for 1 of 2 brokerage accounts", "Last reported holdings"],
                     "the retained lot is the matching share class only")
        let absentFromOldLots = apple.linkedGlance(receipt([account("b", nil), empty]), previous: earlier, directory: directory)!
        precondition(absentFromOldLots.lines(locale: english).first == "Not found in the brokerage accounts Kea could read",
                     "previous holdings cannot confirm current absence")
        // An unreadable account with nothing retained is incomplete, so absence isn't implied.
        let unread = apple.linkedGlance(receipt([account("n", nil), empty]), previous: none, directory: directory)!
        precondition(unread.lines(locale: english) == ["Not found in the brokerage accounts Kea could read",
                                                       "Holdings check incomplete for 1 of 2 brokerage accounts"])
        let allUnread = apple.linkedGlance(receipt([account("n", nil)]), previous: none, directory: directory)!
        precondition(allUnread.lines(locale: english).last == "Holdings check incomplete for every linked account")
        // Positions Kea couldn't identify also leave coverage incomplete, even beside a match.
        let unsupported = apple.linkedGlance(receipt([account("u", [lot("8", "AAPL", "XNAS", "2")], unsupported: 1)]),
                                             previous: none, directory: directory)!
        precondition(unsupported.lines(locale: english) == ["2 shares · Example account U", "Holdings check incomplete for every linked account"])
        // An account that needs reconnecting shows its holdings as last reported.
        let stale = apple.linkedGlance(receipt([account("r", [lot("9", "AAPL", "XNAS", "4")], connection: .needsReconnect)]),
                                       previous: none, directory: directory)!
        precondition(stale.lines(locale: english) == ["4 shares · Example account R",
                     "Holdings check incomplete for every linked account", "Last reported holdings"])

        // MARK: Rejected, unavailable or absent reads, and another issuer, carry nothing forward.
        precondition(goog.linkedGlance(nil, previous: earlier, directory: directory) == nil, "rejection or sample mode passes no receipt")
        precondition(goog.linkedGlance(receipt([a], status: .unavailable), previous: earlier, directory: directory) == nil)
        precondition(goog.linkedGlance(receipt([], status: .notConfigured), previous: earlier, directory: directory) == nil)
        let issuer = CompanyPositionContext(company: .init(symbol: "GOOG", name: "Example issuer", cik: "0000000001"))
        let otherIssuer = issuer.linkedGlance(receipt([a, b]), previous: earlier, directory: directory)!
        precondition(otherIssuer.holdings.isEmpty, "same ticker, different issuer")
        let crowd = SECListing(symbol: "CRWD", name: "CrowdStrike", cik: "0001535527", exchange: "NYSE")
        let wrongVenue = CompanyPositionContext(company: .init(symbol: crowd.symbol, name: crowd.name, cik: crowd.cik), listing: crowd)
        precondition(wrongVenue.linkedGlance(receipt([account("v", [lot("10", "CRWD", "XNAS", "4")])]), previous: none,
                                             directory: directory)!.holdings.isEmpty, "same issuer, different venue")

        print("Company position glance passed share-class identity, one and several accounts, retained lots, coverage gaps and session resets.")
    }
}

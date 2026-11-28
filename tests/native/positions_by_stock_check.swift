import Foundation

/// All accounts → Positions by stock (CLAUDE-92): same and distinct share classes, wider listings, mixed
/// currencies, short lots, partial prices, ambiguous instruments, coverage, and the fictional sample.
/// Authored receipts only; no provider request.
@main enum PositionsByStockCheck {
    static var counter = 0
    static func position(_ ticker: String, _ quantity: String, kind: String = "stock", mic: String = "XNAS", currency: String = "USD") -> [String: Any] {
        counter += 1
        return ["id": String(format: "00000000-0000-4000-8000-%012d", counter), "kind": kind, "ticker": ticker, "name": ticker + " holding",
                "exchange": mic, "quantity": quantity, "average_cost": "10", "currency": currency]
    }

    static func accounts(_ groups: [[[String: Any]]]) throws -> [BrokeragePortfolioReceipt.Account] {
        let rows = groups.enumerated().map { index, positions -> [String: Any] in
            ["id": String(repeating: String(index + 1), count: 64), "name": "Account \(index + 1)", "positions_as_of": "2026-11-20T20:00:00Z",
             "cash_as_of": NSNull(), "positions": positions, "cash": NSNull(), "unsupported_positions": 0]
        }
        let receipt = try ResearchJSON.decoder.decode(BrokeragePortfolioReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade",
             "retrieved_at": "2026-11-20T20:00:00Z", "accounts": rows]))
        try receipt.validate(now: BrokerageSample.now)
        return receipt.accounts
    }

    static func quote(_ ticker: String, _ price: String) throws -> MarketSnapshot {
        let wire = try ResearchJSON.decoder.decode(MarketWire.self, from: JSONSerialization.data(withJSONObject: [
            "ticker": ticker, "currency": "USD", "range": "1D", "status": "available", "feed": "Authored test", "as_of": "2026-11-20T20:59:00Z",
            "session": NSNull(), "price": price, "change": NSNull(), "change_percent": NSNull(), "points": [],
        ]))
        return try MarketSnapshotValidator.validate(wire, symbol: ticker, range: .day)
    }

    static func main() throws {
        let directory = ResearchCompany.initial
        let known = ["AAPL": try quote("AAPL", "200"), "GOOG": try quote("GOOG", "150"), "GOOGL": try quote("GOOGL", "151")]
        let listed: [String: SECListingQuoteReceipt.Quote] = [:]
        func mark(_ position: BrokeragePortfolioReceipt.Position) -> LinkedPositionMark? {
            LinkedPositionMark(position: position, quote: LinkedAccountPricing.quote(for: position, directory: directory, known: known, listed: listed))
        }
        func row(_ summary: PositionsByStock, _ ticker: String) -> PositionsByStock.Row? { summary.rows.first { $0.ticker == ticker } }

        // Same share class across accounts, a short lot, and distinct classes of one issuer.
        let first = try accounts([
            [position("AAPL", "12"), position("GOOG", "3"), position("NVDA", "20")],
            [position("AAPL", "-5"), position("GOOGL", "4"), position("NVDA", "2")],
        ])
        let summary = PositionsByStock.make(accounts: first, directory: directory, mark: mark)
        let apple = row(summary, "AAPL")
        precondition(apple?.netShares == 7 && apple?.accountCount == 2 && apple?.lots.count == 2, "one AAPL row across two accounts, signed net 12 − 5")
        precondition(apple?.marketValue == 1400, "12 × 200 + (−5 × 200), every lot priced")
        let appleLots = apple!.lots.sorted { $0.shares > $1.shares }
        precondition(appleLots[0].position.costChange(at: appleLots[0].mark!.value)?.fraction == 19,
                     "the quote-based percentage uses the same cost baseline as the dollar gain")
        precondition(appleLots[1].position.costChange(at: appleLots[1].mark!.value)?.fraction == -19,
                     "the short loss uses the magnitude of the cost basis")
        precondition(row(summary, "GOOG")?.netShares == 3 && row(summary, "GOOGL")?.netShares == 4, "share classes stay distinct")
        let nvidia = row(summary, "NVDA")
        precondition(nvidia?.netShares == 22 && nvidia?.pricedLots == 0 && nvidia?.marketValue == nil, "no guessed price")
        precondition(summary.rows.map(\.ticker) == ["AAPL", "GOOGL", "GOOG", "NVDA"], "valued rows first, largest first: \(summary.rows.map(\.ticker))")
        precondition(summary.separate == 0)
        precondition(summary.hasCompleteHoldings && summary.reportedAccounts == 2 && summary.totalAccounts == 2)
        let missingHoldings = BrokeragePortfolioReceipt.Account(id: first[1].id, name: first[1].name,
            positionsAsOf: nil, cashAsOf: nil, positions: nil, cash: nil, unsupportedPositions: 0)
        let partialAccounts = PositionsByStock.make(accounts: [first[0], missingHoldings], directory: directory, mark: mark)
        precondition(!partialAccounts.hasCompleteHoldings && partialAccounts.reportedAccounts == 1 && partialAccounts.totalAccounts == 2)
        precondition(row(partialAccounts, "AAPL")?.netShares == 12 && row(partialAccounts, "GOOGL") == nil)
        precondition(LinkedStockExposure.make(partialAccounts) == nil && LinkedStockExposure.brokerage(partialAccounts) == nil)
        let confirmedEmpty = BrokeragePortfolioReceipt.Account(id: first[1].id, name: first[1].name,
            positionsAsOf: first[1].positionsAsOf, cashAsOf: nil, positions: [], cash: nil, unsupportedPositions: 0)
        let synced = PositionsByStock.make(accounts: [first[0], confirmedEmpty], directory: directory, mark: mark)
        precondition(synced.hasCompleteHoldings && synced.reportedAccounts == 2 && LinkedStockExposure.make(synced) != nil)
        let exposure = LinkedStockExposure.make(summary)!
        precondition(exposure.priced == 3 && exposure.known == 4 && exposure.long == 2454 && exposure.short == 0)
        precondition(exposure.holdings.map(\.stock.ticker) == ["AAPL", "GOOGL", "GOOG"])
        precondition(exposure.holdings[0].weight == Decimal(1400) / 2454, "weights use only fully priced stocks")
        let offsets = try accounts([[position("AAPL", "2"), position("GOOG", "-2")], [position("AAPL", "-1")]])
        let coveredExposure = LinkedStockExposure.make(PositionsByStock.make(accounts: offsets, directory: directory, mark: mark))!
        precondition(coveredExposure.long == 200 && coveredExposure.short == 300)
        precondition(coveredExposure.holdings.map(\.weight) == [Decimal(string: "0.6")!, Decimal(string: "0.4")!])
        let neutral = try accounts([[position("AAPL", "1")], [position("AAPL", "-1")]])
        precondition(LinkedStockExposure.make(PositionsByStock.make(accounts: neutral, directory: directory, mark: mark)) == nil)

        // Actual holdings marks can show concentration independently of live quotes.
        func reported(_ ticker: String, quantity: String, value: String, currency: String = "USD") -> [String: Any] {
            var row = position(ticker, quantity, currency: currency)
            row["reported_market_value"] = value
            return row
        }

        let holdings = try accounts([[
            reported("AAPL", quantity: "2", value: "300"),
            reported("GOOG", quantity: "-2", value: "-100"),
            reported("NVDA", quantity: "1", value: "500", currency: "CAD"),
            reported("MSFT", quantity: "1", value: "0"),
            position("TSM", "1"),
        ]])[0]
        let account = BrokeragePortfolioReceipt.Account(
            id: holdings.id, name: holdings.name, positionsAsOf: holdings.positionsAsOf, cashAsOf: nil,
            positions: holdings.positions, cash: nil, unsupportedPositions: 1
        )
        let allocation = BrokerageHoldingsAllocation.make(account, now: BrokerageSample.now)!
        precondition(allocation.included == 4 && allocation.reported == 6 && allocation.groups.map(\.currency) == ["CAD", "USD"])
        let usd = allocation.groups[1]
        precondition(usd.long == 300 && usd.short == 100 && usd.holdings.map(\.position.ticker) == ["AAPL", "GOOG"])
        precondition(usd.holdings.map(\.weight) == [Decimal(3) / 4, Decimal(1) / 4])
        precondition(allocation.groups[0].holdings.first?.weight == 1, "never combine currencies")
        let short = allocation.position(usd.holdings[1].id)
        precondition(short?.holding.weight == Decimal(1) / 4 && short?.holding.value == -100 && short?.group.currency == "USD")
        precondition(allocation.position(allocation.groups[0].holdings[0].id)?.group.currency == "CAD")
        precondition(allocation.position(account.positions!.first { $0.ticker == "TSM" }!.id) == nil)
        let empty = try accounts([[reported("MSFT", quantity: "1", value: "0"), position("TSM", "1")]])[0]
        precondition(BrokerageHoldingsAllocation.make(empty, now: BrokerageSample.now) == nil, "show a chart only for nonzero valued holdings")

        let brokerLots = try accounts([
            [reported("AAPL", quantity: "2", value: "300"), reported("GOOG", quantity: "-2", value: "-100"),
             reported("NVDA", quantity: "1", value: "500", currency: "CAD")],
            [reported("AAPL", quantity: "-1", value: "-40")],
        ])
        let estimates = LinkedBrokerageEstimates.make(brokerLots, now: BrokerageSample.now)!
        precondition(estimates.groups.map(\.currency) == ["CAD", "USD"])
        precondition(estimates.groups[0].estimate.amount == 500 && estimates.groups[0].unrealized == 490)
        precondition(estimates.groups[1].estimate.amount == 160 && estimates.groups[1].unrealized == 170)
        precondition(estimates.groups[0].unrealizedCostBasis == 10 && estimates.groups[1].unrealizedCostBasis == 50,
                     "gross cost stays separate by currency and short positions contribute their absolute cost")
        precondition(estimates.groups[1].included == 3 && estimates.reported == 4)
        let unquoted = PositionsByStock.make(accounts: brokerLots, directory: directory, now: BrokerageSample.now, mark: { _ in nil })
        precondition(row(unquoted, "AAPL")?.marketValue == nil && row(unquoted, "AAPL")?.brokerageValue?.amount == 260)
        let estimatedStocks = LinkedStockExposure.brokerage(unquoted)!
        precondition(estimatedStocks.brokerageDay == "2026-11-20" && estimatedStocks.long == 260 && estimatedStocks.short == 100)
        precondition(estimatedStocks.holdings.map(\.weight) == [Decimal(260) / 360, Decimal(100) / 360])
        let olderAccount = BrokeragePortfolioReceipt.Account(id: brokerLots[1].id, name: brokerLots[1].name,
            positionsAsOf: "2026-11-19T23:59:59Z", cashAsOf: nil,
            positions: brokerLots[1].positions, cash: nil, unsupportedPositions: 0)
        let differentDates = [brokerLots[0], olderAccount]
        let dated = LinkedBrokerageEstimates.make(differentDates, now: BrokerageSample.now)!
        precondition(dated.groups[1].estimate.amount == 200 && dated.groups[1].included == 2 && dated.groups[1].unrealized == nil)
        precondition(dated.groups[1].unrealizedCostBasis == nil, "a mixed-date subtotal does not show a return percentage")
        let mixedDateStocks = PositionsByStock.make(accounts: differentDates, directory: directory, now: BrokerageSample.now, mark: { _ in nil })
        precondition(row(mixedDateStocks, "AAPL")?.brokerageValue == nil, "no cross-date stock total")
        precondition(row(mixedDateStocks, "AAPL")?.lots.compactMap(\.brokerage).count == 2, "dated values remain accessible per account")
        var disabled = brokerLots[1]
        disabled.connectionStatus = .needsReconnect
        let partialSnapshot = LinkedBrokerageEstimates.make([brokerLots[0], disabled], now: BrokerageSample.now)!
        precondition(partialSnapshot.groups[1].unrealized == nil && partialSnapshot.groups[1].included == 2)
        let disabledPosition = disabled.positions![0]
        precondition(BrokerageHoldingEstimate.dated(disabledPosition, account: disabled, now: BrokerageSample.now)?.amount == -40)
        precondition(BrokerageHoldingEstimate.read(disabledPosition, account: disabled, now: BrokerageSample.now) == nil)
        precondition(BrokerageHoldingsAllocation.make(disabled, now: BrokerageSample.now) == nil)
        let partiallyConnected = PositionsByStock.make(accounts: [brokerLots[0], disabled], directory: directory,
                                                        now: BrokerageSample.now, mark: mark)
        precondition(row(partiallyConnected, "AAPL")?.netShares == 1 && row(partiallyConnected, "AAPL")?.marketValue == nil,
                     "last reported shares stay visible but exclude a disconnected lot from the priced total")
        let undated = BrokeragePortfolioReceipt.Account(id: disabled.id, name: disabled.name, positionsAsOf: nil,
            cashAsOf: nil, positions: disabled.positions, cash: nil, unsupportedPositions: 0)
        precondition(BrokerageHoldingEstimate.dated(disabledPosition, account: undated, now: BrokerageSample.now) == nil)
        precondition(BrokerageHoldingsAllocation.make(undated, now: BrokerageSample.now) == nil)
        let future = OwnerFilingCheckValidator.timestamp("2026-11-20T19:45:00Z")!
        precondition(LinkedBrokerageEstimates.make(brokerLots, now: future) == nil)

        // Current combined balances require every account's amount and reporting time.
        var brokerAccounts = try accounts([[], [], []])
        brokerAccounts[0].reportedNetValue = .init(amount: "950", currency: "USD", asOf: "2026-11-20T20:00:00Z")
        brokerAccounts[1].reportedNetValue = .init(amount: "-100", currency: "USD", asOf: "2026-11-20T19:50:00Z")
        brokerAccounts[2].reportedNetValue = .init(amount: "400", currency: "CAD", asOf: "2026-11-20T20:00:00Z")
        let totals = CombinedBrokerageBalance.totals(brokerAccounts)
        precondition(totals.count == 1 && totals[0].currency == "USD" && totals[0].amount == 850 &&
                     totals[0].accounts == 2 && totals[0].day == "2026-11-20" &&
                     totals[0].accountIDs == Set(brokerAccounts.prefix(2).map(\.id)))
        let eachCurrency = CombinedBrokerageBalance.totals(brokerAccounts, includingSingleCurrencyGroups: true)
        precondition(eachCurrency.map(\.currency) == ["CAD", "USD"])
        precondition(eachCurrency[0].amount == 400 && eachCurrency[0].accountIDs == [brokerAccounts[2].id])
        brokerAccounts[2].connectionStatus = .needsReconnect
        precondition(CombinedBrokerageBalance.totals(brokerAccounts).isEmpty)
        brokerAccounts[2].connectionStatus = .active
        brokerAccounts[1].reportedNetValue = .init(amount: "-100", currency: "USD", asOf: "2026-11-19T21:00:00Z")
        precondition(CombinedBrokerageBalance.totals(brokerAccounts).isEmpty)
        brokerAccounts[1].reportedNetValue = .init(amount: "-100", currency: "USD", asOf: nil)
        precondition(CombinedBrokerageBalance.totals(brokerAccounts).isEmpty)

        // Partial prices: one lot without a valid price leaves the row without a total.
        let partial = PositionsByStock.make(accounts: first, directory: directory) { position in
            position.ticker == "AAPL" && position.quantity == "-5" ? nil : mark(position)
        }
        precondition(row(partial, "AAPL")?.pricedLots == 1 && row(partial, "AAPL")?.marketValue == nil, "priced in 1 of 2 accounts, no total")
        precondition(LinkedStockExposure.make(partial)?.long == 1054 && LinkedStockExposure.make(partial)?.priced == 2)

        // Mixed currencies, funds and ambiguous instruments stay in their own accounts.
        let mixed = try accounts([
            [position("AAPL", "10"), position("VOO", "4", kind: "etf", mic: "XNYS"), position("PLTR", "6"), position("BRK.B", "1", mic: "XNYS")],
            [position("AAPL", "3", currency: "CAD"), position("PLTR", "2", kind: "adr"), position("BRK-B", "2", mic: "XNYS"), position("BRK-A", "1", mic: "XNYS")],
        ])
        let coverage = PositionsByStock.make(accounts: mixed, directory: directory, mark: mark)
        precondition(row(coverage, "AAPL")?.netShares == 10 && row(coverage, "AAPL")?.accountCount == 1, "a CAD lot is never added to USD shares")
        precondition(row(coverage, "VOO") == nil, "funds aren't company rows")
        precondition(row(coverage, "PLTR") == nil, "one ticker reported as stock and ADR is ambiguous")
        let berkshireB = coverage.rows.first { $0.id == "listing:BRK-B@NYSE" }
        precondition(berkshireB?.netShares == 3 && berkshireB?.accountCount == 2, "BRK.B and BRK-B are the same verified class")
        precondition(coverage.rows.contains { $0.id == "listing:BRK-A@NYSE" }, "BRK-A stays a distinct class")
        precondition(coverage.separate == 4, "CAD AAPL, VOO and both PLTR lots stay in their accounts: \(coverage.separate)")
        let crossed = PositionsByStock.make(accounts: try accounts([[position("AAPL", "1")], [position("AAPL", "2", kind: "adr")]]),
                                            directory: directory, mark: mark)
        precondition(crossed.rows.isEmpty && crossed.separate == 2, "AAPL as the directory stock and as an ADR is ambiguous")
        let unparseable = try accounts([[position("AAPL", "1")], [position("AAPL", "2")]])
        precondition(PositionsByStock.make(accounts: unparseable, directory: directory, mark: mark).rows.first?.netShares == 3)

        // The fictional CLAUDE-91 sample: its shared AAPL across both accounts, priced from its own fictional quotes.
        guard let sample = BrokerageSample.demo else { fatalError("sample") }
        let sampleSummary = PositionsByStock.make(accounts: sample.portfolio.accounts, directory: directory) { position in
            LinkedPositionMark(position: position, quote: LinkedAccountPricing.quote(for: position, directory: directory, known: sample.quotes, listed: [:]))
        }
        precondition(sampleSummary.rows.map(\.ticker) == ["MSFT", "AAPL", "NVDA"], "\(sampleSummary.rows.map(\.ticker))")
        let sampleApple = row(sampleSummary, "AAPL")
        precondition(sampleApple?.netShares == 17 && sampleApple?.accountCount == 2 && sampleApple?.marketValue == 3230, "17 × 190 across both fictional accounts")
        precondition(sampleApple?.lots.allSatisfy { $0.mark?.feed == BrokerageSample.feed } == true, "fictional source labels kept")

        var lastReported = LinkedPortfolioLastReported()
        lastReported.update(sample.portfolio.accounts)
        let original = sample.portfolio.accounts[0]
        let incomplete = BrokeragePortfolioReceipt.Account(id: original.id, name: original.name,
            positionsAsOf: nil, cashAsOf: nil, positions: nil, cash: nil, unsupportedPositions: 0)
        lastReported.update([incomplete])
        precondition(lastReported.holdings.count == 1 && lastReported.cash.count == 1, "a removed account clears both cached sections")
        precondition(lastReported.holdings[original.id]?.positions.map(\.id) == original.positions?.map(\.id))
        precondition(lastReported.holdings[original.id]?.asOf == original.positionsAsOf)
        precondition(lastReported.cash[original.id]?.asOf == original.cashAsOf)
        precondition(LinkedPortfolioLastReported.unavailable(incomplete) == ["Holdings", "Cash", "Account value"])
        precondition(PositionsByStock.make(accounts: [incomplete], directory: directory, mark: mark).rows.isEmpty,
                     "last reported holdings do not enter the current total")
        let cleared = BrokeragePortfolioReceipt.Account(id: original.id, name: original.name,
            positionsAsOf: nil, cashAsOf: nil, positions: [], cash: [], unsupportedPositions: 0)
        lastReported.update([cleared])
        precondition(lastReported.holdings.isEmpty && lastReported.cash.isEmpty, "a successful undated read supersedes the last dated details")
        precondition(LinkedPortfolioLastReported.unavailable(cleared) == ["Account value"], "confirmed empty lists aren't failures")
        let missingAmount = BrokeragePortfolioReceipt.Account(id: original.id, name: original.name,
            positionsAsOf: nil, cashAsOf: nil, positions: [], cash: [.init(currency: "USD", amount: nil)], unsupportedPositions: 0)
        precondition(LinkedPortfolioLastReported.unavailable(missingAmount) == ["Cash", "Account value"])

        print("Positions by stock: same class across accounts (net with a short lot), distinct GOOG/GOOGL and BRK-A/BRK-B, BRK.B as BRK-B, no guessed or partial totals, CAD, fund and ambiguous lots kept separate, and the fictional sample's shared AAPL passed.")
    }
}

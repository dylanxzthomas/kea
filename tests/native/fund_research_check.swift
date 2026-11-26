import Foundation

@main enum FundResearchCheck {
    static func main() throws {
        let data = try Data(contentsOf: URL(filePath: "App/IncludedFinancials/Fund-QQQ.json"))
        let now = ISO8601DateFormatter().date(from: "2026-11-25T00:00:00Z")!
        let fund = FundResearch.verified(data, now: now)!
        precondition(fund.listing == .init(symbol: "QQQ", name: "Invesco QQQ Trust, Series 1", cik: "0001067839", exchange: "Nasdaq"))
        precondition(fund.expensePercent.value == 0.18 && fund.holdingsAsOf == "2026-06-30" && fund.stocksReported == 102)
        precondition(fund.topWeight == Decimal(string: "45.000247631615")!)
        let holdings = Dictionary(uniqueKeysWithValues: fund.holdings.map { ($0.id, $0) })
        precondition(holdings["67066G104"]?.name == "NVIDIA Corp.")
        precondition(FundResearch.issuersBySecurity["02079K107"]?.symbol == "GOOG")
        precondition(FundResearch.issuersBySecurity["02079K305"]?.symbol == "GOOGL")
        let original = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let mutations: [(inout [String: Any]) -> Void] = [
            { $0["holdings_as_of"] = "2026-11-27" },
            { $0["holdings_accession"] = "0001067839-26-000040" },
            { $0["net_assets_usd"] = "9000000" },
        ]
        for edit in mutations {
            var revised = original
            edit(&revised)
            let changed = try JSONSerialization.data(withJSONObject: revised)
            precondition(FundResearch.verified(changed, now: now) == nil)
        }
        let newerBytes = try Data(contentsOf: URL(filePath: "App/IncludedFinancials/Fund-QQQ-issuer.json"))
        let newer = FundIssuerHoldings.verified(newerBytes, now: now)!
        precondition(newer.holdingsAsOf == "2026-11-23" && newer.topWeightPercent.value == 46.43)
        precondition(newer.holdings.first?.id == "037833100" && newer.holdings.first?.weightPercent.value == 8.78)
        var inaccurate = try JSONSerialization.jsonObject(with: newerBytes) as! [String: Any]
        inaccurate["top_weight_percent"] = "0.46"
        let incorrect = try JSONSerialization.data(withJSONObject: inaccurate)
        precondition(FundIssuerHoldings.verified(incorrect, now: now) == nil)
        let securities: Set<FundPortfolioOverlap.Security> = [
            .init(symbol: "QQQ", cik: "0001067839"), .init(symbol: "AAPL", cik: "0000320193"),
            .init(symbol: "NVDA", cik: "0001045810"), .init(symbol: "GOOG", cik: "0001652044"),
            .init(symbol: "MSFT", cik: "0000000001"),
        ]
        let overlap = FundPortfolioOverlap.make(fund: fund, issuer: newer, securities: securities)!
        precondition(overlap.symbols == ["AAPL", "NVDA"] && overlap.fundWeight == 15.64 && overlap.sourceName == "Invesco")
        precondition(overlap.holdingsAsOf == "2026-11-23")
        let filedOverlap = FundPortfolioOverlap.make(fund: fund, issuer: nil, securities: securities)!
        precondition(filedOverlap.symbols.contains("GOOG") && filedOverlap.holdingsAsOf == "2026-06-30" && filedOverlap.sourceName == "SEC")
        precondition(FundPortfolioOverlap.make(fund: fund, issuer: newer, securities: securities.filter { $0.symbol != "QQQ" }) == nil)
        let maskedByShareClass = securities.filter { ["QQQ", "GOOG"].contains($0.symbol) }
        precondition(FundPortfolioOverlap.make(fund: fund, issuer: newer, securities: maskedByShareClass) == nil)
        verifyLinkedSelection()
        print("QQQ holdings, exact share classes, dated SEC source and net-asset reconciliations passed.")
    }

    private static func verifyLinkedSelection() {
        typealias Position = BrokeragePortfolioReceipt.Position
        let qqq = Position(id: "1", kind: .etf, ticker: "QQQ", name: "Invesco", exchange: "XNAS", quantity: "1", averageCost: nil, currency: "USD")
        precondition(FundResearch.heldListing(for: qqq) == FundResearch.qqq)
        let ambiguousFund = Position(id: "2", kind: .etf, ticker: "QQQ", name: "Invesco", exchange: nil, quantity: "1", averageCost: nil, currency: "USD")
        let differentFund = Position(id: "3", kind: .etf, ticker: "QQQM", name: "Invesco", exchange: "XNAS", quantity: "1", averageCost: nil, currency: "USD")
        let wrongType = Position(id: "4", kind: .stock, ticker: "QQQ", name: "Invesco", exchange: "XNAS", quantity: "1", averageCost: nil, currency: "USD")
        precondition([ambiguousFund, differentFund, wrongType].allSatisfy { FundResearch.heldListing(for: $0) == nil })
        let apple = Position(id: "2", kind: .stock, ticker: "AAPL", name: "Apple", exchange: "XNGS", quantity: "2", averageCost: nil, currency: "USD")
        let sameTickerWrongExchange = Position(id: "3", kind: .stock, ticker: "NVDA", name: "Another listing", exchange: "XNYS", quantity: "2", averageCost: nil, currency: "USD")
        let short = Position(id: "4", kind: .stock, ticker: "MSFT", name: "Microsoft", exchange: "XNAS", quantity: "-1", averageCost: nil, currency: "USD")
        let positions = [qqq, apple, sameTickerWrongExchange, short, apple]
        let account = BrokeragePortfolioReceipt.Account(id: "account", name: "Taxable", positionsAsOf: nil, cashAsOf: nil,
                                                         positions: positions, cash: nil, unsupportedPositions: 0)
        let matched = FundPortfolioOverlap.linked([account])
        precondition(matched == [.init(symbol: "QQQ", cik: "0001067839"), .init(symbol: "AAPL", cik: "0000320193")])
        precondition(FundPortfolioOverlap.linked([]).isEmpty)
    }
}

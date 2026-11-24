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
        print("QQQ holdings, exact share classes, dated SEC source and net-asset reconciliations passed.")
    }
}

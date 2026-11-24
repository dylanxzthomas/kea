import Foundation

@main enum CorporateTransactionsCheck {
    static func main() throws {
        let file = URL(filePath: CommandLine.arguments[1])
        let data = try Data(contentsOf: file)
        let now = ISO8601DateFormatter().date(from: "2026-11-25T01:00:00Z")!
        let deal = CorporateTransaction.decode(data, now: now)!
        precondition(deal.id == "sec-merger:0001535527:0001713683:2026-11-23")
        let posix = Locale(identifier: "en_US_POSIX")
        precondition(deal.transactionValue == Decimal(string: "43.9", locale: posix)
                     && deal.exchangeRatio == Decimal(string: "1.135", locale: posix)
                     && deal.impliedValue == Decimal(string: "260.41", locale: posix))
        precondition(deal.matches(["0001535527"]) && deal.matches(["0001713683"]))
        precondition(deal.matches(["0001535527", "0001713683"]) && deal.matches(nil))
        precondition(!deal.matches(["0000320193"]) && !deal.matches([]))
        precondition(deal.recent(asOf: now) && !deal.recent(asOf: now.addingTimeInterval(31 * 86_400)))
        precondition(CorporateTransaction.decode(data, now: now.addingTimeInterval(-86_400)) == nil)
        let original = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let invalidEdits: [(inout [String: Any]) -> Void] = [
            { $0["basis_day"] = "2026-11-25" },
            { $0["reported_implied_target_share_usd"] = "0" },
            { $0["target"] = $0["buyer"] },
            { document in
                var target = document["target"] as! [String: Any]
                target["form_url"] = "https://www.sec.gov/Archives/edgar/data/1535527/000110465926130785/tm2630454d1_8k.htm"
                document["target"] = target
            }
        ]
        for edit in invalidEdits {
            var invalid = original
            edit(&invalid)
            let bytes = try JSONSerialization.data(withJSONObject: invalid)
            precondition(CorporateTransaction.decode(bytes, now: now) == nil)
        }
        let landData = try Data(contentsOf: URL(filePath: CommandLine.arguments[2]))
        let land = CorporateTransaction.decode(landData, now: now)!
        precondition(land.id == "sec-merger:0001811074:0002104882:2026-11-23" && land.valueBasis == "equity value")
        precondition(land.transactionValue == 3 && land.exchangeRatio == Decimal(string: "0.0831", locale: posix))
        precondition(land.priceBasis == "five-day volume-weighted average share price")
        precondition(land.matches(["0001811074"]) && land.matches(["0002104882"]) && !land.matches([deal.buyer.cik]))
        var wrongLabel = try JSONSerialization.jsonObject(with: landData) as! [String: Any]
        wrongLabel["reported_enterprise_billions_usd"] = "3.0"
        let ambiguous = try JSONSerialization.data(withJSONObject: wrongLabel)
        precondition(CorporateTransaction.decode(ambiguous, now: now) == nil)
        let cashData = try Data(contentsOf: URL(filePath: CommandLine.arguments[3]))
        let cash = CorporateTransaction.decode(cashData, now: now)!
        precondition(cash.id == "sec-merger:0001121404:0001104506:2026-11-24")
        precondition(cash.transactionValue == 41 && cash.cashConsideration == 175 && cash.targetPremiumPercent == 46)
        precondition(cash.buyer.formName == "Form 6-K" && cash.target.formName == "Form 8-K")
        precondition(cash.paymentSummary(locale: posix) == "USD 175.00 in cash per Insmed common share")
        var mixed = try JSONSerialization.jsonObject(with: cashData) as! [String: Any]
        mixed["buyer_shares_per_target_share"] = "1.0"
        let mixedData = try JSONSerialization.data(withJSONObject: mixed)
        precondition(CorporateTransaction.decode(mixedData, now: now) == nil)
        print("Transaction verified SEC issuer identities, announced values, stock and cash terms and exact watchlist scope.")
    }
}

import Foundation

/// The fictional two-account sample (CLAUDE-91): real receipt and history validation, shared and different
/// holdings, totals through the same pricing code as linked accounts, balance histories, and wrong or missing
/// account fixtures. Offline; nothing is read from a provider.
@main enum BrokerageSampleCheck {
    static func main() throws {
        guard let sample = BrokerageSample.demo else { fatalError("the built-in sample must validate") }
        let accounts = sample.portfolio.accounts
        precondition(accounts.map(\.id) == [BrokerageSample.individual, BrokerageSample.retirement], "two named sample accounts")
        precondition(accounts.allSatisfy { $0.name.contains("(fictional)") }, "each account is labeled fictional")
        let tickers = accounts.map { Set(($0.positions ?? []).map(\.ticker)) }
        precondition(tickers[0].intersection(tickers[1]) == ["AAPL"], "one shared company")
        precondition(tickers[0].subtracting(tickers[1]) == ["NVDA"] && tickers[1].subtracting(tickers[0]) == ["MSFT"], "individually different holdings")
        precondition(sample.quotes.values.allSatisfy { $0.feed == BrokerageSample.feed && $0.availability == .available && $0.range == .day })

        // Totals recalculate per scope through the same code as real linked accounts.
        let directory = ResearchCompany.initial
        func summary(_ scope: [BrokeragePortfolioReceipt.Account]) -> LinkedAccountPricing.Summary? {
            LinkedAccountPricing.summary(positions: scope.flatMap { $0.positions ?? [] }, unsupported: 0) { position in
                LinkedPositionMark(position: position, quote: LinkedAccountPricing.quote(for: position, directory: directory, known: sample.quotes, listed: [:]))
            }
        }
        let first = summary([accounts[0]]), second = summary([accounts[1]]), all = summary(accounts)
        precondition(first?.total == 5080 && first?.gain == 1480 && first?.priced == 2, "Individual: 12 × 190 + 20 × 140, against its own cost")
        precondition(second?.total == 4310 && second?.gain == 980, "Retirement: 5 × 190 + 8 × 420")
        precondition(all?.total == 9390 && all?.gain == 2460 && all?.reported == 4, "All accounts sums both")

        // Balance histories: two or more dated points per account, combined only on shared dates in USD.
        for account in accounts {
            let history = sample.history(account.id)
            precondition(history?.status == .available && history?.currency == "USD" && (history?.points.count ?? 0) >= 2, account.name)
        }
        let outcomes = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, CombinedBrokerageHistory.Outcome.receipt(sample.history($0.id)!)) })
        let combined = CombinedBrokerageHistory.combine(accounts.map { .init(id: $0.id, name: $0.name) }, outcomes: outcomes, now: BrokerageSample.now)!
        precondition(combined.groups.count == 1 && combined.title(combined.groups[0]) == "Total value" && combined.omitted.isEmpty)
        precondition(combined.groups[0].points.first?.amount == 10570 && combined.groups[0].points.first?.date == "2026-11-13", "5,960 + 4,610 on the first shared date")

        // Wrong or missing account fixtures are refused, like a real receipt.
        let individual = BrokerageSample.individual, retirement = BrokerageSample.retirement
        func account(_ id: String, name: String = "Sample (fictional)") -> [String: Any] {
            ["id": id, "name": name, "positions_as_of": BrokerageSample.asOf, "cash_as_of": BrokerageSample.asOf, "positions": [],
             "cash": [["currency": "USD", "amount": "1.00"]], "unsupported_positions": 0]
        }
        func history(_ id: String) -> [String: Any] {
            ["schema_version": "brokerage-value-history-v1", "account_id": id, "status": "available", "source": "SnapTrade",
             "retrieved_at": BrokerageSample.asOf, "currency": "USD", "points": [["date": "2026-11-19", "value": "1"], ["date": "2026-11-20", "value": "2"]]]
        }
        let invalid: [(String, [[String: Any]], [[String: Any]])] = [
            ("missing history", [account(individual), account(retirement)], [history(individual)]),
            ("history for another account", [account(individual), account(retirement)], [history(individual), history(String(repeating: "c", count: 64))]),
            ("duplicate history", [account(individual), account(retirement)], [history(individual), history(individual), history(retirement)]),
            ("malformed account ID", [account("sample-account"), account(retirement)], [history(retirement)]),
            ("duplicate account", [account(individual), account(individual)], [history(individual)]),
            ("one account", [account(individual)], [history(individual)]),
        ]
        for (name, rows, histories) in invalid {
            precondition((try? BrokerageSample.make(accounts: rows, histories: histories)) == nil, "accepted an invalid sample: \(name)")
        }
        precondition((try? BrokerageSample.make(accounts: [account(individual), account(retirement)],
                                                histories: [history(individual), history(retirement)])) != nil, "a minimal valid sample")

        print("Brokerage sample: two fictional accounts with a shared and different holdings, per-scope totals 5,080 / 4,310 / 9,390 USD through linked pricing, dated balance histories with a combined total, and \(invalid.count) wrong or missing account fixtures refused.")
    }
}

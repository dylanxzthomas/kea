import Foundation

struct BrokerageActivity: Decodable {
    struct Synchronization: Decodable {
        let syncedThrough: String?
        let initialSyncCompleted: Bool?
    }

    struct Transaction: Decodable, Identifiable {
        enum Kind: String, Decodable {
            case buy, sell, dividend, deposit, withdrawal, reinvestment, interest, fee, tax, transfer, split, adjustment, other
            case substituteDividend = "substitute_dividend", stockDividend = "stock_dividend"
            case capitalGainDistribution = "capital_gain_distribution"
            case optionExpiration = "option_expiration", optionAssignment = "option_assignment", optionExercise = "option_exercise"

            var title: String {
                switch self {
                case .buy: "Buy"
                case .sell: "Sell"
                case .dividend: "Cash dividend"
                case .substituteDividend: "Payment in lieu of dividend"
                case .stockDividend: "Stock dividend"
                case .deposit: "Deposit"
                case .withdrawal: "Withdrawal"
                case .reinvestment: "Dividend reinvestment"
                case .capitalGainDistribution: "Capital-gain distribution"
                case .interest: "Interest"
                case .fee: "Fee"
                case .tax: "Tax"
                case .transfer: "Transfer"
                case .split: "Stock split"
                case .adjustment: "Adjustment"
                case .optionExpiration: "Option expiration"
                case .optionAssignment: "Option assignment"
                case .optionExercise: "Option exercise"
                case .other: "Other activity"
                }
            }
        }

        let id: String
        let date: String?
        let kind: Kind
        let ticker: String?
        let isOption: Bool
        let currency: String?
        let amount: String?
        let units: String?

        var amountValue: Decimal? { amount.flatMap(Self.number) }
        var unitsValue: Decimal? { units.flatMap(Self.number) }
        var title: String {
            if isOption && kind == .buy { return "Option buy" }
            if isOption && kind == .sell { return "Option sell" }
            return kind.title
        }

        private static func number(_ value: String) -> Decimal? {
            guard value.range(of: #"\A-?[0-9]{1,19}(?:\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }

        func validate() throws {
            guard BrokerageValueHistory.validAccount(id),
                  (ticker.map(ResearchCompanyValidator.validSymbol) ?? true), !isOption || ticker == nil,
                  (currency == nil) == (amount == nil),
                  (currency.map { $0.range(of: #"\A[A-Z]{3}\z"#, options: .regularExpression) != nil } ?? true),
                  amount == nil || amountValue != nil, units == nil || unitsValue != nil else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    let schemaVersion: String
    let accountId: String
    let status: BrokerageValueHistory.Status
    let source: String?
    let retrievedAt: String?
    let startDate: String?
    let endDate: String?
    let hasMore: Bool
    let transactions: [Transaction]
    var synchronization: Synchronization? = nil

    func validate(account: String, now: Date) throws {
        guard schemaVersion == "brokerage-activity-v1", BrokerageValueHistory.validAccount(account), account == accountId else {
            throw OwnerResearchError.invalidResponse
        }
        switch status {
        case .available, .empty:
            guard source == "SnapTrade", let checked = retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  checked <= now.addingTimeInterval(60), let start = startDate.flatMap(Self.day), let end = endDate.flatMap(Self.day),
                  end <= checked, checked.timeIntervalSince(end) < 86_400,
                  end.timeIntervalSince(start) == 89 * 86_400,
                  transactions.count <= 100, transactions.isEmpty == (status == .empty),
                  !hasMore || transactions.count == 100,
                  Set(transactions.map(\.id)).count == transactions.count,
                  zip(transactions, transactions.dropFirst()).allSatisfy({ ($0.date ?? "") >= ($1.date ?? "") }) else {
                throw OwnerResearchError.invalidResponse
            }
            if let synchronization {
                guard synchronization.syncedThrough != nil || synchronization.initialSyncCompleted != nil else {
                    throw OwnerResearchError.invalidResponse
                }
                if let raw = synchronization.syncedThrough {
                    guard let day = Self.day(raw), day <= end else { throw OwnerResearchError.invalidResponse }
                }
            }
            for transaction in transactions {
                try transaction.validate()
                if let date = transaction.date {
                    guard let day = Self.day(date), (start...end).contains(day) else { throw OwnerResearchError.invalidResponse }
                }
            }
        case .unavailable, .accountUnavailable, .notConfigured:
            guard source == (status == .notConfigured ? nil : "SnapTrade"), retrievedAt == nil, startDate == nil, endDate == nil,
                  !hasMore, transactions.isEmpty, synchronization == nil else { throw OwnerResearchError.invalidResponse }
        }
    }

    private static func day(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }
}

//
//  BrokerageActivity.swift
//  Kea
//
//  `BrokerageActivity` is one validated page of a linked account's transactions
//  (brokerage-activity-v1, from `owner/v1/brokerage-activity`, sourced from SnapTrade): a 90-day
//  window, up to 100 rows per page. Also holds the deposit/withdrawal review that walks every page
//  and window of a chart interval (`BalanceFundingReview`), the in-memory cache of reviewed
//  results (`ReviewedFunding`) and per-kind cash totals (`CashBreakdown`). Used by
//  BrokerageActivityViews and the portfolio value chart.
//  Design: docs/design/portfolio-and-brokerage.md
//

import Foundation

/// One page of account activity as the server returned it. Call `validate(account:now:window:)`
/// before showing it; every field is checked against the window that was asked for.
struct BrokerageActivity: Decodable {
    /// Which page to read: a 90-day window ending on `through` (nil means the latest window) and a
    /// row offset in steps of `pageSize`.
    struct Window: Hashable {
        static let pageSize = 100
        static let latest = Self()
        let through: String?
        let offset: Int

        private init() {
            through = nil
            offset = 0
        }

        init?(through: String, offset: Int = 0) {
            guard BrokerageActivity.day(through) != nil, Self.validOffset(offset) else { return nil }
            self.through = through
            self.offset = offset
        }

        /// Offsets must be non-negative multiples of 100 and leave room for one more page in Int32.
        static func validOffset(_ offset: Int) -> Bool {
            (0...(Int(Int32.max) - pageSize)).contains(offset) && offset.isMultiple(of: pageSize)
        }
    }

    /// A chart interval between two balance dates. `after` is the opening balance day and is
    /// excluded; activity counts from `firstIncludedDay` through `through`, inclusive.
    struct BalanceInterval: Hashable {
        let after: String
        let through: String
        let firstIncludedDay: String
        let window: Window

        init?(after: String, through: String) {
            guard let opening = BrokerageActivity.day(after), let closing = BrokerageActivity.day(through),
                  opening < closing, let window = Window(through: through) else { return nil }
            self.after = after
            self.through = through
            self.window = window
            firstIncludedDay = opening.addingTimeInterval(86_400)
                .formatted(.iso8601.year().month().day().dateSeparator(.dash))
        }

        func contains(_ reportedDay: String?) -> Bool {
            guard let reportedDay else { return false }
            return reportedDay > after && reportedDay <= through
        }

        /// Deposit and withdrawal totals among `rows` that fall inside the interval (undated rows are
        /// counted as omitted by `CashBreakdown`).
        func reportedFunding(in rows: [Transaction]) -> CashBreakdown {
            CashBreakdown(rows: rows.filter { $0.date == nil || contains($0.date) }, kinds: [.deposit, .withdrawal])
        }

        /// The window ending on `end`, if `end` is inside this interval.
        func earlierWindow(ending end: String?) -> Window? {
            guard let end, contains(end) else { return nil }
            return Window(through: end)
        }

        /// The window ending 90 days after `end`, clamped to the interval's last day.
        func laterWindow(from end: String?) -> Window? {
            guard let end, contains(end), end < through, let day = BrokerageActivity.day(end) else { return nil }
            let next = day.addingTimeInterval(90 * 86_400)
                .formatted(.iso8601.year().month().day().dateSeparator(.dash))
            return Window(through: min(next, through))
        }
    }

    /// Deposits and withdrawals over a whole balance interval, for explaining a balance change.
    /// Reported only when every page and earlier window was read, the brokerage confirmed sync
    /// through the closing date, and every funding row has a date, an amount of the right sign and
    /// the chart's currency. Anything else becomes an `Unavailable` reason.
    struct BalanceFundingReview: Equatable {
        enum Unavailable: Equatable {
            case missingActivity, syncIncomplete, tooManyPages, ambiguousFunding
        }

        enum Outcome: Equatable {
            case reported(BalanceFundingReview)
            case unavailable(Unavailable)
        }

        let deposits: Decimal
        let withdrawals: Decimal
        let hasOtherMovements: Bool
        let syncedThrough: String
        var netDepositsAndWithdrawals: Decimal { deposits + withdrawals }

        /// Balance change minus net funding. Nil when transfers or adjustments also moved the balance,
        /// or when the closing value is a brokerage snapshot that may not line up with activity dates.
        func changeLessFunding(opening: Decimal, closing: Decimal, isSnapshot: Bool) -> Decimal? {
            guard !hasOtherMovements, !isSnapshot else { return nil }
            let remainder = closing - opening - netDepositsAndWithdrawals
            return remainder.isNaN ? nil : remainder
        }

        /// Sums per-account reviews. Nil unless every listed account was reported; the oldest sync date
        /// is kept.
        static func combined(accounts: [String], outcomes: [String: Outcome]) -> Self? {
            let ids = Set(accounts)
            let verified = ids.compactMap { id -> Self? in
                guard case .reported(let review) = outcomes[id] else { return nil }
                return review
            }
            guard verified.count == ids.count, let oldestSync = verified.map(\.syncedThrough).min() else { return nil }
            let deposits = verified.reduce(0) { $0 + $1.deposits }
            let withdrawals = verified.reduce(0) { $0 + $1.withdrawals }
            guard !(deposits + withdrawals).isNaN else { return nil }
            return .init(deposits: deposits, withdrawals: withdrawals,
                         hasOtherMovements: verified.contains(where: \.hasOtherMovements), syncedThrough: oldestSync)
        }

        /// Reviews several accounts in parallel, at most `CombinedBrokerageHistory.maximumInFlight` at a
        /// time. A read error for one account becomes `.missingActivity` for that account only.
        static func readCombined(accounts: [String], interval: BalanceInterval, currency: String,
                                 load: @escaping (String, Window) async throws -> BrokerageActivity?) async throws -> [String: Outcome] {
            var seen = Set<String>()
            var pending = accounts.filter { seen.insert($0).inserted }.makeIterator()
            return try await withThrowingTaskGroup(of: (String, Outcome).self) { group in
                func start() {
                    guard let account = pending.next() else { return }
                    group.addTask {
                        do {
                            let outcome = try await read(account: account, interval: interval, currency: currency, first: nil) {
                                try await load(account, $0)
                            }
                            return (account, outcome)
                        } catch is CancellationError { throw CancellationError() }
                        catch { return (account, .unavailable(.missingActivity)) }
                    }
                }
                for _ in 0..<CombinedBrokerageHistory.maximumInFlight { start() }
                var outcomes: [String: Outcome] = [:]
                while let (account, outcome) = try await group.next() {
                    try Task.checkCancellation()
                    outcomes[account] = outcome
                    start()
                }
                return outcomes
            }
        }

        /// Read the chart's exact interval, including any older dates and extra transaction pages.
        /// The caller supplies the same-session validated account reader.
        static func read(account: String, interval: BalanceInterval, currency: String,
                         first: BrokerageActivity?,
                         load: (Window) async throws -> BrokerageActivity?) async throws -> Outcome {
            var window = interval.window
            var visited = Set<String>()
            var deposits: Decimal = 0
            var withdrawals: Decimal = 0
            var hasOtherMovements = false
            var oldestSync: String?
            var lastDateOnPage: String?
            var pageStart: String?
            // Up to five 90-day windows for the longest chart, with room for transaction paging.
            for _ in 0..<12 {
                try Task.checkCancellation()
                let activity: BrokerageActivity?
                if window == interval.window, let first { activity = first }
                else { activity = try await load(window) }
                guard let activity, activity.accountId == account, [.available, .empty].contains(activity.status),
                      let start = activity.startDate, let end = activity.endDate, end == window.through,
                      let pagination = activity.pagination, pagination.offset == window.offset,
                      window.offset == 0 || (pageStart == start && !activity.transactions.isEmpty) else {
                    return .unavailable(.missingActivity)
                }
                guard activity.synchronization?.initialSyncCompleted == true,
                      let synced = activity.synchronization?.syncedThrough, synced >= interval.through else {
                    return .unavailable(.syncIncomplete)
                }
                if let lastDateOnPage, let firstDate = activity.transactions.first?.date, firstDate > lastDateOnPage {
                    return .unavailable(.missingActivity)
                }
                oldestSync = min(synced, oldestSync ?? synced)
                for row in activity.transactions {
                    guard visited.insert(row.id).inserted else { return .unavailable(.missingActivity) }
                    guard row.date == nil || interval.contains(row.date) else { continue }
                    switch row.kind {
                    case .deposit, .withdrawal:
                        guard row.date != nil, let amount = row.amountValue, row.currency == currency,
                              (row.kind == .deposit ? amount >= 0 : amount <= 0) else {
                            return .unavailable(.ambiguousFunding)
                        }
                        if row.kind == .deposit { deposits += amount }
                        else { withdrawals += amount }
                    case .transfer, .adjustment, .other:
                        hasOtherMovements = true
                    default:
                        break
                    }
                }
                if activity.hasMore {
                    guard let next = Window(through: end, offset: window.offset + Window.pageSize) else {
                        return .unavailable(.missingActivity)
                    }
                    window = next
                    pageStart = start
                    lastDateOnPage = activity.transactions.last?.date
                } else if start > interval.firstIncludedDay, let previousEnd = pagination.previousWindowEnd {
                    guard let earlier = interval.earlierWindow(ending: previousEnd) else {
                        return .unavailable(.missingActivity)
                    }
                    window = earlier
                    lastDateOnPage = nil
                    pageStart = nil
                } else {
                    guard let oldestSync, !(deposits + withdrawals).isNaN else { return .unavailable(.ambiguousFunding) }
                    return .reported(.init(deposits: deposits, withdrawals: withdrawals, hasOtherMovements: hasOtherMovements,
                                           syncedThrough: oldestSync))
                }
            }
            return .unavailable(.tooManyPages)
        }
    }

    /// Dated, verified funding summaries held in memory for one private connection.
    struct ReviewedFunding {
        private struct Entry {
            let interval: BalanceInterval
            let currency: String
            var outcomes: [String: BalanceFundingReview.Outcome]
        }

        private var entries: [Entry] = []

        /// Keeps reported outcomes synced through the interval's end; anything else clears that account.
        /// Only the 8 most recent interval/currency entries are kept.
        mutating func record(_ outcomes: [String: BalanceFundingReview.Outcome], interval: BalanceInterval, currency: String) {
            guard !outcomes.isEmpty else { return }
            let index = entries.firstIndex { $0.interval == interval && $0.currency == currency }
            var entry = index.map { entries.remove(at: $0) } ?? Entry(interval: interval, currency: currency, outcomes: [:])
            for (account, outcome) in outcomes {
                if case .reported(let funding) = outcome, funding.syncedThrough >= interval.through {
                    entry.outcomes[account] = outcome
                } else {
                    entry.outcomes[account] = nil
                }
            }
            if !entry.outcomes.isEmpty { entries.append(entry) }
            entries = Array(entries.suffix(8))
        }

        func funding(accounts: [String], interval: BalanceInterval, currency: String) -> BalanceFundingReview? {
            guard let entry = entries.first(where: { $0.interval == interval && $0.currency == currency }) else { return nil }
            return BalanceFundingReview.combined(accounts: accounts, outcomes: entry.outcomes)
        }

        /// Drops cached outcomes for accounts that are no longer linked.
        mutating func retainAccounts(_ accounts: Set<String>) {
            for index in entries.indices {
                entries[index].outcomes = entries[index].outcomes.filter { accounts.contains($0.key) }
            }
            entries.removeAll { $0.outcomes.isEmpty }
        }
    }

    /// The page offset and, when older activity exists, the end day of the previous 90-day window.
    struct Pagination: Decodable {
        let offset: Int
        let previousWindowEnd: String?
    }

    /// How far the brokerage has synced activity, and whether its first full sync finished.
    struct Synchronization: Decodable {
        let syncedThrough: String?
        let initialSyncCompleted: Bool?
    }

    /// One activity row. Amounts and units arrive as decimal strings and are parsed strictly.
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

        /// Rejects rows with a bad account-style id, an invalid ticker, an option with a ticker, a
        /// currency without an amount (or the reverse), or unparseable numbers.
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

    /// Totals of the given transaction kinds per (kind, currency). Rows with no date, amount or
    /// currency are counted in `omitted` instead of being guessed.
    struct CashBreakdown {
        struct Bucket: Hashable {
            let kind: Transaction.Kind
            let currency: String
        }

        let amounts: [Bucket: Decimal]
        let omitted: Int

        var netByCurrency: [String: Decimal] {
            amounts.reduce(into: [:]) { totals, entry in
                totals[entry.key.currency, default: 0] += entry.value
            }
        }

        init(rows: [Transaction], kinds: [Transaction.Kind]) {
            let included = Set(kinds)
            var amounts: [Bucket: Decimal] = [:]
            var omitted = 0
            for row in rows where included.contains(row.kind) {
                guard row.date != nil, let amount = row.amountValue, let currency = row.currency else {
                    omitted += 1
                    continue
                }
                amounts[.init(kind: row.kind, currency: currency), default: 0] += amount
            }
            self.amounts = amounts
            self.omitted = omitted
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
    var pagination: Pagination? = nil

    /// True when the brokerage hasn't finished syncing the days this page covers.
    var syncPendingForWindow: Bool {
        if synchronization?.initialSyncCompleted == false { return true }
        guard let through = synchronization?.syncedThrough, let endDate else { return false }
        return through < endDate
    }

    /// Checks the schema, account, source ("SnapTrade"), that the window is exactly 90 days and ends
    /// where requested (or within a day of retrieval for the latest page), page size and ordering,
    /// pagination and sync fields, and that every dated row falls inside the window. Non-available
    /// statuses must carry no data.
    func validate(account: String, now: Date, window: Window = .latest) throws {
        guard schemaVersion == "brokerage-activity-v1", BrokerageValueHistory.validAccount(account), account == accountId else {
            throw OwnerResearchError.invalidResponse
        }
        switch status {
        case .available, .empty:
            guard source == "SnapTrade", let checked = retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  checked <= now.addingTimeInterval(60), let start = startDate.flatMap(Self.day), let end = endDate.flatMap(Self.day),
                  end <= checked,
                  window.through.map({ $0 == endDate && pagination != nil }) ?? (checked.timeIntervalSince(end) < 86_400),
                  end.timeIntervalSince(start) == 89 * 86_400,
                  transactions.count <= Window.pageSize, transactions.isEmpty == (status == .empty),
                  !hasMore || transactions.count == Window.pageSize,
                  Set(transactions.map(\.id)).count == transactions.count,
                  zip(transactions, transactions.dropFirst()).allSatisfy({ ($0.date ?? "") >= ($1.date ?? "") }) else {
                throw OwnerResearchError.invalidResponse
            }
            if let pagination {
                guard pagination.offset == window.offset, !hasMore || Window.validOffset(pagination.offset + Window.pageSize) else {
                    throw OwnerResearchError.invalidResponse
                }
                if let previous = pagination.previousWindowEnd {
                    guard let day = Self.day(previous), start.timeIntervalSince(day) == 86_400 else {
                        throw OwnerResearchError.invalidResponse
                    }
                }
            }
            if let synchronization {
                guard synchronization.syncedThrough != nil || synchronization.initialSyncCompleted != nil else {
                    throw OwnerResearchError.invalidResponse
                }
                if let raw = synchronization.syncedThrough {
                    guard let day = Self.day(raw), day <= checked else { throw OwnerResearchError.invalidResponse }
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
                  !hasMore, transactions.isEmpty, synchronization == nil, pagination == nil else { throw OwnerResearchError.invalidResponse }
        }
    }

    /// Parses a "yyyy-MM-dd" day.
    static func day(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }
}

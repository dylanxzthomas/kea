//
//  BrokerageValueHistory.swift
//  Kea
//
//  Linked-account value history. `BrokerageValueHistory` is one account's validated daily estimated
//  values (brokerage-value-history-v1 from `owner/v1/brokerage-history`, sourced from SnapTrade);
//  `CombinedBrokerageHistory` merges accounts per currency on shared dates. `RecordedBrokerageBalances`
//  keeps opt-in balance snapshots and user-entered statement balances as files on this iPhone. The
//  iOS section holds the chart (`ValueHistoryChart`), `CombinedBrokerageHistoryView` and the
//  recorded/statement balance screens.
//  Design: docs/design/portfolio-and-brokerage.md
//  Design: docs/ui/portfolio.md
//

import CryptoKit
import Foundation

// MARK: - Provider history (wire model)

/// One account's estimated daily values as the server returned them. Values are decimal strings;
/// `validate(account:now:)` checks them before anything is charted.
struct BrokerageValueHistory: Decodable {
    enum Status: String, Decodable {
        case available, empty, accountUnavailable = "account_unavailable", unavailable, notConfigured = "not_configured"
    }

    struct Point: Decodable, Identifiable {
        let date: String
        let value: String
        var id: String { date }
        var day: Date? {
            guard date.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(date, dateAllowed: true)
        }
        var amount: Decimal? { Self.decimalAmount(value) }

        fileprivate static func decimalAmount(_ value: String) -> Decimal? {
            guard value.range(of: #"\A-?[0-9]{1,19}(?:\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    let schemaVersion: String
    let accountId: String
    let status: Status
    let source: String?
    let retrievedAt: String?
    let currency: String?
    let points: [Point]

    /// Account ids are opaque 64-character lowercase hex strings from the server.
    static func validAccount(_ id: String) -> Bool {
        id.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    }

    func validate(account: String, now: Date) throws {
        _ = try checkedPoints(account: account, now: now)
    }

    /// Validates the receipt and returns its points. Available histories must come from SnapTrade,
    /// carry one ISO currency, at most 366 strictly increasing dates, all within the year before
    /// retrieval. Non-available statuses must carry no data.
    fileprivate func checkedPoints(account: String, now: Date) throws -> [CombinedBrokerageHistory.Point] {
        guard schemaVersion == "brokerage-value-history-v1", Self.validAccount(account), account == accountId else {
            throw OwnerResearchError.invalidResponse
        }
        switch status {
        case .available, .empty:
            guard source == "SnapTrade", let at = retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  at <= now.addingTimeInterval(60), let currency,
                  currency.range(of: #"\A[A-Z]{3}\z"#, options: .regularExpression) != nil,
                  points.count <= 366, points.isEmpty == (status == .empty),
                  zip(points, points.dropFirst()).allSatisfy({ $0.date < $1.date }) else {
                throw OwnerResearchError.invalidResponse
            }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let latest = utc.startOfDay(for: at)
            let earliest = latest.addingTimeInterval(-365 * 86_400)
            return try points.map { point in
                guard let day = point.day, (earliest...latest).contains(day), let amount = point.amount else {
                    throw OwnerResearchError.invalidResponse
                }
                return .init(date: point.date, day: day, amount: amount)
            }
        case .unavailable, .accountUnavailable, .notConfigured:
            guard source == (status == .notConfigured ? nil : "SnapTrade"), retrievedAt == nil, currency == nil, points.isEmpty else {
                throw OwnerResearchError.invalidResponse
            }
            return []
        }
    }
}

// MARK: - Combining accounts

/// Several linked accounts' estimated value histories, combined only within one reported currency and only
/// on dates every account in that currency group reported. Nothing is converted, filled in or turned into a
/// return. Accounts without a usable history are listed as omitted, with the reason.
struct CombinedBrokerageHistory: Equatable {
    struct Account: Equatable, Hashable, Identifiable {
        let id: String
        let name: String
    }

    enum Reason: String, Equatable {
        case failed, unavailable, noHistory, accountUnavailable, notConfigured, unknownCurrency, unsupported
        case notRecording, noRecordedBalance, recordedReadFailed, noStatementBalance

        var text: String {
            switch self {
            case .failed: "history couldn’t be read"
            case .unavailable: "SnapTrade couldn’t supply history"
            case .noHistory: "no estimated history reported"
            case .accountUnavailable: "account no longer available"
            case .notConfigured: "no brokerage connection"
            case .unknownCurrency: "reported in an unrecognized currency"
            case .unsupported: "history isn’t available on this private desk"
            case .notRecording: "recording is off"
            case .noRecordedBalance: "waiting for a dated balance"
            case .recordedReadFailed: "saved balances couldn’t be read"
            case .noStatementBalance: "no statement balances saved"
            }
        }
    }

    struct Omitted: Equatable {
        let account: Account
        let reason: Reason
    }

    struct Point: Equatable, Identifiable {
        let date: String
        let day: Date
        let amount: Decimal
        var isBrokerageSnapshot = false
        var id: String { date }
    }

    /// One currency's accounts and the dates all of them reported. `points` is empty when they share no date.
    struct Group: Equatable, Identifiable {
        enum Retention: Equatable {
            case missingAccount
            case noSharedDates
        }

        let currency: String
        let accounts: [Account]
        let points: [Point]
        let earliestRetrievedAt: String
        let latestRetrievedAt: String
        var retention: Retention? = nil
        var isRetained: Bool { retention != nil }
        var id: String { currency }

        func includesBrokerageSnapshot(on date: String) -> Bool {
            points.last?.date == date && points.last?.isBrokerageSnapshot == true
        }

        func endsAtReportedBalance(_ amount: Decimal, day: String?, accountIDs: Set<String>) -> Bool {
            guard !isRetained, let day, let end = points.last else { return false }
            return end.date == day && end.amount == amount && Set(accounts.map(\.id)) == accountIDs
        }

        /// Add a dated balance to statement history only when it covers the same accounts and currency.
        func includingLatestBalances(_ linked: [BrokeragePortfolioReceipt.Account], now: Date) -> Self {
            guard let last = points.last, !accounts.isEmpty else { return self }
            let byID = Dictionary(grouping: linked, by: \.id)
            let balances = accounts.compactMap { member -> RecordedBrokerageBalances.Snapshot? in
                guard let matches = byID[member.id], matches.count == 1, let account = matches.first,
                      account.connectionStatus != .disconnected, account.connectionStatus != .needsReconnect,
                      let snapshot = RecordedBrokerageBalances.reportedSnapshot(account.reportedNetValue, now: now),
                      snapshot.currency == currency, snapshot.day > last.date else { return nil }
                return snapshot
            }
            guard balances.count == accounts.count, let first = balances.first, let day = first.point.day,
                  day <= now, balances.allSatisfy({ $0.day == first.day }) else { return self }
            let amounts = balances.compactMap { $0.point.amount }
            let total = amounts.reduce(0, +)
            guard amounts.count == accounts.count, !total.isNaN else { return self }
            let latest = Point(date: first.day, day: day, amount: total, isBrokerageSnapshot: true)
            return .init(currency: currency, accounts: accounts, points: points + [latest],
                         earliestRetrievedAt: earliestRetrievedAt, latestRetrievedAt: latestRetrievedAt, retention: retention)
        }
    }

    enum Outcome {
        case receipt(BrokerageValueHistory)
        /// The desk has no history route (an older server).
        case unsupported
        case failed
    }

    /// Distinct accounts in their original order; a repeated identity counts once.
    let accounts: [Account]
    /// Most-covered currency first, then by currency code.
    let groups: [Group]
    let omitted: [Omitted]

    /// A group is the total only when it covers every requested account.
    func isTotal(_ group: Group) -> Bool { group.accounts.count == accounts.count }
    func title(_ group: Group) -> String { isTotal(group) ? "Total value" : "Covered accounts" }

    /// Accounts outside this group: omitted ones with their reason, and accounts shown in another currency.
    func excluded(from group: Group) -> [(account: Account, note: String)] {
        accounts.compactMap { account in
            if group.accounts.contains(account) { return nil }
            if let omission = omitted.first(where: { $0.account == account }) { return (account, omission.reason.text) }
            if let other = groups.first(where: { $0.accounts.contains(account) }) { return (account, "shown separately in \(other.currency)") }
            return nil
        }
    }

    /// "Checked <time>", or the earliest and latest check when the accounts were read at different times.
    static func checkedRange(_ group: Group, display: (String) -> String) -> String {
        group.earliestRetrievedAt == group.latestRetrievedAt ? "Checked \(display(group.latestRetrievedAt))"
            : "Checked \(display(group.earliestRetrievedAt)) to \(display(group.latestRetrievedAt))"
    }

    static let knownCurrencies = Set(Locale.commonISOCurrencyCodes)

    /// Keep a prior currency series whole during a failed read or when the same covered accounts
    /// report dates that no longer overlap. Changed membership and authoritative omissions replace it.
    func retainingUnavailableGroups(from previous: Self) -> Self {
        guard Set(accounts.map(\.id)) == Set(previous.accounts.map(\.id)) else { return self }
        let failed = Set(omitted.filter { $0.reason == .failed || $0.reason == .unavailable }.map(\.account.id))
        let currentByCurrency = Dictionary(uniqueKeysWithValues: groups.map { ($0.currency, $0) })
        let accountByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        let retained = previous.groups.compactMap { group -> Group? in
            let members = Set(group.accounts.map(\.id))
            let current = currentByCurrency[group.currency]
            let currentMembers = Set(current?.accounts.map(\.id) ?? [])
            guard !group.points.isEmpty else { return nil }
            let retention: Group.Retention
            if members == currentMembers, current?.points.isEmpty == true {
                retention = .noSharedDates
            } else if !members.isDisjoint(with: failed), members.subtracting(failed) == currentMembers {
                retention = .missingAccount
            } else {
                return nil
            }
            let currentAccounts = group.accounts.compactMap { accountByID[$0.id] }
            return .init(currency: group.currency, accounts: currentAccounts, points: group.points,
                         earliestRetrievedAt: group.earliestRetrievedAt, latestRetrievedAt: group.latestRetrievedAt,
                         retention: retention)
        }
        guard !retained.isEmpty else { return self }
        let retainedCurrencies = Set(retained.map(\.currency))
        let retainedAccounts = Set(retained.flatMap { $0.accounts.map(\.id) })
        return .init(accounts: accounts,
                     groups: (groups.filter { !retainedCurrencies.contains($0.currency) } + retained).sorted(by: Self.groupOrder),
                     omitted: omitted.filter { !retainedAccounts.contains($0.account.id) })
    }

    fileprivate struct Member {
        let account: Account
        let points: [Point]
        let stamp: String
    }

    /// Combines validated outcomes. Each outcome is checked against its own account ID first; a receipt that
    /// fails validation counts as failed. Nil when every account came back without a history route.
    static func combine(_ requested: [Account], outcomes: [String: Outcome], now: Date) -> Self? {
        var seen = Set<String>()
        let accounts = requested.filter { seen.insert($0.id).inserted }
        var omitted: [Omitted] = []
        var byCurrency: [String: [Member]] = [:]
        var unsupported = 0
        for account in accounts {
            switch outcomes[account.id] ?? .failed {
            case .failed: omitted.append(.init(account: account, reason: .failed))
            case .unsupported:
                unsupported += 1
                omitted.append(.init(account: account, reason: .unsupported))
            case .receipt(let receipt):
                guard let points = try? receipt.checkedPoints(account: account.id, now: now) else {
                    omitted.append(.init(account: account, reason: .failed))
                    continue
                }
                switch receipt.status {
                case .available:
                    guard let currency = receipt.currency, knownCurrencies.contains(currency) else {
                        omitted.append(.init(account: account, reason: .unknownCurrency))
                        continue
                    }
                    byCurrency[currency, default: []].append(.init(account: account, points: points,
                                                                   stamp: receipt.retrievedAt ?? ""))
                case .empty: omitted.append(.init(account: account, reason: .noHistory))
                case .accountUnavailable: omitted.append(.init(account: account, reason: .accountUnavailable))
                case .unavailable: omitted.append(.init(account: account, reason: .unavailable))
                case .notConfigured: omitted.append(.init(account: account, reason: .notConfigured))
                }
            }
        }
        guard !accounts.isEmpty, unsupported < accounts.count else { return nil }
        return .init(accounts: accounts, groups: groups(byCurrency), omitted: omitted)
    }

    fileprivate static func groups(_ byCurrency: [String: [Member]]) -> [Group] {
        byCurrency.map { currency, members -> Group in
            let daily = members.map { Dictionary(uniqueKeysWithValues: $0.points.map { ($0.date, $0) }) }
            var shared = Set(daily[0].keys)
            for points in daily.dropFirst() { shared.formIntersection(points.keys) }
            let points = shared.sorted().compactMap { date -> Point? in
                let amounts = daily.compactMap { $0[date]?.amount }
                guard let datePoint = daily[0][date] else { return nil }
                return Point(date: date, day: datePoint.day, amount: amounts.reduce(0, +))
            }
            let stamps = members.map(\.stamp).sorted {
                (OwnerFilingCheckValidator.timestamp($0) ?? .distantPast) < (OwnerFilingCheckValidator.timestamp($1) ?? .distantPast)
            }
            return Group(currency: currency, accounts: members.map(\.account), points: points,
                         earliestRetrievedAt: stamps.first ?? "", latestRetrievedAt: stamps.last ?? "")
        }.sorted(by: groupOrder)
    }

    private static func groupOrder(_ first: Group, _ second: Group) -> Bool {
        if first.accounts.count != second.accounts.count { return first.accounts.count > second.accounts.count }
        return first.currency < second.currency
    }

    static let maximumInFlight = 3

    /// Reads each distinct account once, at most `maximumInFlight` at a time, on explicit open or refresh only.
    /// A cancellation (including a session change reported by `read`) ends every read and throws.
    static func read(_ requested: [Account], with read: @escaping (String) async throws -> BrokerageValueHistory?) async throws -> [String: Outcome] {
        var seen = Set<String>()
        let ids = requested.map(\.id).filter { seen.insert($0).inserted }
        var outcomes: [String: Outcome] = [:]
        try await withThrowingTaskGroup(of: (String, Outcome).self) { group in
            var next = ids.makeIterator()
            func start() -> Bool {
                guard let id = next.next() else { return false }
                group.addTask {
                    do { return (id, try await read(id).map(Outcome.receipt) ?? .unsupported) }
                    catch is CancellationError { throw CancellationError() }
                    catch { return (id, .failed) }
                }
                return true
            }
            for _ in 0..<maximumInFlight where start() {}
            while let (id, outcome) = try await group.next() {
                try Task.checkCancellation()
                outcomes[id] = outcome
                _ = start()
            }
        }
        return outcomes
    }
}

/// The change from an earlier value to a later one, with a percent only when the baseline is
/// positive. Init fails if the baseline date isn't earlier.
struct PortfolioValueDifference {
    let baselineDate: String
    let amount: Decimal
    let fraction: Decimal?

    init?(amount: Decimal, date: String, baseline: Decimal, baselineDate: String) {
        guard baselineDate < date, !amount.isNaN, !baseline.isNaN else { return nil }
        let difference = amount - baseline
        guard !difference.isNaN else { return nil }
        self.baselineDate = baselineDate
        self.amount = difference
        let fraction = baseline > 0 ? difference / baseline : nil
        self.fraction = fraction.flatMap { $0.isNaN ? nil : $0 }
    }

    func formatted(currency: String, locale: Locale, useCurrencySymbol: Bool = false) -> String {
        let parts = formattedParts(currency: currency, locale: locale, useCurrencySymbol: useCurrencySymbol)
        return parts.percent.map { "\(parts.amount) (\($0))" } ?? parts.amount
    }

    func formattedParts(currency: String, locale: Locale, useCurrencySymbol: Bool = false) -> (amount: String, percent: String?) {
        let signed: String
        if useCurrencySymbol {
            let money = amount.formatted(.currency(code: currency).locale(locale)
                .presentation(currency == "USD" ? .standard : .isoCode).precision(.fractionLength(2...4)))
            signed = (amount > 0 ? "+" : "") + money
        } else {
            let style = Decimal.FormatStyle.number.precision(.fractionLength(2...4)).locale(locale)
            signed = "\(currency) " + amount.formatted(style.sign(strategy: .always(includingZero: false)))
        }
        guard let fraction else { return (signed, nil) }
        let percent = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let change = fraction.formatted(percent)
        let sign = fraction > 0 && change != Decimal.zero.formatted(percent) ? "+" : ""
        return (signed, sign + change)
    }
}

// MARK: - Balances recorded on this iPhone

/// Opt-in history of exact brokerage balance snapshots. It uses one point per reported UTC day.
struct RecordedBrokerageBalances {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// One account at one server origin. Files are named by a SHA-256 of origin and account, so
    /// neither is stored in plain text.
    struct Scope: Hashable {
        fileprivate let fileName: String
        fileprivate let originFingerprint: String

        init?(origin: String?, account: String) {
            guard let origin, BrokerageValueHistory.validAccount(account) else { return nil }
            fileName = Self.fingerprint(origin + "\n" + account) + ".json"
            originFingerprint = Self.fingerprint(origin)
        }

        fileprivate static func fingerprint(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// One balance at a moment, in one currency, kept as the reported decimal string.
    struct Snapshot: Codable, Equatable {
        let asOf: Date
        let currency: String
        let amount: String

        var day: String { asOf.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }
        fileprivate var utcDay: Date { RecordedBrokerageBalances.utc.startOfDay(for: asOf) }
        var point: BrokerageValueHistory.Point { .init(date: day, value: amount) }

        var isValid: Bool {
            currency.range(of: #"\A[A-Z]{3}\z"#, options: .regularExpression) != nil
                && BrokerageValueHistory.Point.decimalAmount(amount) != nil
        }
    }

    struct History: Codable, Equatable {
        fileprivate(set) var snapshots: [Snapshot] = []
        fileprivate var originFingerprint: String?

        /// Snapshots inside the one-year retention window and not in the future.
        func visible(now: Date) -> [Snapshot] {
            let window = RecordedBrokerageBalances.retentionWindow(now: now)
            let latest = now.addingTimeInterval(60)
            return snapshots.filter { $0.asOf <= latest && window.contains($0.asOf) }
        }
    }

    let directory: URL

    static let recordingsChanged = Notification.Name("kea.brokerage.recordedBalancesChanged")
    static let statementsChanged = Notification.Name("kea.brokerage.statementBalancesChanged")

    struct StatementIssue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    var hasRecordings: Bool { (try? managedFiles().isEmpty) == false }

    /// Older records gain service-scoped refresh eligibility on their next matching account read.
    func hasRecordings(for origin: String) -> Bool {
        guard let files = try? managedFiles() else { return false }
        let fingerprint = Scope.fingerprint(origin)
        struct Origin: Decodable { let originFingerprint: String? }
        return files.contains { file in
            guard let data = try? Data(contentsOf: file),
                  let history = try? ResearchFileStore.decoder.decode(Origin.self, from: data) else { return false }
            return history.originFingerprint == fingerprint
        }
    }

    func eraseAll() throws {
        let files = try managedFiles()
        for file in files {
            let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true || attributes.isSymbolicLink == true else {
                throw CocoaError(.fileWriteUnknown)
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    private func managedFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent.range(of: #"\A[0-9a-f]{64}\.json\z"#, options: .regularExpression) != nil
        }
    }

    /// Balances recorded automatically from portfolio reads, after the user turns recording on.
    static var onDevice: Self { recordings(in: .privateOwner) }

    static func recordings(in files: ResearchFileStore) -> Self {
        .init(directory: files.directory.appendingPathComponent("LinkedBalanceHistory", isDirectory: true))
    }

    /// Closing balances the user typed in or imported from statement CSVs.
    static var statementsOnDevice: Self {
        .init(directory: ResearchFileStore.privateOwner.directory.appendingPathComponent("LinkedStatementBalances", isDirectory: true))
    }

    /// Builds a statement snapshot from user input, throwing a `StatementIssue` with a readable
    /// message when the date, currency or amount is invalid.
    static func statementBalance(day: String, currency: String, amount: String, now: Date) throws -> Snapshot {
        let date = day.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard date.count == 10, let asOf = OwnerFilingCheckValidator.timestamp(date, dateAllowed: true),
              CombinedBrokerageHistory.knownCurrencies.contains(unit) else {
            throw StatementIssue(message: "Enter a date as YYYY-MM-DD and a currency such as USD.")
        }
        let row = Snapshot(asOf: asOf, currency: unit, amount: amount.trimmingCharacters(in: .whitespacesAndNewlines))
        guard row.day == date, retained(row, now: now) else {
            throw StatementIssue(message: "Choose a statement date within the past year.")
        }
        guard row.isValid else {
            throw StatementIssue(message: "Enter the statement’s closing account value, such as 12450.67 or -100.00.")
        }
        return row
    }

    /// Import only after review, never changing the opt-in recorder in the other folder.
    func saveStatementBalances(_ rows: [Snapshot], scope: Scope, now: Date) throws -> History {
        guard !rows.isEmpty, rows.count <= 366,
              rows.allSatisfy({ $0.isValid && CombinedBrokerageHistory.knownCurrencies.contains($0.currency) && Self.retained($0, now: now) }) else {
            throw StatementIssue(message: "Choose up to 366 dated statement balances from the past year.")
        }
        let existing = try read(scope)
        var byDate = Dictionary(uniqueKeysWithValues: (existing?.visible(now: now) ?? []).map { ($0.day, $0) })
        for row in rows {
            if let saved = byDate[row.day] {
                guard saved.currency == row.currency, saved.point.amount == row.point.amount else {
                    throw StatementIssue(message: "There are different totals for \(row.day). Review the statement before saving.")
                }
            } else {
                byDate[row.day] = row
            }
        }
        let result = History(snapshots: byDate.values.sorted { $0.day < $1.day })
        if result != existing { try save(result, scope: scope) }
        return result
    }

    func removeStatementBalance(day: String, scope: Scope, now: Date) throws -> History? {
        guard let history = try read(scope) else { return nil }
        let remaining = History(snapshots: history.visible(now: now).filter { $0.day != day })
        if remaining.snapshots.isEmpty {
            try erase(scope)
            return nil
        }
        if remaining != history { try save(remaining, scope: scope) }
        return remaining
    }

    /// Reads one account's file. Throws if it belongs to another origin or fails validation.
    func read(_ scope: Scope) throws -> History? {
        let url = directory.appendingPathComponent(scope.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let history = try ResearchFileStore.decoder.decode(History.self, from: Data(contentsOf: url))
        guard history.originFingerprint == nil || history.originFingerprint == scope.originFingerprint,
              history.snapshots.count <= 366, history.snapshots.allSatisfy(\.isValid),
              zip(history.snapshots, history.snapshots.dropFirst()).allSatisfy({ $0.utcDay < $1.utcDay }) else {
            throw OwnerResearchError.invalidResponse
        }
        return history
    }

    /// The recorded (or statement) balances for several accounts, combined like provider history.
    /// Accounts with no file, no visible balance or an unknown currency are listed as omitted.
    func combined(_ requested: [CombinedBrokerageHistory.Account], origin: String?, now: Date,
                  usesStatements: Bool = false) -> CombinedBrokerageHistory? {
        guard let origin else { return nil }
        var seen = Set<String>()
        let accounts = requested.filter { seen.insert($0.id).inserted }
        var members: [String: [CombinedBrokerageHistory.Member]] = [:]
        var omitted: [CombinedBrokerageHistory.Omitted] = []
        for account in accounts {
            guard let scope = Scope(origin: origin, account: account.id) else {
                omitted.append(.init(account: account, reason: .recordedReadFailed))
                continue
            }
            do {
                guard let history = try read(scope) else {
                    omitted.append(.init(account: account, reason: usesStatements ? .noStatementBalance : .notRecording))
                    continue
                }
                let snapshots = history.visible(now: now)
                guard let latest = snapshots.last else {
                    omitted.append(.init(account: account, reason: usesStatements ? .noStatementBalance : .noRecordedBalance))
                    continue
                }
                guard CombinedBrokerageHistory.knownCurrencies.contains(latest.currency) else {
                    omitted.append(.init(account: account, reason: .unknownCurrency))
                    continue
                }
                let points = snapshots.compactMap { snapshot -> CombinedBrokerageHistory.Point? in
                    guard snapshot.currency == latest.currency,
                          let amount = BrokerageValueHistory.Point.decimalAmount(snapshot.amount) else { return nil }
                    return .init(date: snapshot.day, day: snapshot.utcDay, amount: amount)
                }
                members[latest.currency, default: []].append(.init(account: account, points: points,
                                                                  stamp: latest.asOf.formatted(.iso8601)))
            } catch {
                omitted.append(.init(account: account, reason: .recordedReadFailed))
            }
        }
        guard !accounts.isEmpty else { return nil }
        return .init(accounts: accounts, groups: CombinedBrokerageHistory.groups(members), omitted: omitted)
    }

    /// Turns recording on for one account by creating its file, seeded with the current balance.
    func enable(_ scope: Scope, value: BrokeragePortfolioReceipt.ReportedNetValue?, now: Date) throws -> History {
        if let history = try record(scope, value: value, now: now) { return history }
        let history = adding(value, to: History(originFingerprint: scope.originFingerprint), now: now)
        try save(history, scope: scope)
        return history
    }

    /// A balance read never creates a file unless the reader enabled recording for this exact account.
    @discardableResult func record(_ scope: Scope, value: BrokeragePortfolioReceipt.ReportedNetValue?, now: Date) throws -> History? {
        try recordChange(scope, value: value, now: now)?.history
    }

    /// Adds today's balance for every connected account that already has recording on. Returns
    /// whether any file changed.
    func record(_ accounts: [BrokeragePortfolioReceipt.Account], origin: String, now: Date) -> Bool {
        var changed = false
        for account in accounts {
            guard account.connectionStatus != .disconnected && account.connectionStatus != .needsReconnect,
                  let scope = Scope(origin: origin, account: account.id),
                  let update = try? recordChange(scope, value: account.reportedNetValue, now: now) else { continue }
            changed = changed || update.changed
        }
        return changed
    }

    private func recordChange(_ scope: Scope, value: BrokeragePortfolioReceipt.ReportedNetValue?, now: Date) throws
        -> (history: History, changed: Bool)? {
        guard let previous = try read(scope) else { return nil }
        var next = adding(value, to: previous, now: now)
        next.originFingerprint = scope.originFingerprint
        if next != previous { try save(next, scope: scope) }
        return (next, next != previous)
    }

    func erase(_ scope: Scope) throws {
        let url = directory.appendingPathComponent(scope.fileName)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Keeps one snapshot per UTC day: a later reading the same day replaces the earlier one.
    private func adding(_ value: BrokeragePortfolioReceipt.ReportedNetValue?, to history: History, now: Date) -> History {
        var rows = history.visible(now: now)
        if let candidate = Self.reportedSnapshot(value, now: now) {
            if let last = rows.last {
                let candidateDay = candidate.utcDay
                let lastDay = last.utcDay
                if candidateDay > lastDay { rows.append(candidate) }
                else if candidateDay == lastDay && candidate.asOf >= last.asOf { rows[rows.count - 1] = candidate }
            } else {
                rows.append(candidate)
            }
        }
        return .init(snapshots: rows, originFingerprint: history.originFingerprint)
    }

    static func reportedSnapshot(_ value: BrokeragePortfolioReceipt.ReportedNetValue?, now: Date) -> Snapshot? {
        guard let value, let asOf = value.asOf.flatMap({ OwnerFilingCheckValidator.timestamp($0) }) else { return nil }
        let snapshot = Snapshot(asOf: asOf, currency: value.currency, amount: value.amount)
        return snapshot.isValid && retained(snapshot, now: now) ? snapshot : nil
    }

    private static func retained(_ snapshot: Snapshot, now: Date) -> Bool {
        snapshot.asOf <= now.addingTimeInterval(60) && retentionWindow(now: now).contains(snapshot.asOf)
    }

    private static func retentionWindow(now: Date) -> Range<Date> {
        let today = utc.startOfDay(for: now)
        return today.addingTimeInterval(-365 * 86_400)..<today.addingTimeInterval(86_400)
    }

    /// Writes atomically with complete file protection, in a folder excluded from backup.
    private func save(_ history: History, scope: Scope) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try ResearchFileStore.encoder.encode(history).write(to: directory.appendingPathComponent(scope.fileName), options: options)
    }
}

#if os(iOS)
import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Chart and screens (iOS)

/// One dated estimated value on the chart. A gap of more than four days starts a new line segment.
struct ValueHistorySample: Identifiable {
    let date: String
    let day: Date
    let amount: Decimal
    let segment: Int
    let plotValue: Double
    var id: Date { day }
    var leadingSeries: Int { segment * 2 }
    var trailingSeries: Int { leadingSeries + 1 }

    init(date: String, day: Date, amount: Decimal, segment: Int) {
        self.date = date
        self.day = day
        self.amount = amount
        self.segment = segment
        plotValue = NSDecimalNumber(decimal: amount).doubleValue
    }

    static func imported(date: String, amount: Decimal) -> Self? {
        guard let day = OwnerFilingCheckValidator.timestamp(date, dateAllowed: true) else { return nil }
        return .init(date: date, day: day, amount: amount, segment: 0)
    }

    /// Chart samples are ordered by date. When a scrub lands between two dates, prefer the earlier one on a tie.
    static func nearestIndex(to date: Date, in values: [Self]) -> Int? {
        guard !values.isEmpty else { return nil }
        var lower = values.startIndex
        var upper = values.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if values[middle].day < date { lower = middle + 1 }
            else { upper = middle }
        }
        if lower == values.startIndex { return lower }
        let previous = lower - 1
        if lower == values.endIndex { return previous }
        return date.timeIntervalSince(values[previous].day) <= values[lower].day.timeIntervalSince(date) ? previous : lower
    }

    func change(from baseline: Self?) -> PortfolioValueDifference? {
        guard let baseline else { return nil }
        return PortfolioValueDifference(amount: amount, date: date, baseline: baseline.amount, baselineDate: baseline.date)
    }
}

/// The selected value in large type with its change since the range's first value.
struct PortfolioValueReadout: View {
    let value: ValueHistorySample
    let change: PortfolioValueDifference?
    let currency: String
    let formattedValue: String
    let context: String
    var firstValueLabel = "First value in this range"
    var integrated = false
    var compact = false
    @Environment(\.locale) private var locale

    var body: some View {
        let figure = FinancialNumberText(text: formattedValue, value: value.amount, contextID: context)
            .font(.display(compact ? .title : .largeTitle, weight: .light)).monospacedDigit()
            .foregroundStyle(Palette.ink)
            .accessibilityIdentifier("portfolio.history.amount")
        if let change {
            let parts = change.formattedParts(currency: currency, locale: locale, useCurrencySymbol: true)
            let text = parts.percent.map { "\(parts.amount) (\($0))" } ?? parts.amount
            let badge = KeaChangePill(change: change.amount, text: parts.amount, measure: .amount,
                                      percentText: parts.percent, relativePercent: change.fraction.map { $0 * 100 })
                .accessibilityLabel("Change in value \(text) since \(ResearchDate.display(change.baselineDate))")
                .accessibilityIdentifier("portfolio.history.changeFromPrevious")
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        figure.fixedSize()
                        badge.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        figure
                        badge
                    }
                }
                Text("Since \(ResearchDate.display(change.baselineDate))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                figure
                if !integrated { Text(firstValueLabel).font(.kea(.caption)).foregroundStyle(Palette.muted) }
            }
        }
    }
}

/// Chart ranges, measured back from the latest reported date in UTC.
enum ValueHistoryRange: String, CaseIterable {
    case week = "1W", month = "1M", threeMonths = "3M", yearToDate = "YTD", year = "1Y"

    var spoken: String {
        switch self {
        case .week: "One week"
        case .month: "One month"
        case .threeMonths: "Three months"
        case .yearToDate: "Year to date"
        case .year: "One year"
        }
    }

    private func start(through latest: Date) -> Date {
        let start: Date?
        switch self {
        case .week: start = Self.utc.date(byAdding: .day, value: -7, to: latest)
        case .month: start = Self.utc.date(byAdding: .month, value: -1, to: latest)
        case .threeMonths: start = Self.utc.date(byAdding: .month, value: -3, to: latest)
        case .yearToDate: start = Self.utc.dateInterval(of: .year, for: latest)?.start
        case .year: start = Self.utc.date(byAdding: .year, value: -1, to: latest)
        }
        return start ?? latest
    }

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Reported dates within the range ending at the latest one. Nothing is filled in between them.
    func samples(_ points: some Collection<(date: String, day: Date, amount: Decimal)>, latest: Date) -> [ValueHistorySample] {
        let start = start(through: latest)
        var group = 0
        var previous: Date?
        return points.compactMap { point in
            guard point.day >= start else { return nil }
            if let previous, point.day.timeIntervalSince(previous) > 4 * 86_400 { group += 1 }
            previous = point.day
            return ValueHistorySample(date: point.date, day: point.day, amount: point.amount, segment: group)
        }
    }
}

/// Dated portfolio values and touch selection, shared by one account and combined accounts.
struct ValueHistoryChart: View {
    let values: [ValueHistorySample]
    let selected: ValueHistorySample
    let change: PortfolioValueDifference?
    @Binding var picked: Date?
    var accessibilityText = "Estimated account value by date"
    var amountLabel = "Estimated value"
    var pointsOnly = false
    var brokeragePoint: Date? = nil
    var integrated = false
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let utc = ValueHistoryRange.utc
        let tint = change.map {
            ChangeTint.forAmount($0.amount, relativePercent: $0.fraction.map { $0 * 100 })
        } ?? Palette.muted
        let cutoff = picked == nil ? nil : selected.day
        chart(cutoff: cutoff, tint: tint)
        .keaChartDateSelection(Binding(get: { picked }, set: { target in
            let nearest = target.flatMap { ValueHistorySample.nearestIndex(to: $0, in: values) }.map { values[$0].day }
            if picked != nearest { picked = nearest }
        }))
        .chartXScale(range: .plotDimension(padding: integrated ? 7 : 14))
        .chartYAxis {
            if !integrated {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel()
                }
            }
        }
        .chartXAxis {
            if !integrated {
                let dates = axisDates
                AxisMarks(values: dates) { mark in
                    AxisGridLine()
                    let date = mark.as(Date.self)
                    let anchor: UnitPoint = dates.count < 2 ? .top
                        : date == dates.first ? .topLeading
                        : date == dates.last ? .topTrailing : .top
                    AxisValueLabel(format: Date.FormatStyle(date: .omitted, time: .omitted, locale: locale,
                                                          calendar: utc, timeZone: utc.timeZone).month(.abbreviated).day(),
                                   centered: false, anchor: anchor)
                }
            }
        }
        .chartYScale(domain: verticalDomain)
        .frame(height: integrated ? 221 : 190)
        .accessibilityIdentifier("portfolio.history.chart")
        .accessibilityLabel(accessibilityText)
        .accessibilityValue("\(ResearchDate.display(selected.date)), \(selected.amount.formatted())")
        .accessibilityAdjustableAction { direction in
            guard let index = values.firstIndex(where: { $0.id == selected.id }) else { return }
            let next: Int
            switch direction {
            case .increment: next = index + 1
            case .decrement: next = index - 1
            @unknown default: return
            }
            if values.indices.contains(next) { picked = values[next].day }
        }
    }

    @ViewBuilder private func chart(cutoff: Date?, tint: Color) -> some View {
        if #available(iOS 18.0, *) {
            Chart {
                guideMarks(cutoff: cutoff)
                if !pointsOnly { historyPlots(cutoff: cutoff, tint: tint) }
                pointMarks(cutoff: cutoff, tint: tint)
            }
        } else {
            Chart {
                guideMarks(cutoff: cutoff)
                if !pointsOnly {
                    ForEach(values) { value in
                        if cutoff.map({ value.day <= $0 }) ?? true {
                            LineMark(x: .value("Date", value.day), y: .value(amountLabel, value.plotValue),
                                     series: .value("Reported interval", value.leadingSeries))
                                .foregroundStyle(tint).lineStyle(leadingLine)
                        }
                        if let cutoff, value.day >= cutoff {
                            LineMark(x: .value("Date", value.day), y: .value(amountLabel, value.plotValue),
                                     series: .value("Reported interval", value.trailingSeries))
                                .foregroundStyle(dimmedLine).lineStyle(trailingLine)
                        }
                    }
                }
                pointMarks(cutoff: cutoff, tint: tint)
            }
        }
    }

    private var leadingLine: StrokeStyle { .init(lineWidth: integrated ? 2.3 : 1.8, lineCap: .round, lineJoin: .round) }
    private var trailingLine: StrokeStyle { .init(lineWidth: 1.7, lineCap: .round, lineJoin: .round) }
    private var dimmedLine: Color { Palette.muted.opacity(0.32) }

    @available(iOS 18.0, *)
    @ChartContentBuilder private func historyPlots(cutoff: Date?, tint: Color) -> some ChartContent {
        let boundary = cutoff.flatMap { ValueHistorySample.nearestIndex(to: $0, in: values) }
        let before = boundary.map { values[...$0] } ?? values[...]
        LinePlot(before, x: .value("Date", \.day), y: .value(amountLabel, \.plotValue),
                 series: .value("Reported interval", \.leadingSeries))
            .foregroundStyle(tint).lineStyle(leadingLine)
        if let boundary, boundary + 1 < values.endIndex {
            LinePlot(values[boundary...], x: .value("Date", \.day), y: .value(amountLabel, \.plotValue),
                     series: .value("Reported interval", \.trailingSeries))
                .foregroundStyle(dimmedLine).lineStyle(trailingLine)
        }
    }

    @ChartContentBuilder private func guideMarks(cutoff: Date?) -> some ChartContent {
        if integrated, let first = values.first, values.count > 1 {
            RuleMark(y: .value("Start of range", first.plotValue))
                .foregroundStyle(Palette.hairline.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                .accessibilityHidden(true)
        }
        if let cutoff, values.count > 1 {
            RuleMark(x: .value("Selected date", cutoff))
                .foregroundStyle(Palette.muted.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .accessibilityHidden(true)
        }
    }

    @ChartContentBuilder private func pointMarks(cutoff: Date?, tint: Color) -> some ChartContent {
        let showAll = pointsOnly || (!integrated && values.count <= 12)
        let markers = values.indices.compactMap { index -> ValueHistorySample? in
            let value = values[index]
            guard value.day != selected.day else { return nil }
            if showAll { return value }
            // Samples are ordered, and successive segments have distinct IDs.
            let continuesBefore = index > values.startIndex && values[index - 1].segment == value.segment
            let continuesAfter = index + 1 < values.endIndex && values[index + 1].segment == value.segment
            return continuesBefore || continuesAfter ? nil : value
        }
        ForEach(markers) { value in
            PointMark(x: .value("Date", value.day), y: .value(amountLabel, value.plotValue))
                .symbol(value.day == brokeragePoint ? .diamond : .circle)
                .foregroundStyle(value.day == brokeragePoint ? Palette.focus
                                 : pointsOnly ? Palette.muted.opacity(0.55)
                                 : (cutoff.map { value.day > $0 } ?? false) ? dimmedLine : tint)
        }
        PointMark(x: .value("Date", selected.day), y: .value(amountLabel, selected.plotValue))
            .symbol(selected.day == brokeragePoint ? .diamond : .circle)
            .foregroundStyle(tint)
    }

    private var verticalDomain: ClosedRange<Double> {
        guard let first = values.first?.plotValue else { return 0...1 }
        var bottom = first
        var top = first
        for value in values.dropFirst() {
            bottom = min(bottom, value.plotValue)
            top = max(top, value.plotValue)
        }
        let padding = max(0.01, max((top - bottom) * 0.12, abs(top) * 0.01))
        return (bottom - padding)...(top + padding)
    }

    private var axisDates: [Date] {
        guard let first = values.first?.day, let last = values.last?.day else { return [] }
        let span = last.timeIntervalSince(first)
        guard span > 0 else { return [first] }
        if !typeSize.isAccessibilitySize, let middle = values.dropFirst().dropLast().min(by: {
            abs($0.day.timeIntervalSince(first) - span / 2) < abs($1.day.timeIntervalSince(first) - span / 2)
        }), (0.30...0.70).contains(middle.day.timeIntervalSince(first) / span) {
            return [first, middle.day, last]
        }
        return [first, last]
    }
}

/// Shows linked balance history inline or in the account reader. Each currency is combined on its own shared dates.
struct CombinedBrokerageHistoryView: View {
    enum Presentation { case inline, account, total }

    private let offeredAccounts: [CombinedBrokerageHistory.Account]
    /// Fictional sample histories, read locally instead of the private server; the view is labeled as such.
    let sampleRead: ((String) async throws -> BrokerageValueHistory?)?
    let presentation: Presentation
    let portfolioRefresh: Int
    private let sampleAccounts: [BrokeragePortfolioReceipt.Account]
    let selectAccount: ((String) -> Void)?

    @Environment(\.locale) private var locale
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var openedAccounts: [CombinedBrokerageHistory.Account]
    @State private var openedSession: UUID?
    @State private var attempt = 0
    @State private var result: (request: Request, state: LoadState)?
    @State private var earlierProvider: (request: Request, history: CombinedBrokerageHistory)?
    @State private var localHistories: LocalHistories?
    @State private var localRevision = 0
    @State private var selection = Selection()
    @State private var refreshingBalances = false
    @State private var balanceRefreshFailed = false

    /// The chosen range, touched date, currency group and source.
    private struct Selection {
        var range = ValueHistoryRange.threeMonths
        var picked: Date?
        var currency: String?
        var source: Source?
        var showLatestBrokerageBalance: Bool?
    }

    init(accounts: [CombinedBrokerageHistory.Account], sampleRead: ((String) async throws -> BrokerageValueHistory?)? = nil,
         presentation: Presentation = .total, portfolioRefresh: Int = 0,
         recordedAccounts: [BrokeragePortfolioReceipt.Account] = [], selectAccount: ((String) -> Void)? = nil,
         session: UUID? = nil) {
        self.offeredAccounts = accounts
        self.sampleRead = sampleRead
        self.presentation = presentation
        self.portfolioRefresh = portfolioRefresh
        self.sampleAccounts = sampleRead == nil ? [] : recordedAccounts
        self.selectAccount = selectAccount
        _openedAccounts = State(initialValue: accounts)
        _openedSession = State(initialValue: session)
    }

    private var inline: Bool { presentation == .inline }
    private var accounts: [CombinedBrokerageHistory.Account] { inline ? offeredAccounts : openedAccounts }
    private var sameSession: Bool { inline || openedSession == owner.sessionID }
    private var recordedAccounts: [BrokeragePortfolioReceipt.Account] {
        if sampleRead != nil { return sampleAccounts }
        guard sameSession, owner.isConnected, let receipt = owner.recentBrokeragePortfolio, receipt.status == .available else { return [] }
        return accounts.compactMap { member in receipt.accounts.first { $0.id == member.id } }
    }

    private struct InlineBalance {
        let amount: Decimal
        let currency: String
        let utcDay: String?
        let syncedAt: Date?
        let accountIDs: Set<String>
        var isLastReported = false

        func text(locale: Locale) -> String {
            amount.formatted(.currency(code: currency).locale(locale).presentation(currency == "USD" ? .standard : .isoCode))
        }

        func syncText(locale: Locale) -> String {
            if let syncedAt {
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.setLocalizedDateFormatFromTemplate("MMM d jm z")
                return "Synced " + formatter.string(from: syncedAt)
            }
            if let utcDay { return "Reported " + ResearchDate.display(utcDay) + " UTC" }
            return "Sync time unavailable"
        }
    }

    private var inlineBalances: [InlineBalance] {
        guard sampleRead != nil || owner.hasBrokerageAccounts(accounts.map(\.id)) else { return [] }
        if let account = recordedAccounts.first, recordedAccounts.count == 1,
           let value = account.reportedNetValue,
           let amount = Decimal(string: value.amount, locale: Locale(identifier: "en_US_POSIX")), !amount.isNaN {
            let stamp = value.asOf.flatMap { OwnerFilingCheckValidator.timestamp($0) }
            let day = stamp?.formatted(.iso8601.year().month().day().dateSeparator(.dash))
            return [.init(amount: amount, currency: value.currency, utcDay: day, syncedAt: stamp, accountIDs: [account.id],
                          isLastReported: account.connectionStatus == .disconnected || account.connectionStatus == .needsReconnect)]
        }
        return CombinedBrokerageBalance.totals(recordedAccounts, includingSingleCurrencyGroups: true).map {
            .init(amount: $0.amount, currency: $0.currency, utcDay: $0.day, syncedAt: nil, accountIDs: $0.accountIDs)
        }
    }

    private var inlineHasBalanceSeries: Bool {
        guard let source = selectedSource, let history = history(for: source), let group = preferredGroup(history) else { return false }
        return !displayedBalances(group, source: source).points.isEmpty
    }

    private func preferredGroup(_ history: CombinedBrokerageHistory) -> CombinedBrokerageHistory.Group? {
        history.groups.first { $0.currency == selection.currency }
            ?? history.groups.first { !$0.points.isEmpty } ?? history.groups.first
    }

    private func liveBalanceIdentifier(_ currency: String) -> String {
        accounts.count == 1 ? "brokerage.accountValue" : "brokerage.combinedBalance.\(currency)"
    }

    private func balanceHeadline(_ balance: InlineBalance) -> some View {
        let title: String = if balance.isLastReported { "Last reported balance" }
            else if accounts.count == 1 { "Account value" }
            else if balance.accountIDs.count > 1 { "Combined \(balance.currency) balance" }
            else { "\(balance.currency) account balance" }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            FinancialNumberText(text: balance.text(locale: locale), value: balance.amount,
                                contextID: "portfolio-current|\(owner.sessionID)|\(accounts.map(\.id))|\(balance.currency)")
                .font(.display(.largeTitle, weight: .light)).monospacedDigit()
            Text(balance.syncText(locale: locale)).font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(liveBalanceIdentifier(balance.currency))
    }

    /// Where a chart's values come from: the provider's estimates, balances recorded on this iPhone,
    /// or statement balances the user entered.
    private enum Source: String, CaseIterable, Identifiable {
        case snapTrade = "SnapTrade"
        case recorded = "On this iPhone"
        case statements = "Statements"

        var id: Self { self }

        var chartLabel: String {
            switch self {
            case .snapTrade: "Estimated account value"
            case .recorded: "Recorded account balances"
            case .statements: "Statement closing balances"
            }
        }

        var amountLabel: String {
            switch self {
            case .snapTrade: "Estimated value"
            case .recorded: "Reported balance"
            case .statements: "Closing balance"
            }
        }
    }

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let ids: [String]
        let attempt: Int
        let portfolioRefresh: Int

        func hasSameScope(as other: Self) -> Bool {
            connected && other.connected && session == other.session && ids == other.ids
        }
    }

    private struct LocalRequest: Equatable {
        let session: UUID
        let origin: String
        let accounts: [CombinedBrokerageHistory.Account]
        let revision: Int
    }

    private struct LocalHistories {
        let request: LocalRequest
        let recorded: CombinedBrokerageHistory?
        let statements: CombinedBrokerageHistory?
    }

    private enum LoadState {
        case unsupported, failed, loaded(CombinedBrokerageHistory)

        var chartableHistory: CombinedBrokerageHistory? {
            switch self {
            case .loaded(let history):
                return history.groups.contains { !$0.points.isEmpty } ? history : nil
            case .unsupported, .failed:
                return nil
            }
        }
    }

    private var request: Request {
        let available = sameSession && !accounts.isEmpty && recordedAccounts.count == accounts.count
        return .init(session: owner.sessionID, connected: sampleRead != nil || available,
              ids: accounts.map(\.id), attempt: attempt, portfolioRefresh: portfolioRefresh)
    }
    private var localRequest: LocalRequest? {
        guard request.connected, sampleRead == nil, !recordedAccounts.isEmpty, let origin = owner.returnOrigin else { return nil }
        return .init(session: owner.sessionID, origin: origin, accounts: accounts, revision: localRevision)
    }
    private var currentLocalHistories: LocalHistories? {
        guard let localHistories, localHistories.request == localRequest else { return nil }
        return localHistories
    }
    private var state: LoadState? {
        let key = request
        if let result {
            if result.request == key { return result.state }
            if result.request.hasSameScope(as: key), let history = result.state.chartableHistory {
                return .loaded(history)
            }
        }
        if let earlierProvider, earlierProvider.request.hasSameScope(as: key) { return .loaded(earlierProvider.history) }
        return nil
    }

    private func history(for source: Source) -> CombinedBrokerageHistory? {
        switch source {
        case .snapTrade: state?.chartableHistory
        case .recorded: currentLocalHistories?.recorded
        case .statements: currentLocalHistories?.statements
        }
    }

    private var availableSources: [Source] {
        Source.allCases.filter { history(for: $0)?.groups.isEmpty == false }
    }

    private var selectedSource: Source? {
        let available = availableSources
        if let source = selection.source, available.contains(source) { return source }
        return available.first(where: hasChart)
            ?? available.first { history(for: $0)?.groups.contains { !$0.points.isEmpty } == true }
            ?? available.first
    }

    private func hasChart(_ source: Source) -> Bool {
        history(for: source)?.groups.contains { displayedBalances($0, source: source).points.count > 1 } == true
    }

    private func displayedBalances(_ group: CombinedBrokerageHistory.Group, source: Source) -> CombinedBrokerageHistory.Group {
        guard source == .statements, selection.showLatestBrokerageBalance ?? (group.points.count == 1) else { return group }
        return group.includingLatestBalances(recordedAccounts, now: .now)
    }

    var body: some View {
        Group {
            if inline {
                VStack(alignment: .leading, spacing: 10) {
                    historyContent
                    if !inlineHasBalanceSeries { fullHistoryLink }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("portfolio.home.linkedHistory")
            } else {
                ScrollView { historyContent.padding(20).readableWidth() }
                    .canvasBackground().navigationTitle(presentation == .account ? "Account value" : "Total value").navigationBarTitleDisplayMode(.inline)
                    .refreshable { await refreshHistory() }
                    .toolbar {
                        if sampleRead == nil, owner.isConnected, sameSession {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { Task { await refreshHistory() } } label: {
                                    if refreshingBalances { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                                }
                                .disabled(refreshingBalances)
                                .accessibilityLabel("Refresh account history")
                                .accessibilityIdentifier("brokerage.history.refresh")
                            }
                        }
                    }
            }
        }
        .task(id: request) { await readProviderHistory() }
        .task(id: localRequest) { await readLocalHistories() }
        .onReceive(owner.brokeragePortfolioUpdates) { update in
            if update.session == openedSession { balanceRefreshFailed = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: RecordedBrokerageBalances.recordingsChanged)) { _ in
            localRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: RecordedBrokerageBalances.statementsChanged)) { _ in
            localRevision += 1
        }
    }

    @MainActor private func refreshHistory() async {
        if sampleRead != nil { attempt += 1; return }
        guard sameSession, owner.isConnected, !refreshingBalances else { return }
        refreshingBalances = true
        defer { refreshingBalances = false }
        do {
            let receipt = try await owner.readBrokeragePortfolio()
            guard sameSession, owner.isConnected, !Task.isCancelled else { return }
            balanceRefreshFailed = receipt?.status == .unavailable
        } catch is CancellationError {
            return
        } catch {
            guard sameSession, owner.isConnected, !Task.isCancelled else { return }
            balanceRefreshFailed = true
        }
        if request.connected { attempt += 1 }
    }

    @ViewBuilder private var fullHistoryLink: some View {
        if let first = accounts.first {
            let single = accounts.count == 1
            NavigationLink { fullHistory(single: single) } label: {
                Label("Full history", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
            }
            .accessibilityLabel(single ? "Account value over time" : "Total value over time")
            .accessibilityIdentifier(single ? "brokerage.history.\(first.id)" : "brokerage.history.all")
        }
    }

    private func fullHistory(single: Bool) -> Self {
        var view = Self(accounts: accounts, sampleRead: sampleRead, presentation: single ? .account : .total,
                        portfolioRefresh: portfolioRefresh, recordedAccounts: recordedAccounts, session: owner.sessionID)
        var opening = selection
        opening.source = selectedSource
        view._selection = State(initialValue: opening)
        view._result = State(initialValue: result)
        view._localHistories = State(initialValue: localHistories)
        return view
    }

    /// Reads provider history for every account. Shows the store's recent outcomes first when
    /// nothing is charted yet, then the fresh read; groups that became unavailable keep their
    /// earlier values.
    @MainActor private func readProviderHistory() async {
        let key = request
        let requested = accounts
        if let result, !result.request.hasSameScope(as: key) { selection = .init() }
        guard key.connected else { return }
        var previous = state?.chartableHistory
        let store = owner
        let sampleRead = sampleRead
        do {
            async let read = CombinedBrokerageHistory.read(requested) { id in
                if let sampleRead { return try await sampleRead(id) }
                return try await store.readBrokerageHistory(account: id)
            }
            if previous == nil, sampleRead == nil,
               let cached = store.recentBrokerageHistoryOutcomes(for: key.ids), !cached.isEmpty {
                let history = await Task.detached(priority: .userInitiated) {
                    CombinedBrokerageHistory.combine(requested, outcomes: cached, now: .now)
                }.value
                guard !Task.isCancelled, key == request else { return }
                if let history, history.groups.contains(where: { !$0.points.isEmpty }) {
                    previous = history
                    earlierProvider = (key, history)
                }
            }
            let outcomes = try await read
            guard !Task.isCancelled, key == request else { return }
            let retained = previous
            let combined = await Task.detached(priority: .userInitiated) {
                CombinedBrokerageHistory.combine(requested, outcomes: outcomes, now: .now).map { history in
                    retained.map { history.retainingUnavailableGroups(from: $0) } ?? history
                }
            }.value
            guard !Task.isCancelled, key == request else { return }
            earlierProvider = nil
            result = (key, combined.map(LoadState.loaded) ?? .unsupported)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == request else { return }
            let failed = CombinedBrokerageHistory.combine(requested, outcomes: [:], now: .now)
            let retained = previous.flatMap { earlier in failed?.retainingUnavailableGroups(from: earlier) }
            earlierProvider = nil
            result = (key, retained.map(LoadState.loaded) ?? .failed)
        }
    }

    @MainActor private func readLocalHistories() async {
        guard let key = localRequest else { localHistories = nil; return }
        let snapshot = await Task.detached(priority: .userInitiated) {
            let now = Date.now
            return LocalHistories(request: key,
                recorded: RecordedBrokerageBalances.onDevice.combined(key.accounts, origin: key.origin, now: now),
                statements: RecordedBrokerageBalances.statementsOnDevice.combined(key.accounts, origin: key.origin, now: now,
                                                                                   usesStatements: true))
        }.value
        guard !Task.isCancelled, key == localRequest else { return }
        localHistories = snapshot
    }

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: inline ? 10 : 16) {
            if inline && !inlineHasBalanceSeries {
                ForEach(inlineBalances, id: \.currency) { balance in
                    balanceHeadline(balance)
                }
                Text("Value over time").font(.kea(.subheadline, weight: .semibold))
            } else if !inline {
                if request.connected {
                    let scope = if presentation == .account { accounts.first?.name ?? "Linked account" }
                        else if let count = owner.recentBrokeragePortfolio?.accounts.count, sampleRead == nil, count > accounts.count {
                            "\(accounts.count) selected accounts"
                        } else { "All accounts" }
                    Text(scope).font(.display(.title2))
                }
                if sampleRead != nil { SampleBanner(text: "Fictional sample accounts and balances, dated as shown.") }
            }
            if !owner.isConnected && sampleRead == nil {
                Text("Connect Kea to read linked account history.").foregroundStyle(Palette.muted)
            } else if !request.connected {
                Text("This account selection is no longer available. Return to Portfolio to choose accounts.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                if balanceRefreshFailed {
                    Text("Couldn’t refresh linked balances. Showing the last reported balances.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        .accessibilityIdentifier("brokerage.history.lastBalanceRead")
                }
                if let source = selectedSource, availableSources.count > 1 {
                    Picker("Balance history source", selection: Binding(get: { selectedSource ?? source }, set: {
                        selection.source = $0
                        selection.picked = nil
                        selection.currency = nil
                    })) {
                        ForEach(availableSources) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("brokerage.history.source")
                }
                if let source = selectedSource, source != .snapTrade, let history = history(for: source) {
                    VStack(alignment: .leading, spacing: inline ? 10 : 16) {
                        content(history, source: source)
                    }
                    .privacySensitive()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(source == .statements ? "brokerage.statements.history"
                                             : accounts.count > 1 ? "brokerage.recordedBalances.combined" : "brokerage.recordedBalances.series")
                } else {
                    providerContent
                }
            }
            if request.connected, sampleRead == nil, !inline || !availableSources.contains(where: hasChart) { historySetup }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var historySetup: some View {
        let checkedHistory = result?.request.hasSameScope(as: request) == true
        let needsHistory = checkedHistory && !availableSources.contains(where: hasChart)
        if recordedAccounts.count == 1, let account = recordedAccounts.first,
           let scope = RecordedBrokerageBalances.Scope(origin: owner.returnOrigin, account: account.id) {
            let canRecord = account.connectionStatus != .disconnected && account.connectionStatus != .needsReconnect
            let snapshot = inline && needsHistory && canRecord
                ? RecordedBrokerageBalances.reportedSnapshot(account.reportedNetValue, now: .now) : nil
            if let snapshot {
                Text("Chart your latest balance with a statement balance from before \(ResearchDate.display(snapshot.day)).")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            StatementBalancesLink(account: account, scope: scope, session: owner.sessionID, earlierThan: snapshot?.day)
            RecordedBrokerageBalancesView(scope: scope, balance: account.reportedNetValue,
                                          refreshed: portfolioRefresh + attempt,
                                          showSetup: checkedHistory && state?.chartableHistory == nil, canRecord: canRecord)
                .id(scope)
        } else if needsHistory, recordedAccounts.count > 1 {
            Text("Choose an account to add statement balances or record future balances on this iPhone.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            if let selectAccount {
                Menu("Choose an account for history") {
                    ForEach(recordedAccounts) { account in Button(account.name) { selectAccount(account.id) } }
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("brokerage.history.chooseAccount")
            }
            if !inline, let recorded = currentLocalHistories?.recorded { coverage(recorded, group: nil) }
        }
    }

    @ViewBuilder private var providerContent: some View {
        switch state {
        case nil: ProgressView("Reading account value history").font(.kea(.footnote))
        case .unsupported?:
            Text("SnapTrade’s historical balances are unavailable.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        case .failed?:
            Text("Account value history couldn’t be read.").font(.kea(.footnote))
            Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
        case .loaded(let combined)?:
            content(combined)
        }
    }

    @ViewBuilder private func content(_ combined: CombinedBrokerageHistory, source: Source = .snapTrade) -> some View {
        if combined.groups.isEmpty {
            if combined.omitted.allSatisfy({ $0.reason == .notConfigured }) {
                Text("Connect a brokerage to see account value history.").foregroundStyle(Palette.muted)
            } else if presentation == .account, combined.omitted.first?.reason == .accountUnavailable {
                Text("This account is no longer available. Return to Portfolio and select an account.").foregroundStyle(Palette.muted)
            } else if combined.omitted.allSatisfy({ $0.reason == .noHistory }) {
                Text("SnapTrade hasn’t reported any historical balances yet.").foregroundStyle(Palette.muted)
                Button("Check again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            } else {
                Text("No account reported a usable value history.").foregroundStyle(Palette.muted)
                Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            }
            if !inline { coverage(combined, group: nil) }
        } else if let statementsOrProvider = preferredGroup(combined) {
            let extended = source == .statements ? statementsOrProvider.includingLatestBalances(recordedAccounts, now: .now) : statementsOrProvider
            let canShowLatest = extended.points.last?.isBrokerageSnapshot == true
            let includeLatest = selection.showLatestBrokerageBalance ?? (statementsOrProvider.points.count == 1)
            let group = includeLatest ? extended : statementsOrProvider
            let showsLatest = group.points.last?.isBrokerageSnapshot == true
            let current = inline ? inlineBalances.first { $0.currency == group.currency } : nil
            let matchesEndpoint = current.map {
                !$0.isLastReported && group.endsAtReportedBalance($0.amount, day: $0.utcDay, accountIDs: $0.accountIDs)
            } ?? false
            if combined.groups.count > 1 {
                // Each reported currency stays its own series; there is no conversion between them.
                Picker("Reported currency", selection: Binding(get: { group.currency }, set: { selection.currency = $0; selection.picked = nil })) {
                    ForEach(combined.groups) { Text($0.currency).tag($0.currency) }
                }.pickerStyle(.segmented)
            }
            // Inline on Portfolio the chart's own readout is the one headline value; a second
            // balance above it repeated nearly the same number.
            if !inline, let current, !group.points.isEmpty, !matchesEndpoint { balanceHeadline(current) }
            if let reason = group.retention, let last = group.points.last {
                VStack(alignment: .leading, spacing: 0) {
                    let date = ResearchDate.display(last.date)
                    Text(reason == .noSharedDates
                         ? "The latest histories share no reporting date. Showing the previous combined chart through \(date) UTC."
                         : "Last available history through \(date) UTC. The refresh couldn’t confirm every account in this chart.")
                        .foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("portfolio.history.lastRead")
                    if result?.request == request {
                        Button("Retry history") { attempt += 1 }
                            .foregroundStyle(Palette.focus).frame(minHeight: 44)
                            .accessibilityIdentifier("portfolio.history.retryRetained")
                    } else {
                        ProgressView("Refreshing account history").frame(minHeight: 44)
                    }
                    if reason == .noSharedDates { individualHistories(group, source: source) }
                }.font(.kea(.footnote))
            }
            if canShowLatest {
                FilterChip(title: "Include latest brokerage balance", isSelected: showsLatest) {
                    selection.source = .statements
                    selection.showLatestBrokerageBalance = !showsLatest
                    selection.picked = nil
                }
                    .accessibilityIdentifier("brokerage.statements.includeSnapshot")
            }
            if inline, !group.points.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    series(group, source: source, inlineBalance: current, matchesEndpoint: matchesEndpoint)
                    if !combined.isTotal(group) {
                        Text("\(group.accounts.count) of \(combined.accounts.count) accounts in this series")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
            } else {
                let title = presentation == .account ? "Account value" : combined.title(group)
                Text("\(title) · \(group.currency)").font(.kea(.subheadline, weight: .semibold))
                series(group, source: source)
            }
            if !inline {
                if source == .snapTrade {
                    Text(CombinedBrokerageHistory.checkedRange(group, display: { ResearchDate.displayWithTimeZone($0) }))
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                if presentation != .account { coverage(combined, group: group) }
            }
        }
        Text(historyAttribution(source))
            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func historyAttribution(_ source: Source) -> String {
        switch source {
        case .snapTrade:
            inline ? (sampleRead == nil ? "Includes cash and transfers" : "Fictional sample balances")
                : "SnapTrade estimates use UTC dates and include cash and transfers. Combined values use one currency and dates shared by every included account."
        case .recorded: "Recorded on this iPhone · matching report dates and currency · includes cash and transfers"
        case .statements: "Statement closes are saved on this iPhone. Each series uses the same accounts and currency."
        }
    }

    @ViewBuilder private func series(_ group: CombinedBrokerageHistory.Group, source: Source,
                                     inlineBalance: InlineBalance? = nil, matchesEndpoint: Bool = false) -> some View {
        if let latest = group.points.last?.day {
            let visible = selection.range.samples(group.points.lazy.map { (date: $0.date, day: $0.day, amount: $0.amount) }, latest: latest)
            let picked = selection.picked.flatMap { target in visible.first { $0.day == target } }
            let selected = picked ?? visible.last
            if let selected {
                let change = selected.change(from: visible.first)
                let displayValue = selected.amount.formatted(.currency(code: group.currency).locale(locale)
                    .presentation(group.currency == "USD" ? .standard : .isoCode))
                let showsCurrent = matchesEndpoint && picked == nil
                VStack(alignment: .leading, spacing: 3) {
                    if selection.picked != nil, picked == nil {
                        Text("The selected date is no longer in this chart.")
                            .font(.kea(.caption)).foregroundStyle(Palette.caution)
                            .accessibilityIdentifier("brokerage.history.dateUnavailable")
                    }
                    if inline && !showsCurrent {
                        let reading = ResearchDate.display(selected.date) + " UTC"
                        Text(picked == nil ? "Chart through \(reading)" : reading)
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("brokerage.history.readingDate")
                    }
                    PortfolioValueReadout(value: selected, change: change, currency: group.currency,
                                          formattedValue: displayValue,
                                          context: "combined-history|\(source.rawValue)|\(group.currency)|\(selection.range.rawValue)|\(selected.date)",
                                          integrated: inline, compact: !inline && inlineBalance != nil && !matchesEndpoint)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(showsCurrent ? liveBalanceIdentifier(group.currency) : "brokerage.history.reading")
                if source == .statements {
                    let fromBroker = group.includesBrokerageSnapshot(on: selected.date)
                    Text("\(fromBroker ? "SnapTrade balance" : "Statement close") · \(ResearchDate.display(selected.date))")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.statements.pointSource")
                    if group.points.last?.isBrokerageSnapshot == true {
                        Text("Brokerage balances may be recorded during the day. Values include cash and transfers.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                } else if !inline {
                    Text(ResearchDate.display(selected.date) + " · UTC")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.history.readingDate")
                }
                if source == .snapTrade || visible.count > 1 {
                    ValueHistoryChart(values: visible, selected: selected, change: change,
                                      picked: Binding(get: { picked?.day }, set: { selection.picked = $0 }),
                                      accessibilityText: group.points.last?.isBrokerageSnapshot == true
                                        ? "Statement and brokerage balances in \(group.currency) by date"
                                        : "\(source.chartLabel) in \(group.currency) by date",
                                      amountLabel: source.amountLabel,
                                      pointsOnly: source != .snapTrade,
                                      brokeragePoint: group.points.last.flatMap { $0.isBrokerageSnapshot ? $0.day : nil },
                                      integrated: inline)
                        .padding(.horizontal, inline ? -8 : 0)
                } else {
                    Text(singleDateMessage(group, source: source))
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if inline {
                    historyRanges
                    portfolioCash
                    if let current = inlineBalance {
                        Text(showsCurrent ? "\(current.syncText(locale: locale)) · Chart dates UTC"
                             : "Latest \(current.text(locale: locale)) · \(current.syncText(locale: locale))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier(showsCurrent ? "brokerage.history.readingDate" : liveBalanceIdentifier(group.currency))
                    }
                    chartFunding(baseline: visible.first, selected: selected, group: group, source: source)
                }
            }
            if inline {
                if selected != nil {
                    FlowLayout(spacing: 18) {
                        fullHistoryLink
                        balanceActivity(baseline: visible.first, selected: selected, group: group, source: source)
                    }
                }
            } else {
                historyRanges
                balanceActivity(baseline: visible.first, selected: selected, group: group, source: source)
            }
        } else {
            Text("These accounts reported no dates in common, so no combined value can be shown.")
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("portfolio.history.noSharedDates")
            individualHistories(group, source: source)
        }
    }

    private func individualHistories(_ group: CombinedBrokerageHistory.Group, source: Source) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(group.accounts) { account in
                NavigationLink {
                    individualHistory(account, currency: group.currency, source: source)
                } label: {
                    Label("\(account.name) history", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("portfolio.history.individual.\(account.id)")
            }
        }
    }

    private func individualHistory(_ account: CombinedBrokerageHistory.Account, currency: String, source: Source) -> Self {
        var view = Self(accounts: [account], sampleRead: sampleRead, presentation: .account,
                        portfolioRefresh: portfolioRefresh, recordedAccounts: recordedAccounts.filter { $0.id == account.id },
                        session: owner.sessionID)
        view._selection = State(initialValue: .init(range: selection.range, currency: currency, source: source))
        return view
    }

    @ViewBuilder private func chartFunding(baseline: ValueHistorySample?, selected: ValueHistorySample,
                                           group: CombinedBrokerageHistory.Group, source: Source) -> some View {
        if sampleRead == nil, owner.isConnected, !group.accounts.isEmpty,
           let baseline, let interval = BrokerageActivity.BalanceInterval(after: baseline.date, through: selected.date) {
            let scope = ChartFundingReview.Scope(session: owner.sessionID, accounts: group.accounts.map(\.id),
                                                 interval: interval, currency: group.currency)
            ChartFundingReview(scope: scope, opening: baseline.amount, closing: selected.amount,
                               isSnapshot: source == .recorded || group.includesBrokerageSnapshot(on: selected.date))
                .id(scope)
        }
    }

    @ViewBuilder private func balanceActivity(baseline: ValueHistorySample?, selected: ValueHistorySample?,
                                              group: CombinedBrokerageHistory.Group, source: Source) -> some View {
        if let selected, let baseline, sampleRead == nil, owner.isConnected {
            let closingIsSnapshot = source == .recorded || group.includesBrokerageSnapshot(on: selected.date)
            if accounts.count == 1, let account = recordedAccounts.first, group.accounts.first?.id == account.id {
                BalanceActivityLink(account: account, baseline: baseline, selected: selected, currency: group.currency,
                                    closingIsBrokerageSnapshot: closingIsSnapshot, compact: inline)
            } else if accounts.count > 1, !group.accounts.isEmpty,
                      let interval = BrokerageActivity.BalanceInterval(after: baseline.date, through: selected.date) {
                NavigationLink {
                    CombinedBrokerageFundingView(accounts: group.accounts, linkedCount: accounts.count,
                        context: .init(session: owner.sessionID, interval: interval, opening: baseline.amount,
                                       closing: selected.amount, currency: group.currency, closingIsBrokerageSnapshot: closingIsSnapshot))
                } label: {
                    Label("Balance activity", systemImage: "list.bullet.rectangle")
                        .font(.kea(inline ? .footnote : .subheadline, weight: .semibold)).frame(minHeight: 44)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("brokerage.history.combinedFunding")
            }
        }
    }

    private var historyRanges: some View {
        HStack(spacing: 4) {
            ForEach(ValueHistoryRange.allCases, id: \.self) { range in
                let current = selection.range == range
                Button {
                    selection.range = range
                    selection.picked = nil
                } label: {
                    Text(range.rawValue)
                        .font(.kea(.footnote, weight: current ? .semibold : .medium))
                        .foregroundStyle(current ? Palette.focus : Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if current { Capsule().fill(Palette.focus.opacity(0.13)).padding(.vertical, 7) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.rawValue)
                .accessibilityHint(range.spoken)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Value history range")
    }

    @ViewBuilder private var portfolioCash: some View {
        if recordedAccounts.count == 1, let account = recordedAccounts.first,
           account.cash?.count == 1, let balance = account.cash?.first,
           let value = balance.amount.flatMap({ Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }) {
            Hairline()
            LabeledContent("Cash") {
                Text(value.formatted(.currency(code: balance.currency).locale(locale)
                    .presentation(balance.currency == "USD" ? .standard : .isoCode)))
                    .font(.mono(.subheadline)).foregroundStyle(Palette.ink)
            }
            .font(.kea(.subheadline))
            .padding(.vertical, 4)
            .accessibilityIdentifier("brokerage.history.cash")
        }
    }

    private func singleDateMessage(_ group: CombinedBrokerageHistory.Group, source: Source) -> String {
        if group.points.count > 1 { return "Choose a longer range to see earlier balances." }
        if group.accounts.count > 1 { return "One shared reporting date. The chart appears after another shared date." }
        if source == .recorded { return "One recorded reporting date. The chart appears after the next dated balance." }
        return "The chart needs two dates in this currency."
    }

    @ViewBuilder private func coverage(_ combined: CombinedBrokerageHistory, group: CombinedBrokerageHistory.Group?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let group {
                Text(group.accounts.count == 1 ? "1 account included" : "\(group.accounts.count) accounts included")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                ForEach(group.accounts) { Text($0.name).font(.kea(.subheadline)) }
            }
            let excluded = group.map(combined.excluded(from:))
                ?? combined.omitted.map { (account: $0.account, note: $0.reason.text) }
            if !excluded.isEmpty {
                Text(excluded.count == 1 ? "1 account not included" : "\(excluded.count) accounts not included")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted).padding(.top, 4)
                ForEach(excluded, id: \.account.id) { item in
                    Text("\(item.account.name) · \(item.note)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brokerage.total.coverage")
    }
}

/// The deposit and withdrawal review for the interval between two chart points.
private struct ChartFundingReview: View {
    struct Scope: Hashable {
        let session: UUID
        let accounts: [String]
        let interval: BrokerageActivity.BalanceInterval
        let currency: String
    }

    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var attempt = 0
    @State private var completed = 0
    @State private var issue: BrokerageActivity.BalanceFundingReview.Unavailable?
    let scope: Scope
    let opening: Decimal
    let closing: Decimal
    let isSnapshot: Bool

    var body: some View {
        Group {
            if let review = funding(scope.accounts) {
                breakdown(review)
            } else if attempt != completed {
                ProgressView("Checking deposits and withdrawals")
                    .font(.kea(.footnote)).frame(minHeight: 44)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if let issue {
                        Text(issue.activityMessage).font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { attempt += 1 } label: {
                        Label(attempt == 0 ? "Explain balance change" : "Retry funding check", systemImage: "arrow.left.arrow.right")
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                            .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("brokerage.history.checkFunding")
                }
            }
        }
        .task(id: attempt) {
            guard attempt != completed else { return }
            await check(attempt)
        }
    }

    private func funding(_ accounts: [String]) -> BrokerageActivity.BalanceFundingReview? {
        owner.brokerageFunding(accounts: accounts, interval: scope.interval, currency: scope.currency)
    }

    private func breakdown(_ review: BrokerageActivity.BalanceFundingReview) -> some View {
        let change = review.changeLessFunding(opening: opening, closing: closing, isSnapshot: isSnapshot)
        let sync = "Activity synced through \(ResearchDate.display(review.syncedThrough))."
        let detail: String? = if change != nil { "Includes market moves, dividends and fees." }
            else if isSnapshot { "The closing balance is an intraday snapshot." }
            else if review.hasOtherMovements { "Transfers, adjustments or uncategorized activity also appear in this interval." }
            else { nil }
        return VStack(alignment: .leading, spacing: 4) {
            if let change {
                BrokerageFundingLine(label: "Balance change after funding", amount: change, currency: scope.currency,
                                     relativePercent: ChangeMagnitude.relativePercent(change: change, baseline: opening))
            }
            BrokerageFundingLine(label: "Net deposits and withdrawals", amount: review.netDepositsAndWithdrawals, currency: scope.currency)
            Text([detail, sync].compactMap { $0 }.joined(separator: " "))
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brokerage.history.reviewedFunding")
    }

    @MainActor private func check(_ number: Int) async {
        guard owner.isConnected, owner.sessionID == scope.session else { return }
        let missing = scope.accounts.filter { funding([$0]) == nil }
        let outcomes = try? await BrokerageActivity.BalanceFundingReview.readCombined(accounts: missing, interval: scope.interval,
                                                                                       currency: scope.currency) {
            try await owner.readBrokerageActivity(account: $0, window: $1)
        }
        guard !Task.isCancelled, owner.isConnected, owner.sessionID == scope.session, attempt == number else { return }
        owner.recordBrokerageFunding(outcomes ?? [:], interval: scope.interval, currency: scope.currency, session: scope.session)
        if funding(scope.accounts) == nil {
            issue = missing.compactMap { account in
                if case .unavailable(let reason) = outcomes?[account] { return reason }
                return nil
            }.first ?? .missingActivity
        }
        completed = number
    }
}

/// Link from a chart interval to the account's activity for that interval.
private struct BalanceActivityLink: View {
    let account: BrokeragePortfolioReceipt.Account
    let baseline: ValueHistorySample?
    let selected: ValueHistorySample
    let currency: String
    var closingIsBrokerageSnapshot = false
    var compact = false
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        if owner.isConnected, let baseline,
           let interval = BrokerageActivity.BalanceInterval(after: baseline.date, through: selected.date) {
            NavigationLink {
                BrokerageActivityView(accountName: account.name, accountID: account.id, session: owner.sessionID, isSample: false,
                                      balance: .init(session: owner.sessionID, interval: interval, opening: baseline.amount,
                                                     closing: selected.amount, currency: currency,
                                                     closingIsBrokerageSnapshot: closingIsBrokerageSnapshot))
            } label: {
                Label(compact ? "Activity" : "Activity between balances", systemImage: "list.bullet.rectangle")
                    .font(.kea(compact ? .footnote : .subheadline, weight: .semibold)).frame(minHeight: 44)
            }
            .accessibilityLabel("Activity between balances")
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("brokerage.history.activityInterval")
        }
    }
}

/// Turns balance recording on or off for one account and lists what has been recorded.
private struct RecordedBrokerageBalancesView: View {
    let scope: RecordedBrokerageBalances.Scope
    let balance: BrokeragePortfolioReceipt.ReportedNetValue?
    let refreshed: Int
    let showSetup: Bool
    let canRecord: Bool
    @State private var history: RecordedBrokerageBalances.History?
    @State private var loaded = false
    @State private var failed = false
    @State private var confirmingRemoval = false

    private let journal = RecordedBrokerageBalances.onDevice

    private struct Read: Equatable {
        let refreshed: Int
        let asOf: String?
        let amount: String?
        let currency: String?
        let canRecord: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let history {
                Text("Recorded on this iPhone").font(.kea(.subheadline, weight: .semibold))
                if history.visible(now: .now).isEmpty {
                    Text("Recording is on. Kea is waiting for a dated balance from SnapTrade.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            } else if loaded, showSetup, canRecord, !failed {
                Text("Save dated SnapTrade balances for this account when you use Kea while connected. The chart starts after two reported dates.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                Button("Record on this iPhone") { changeRecording(enabled: true) }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.recordedBalances.enable")
            }
            if failed {
                Text("Kea couldn’t update the recorded balances on this iPhone.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                Button("Retry recorded balances") { load() }.buttonStyle(SecondaryButtonStyle())
            }
            if history != nil || failed {
                if confirmingRemoval {
                    Text("Stop recording and delete this account’s saved balances from this iPhone?")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    Button("Stop and delete", role: .destructive) { changeRecording(enabled: false) }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("brokerage.recordedBalances.delete")
                    Button("Cancel") { confirmingRemoval = false }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button(history == nil ? "Delete recorded balances" : "Stop recording") { confirmingRemoval = true }
                        .font(.kea(.footnote))
                        .accessibilityIdentifier("brokerage.recordedBalances.stop")
                }
            }
        }
        .privacySensitive()
        .task(id: Read(refreshed: refreshed, asOf: balance?.asOf, amount: balance?.amount,
                       currency: balance?.currency, canRecord: canRecord)) { load() }
        .onReceive(NotificationCenter.default.publisher(for: RecordedBrokerageBalances.recordingsChanged)) { _ in
            load()
            if history == nil && !failed { confirmingRemoval = false }
        }
    }

    private func load() {
        do {
            history = try journal.read(scope)
            loaded = true
            failed = false
        } catch {
            failed = true
        }
    }

    private func changeRecording(enabled: Bool) {
        do {
            if enabled {
                guard canRecord else { return }
                history = try journal.enable(scope, value: balance, now: .now)
            } else {
                try journal.erase(scope)
                history = nil
            }
            loaded = true
            confirmingRemoval = false
            failed = false
            NotificationCenter.default.post(name: RecordedBrokerageBalances.recordingsChanged, object: nil)
        } catch {
            failed = true
        }
    }
}

/// Link to the statement balances screen for one account.
private struct StatementBalancesLink: View {
    let account: BrokeragePortfolioReceipt.Account
    let scope: RecordedBrokerageBalances.Scope
    let session: UUID
    let earlierThan: String?

    var body: some View {
        NavigationLink {
            StatementBalancesView(account: account, scope: scope, session: session, earlierThan: earlierThan)
        } label: {
            Label(earlierThan == nil ? "Statement balances" : "Add earlier balance", systemImage: "doc.text")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.statements.open")
    }
}

/// Enter or import (CSV: date, currency, balance) statement closing balances for one account.
private struct StatementBalancesView: View {
    typealias Snapshot = RecordedBrokerageBalances.Snapshot

    let account: BrokeragePortfolioReceipt.Account
    let scope: RecordedBrokerageBalances.Scope
    let session: UUID
    let earlierThan: String?
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var rows: [Snapshot] = []
    @State private var reviewed: [Snapshot] = []
    @State private var filePicker = false
    @State private var editing: Bool
    @State private var day = ""
    @State private var currency = ""
    @State private var amount = ""
    @State private var chartCurrency: String?
    @State private var picked: Date?
    @State private var confirmingRemoval: String?
    @State private var issue: String?
    private let journal = RecordedBrokerageBalances.statementsOnDevice

    init(account: BrokeragePortfolioReceipt.Account, scope: RecordedBrokerageBalances.Scope, session: UUID, earlierThan: String?) {
        self.account = account
        self.scope = scope
        self.session = session
        self.earlierThan = earlierThan
        _editing = State(initialValue: earlierThan != nil)
    }

    private var current: Bool { owner.isConnected && owner.sessionID == session }

    var body: some View {
        let addingBalance = editing || !reviewed.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if current {
                    SectionHeader(title: account.name, detail: earlierThan.map {
                        "Use a brokerage statement with a closing date before \(ResearchDate.display($0))."
                    } ?? "Use the closing account value and date from your brokerage statement.")
                    if !addingBalance { series }
                    if reviewed.isEmpty {
                        if editing { editor }
                        else { Button("Add a statement balance") { editing = true }.buttonStyle(SecondaryButtonStyle()) }
                        Button("Import balance CSV") { filePicker = true }.buttonStyle(SecondaryButtonStyle())
                        Text("CSV columns in order: date, currency, balance. Use dates within the past year.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    } else {
                        review
                    }
                    if let issue { Text(issue).font(.kea(.footnote)).foregroundStyle(Palette.caution) }
                    if addingBalance { series }
                } else {
                    Text("Reconnect to open this account’s statement balances.").foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .privacySensitive().scrollDismissesKeyboard(.interactively).canvasBackground()
        .navigationTitle("Statement balances").navigationBarTitleDisplayMode(.inline)
        .task { currency = account.reportedNetValue?.currency ?? ""; load() }
        .onChange(of: owner.sessionID) { _, _ in rows = []; reviewed = []; amount = "" }
        .onReceive(NotificationCenter.default.publisher(for: RecordedBrokerageBalances.statementsChanged)) { _ in load() }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.commaSeparatedText], onCompletion: readFile)
    }

    @ViewBuilder private var series: some View {
        let currencies = Set(rows.map(\.currency)).sorted()
        if let unit = currencies.first(where: { $0 == chartCurrency }) ?? rows.last?.currency,
           let latest = rows.last(where: { $0.currency == unit })?.point.day {
            if currencies.count > 1 {
                Picker("Statement currency", selection: Binding(get: { unit }, set: { chartCurrency = $0; picked = nil })) {
                    ForEach(currencies, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
            }
            let points = rows.compactMap { row -> (String, Date, Decimal)? in
                guard row.currency == unit, let date = row.point.day, let value = row.point.amount else { return nil }
                return (row.day, date, value)
            }
            let visible = ValueHistoryRange.year.samples(points, latest: latest)
            if let selected = picked.flatMap({ target in visible.min { abs($0.day.timeIntervalSince(target)) < abs($1.day.timeIntervalSince(target)) } }) ?? visible.last {
                let change = selected.change(from: visible.first)
                VStack(alignment: .leading, spacing: 8) {
                    PortfolioValueReadout(value: selected, change: change, currency: unit,
                                          formattedValue: selected.amount.formatted(.currency(code: unit).locale(locale)),
                                          context: "statement-balances|\(unit)|\(selected.date)")
                    Text("Statement date \(ResearchDate.display(selected.date))")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    if points.count > 1 {
                        ValueHistoryChart(values: visible, selected: selected, change: change, picked: $picked,
                                          accessibilityText: "Statement balances by date", amountLabel: "Statement balance", pointsOnly: true)
                    } else {
                        Text("Add another statement date to chart the change.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    BalanceActivityLink(account: account, baseline: visible.first, selected: selected, currency: unit)
                }
                .padding(14).keaFeaturedSurface(points.count > 1)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("brokerage.statements.balance")
                if confirmingRemoval == selected.date {
                    Button("Delete \(ResearchDate.display(selected.date)) balance", role: .destructive) { remove(selected.date) }
                    Button("Cancel") { confirmingRemoval = nil }
                } else {
                    Button("Remove this balance") { confirmingRemoval = selected.date }.font(.kea(.footnote))
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Statement end date", placeholder: "YYYY-MM-DD", text: $day).keyboardType(.numbersAndPunctuation)
            field("Currency", placeholder: "USD", text: $currency).textInputAutocapitalization(.characters)
            field("Closing account value", placeholder: "12450.67", text: $amount).keyboardType(.numbersAndPunctuation)
            Button("Review balance") { reviewEnteredBalance() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func field(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            TextField(placeholder, text: text).autocorrectionDisabled()
                .accessibilityLabel(title)
                .font(.kea(.body)).padding(10)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Review statement balances", detail: "Save these dates and closing totals to \(account.name) on this iPhone.")
            ForEach(Array(reviewed.prefix(5).enumerated()), id: \.offset) { _, row in
                LabeledContent(ResearchDate.display(row.day), value: "\(row.currency) \(row.amount)").font(.kea(.subheadline))
            }
            if reviewed.count > 5 {
                DisclosureGroup("Show all \(reviewed.count) balances") {
                    ForEach(Array(reviewed.dropFirst(5).enumerated()), id: \.offset) { _, row in
                        LabeledContent(ResearchDate.display(row.day), value: "\(row.currency) \(row.amount)").font(.kea(.subheadline))
                    }
                }
            }
            Button(reviewed.count == 1 ? "Save balance" : "Save \(reviewed.count) balances") { save() }
                .buttonStyle(PrimaryButtonStyle())
            Button("Cancel") { reviewed = []; issue = nil }
        }
    }

    private func reviewEnteredBalance() {
        do {
            reviewed = [try RecordedBrokerageBalances.statementBalance(day: day, currency: currency, amount: amount, now: .now)]
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func readFile(_ result: Result<URL, Error>) {
        guard current else { return }
        do {
            let data = try PortfolioPositionsView.readCSV(result.get())
            reviewed = try RecordedBrokerageBalances.decodeStatementCSV(data, now: .now)
            issue = nil
        } catch let error as CocoaError where error.code == .userCancelled { }
        catch { issue = error.localizedDescription }
    }

    private func load() {
        guard current else { return }
        do { rows = try journal.read(scope)?.visible(now: .now) ?? [] }
        catch { issue = "Couldn’t read the saved statement balances." }
    }

    private func save() {
        guard current else { return }
        do {
            let now = Date.now
            rows = try journal.saveStatementBalances(reviewed, scope: scope, now: now).visible(now: now)
            reviewed = []
            editing = false
            day = ""
            amount = ""
            picked = nil
            issue = nil
            NotificationCenter.default.post(name: RecordedBrokerageBalances.statementsChanged, object: nil)
        } catch { issue = error.localizedDescription }
    }

    private func remove(_ date: String) {
        guard current else { return }
        do {
            let now = Date.now
            rows = try journal.removeStatementBalance(day: date, scope: scope, now: now)?.visible(now: now) ?? []
            confirmingRemoval = nil
            picked = nil
            issue = nil
            NotificationCenter.default.post(name: RecordedBrokerageBalances.statementsChanged, object: nil)
        } catch { issue = "Couldn’t remove this statement balance." }
    }
}

#endif

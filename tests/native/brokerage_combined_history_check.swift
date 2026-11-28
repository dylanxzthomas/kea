import Foundation
import Combine

/// Authored account histories for All accounts → Total value over time (CLAUDE-87): same-currency combination on
/// shared provider dates only, explicit coverage, bounded and cancellable reads, and session scope. No provider call.
@main enum BrokerageCombinedHistoryCheck {
    typealias Combined = CombinedBrokerageHistory
    static func id(_ c: Character) -> String { String(repeating: c, count: 64) }
    static let a = Combined.Account(id: id("a"), name: "Brokerage A")
    static let b = Combined.Account(id: id("b"), name: "Brokerage B")
    static let c = Combined.Account(id: id("c"), name: "Canadian account")
    static let d = Combined.Account(id: id("d"), name: "Unavailable account")
    static let e = Combined.Account(id: id("e"), name: "Failing account")
    static let f = Combined.Account(id: id("f"), name: "Unknown currency")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!

    static func history(_ account: Combined.Account, status: String = "available", currency: String? = "USD",
                        retrieved: String? = "2026-11-20T12:00:00Z", points: [(String, String)] = [], owner: String? = nil) throws -> BrokerageValueHistory {
        let available = status == "available" || status == "empty"
        let body: [String: Any] = [
            "schema_version": "brokerage-value-history-v1", "account_id": owner ?? account.id, "status": status,
            "source": status == "not_configured" ? NSNull() : "SnapTrade",
            "retrieved_at": available ? (retrieved ?? NSNull()) as Any : NSNull(),
            "currency": available ? (currency ?? NSNull()) as Any : NSNull(),
            "points": points.map { ["date": $0.0, "value": $0.1] },
        ]
        return try ResearchJSON.decoder.decode(BrokerageValueHistory.self, from: JSONSerialization.data(withJSONObject: body))
    }

    static func amounts(_ group: Combined.Group) -> [String: Decimal] {
        Dictionary(uniqueKeysWithValues: group.points.map { ($0.date, $0.amount) })
    }

    static func testBalanceFunding() async throws {
        typealias Activity = BrokerageActivity
        typealias Review = Activity.BalanceFundingReview
        let interval = Activity.BalanceInterval(after: "2026-06-30", through: "2026-11-25")!
        let earlier = Activity.Window(through: "2026-08-27")!
        let nextPage = Activity.Window(through: interval.through, offset: Activity.Window.pageSize)!
        func row(_ number: Int, _ date: String?, _ kind: Activity.Transaction.Kind, _ amount: String?, currency: String = "USD") -> Activity.Transaction {
            .init(id: String(format: "%064x", number), date: date, kind: kind, ticker: nil,
                  isOption: false, currency: amount == nil ? nil : currency, amount: amount, units: nil)
        }
        func page(_ window: Activity.Window, _ rows: [Activity.Transaction], more: Bool = false,
                  synced: String? = "2026-11-25", initial: Bool = true, account: String = a.id) -> Activity {
            let recent = window.through == interval.through
            return .init(schemaVersion: "brokerage-activity-v1", accountId: account, status: rows.isEmpty ? .empty : .available,
                         source: "SnapTrade", retrievedAt: "2026-11-26T12:00:00Z",
                         startDate: recent ? "2026-08-28" : "2026-05-30", endDate: window.through,
                         hasMore: more, transactions: rows,
                         synchronization: .init(syncedThrough: synced, initialSyncCompleted: initial),
                         pagination: .init(offset: window.offset, previousWindowEnd: recent ? "2026-08-27" : "2026-05-29"))
        }
        let firstRows = [row(1, "2026-11-25", .deposit, "180")]
            + (2...100).map { row($0, "2026-10-20", .dividend, "1") }
        let first = page(interval.window, firstRows, more: true)
        let second = page(nextPage, [row(101, "2026-10-01", .withdrawal, "-12")])
        let prior = page(earlier, [row(102, "2026-07-01", .withdrawal, "-7"), row(103, interval.after, .deposit, "5000")])
        var requests: [Activity.Window] = []
        let result = try await Review.read(account: a.id, interval: interval, currency: "USD", first: first) { window in
            requests.append(window)
            return [nextPage: second, earlier: prior][window]
        }
        guard case .reported(let funding) = result else { preconditionFailure("Expected full funding.") }
        precondition(requests == [nextPage, earlier] && funding.deposits == 180 && funding.withdrawals == -19
                     && funding.netDepositsAndWithdrawals == 161)
        precondition(funding.changeLessFunding(opening: 1000, closing: 1200, isSnapshot: false) == 39)
        precondition(funding.changeLessFunding(opening: 1000, closing: 1200, isSnapshot: true) == nil)

        var lookupCount = 0
        let transfer = page(interval.window, [row(110, "2026-11-25", .transfer, nil)])
        let transferOutcome = try await Review.read(account: a.id, interval: interval, currency: "USD", first: transfer) { _ in
            lookupCount += 1
            return page(earlier, [])
        }
        guard case .reported(let withTransfer) = transferOutcome else { preconditionFailure("Expected transfer disclosure.") }
        precondition(lookupCount == 1 && withTransfer.hasOtherMovements && withTransfer.netDepositsAndWithdrawals == 0)
        precondition(withTransfer.changeLessFunding(opening: 1000, closing: 1200, isSnapshot: false) == nil)

        let cancelingCash = page(interval.window, [row(120, "2026-11-25", .deposit, "70"),
                                                  row(121, "2026-11-25", .withdrawal, "-70")])
        let cancelingResult = try await Review.read(account: a.id, interval: interval, currency: "USD", first: cancelingCash) { _ in
            page(earlier, [])
        }
        guard case .reported(let combinedCash) = cancelingResult else { preconditionFailure("Expected both funding directions.") }
        precondition(combinedCash.deposits == 70 && combinedCash.withdrawals == -70 && combinedCash.netDepositsAndWithdrawals == 0,
                     "Zero net funding preserves both gross cash movements.")

        for (following, expected): (Activity?, Review.Unavailable) in [
            (nil, .missingActivity),
            (page(nextPage, [firstRows.last!]), .missingActivity),
            (page(nextPage, [row(110, "2026-11-25", .dividend, "1")]), .missingActivity),
            (page(nextPage, [row(110, "2026-10-01", .deposit, "1")], account: b.id), .missingActivity),
            (page(nextPage, [row(110, "2026-10-01", .deposit, "1")], synced: "2026-11-24"), .syncIncomplete),
            (page(nextPage, [row(110, nil, .deposit, "1")]), .ambiguousFunding),
            (page(nextPage, [row(110, "2026-10-01", .deposit, "1", currency: "CAD")]), .ambiguousFunding),
            (page(nextPage, [row(110, "2026-10-01", .withdrawal, "1")]), .ambiguousFunding),
        ] {
            let failed = try await Review.read(account: a.id, interval: interval, currency: "USD", first: first) { _ in following }
            precondition(failed == .unavailable(expected), "Unverified pages must not produce a full total.")
        }

        let combinedPages: [String: [Activity.Window: Activity]] = [
            a.id: [interval.window: first, nextPage: second, earlier: prior],
            b.id: [interval.window: page(interval.window, [row(1, "2026-11-25", .deposit, "40")], synced: "2026-11-26", account: b.id),
                   earlier: page(earlier, [row(2, "2026-07-01", .withdrawal, "-22")], synced: "2026-11-26", account: b.id)],
            c.id: [interval.window: page(interval.window, [row(5, "2026-11-25", .deposit, "500", currency: "CAD")], account: c.id)],
        ]
        let reviews = try await Review.readCombined(accounts: [a.id, b.id, a.id], interval: interval, currency: "USD") { account, window in
            combinedPages[account]?[window]
        }
        precondition(Set(reviews.keys) == [a.id, b.id])
        let total = Review.combined(accounts: [a.id, b.id], outcomes: reviews)!
        precondition(total.deposits == 220 && total.withdrawals == -41 && total.netDepositsAndWithdrawals == 179)
        precondition(total.syncedThrough == "2026-11-25")
        precondition(total.changeLessFunding(opening: 1500, closing: 1750, isSnapshot: false) == 71)
        precondition(Review.combined(accounts: [a.id, b.id, c.id], outcomes: reviews) == nil)
        let partialReviews = try await Review.readCombined(accounts: [a.id, c.id, d.id], interval: interval, currency: "USD") { account, window in
            if account == d.id { throw OwnerResearchError.invalidResponse }
            return combinedPages[account]?[window]
        }
        precondition(partialReviews[a.id] == .reported(funding))
        precondition(partialReviews[c.id] == .unavailable(.ambiguousFunding) && partialReviews[d.id] == .unavailable(.missingActivity))
        precondition(Review.combined(accounts: [a.id, c.id, d.id], outcomes: partialReviews) == nil)
        precondition(Review.combined(accounts: [a.id, c.id], outcomes: [a.id: .reported(funding), c.id: .reported(withTransfer)])?
            .changeLessFunding(opening: 1500, closing: 1750, isSnapshot: false) == nil)

        var retained = Activity.ReviewedFunding()
        retained.record([a.id: .reported(funding)], interval: interval, currency: "USD")
        precondition(retained.funding(accounts: [a.id, b.id], interval: interval, currency: "USD") == nil)
        retained.record([b.id: reviews[b.id]!], interval: interval, currency: "USD")
        precondition(retained.funding(accounts: [b.id, a.id], interval: interval, currency: "USD") == total)
        precondition(retained.funding(accounts: [a.id], interval: interval, currency: "USD") == funding)
        precondition(retained.funding(accounts: [a.id, b.id], interval: interval, currency: "CAD") == nil)
        let another = Activity.BalanceInterval(after: "2026-07-01", through: interval.through)!
        precondition(retained.funding(accounts: [a.id], interval: another, currency: "USD") == nil)
        retained.record([b.id: .unavailable(.syncIncomplete)], interval: interval, currency: "USD")
        precondition(retained.funding(accounts: [a.id, b.id], interval: interval, currency: "USD") == nil)
        precondition(retained.funding(accounts: [a.id], interval: interval, currency: "USD") == funding)
        retained.retainAccounts([b.id])
        precondition(retained.funding(accounts: [a.id], interval: interval, currency: "USD") == nil)
    }

    @MainActor static func main() async throws {
        try await testBalanceFunding()
        // MARK: Two overlapping USD accounts, a separate CAD account, an unavailable, a failed and an unknown-currency account.
        let outcomes: [String: Combined.Outcome] = [
            a.id: .receipt(try history(a, points: [("2026-11-01", "1000"), ("2026-11-02", "1010.50"), ("2026-11-03", "990"), ("2026-11-04", "1005")])),
            b.id: .receipt(try history(b, retrieved: "2026-11-21T08:00:00Z", points: [("2026-11-02", "500"), ("2026-11-03", "-25.25"), ("2026-11-05", "510")])),
            c.id: .receipt(try history(c, currency: "CAD", points: [("2026-11-01", "800"), ("2026-11-02", "805")])),
            d.id: .receipt(try history(d, status: "unavailable")),
            e.id: .failed,
            f.id: .receipt(try history(f, currency: "ZZZ", points: [("2026-11-02", "1")])),
        ]
        let mixed = Combined.combine([a, b, c, d, e, f], outcomes: outcomes, now: now)!
        precondition(mixed.groups.map(\.currency) == ["USD", "CAD"], "one series per reported currency, most covered first")
        let usd = mixed.groups[0], cad = mixed.groups[1]
        precondition(usd.accounts == [a, b] && cad.accounts == [c])
        // Only dates both USD accounts reported; amounts are their own values summed, negatives included.
        precondition(amounts(usd) == ["2026-11-02": Decimal(string: "1510.50")!, "2026-11-03": Decimal(string: "964.75")!],
                     "shared dates only, no filled days, no CAD arithmetic: \(amounts(usd))")
        precondition(amounts(cad) == ["2026-11-01": 800, "2026-11-02": 805], "CAD stays its own series, unconverted")
        let lastUSD = Decimal(string: "964.75")!
        precondition(usd.endsAtReportedBalance(lastUSD, day: "2026-11-03", accountIDs: [b.id, a.id]))
        precondition(!usd.endsAtReportedBalance(lastUSD, day: "2026-11-04", accountIDs: [a.id, b.id]))
        precondition(!usd.endsAtReportedBalance(lastUSD, day: nil, accountIDs: [a.id, b.id]))
        precondition(!usd.endsAtReportedBalance(lastUSD, day: "2026-11-03", accountIDs: [a.id, c.id]))
        precondition(!usd.endsAtReportedBalance(Decimal(string: "964.754")!, day: "2026-11-03", accountIDs: [a.id, b.id]))
        precondition(cad.endsAtReportedBalance(805, day: "2026-11-02", accountIDs: [c.id]))
        let enUS = Locale(identifier: "en_US")
        let cadMove = PortfolioValueDifference(amount: 805, date: "2026-11-02", baseline: 800, baselineDate: "2026-11-01")!
        precondition(cadMove.formatted(currency: "CAD", locale: enUS) == "CAD +5.00 (+0.6%)")
        let loss = PortfolioValueDifference(amount: 800, date: "2026-11-02", baseline: 1000, baselineDate: "2026-11-01")!
        precondition(loss.fraction == Decimal(-2) / 10 && loss.formatted(currency: "USD", locale: enUS) == "USD -200.00 (-20.0%)")
        precondition(loss.formatted(currency: "USD", locale: enUS, useCurrencySymbol: true) == "-$200.00 (-20.0%)")
        let zeroBase = PortfolioValueDifference(amount: 99, date: "2026-11-02", baseline: 0, baselineDate: "2026-11-01")!
        precondition(zeroBase.fraction == nil && zeroBase.formatted(currency: "USD", locale: enUS) == "USD +99.00")
        precondition(zeroBase.formatted(currency: "USD", locale: enUS, useCurrencySymbol: true) == "+$99.00")
        precondition(PortfolioValueDifference(amount: 5, date: "2026-11-01", baseline: 5, baselineDate: "2026-11-01") == nil)
        precondition(mixed.omitted == [.init(account: d, reason: .unavailable), .init(account: e, reason: .failed), .init(account: f, reason: .unknownCurrency)])
        precondition(mixed.title(usd) == "Covered accounts" && mixed.title(cad) == "Covered accounts", "partial coverage is never an unqualified total")
        let excluded = mixed.excluded(from: usd)
        precondition(excluded.map(\.account) == [c, d, e, f] && excluded[0].note == "shown separately in CAD"
                     && excluded[1].note == "SnapTrade couldn’t supply history" && excluded[2].note == "history couldn’t be read"
                     && excluded[3].note == "reported in an unrecognized currency")
        precondition(Combined.checkedRange(usd, display: { $0 }) == "Checked 2026-11-20T12:00:00Z to 2026-11-21T08:00:00Z", "a clear range of checks")
        precondition(Combined.checkedRange(cad, display: { $0 }) == "Checked 2026-11-20T12:00:00Z")

        let renamed = Combined.Account(id: b.id, name: "Updated account name")
        var partialHistory = outcomes
        partialHistory[a.id] = .receipt(try history(a, status: "unavailable"))
        partialHistory[b.id] = .receipt(try history(b, points: [("2026-11-03", "990"), ("2026-11-04", "1100")]))
        partialHistory[c.id] = .receipt(try history(c, currency: "CAD", points: [("2026-11-03", "820"), ("2026-11-04", "830")]))
        let partialRead = Combined.combine([a, renamed, c, d, e, f], outcomes: partialHistory, now: now)!
        let retained = partialRead.retainingUnavailableGroups(from: mixed)
        precondition(retained.groups[0].isRetained && retained.groups[0].accounts == [a, renamed])
        precondition(retained.groups[0].points == usd.points && retained.groups[0].latestRetrievedAt == usd.latestRetrievedAt,
                     "keep the full earlier USD series without mixing fresh and retained values")
        precondition(!retained.groups[0].endsAtReportedBalance(lastUSD, day: "2026-11-03", accountIDs: [a.id, b.id]))
        precondition(!retained.groups[1].isRetained && amounts(retained.groups[1]) == ["2026-11-03": 820, "2026-11-04": 830])
        precondition(retained.omitted.map(\.account) == [d, e, f])
        precondition(mixed.retainingUnavailableGroups(from: retained) == mixed, "successful checks replace older points and clear retained status")
        var staggered = partialHistory
        staggered[a.id] = .receipt(try history(a, points: [("2026-11-05", "1003")]))
        let latest = Combined.combine(retained.accounts, outcomes: staggered, now: now)!
        precondition(latest.groups[0].points.isEmpty, "a first read has no invented combined dates")
        let previousShared = latest.retainingUnavailableGroups(from: retained)
        precondition(previousShared.groups[0].retention == .noSharedDates && previousShared.groups[0].points == usd.points)
        precondition(!previousShared.groups[0].endsAtReportedBalance(lastUSD, day: "2026-11-03", accountIDs: [a.id, b.id]))
        precondition(amounts(previousShared.groups[1]) == ["2026-11-03": 820, "2026-11-04": 830])
        precondition(mixed.retainingUnavailableGroups(from: previousShared) == mixed)
        for terminal in ["empty", "account_unavailable", "not_configured"] {
            var replaced = partialHistory
            replaced[a.id] = .receipt(try history(a, status: terminal))
            let confirmed = Combined.combine(retained.accounts, outcomes: replaced, now: now)!
            precondition(confirmed.retainingUnavailableGroups(from: retained) == confirmed,
                         "authoritative removals never retain a previous scope")
        }
        var expanded = partialHistory
        expanded[d.id] = .receipt(try history(d, points: [("2026-11-03", "30"), ("2026-11-04", "40")]))
        let newlyCovered = Combined.combine(retained.accounts, outcomes: expanded, now: now)!
        precondition(newlyCovered.retainingUnavailableGroups(from: retained) == newlyCovered)
        let switched = Combined.combine([a, b], outcomes: partialHistory, now: now)!
        precondition(switched.retainingUnavailableGroups(from: retained) == switched, "a different account scope starts fresh")

        // MARK: One valid group covering every account is the total.
        let both = Combined.combine([a, b], outcomes: outcomes, now: now)!
        precondition(both.groups.count == 1 && both.omitted.isEmpty && both.isTotal(both.groups[0]) && both.title(both.groups[0]) == "Total value")

        // MARK: Repeat identity counts once.
        let repeated = Combined.combine([a, a, b], outcomes: outcomes, now: now)!
        precondition(repeated.accounts == [a, b] && repeated.groups[0].accounts == [a, b] && repeated.title(repeated.groups[0]) == "Total value")

        // MARK: No shared day: the group lists its accounts but has no combined series.
        let apart = Combined.combine([a, b], outcomes: [
            a.id: .receipt(try history(a, points: [("2026-11-01", "1")])), b.id: .receipt(try history(b, points: [("2026-11-02", "2")])),
        ], now: now)!
        precondition(apart.groups.count == 1 && apart.groups[0].points.isEmpty && apart.groups[0].accounts == [a, b])

        // MARK: A receipt for another account, or a malformed one, counts as failed.
        let crossed = Combined.combine([a, b], outcomes: [
            a.id: .receipt(try history(a, points: [("2026-11-01", "1")], owner: b.id)), b.id: .receipt(try history(b, points: [("2026-11-01", "2")])),
        ], now: now)!
        precondition(crossed.omitted == [.init(account: a, reason: .failed)] && crossed.groups[0].accounts == [b] && crossed.title(crossed.groups[0]) == "Covered accounts")
        let future = Combined.combine([a], outcomes: [a.id: .receipt(try history(a, retrieved: "2026-11-25T00:00:00Z", points: [("2026-11-01", "1")]))], now: now)!
        precondition(future.omitted.first?.reason == .failed && future.groups.isEmpty, "a future check isn't shown")

        // MARK: No provider and older servers.
        let none = Combined.combine([a, b], outcomes: [a.id: .receipt(try history(a, status: "not_configured")), b.id: .receipt(try history(b, status: "not_configured"))], now: now)!
        precondition(none.groups.isEmpty && none.omitted.allSatisfy { $0.reason == .notConfigured })
        precondition(Combined.combine([a, b], outcomes: [a.id: .unsupported, b.id: .unsupported], now: now) == nil, "no history route at all")
        let empty = Combined.combine([a, b], outcomes: [a.id: .receipt(try history(a, status: "empty", points: [])), b.id: .unsupported], now: now)!
        precondition(empty.groups.isEmpty && empty.omitted.map(\.reason) == [.noHistory, .unsupported])

        // Opt-in device history uses provider timestamps, adds no synthetic dates and stays account scoped.
        let journalDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: journalDirectory) }
        let journal = RecordedBrokerageBalances(directory: journalDirectory)
        let scope = RecordedBrokerageBalances.Scope(origin: "https://test.invalid", account: a.id)!
        let secondAccount = RecordedBrokerageBalances.Scope(origin: "https://test.invalid", account: b.id)!
        let anotherOrigin = RecordedBrokerageBalances.Scope(origin: "https://other.invalid", account: a.id)!
        let today = OwnerFilingCheckValidator.timestamp("2026-11-26T12:00:00Z")!
        func balance(_ amount: String, at: String?) -> BrokeragePortfolioReceipt.ReportedNetValue {
            .init(amount: amount, currency: "USD", asOf: at)
        }

        let whenOff = try journal.record(scope, value: balance("150", at: "2026-11-25T20:00:00Z"), now: today)
        precondition(whenOff == nil && !FileManager.default.fileExists(atPath: journalDirectory.path))
        let enabled = try journal.enable(scope, value: balance("150", at: "2026-11-25T20:00:00Z"), now: today)
        precondition(enabled.snapshots.map(\.day) == ["2026-11-25"])
        precondition(journal.hasRecordings(for: "https://test.invalid") && !journal.hasRecordings(for: "https://other.invalid"))
        let recordURL = try FileManager.default.contentsOfDirectory(at: journalDirectory, includingPropertiesForKeys: nil).first!
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as! [String: Any]
        legacy.removeValue(forKey: "originFingerprint")
        try JSONSerialization.data(withJSONObject: legacy).write(to: recordURL, options: .atomic)
        precondition(!journal.hasRecordings(for: "https://test.invalid"))
        let sameDay = try journal.record(scope, value: balance("152", at: "2026-11-25T21:00:00Z"), now: today)!
        precondition(sameDay.snapshots.map(\.amount) == ["152"])
        precondition(journal.hasRecordings(for: "https://test.invalid"))
        let earlierSameDay = try journal.record(scope, value: balance("12", at: "2026-11-25T17:00:00Z"), now: today)!
        precondition(earlierSameDay == sameDay)
        let nextDay = try journal.record(scope, value: balance("160", at: "2026-11-26T02:00:00Z"), now: today)!
        let older = try journal.record(scope, value: balance("1", at: "2026-11-23T02:00:00Z"), now: today)!
        let undated = try journal.record(scope, value: balance("200", at: nil), now: today)!
        let futureBalance = try journal.record(scope, value: balance("12", at: "2026-11-27T02:00:00Z"), now: today)!
        precondition(nextDay.snapshots.map(\.day) == ["2026-11-25", "2026-11-26"])
        precondition(nextDay == older && nextDay == undated && nextDay == futureBalance)
        let justBeforeMidnight = OwnerFilingCheckValidator.timestamp("2026-11-26T23:59:30Z")!
        precondition(RecordedBrokerageBalances.reportedSnapshot(balance("125", at: "2026-11-26T23:59:59Z"), now: justBeforeMidnight) != nil)
        precondition(RecordedBrokerageBalances.reportedSnapshot(balance("125", at: "2026-11-27T00:00:00Z"), now: justBeforeMidnight) == nil)
        precondition(RecordedBrokerageBalances.reportedSnapshot(balance("125", at: "2025-11-26T00:00:00Z"), now: today) != nil)
        precondition(RecordedBrokerageBalances.reportedSnapshot(balance("125", at: "2025-11-25T23:59:59Z"), now: today) == nil)
        let anotherAccountRead = try journal.read(secondAccount)
        let anotherOriginRead = try journal.read(anotherOrigin)
        precondition(anotherAccountRead == nil && anotherOriginRead == nil)
        let firstOnly = journal.combined([a, b, a], origin: "https://test.invalid", now: today)!
        precondition(firstOnly.accounts == [a, b] && firstOnly.title(firstOnly.groups[0]) == "Covered accounts")
        precondition(firstOnly.omitted == [.init(account: b, reason: .notRecording)])
        _ = try journal.enable(secondAccount, value: balance("-12", at: "2026-11-24T22:00:00Z"), now: today)
        let differentDays = journal.combined([a, b], origin: "https://test.invalid", now: today)!
        precondition(differentDays.groups[0].points.isEmpty, "never carry forward a balance across unmatched days")
        _ = try journal.record(secondAccount, value: balance("-32", at: "2026-11-25T22:00:00Z"), now: today)
        _ = try journal.record(secondAccount, value: balance("-30", at: "2026-11-26T03:00:00Z"), now: today)
        let joined = journal.combined([a, b], origin: "https://test.invalid", now: today)!
        precondition(joined.title(joined.groups[0]) == "Total value" &&
                      joined.groups[0].points.map(\.date) == ["2026-11-25", "2026-11-26"] &&
                      joined.groups[0].points.map(\.amount) == [120, 130])
        _ = try journal.record(secondAccount, value: .init(amount: "80", currency: "CAD", asOf: "2026-11-26T09:00:00Z"), now: today)
        let separate = journal.combined([a, b], origin: "https://test.invalid", now: today)!
        precondition(separate.groups.count == 2 && separate.groups.allSatisfy { !separate.isTotal($0) })
        precondition(separate.groups.first(where: { $0.currency == "CAD" })?.points.map(\.amount) == [80])
        let anotherDesk = journal.combined([a, b], origin: "https://other.invalid", now: today)!
        precondition(anotherDesk.groups.isEmpty && anotherDesk.omitted.count == 2)
        let expired = try journal.record(scope, value: nil, now: today.addingTimeInterval(367 * 86_400))!
        precondition(expired.snapshots.isEmpty)
        try journal.erase(scope)
        let deleted = try journal.read(scope)
        precondition(deleted == nil)

        _ = try journal.enable(secondAccount, value: nil, now: today)
        _ = try journal.enable(anotherOrigin, value: nil, now: today)
        let unrelated = journalDirectory.appendingPathComponent("other-record.json")
        try Data("keep".utf8).write(to: unrelated)
        precondition(journal.hasRecordings)
        try journal.eraseAll()
        precondition(!journal.hasRecordings && FileManager.default.fileExists(atPath: unrelated.path))
        precondition(journal.combined([a, b], origin: "https://test.invalid", now: today)?.groups.isEmpty == true)

        let statements = RecordedBrokerageBalances(directory: journalDirectory.appendingPathComponent("statements"))
        let march = try RecordedBrokerageBalances.statementBalance(day: "2026-03-31", currency: "usd", amount: "850.00", now: today)
        let april = try RecordedBrokerageBalances.statementBalance(day: "2026-04-30", currency: "USD", amount: "-10.50", now: today)
        let incorrect = try RecordedBrokerageBalances.statementBalance(day: "2026-04-30", currency: "USD", amount: "100", now: today)
        let imported = try statements.saveStatementBalances([april, march], scope: scope, now: today)
        precondition(imported.snapshots.map(\.day) == ["2026-03-31", "2026-04-30"])
        precondition(imported.snapshots.map { $0.point.amount! } == [850, Decimal(string: "-10.5")!])
        let replay = try statements.saveStatementBalances([march], scope: scope, now: today)
        precondition(replay == imported)
        precondition((try? statements.saveStatementBalances([incorrect], scope: scope, now: today)) == nil)
        let afterConflict = try statements.read(scope)
        let otherStatementAccount = try statements.read(secondAccount)
        let otherStatementOrigin = try statements.read(anotherOrigin)
        let recordedInstead = try journal.read(scope)
        precondition(afterConflict == imported && otherStatementAccount == nil && otherStatementOrigin == nil && recordedInstead == nil)

        let partialStatements = statements.combined([a, b], origin: "https://test.invalid", now: today, usesStatements: true)!
        precondition(partialStatements.groups[0].accounts == [a])
        precondition(partialStatements.omitted == [.init(account: b, reason: .noStatementBalance)])
        let secondMarch = try RecordedBrokerageBalances.statementBalance(day: "2026-03-31", currency: "USD", amount: "250.00", now: today)
        _ = try statements.saveStatementBalances([secondMarch], scope: secondAccount, now: today)
        let combinedStatements = statements.combined([a, b], origin: "https://test.invalid", now: today, usesStatements: true)!
        precondition(combinedStatements.isTotal(combinedStatements.groups[0]))
        precondition(combinedStatements.groups[0].points.map(\.date) == [secondMarch.day])
        precondition(combinedStatements.groups[0].points.map(\.amount) == [1100])
        func linkedBalance(_ member: Combined.Account, value: String, currency: String = "USD",
                           at: String? = "2026-11-26T09:00:00Z",
                           connection: BrokeragePortfolioReceipt.Account.ConnectionStatus = .active) -> BrokeragePortfolioReceipt.Account {
            .init(id: member.id, name: member.name, positionsAsOf: nil, cashAsOf: nil, positions: [], cash: nil, unsupportedPositions: 0,
                  reportedNetValue: .init(amount: value, currency: currency, asOf: at), connectionStatus: connection)
        }
        let statementGroup = combinedStatements.groups[0]
        let firstLatest = linkedBalance(a, value: "1585.25")
        let secondLatest = linkedBalance(b, value: "-20", at: "2026-11-26T07:00:00Z")
        let sameMembers = statementGroup.includingLatestBalances([firstLatest, secondLatest, linkedBalance(c, value: "999")], now: today)
        precondition(sameMembers.accounts == [a, b] && sameMembers.points.map(\.date) == ["2026-03-31", "2026-11-26"])
        precondition(sameMembers.points.map(\.isBrokerageSnapshot) == [false, true])
        precondition(sameMembers.includesBrokerageSnapshot(on: "2026-11-26") && !sameMembers.includesBrokerageSnapshot(on: "2026-03-31"))
        precondition(sameMembers.points.last?.amount == Decimal(string: "1565.25"))
        precondition(statementGroup.includingLatestBalances([firstLatest], now: today) == statementGroup)
        precondition(statementGroup.includingLatestBalances([firstLatest, firstLatest, secondLatest], now: today) == statementGroup)
        for incompatible in [linkedBalance(b, value: "-20", currency: "CAD"), linkedBalance(b, value: "-20", at: nil),
                             linkedBalance(b, value: "-20", at: "2026-11-25T09:00:00Z"),
                             linkedBalance(b, value: "-20", at: "2026-11-27T09:00:00Z"),
                             linkedBalance(b, value: "-20", connection: .needsReconnect)] {
            precondition(statementGroup.includingLatestBalances([firstLatest, incompatible], now: today) == statementGroup)
        }
        let sameDaySnapshot = linkedBalance(a, value: "1800", at: "2026-04-30T19:00:00Z")
        let singleStatementGroup = partialStatements.groups[0]
        precondition(singleStatementGroup.includingLatestBalances([sameDaySnapshot], now: today) == singleStatementGroup)
        let stillOnlyStatements = try statements.read(scope)
        precondition(stillOnlyStatements == imported, "the displayed brokerage point never overwrites or adds to the statements file")
        let otherStatementDesk = statements.combined([a, b], origin: "https://other.invalid", now: today, usesStatements: true)!
        precondition(otherStatementDesk.groups.isEmpty)

        let removed = try statements.removeStatementBalance(day: april.day, scope: scope, now: today)
        precondition(removed?.snapshots == [march])
        let replaced = try statements.saveStatementBalances([incorrect], scope: scope, now: today)
        precondition(replaced.snapshots == [march, incorrect])
        for day in ["2026-02-30", "2026-11-27", "2020-01-01", "2026-04-30T10:00:00Z"] {
            precondition((try? RecordedBrokerageBalances.statementBalance(day: day, currency: "USD", amount: "100", now: today)) == nil)
        }
        precondition((try? RecordedBrokerageBalances.statementBalance(day: "2026-03-31", currency: "ZZZ", amount: "100", now: today)) == nil)
        precondition((try? RecordedBrokerageBalances.statementBalance(day: "2026-03-31", currency: "USD", amount: "100 dollars", now: today)) == nil)
        try statements.eraseAll()
        precondition(!statements.hasRecordings)

        // MARK: Bounded, exact and cancellable reads.
        let many = (0..<7).map { Combined.Account(id: id(Character(String($0))), name: "Account \($0)") }
        var inFlight = 0, peak = 0
        var asked: [String] = []
        let read = try await Combined.read(many + [many[0]]) { account in
            asked.append(account)
            inFlight += 1
            peak = max(peak, inFlight)
            try await Task.sleep(for: .milliseconds(20))
            inFlight -= 1
            if account == many[3].id { throw URLError(.timedOut) }
            if account == many[4].id { return nil }
            return try history(Combined.Account(id: account, name: ""), points: [("2026-11-01", "1")])
        }
        precondition(peak <= Combined.maximumInFlight && peak > 1, "bounded in-flight reads: \(peak)")
        precondition(asked.sorted() == many.map(\.id).sorted(), "each distinct selected ID read exactly once")
        if case .failed? = read[many[3].id] {} else { preconditionFailure("a failed read is a failed outcome") }
        if case .unsupported? = read[many[4].id] {} else { preconditionFailure("an older server is unsupported") }

        var started = 0
        let cancelled = Task {
            try await Combined.read(many) { _ in
                started += 1
                try await Task.sleep(for: .seconds(5))
                return nil
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        cancelled.cancel()
        do { _ = try await cancelled.value; preconditionFailure("cancellation must end the read") } catch is CancellationError {}
        precondition(started <= Combined.maximumInFlight, "no further reads after cancellation")

        // MARK: Session scope: a read crossing a disconnect returns nothing.
        var delay: Duration = .zero
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let fileStore = ResearchFileStore(directory: files)
        let optIns = RecordedBrokerageBalances.recordings(in: fileStore)
        let connectedOrigin = "http://127.0.0.1:8788"
        let opted = RecordedBrokerageBalances.Scope(origin: connectedOrigin, account: a.id)!
        let ignored = RecordedBrokerageBalances.Scope(origin: connectedOrigin, account: b.id)!
        var receiptClock = today
        var portfolioReads = 0
        var holdPortfolioRead: CheckedContinuation<Void, Never>?
        var portfolioDelay = false
        var malformedPortfolio = false
        var includesSecondAccount = true
        var portfolioStatus = BrokeragePortfolioReceipt.Status.available
        var historyStatus = BrokerageValueHistory.Status.available
        var historyNeedsAuthentication = false
        var historyReads = 0
        var includedBalance = balance("172", at: "2026-11-26T10:00:00Z")
        let store = OwnerResearchStore(files: fileStore, now: { receiptClock }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 brokeragePortfolio: {
                                     portfolioReads += 1
                                     if portfolioDelay { await withCheckedContinuation { holdPortfolioRead = $0 } }
                                     if portfolioStatus != .available {
                                         return .init(schemaVersion: "brokerage-portfolio-v1", status: portfolioStatus, source: nil,
                                                      retrievedAt: nil, accounts: [])
                                     }
                                     let account = BrokeragePortfolioReceipt.Account(id: a.id, name: a.name,
                                         positionsAsOf: nil, cashAsOf: nil, positions: nil, cash: nil,
                                         unsupportedPositions: 0, reportedNetValue: includedBalance)
                                     let other = BrokeragePortfolioReceipt.Account(id: b.id, name: b.name,
                                         positionsAsOf: nil, cashAsOf: nil, positions: nil, cash: nil,
                                         unsupportedPositions: 0, reportedNetValue: includedBalance)
                                     return .init(schemaVersion: "brokerage-portfolio-v1", status: .available, source: "SnapTrade",
                                                  retrievedAt: receiptClock.formatted(.iso8601),
                                                  accounts: malformedPortfolio ? [account, account] : includesSecondAccount ? [account, other] : [account])
                                 },
                                 brokerageHistory: { account in
                                     historyReads += 1
                                     try await Task.sleep(for: delay)
                                     if historyNeedsAuthentication { throw OwnerResearchError.authenticationRequired }
                                     if historyStatus != .available {
                                         return .init(schemaVersion: "brokerage-value-history-v1", accountId: account,
                                                      status: historyStatus, source: "SnapTrade", retrievedAt: nil,
                                                      currency: nil, points: [])
                                     }
                                     return try history(Combined.Account(id: account, name: ""), points: [("2026-11-01", "1")])
                                 })
        })
        var delivered: [(session: UUID, retrievedAt: String?, accountCount: Int)] = []
        let observation = store.brokeragePortfolioUpdates.sink { update in
            delivered.append((update.session, update.receipt.retrievedAt, update.receipt.accounts.count))
        }
        defer { observation.cancel() }
        try store.connect(address: connectedOrigin, sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        precondition(store.brokeragePortfolioReadIsDue)
        await store.refreshRecordedBrokerageBalances()
        precondition(portfolioReads == 0)
        _ = try optIns.enable(anotherOrigin, value: nil, now: receiptClock)
        await store.refreshRecordedBrokerageBalances()
        precondition(portfolioReads == 0, "recording at another origin cannot trigger a read")
        _ = try optIns.enable(opted, value: balance("150", at: "2026-11-25T20:00:00Z"), now: receiptClock)
        portfolioDelay = true
        let foreground = Task { await store.refreshRecordedBrokerageBalances() }
        for _ in 0..<200 where holdPortfolioRead == nil { try await Task.sleep(for: .milliseconds(5)) }
        precondition(holdPortfolioRead != nil)
        let explicitRead = Task { try await store.readBrokeragePortfolio() }
        try await Task.sleep(for: .milliseconds(15))
        holdPortfolioRead?.resume()
        holdPortfolioRead = nil
        await foreground.value
        _ = try await explicitRead.value
        precondition(portfolioReads == 1 && !store.brokeragePortfolioReadIsDue, "the active screen shares the foreground request")
        precondition(delivered.count == 1 && delivered[0].session == store.sessionID
                     && delivered[0].retrievedAt == receiptClock.formatted(.iso8601) && delivered[0].accountCount == 2,
                     "one validated snapshot from a coalesced read reaches listeners in the same session")
        let portfolioReadTime = receiptClock
        receiptClock = portfolioReadTime.addingTimeInterval(119)
        precondition(store.brokeragePortfolioReadDelay == 1 && !store.brokeragePortfolioReadIsDue,
                     "switching tabs near the interval boundary waits only for the remainder")
        receiptClock = portfolioReadTime.addingTimeInterval(120)
        precondition(store.brokeragePortfolioReadDelay == 0 && store.brokeragePortfolioReadIsDue)
        receiptClock = portfolioReadTime.addingTimeInterval(-1)
        precondition(store.brokeragePortfolioReadIsDue, "adjusting the device clock cannot strand the refresh")
        receiptClock = portfolioReadTime
        let fundingSession = store.sessionID
        let interval = BrokerageActivity.BalanceInterval(after: "2026-11-25", through: "2026-11-26")!
        let review = BrokerageActivity.BalanceFundingReview(deposits: 50, withdrawals: -10, hasOtherMovements: false,
                                                            syncedThrough: interval.through)
        store.recordBrokerageFunding([a.id: .reported(review)], interval: interval, currency: "USD", session: fundingSession)
        precondition(store.brokerageFunding(accounts: [a.id], interval: interval, currency: "USD") == review)
        precondition(store.brokerageFunding(accounts: [a.id, b.id], interval: interval, currency: "USD") == nil)
        let savedBalances = try optIns.read(opted)
        let unrecorded = try optIns.read(ignored)
        precondition(savedBalances?.snapshots.map(\.amount) == ["150", "172"] && unrecorded == nil)
        precondition(store.recentBrokeragePortfolio?.accounts.count == 2 && store.hasBrokerageAccounts([a.id, b.id]))
        delay = .milliseconds(20)
        async let firstChart = store.readBrokerageHistory(account: a.id)
        async let secondChart = store.readBrokerageHistory(account: a.id)
        _ = try await (firstChart, secondChart)
        precondition(historyReads == 1, "overlapping Portfolio and full-history reads share one account request")
        _ = try await store.readBrokerageHistory(account: b.id)
        let prior = store.recentBrokerageHistory(for: [a, b])
        precondition(prior?.groups.first?.points.map(\.amount) == [2])
        historyStatus = .unavailable
        _ = try await store.readBrokerageHistory(account: a.id)
        precondition(store.recentBrokerageHistory(for: [a, b]) == prior, "a temporary history outage preserves the checked currency series")
        historyStatus = .accountUnavailable
        _ = try await store.readBrokerageHistory(account: a.id)
        precondition(store.recentBrokerageHistory(for: [a, b])?.groups.first?.accounts == [b],
                     "a confirmed missing account history removes only that account's series")
        historyStatus = .available
        await store.refreshRecordedBrokerageBalances()
        precondition(portfolioReads == 1, "foreground retries are throttled")
        portfolioDelay = false
        receiptClock += 3_600
        precondition(store.brokeragePortfolioReadIsDue)
        malformedPortfolio = true
        includedBalance = balance("999", at: "2026-11-26T11:00:00Z")
        await store.refreshRecordedBrokerageBalances()
        let afterMalformed = try optIns.read(opted)
        precondition(portfolioReads == 2 && afterMalformed == savedBalances && delivered.count == 1)
        precondition(store.recentBrokeragePortfolio?.accounts.first?.reportedNetValue?.amount == "172")
        try optIns.erase(opted)
        receiptClock += 3_600
        await store.refreshRecordedBrokerageBalances()
        precondition(portfolioReads == 2, "stopping the last recording for an origin stops its automatic reads")

        portfolioStatus = .unavailable
        _ = try await store.readBrokeragePortfolio()
        precondition(delivered.count == 1, "a provider outage does not replace another reader's verified findings")
        precondition(store.recentBrokeragePortfolio?.accounts.count == 2, "a failed read can reopen the last confirmed account scope")
        portfolioStatus = .notConfigured
        _ = try await store.readBrokeragePortfolio()
        precondition(delivered.count == 2 && delivered.last?.accountCount == 0,
                     "a confirmed unavailable connection clears the account scope")
        precondition(store.recentBrokeragePortfolio == nil && !store.hasBrokerageAccounts([a.id, b.id])
                     && store.recentBrokerageHistory(for: [a, b]) == nil)
        store.recordBrokerageFunding([a.id: .reported(review)], interval: interval, currency: "USD", session: fundingSession)
        precondition(store.brokerageFunding(accounts: [a.id], interval: interval, currency: "USD") == nil)

        let fresh = try await Combined.read([a, b]) { try await store.readBrokerageHistory(account: $0) }
        precondition(Combined.combine([a, b], outcomes: fresh, now: now)?.title(Combined.combine([a, b], outcomes: fresh, now: now)!.groups[0]) == "Total value")
        let beforeDisconnect = try optIns.enable(opted, value: balance("172", at: "2026-11-26T10:00:00Z"), now: receiptClock)
        portfolioDelay = true
        malformedPortfolio = false
        portfolioStatus = .available
        let latePortfolio = Task { try await store.readBrokeragePortfolio() }
        for _ in 0..<200 where holdPortfolioRead == nil { try await Task.sleep(for: .milliseconds(5)) }
        precondition(holdPortfolioRead != nil)
        delay = .milliseconds(150)
        let stale = Task { try await Combined.read([a, b]) { try await store.readBrokerageHistory(account: $0) } }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        holdPortfolioRead?.resume()
        holdPortfolioRead = nil
        do { _ = try await stale.value; preconditionFailure("a stale response crossed a disconnect") } catch is CancellationError {}
        do { _ = try await latePortfolio.value; preconditionFailure("a portfolio read crossed a disconnect") } catch is CancellationError {}
        let afterDisconnect = try optIns.read(opted)
        precondition(afterDisconnect == beforeDisconnect && delivered.count == 2)
        precondition(store.recentBrokeragePortfolio == nil && store.recentBrokerageHistory(for: [a]) == nil)
        try store.connect(address: connectedOrigin, sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        precondition(store.isConnected && store.sessionID != fundingSession)
        precondition(store.recentBrokeragePortfolio == nil && store.recentBrokerageHistory(for: [a])?.groups.isEmpty != false)
        store.recordBrokerageFunding([a.id: .reported(review)], interval: interval, currency: "USD", session: fundingSession)
        precondition(store.brokerageFunding(accounts: [a.id], interval: interval, currency: "USD") == nil)

        portfolioDelay = false
        delay = .zero
        _ = try await store.readBrokeragePortfolio()
        _ = try await Combined.read([a, b]) { try await store.readBrokerageHistory(account: $0) }
        precondition(store.recentBrokerageHistory(for: [a, b])?.groups.first?.points.map(\.amount) == [2])
        delay = .milliseconds(150)
        let readsBeforeRemoval = historyReads
        let revokedHistory = Task { try await store.readBrokerageHistory(account: b.id) }
        for _ in 0..<200 where historyReads == readsBeforeRemoval { try await Task.sleep(for: .milliseconds(5)) }
        precondition(historyReads == readsBeforeRemoval + 1)
        includesSecondAccount = false
        _ = try await store.readBrokeragePortfolio()
        do { _ = try await revokedHistory.value; preconditionFailure("removed account history crossed the membership change") } catch is CancellationError {}
        precondition(!store.hasBrokerageAccounts([b.id]) && store.recentBrokerageHistory(for: [b]) == nil)
        precondition(store.recentBrokerageHistory(for: [a])?.groups.first?.points.map(\.amount) == [1],
                     "removing one account keeps the remaining verified chart")
        portfolioDelay = true
        let portfolioBeforeRejection = Task { try await store.readBrokeragePortfolio() }
        for _ in 0..<200 where holdPortfolioRead == nil { try await Task.sleep(for: .milliseconds(5)) }
        precondition(holdPortfolioRead != nil)
        historyNeedsAuthentication = true
        do {
            _ = try await store.readBrokerageHistory(account: a.id)
            preconditionFailure("private authentication must be required")
        } catch OwnerResearchError.authenticationRequired {}
        precondition(store.brokerageAccessRejected && store.isConnected
                     && store.recentBrokeragePortfolio == nil && store.recentBrokerageHistory(for: [a]) == nil,
                     "a rejected private credential cannot show the retained portfolio")
        portfolioDelay = false
        let recovered = try await store.readBrokeragePortfolio()
        precondition(!store.brokerageAccessRejected && recovered?.accounts.map(\.id) == [a.id],
                     "a new verified read restores only its proven account scope")
        holdPortfolioRead?.resume()
        holdPortfolioRead = nil
        do {
            _ = try await portfolioBeforeRejection.value
            preconditionFailure("a read started before the rejection cannot restore private figures")
        } catch is CancellationError {}
        precondition(!store.brokerageAccessRejected && store.recentBrokeragePortfolio?.accounts.map(\.id) == [a.id])

        var redrawn = 0
        let dashboardObservation = store.$recentBrokeragePortfolio.dropFirst().sink { _ in redrawn += 1 }
        defer { dashboardObservation.cancel() }
        let beforeSameReceipt = delivered.count
        let repeatedReceipt = try await store.readBrokeragePortfolio()
        precondition(repeatedReceipt == recovered && redrawn == 0 && delivered.count == beforeSameReceipt + 1,
                     "an identical provider cache result can clear a reader's retry without republishing the dashboard")
        includedBalance = balance("173", at: "2026-11-26T10:00:00Z")
        _ = try await store.readBrokeragePortfolio()
        precondition(redrawn == 1 && store.recentBrokeragePortfolio?.accounts.first?.reportedNetValue?.amount == "173",
                     "a changed amount republishes even when the provider's reported timestamp is unchanged")

        print("Combined brokerage history: funding, currency and coverage, retained session snapshots, request coalescing, removal, disconnect isolation and unchanged dashboard receipts passed.")
    }
}

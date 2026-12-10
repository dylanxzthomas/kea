//
//  BrokerageActivityViews.swift
//  Kea
//
//  Screens for linked-account activity. `BrokerageActivityView` pages through one account's
//  transactions (filter, 90-day windows, 100-row pages, cash totals) and, when opened from a chart
//  interval, reviews deposits and withdrawals across that interval. `CombinedBrokerageFundingView`
//  does the same review across several accounts. Data comes from `OwnerResearchStore`
//  (`owner/v1/brokerage-activity`); logic lives in BrokerageActivity.swift.
//  Design: docs/ui/portfolio.md
//  Design: docs/design/portfolio-and-brokerage.md
//

import SwiftUI

/// One account's activity. `holdingTicker` scopes rows to one stock; `balance` and
/// `accountInterval` scope it to a chart interval and enable the funding review. Every read is
/// tied to the server session it started in.
struct BrokerageActivityView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale

    let isSample: Bool

    private struct OpenedAccount {
        let name: String
        let id: String
        let session: UUID
        let holdingTicker: String?
        let balance: BalanceContext?
        let interval: BrokerageActivity.BalanceInterval?
    }

    init(accountName: String, accountID: String, session: UUID, isSample: Bool, holdingTicker: String? = nil,
         balance: BalanceContext? = nil, accountInterval: BrokerageActivity.BalanceInterval? = nil) {
        _account = State(initialValue: .init(name: accountName, id: accountID, session: session,
                                             holdingTicker: holdingTicker, balance: balance, interval: accountInterval))
        self.isSample = isSample
    }

    /// The chart interval and its opening and closing balances that the funding review explains.
    struct BalanceContext {
        let session: UUID
        let interval: BrokerageActivity.BalanceInterval
        let opening: Decimal
        let closing: Decimal
        let currency: String
        var closingIsBrokerageSnapshot = false
    }

    private struct Request: Hashable {
        let session: UUID
        let account: String
        let attempt: Int
        let window: BrokerageActivity.Window
    }

    /// One press of "Check deposits and withdrawals". `reusesVisiblePage` lets the review start from
    /// the page already on screen instead of reading it again.
    private struct FundingAttempt: Equatable {
        let id = UUID()
        let reusesVisiblePage: Bool
    }

    /// The result of reading one page: a receipt, a server without the activity route, or an error.
    private enum Phase {
        case loaded(BrokerageActivity), unsupported, failed

        var isRecoverableFailure: Bool {
            switch self {
            case .failed: true
            case .loaded(let receipt): receipt.status == .unavailable
            case .unsupported: false
            }
        }

        var canKeepActivity: Bool {
            guard case .loaded(let receipt) = self else { return false }
            return receipt.status == .available || receipt.status == .empty
        }
    }

    @State private var account: OpenedAccount
    @State private var attempt = 0
    @State private var selectedWindow: BrokerageActivity.Window?
    @State private var result: (Request, Phase)?
    @State private var loadID = UUID()
    @State private var refreshFailed: Request?
    @State private var filter: ImportedBrokerageActivity.Filter = .all
    @State private var showsWholeAccount = false
    @State private var fundingAttempt: FundingAttempt?
    @State private var fundingOutcome: BrokerageActivity.BalanceFundingReview.Outcome?

    private var accountID: String { account.id }
    private var balance: BalanceContext? { account.balance }
    private var interval: BrokerageActivity.BalanceInterval? { balance?.interval ?? account.interval }
    private var window: BrokerageActivity.Window { selectedWindow ?? interval?.window ?? .latest }
    private var sameSession: Bool { owner.isConnected && owner.sessionID == account.session }
    private var accountAvailable: Bool { sameSession && owner.hasBrokerageAccounts([accountID]) }

    private var request: Request? {
        guard !isSample, accountAvailable else { return nil }
        return .init(session: account.session, account: accountID, attempt: attempt, window: window)
    }

    private var scopedTicker: String? { request != nil && !showsWholeAccount ? account.holdingTicker : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isSample || request != nil {
                    Text(account.name).font(.display(.title2, weight: .semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                if request != nil, let balance {
                    BrokerageBalanceActivitySummary(context: balance)
                    fundingReview(balance)
                } else if request != nil, let accountInterval = account.interval {
                    Text(BrokerageBalanceActivitySummary.dateLabel(accountInterval))
                        .font(.kea(.footnote, weight: .semibold))
                        .accessibilityIdentifier("brokerage.activity.balanceInterval")
                }
                if let scopedTicker {
                    Text("Reported activity for \(scopedTicker)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    Button("Show all account activity") {
                        filter = .all
                        showsWholeAccount = true
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if isSample {
                    SampleBanner(text: "Fictional transactions from a sample account.")
                    filteredTransactions(Self.sample)
                } else if let request {
                    if let result, result.0 == request {
                        if refreshFailed == request {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Refresh couldn’t finish. Showing the last activity received for this date range.")
                                    .foregroundStyle(Palette.caution)
                                    .accessibilityIdentifier("brokerage.activity.refreshFailed")
                                Button("Retry refresh") { Task { await load(request, keepEarlier: true) } }
                                    .foregroundStyle(Palette.focus).frame(minHeight: 44)
                            }
                            .font(.kea(.footnote))
                        }
                        activity(result.1)
                    } else {
                        ProgressView("Reading account activity").tint(Palette.focus)
                    }
                } else {
                    Text(sameSession ? "This brokerage account is no longer available. Return to Portfolio to check your linked accounts."
                         : "Return to Portfolio to open activity for the current connection.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.activity.accountUnavailable")
                }
            }
            .padding(20).readableWidth()
        }
        .canvasBackground()
        .privacySensitive()
        .scrollBounceBehavior(.always)
        .navigationTitle(interval != nil ? "Activity between balances" : scopedTicker.map { "\($0) activity" } ?? "Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let request {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load(request, keepEarlier: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh activity")
                }
            }
        }
        .task(id: request) { if let request { await load(request) } }
        .task(id: fundingAttempt) {
            if let attempt = fundingAttempt, let balance { await loadFunding(balance, attempt: attempt) }
        }
        .refreshable { if let request { await load(request, keepEarlier: true) } }
        .onChange(of: accountAvailable) { _, available in
            guard !available else { return }
            selectedWindow = nil
            filter = .all
            showsWholeAccount = false
            result = nil
            refreshFailed = nil
            fundingAttempt = nil
            fundingOutcome = nil
        }
    }

    /// Reads one page. On a retry or refresh it first refreshes the brokerage portfolio. With
    /// `keepEarlier`, a recoverable failure keeps the page already shown and flags the refresh as
    /// failed. Starts the funding review automatically when the interval's first page loads.
    @MainActor private func load(_ requested: Request, keepEarlier: Bool = false) async {
        let read = UUID()
        loadID = read
        if keepEarlier || requested.attempt > 0 {
            _ = try? await owner.readBrokeragePortfolio()
            guard !Task.isCancelled, request == requested, loadID == read else { return }
        }
        let phase: Phase
        do {
            if let receipt = try await owner.readBrokerageActivity(account: requested.account, window: requested.window) {
                phase = .loaded(receipt)
            } else {
                phase = .unsupported
            }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed
        }
        guard !Task.isCancelled, request == requested, loadID == read else { return }
        if keepEarlier, phase.isRecoverableFailure, let result, result.0 == requested, result.1.canKeepActivity {
            refreshFailed = requested
            return
        }
        refreshFailed = nil
        result = (requested, phase)
        if let balance, phase.canKeepActivity,
           keepEarlier || (requested.window == balance.interval.window && fundingAttempt == nil) {
            startFundingReview(reusesVisiblePage: true)
        }
    }

    /// Runs `BalanceFundingReview.read` for this account and records the outcome in the store so
    /// the chart can reuse it.
    @MainActor private func loadFunding(_ context: BalanceContext, attempt: FundingAttempt) async {
        let first: BrokerageActivity?
        if attempt.reusesVisiblePage, let result, result.0.window == context.interval.window, case .loaded(let receipt) = result.1,
           receipt.status == .available || receipt.status == .empty {
            first = receipt
        } else {
            first = nil
        }
        let outcome: BrokerageActivity.BalanceFundingReview.Outcome
        do {
            outcome = try await BrokerageActivity.BalanceFundingReview.read(account: accountID, interval: context.interval,
                                                                            currency: context.currency, first: first) { window in
                try await owner.readBrokerageActivity(account: accountID, window: window)
            }
        } catch is CancellationError {
            return
        } catch {
            outcome = .unavailable(.missingActivity)
        }
        guard !Task.isCancelled, accountAvailable, owner.sessionID == context.session, fundingAttempt == attempt else { return }
        fundingOutcome = outcome
        owner.recordBrokerageFunding([accountID: outcome], interval: context.interval, currency: context.currency, session: context.session)
    }

    @ViewBuilder private func fundingReview(_ context: BalanceContext) -> some View {
        if fundingAttempt != nil || (result?.0.session == context.session && result?.1.canKeepActivity == true) {
            VStack(alignment: .leading, spacing: 6) {
                switch fundingOutcome {
                case .reported(let funding):
                    BrokerageFundingAmounts(funding: funding, context: context)
                case .unavailable(let reason):
                    Text(reason.activityMessage).foregroundStyle(Palette.muted)
                    Button("Check funding again") {
                        if let request, request.window == context.interval.window {
                            Task { await load(request, keepEarlier: true) }
                        } else {
                            startFundingReview()
                        }
                    }
                        .buttonStyle(SecondaryButtonStyle())
                case nil:
                    if fundingAttempt != nil {
                        ProgressView("Checking deposits and withdrawals").tint(Palette.focus)
                    } else {
                        Button("Check deposits and withdrawals") { startFundingReview() }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("brokerage.activity.reviewFunding")
                    }
                }
            }
            .font(.kea(.caption))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("brokerage.activity.intervalFunding")
        }
    }

    private func startFundingReview(reusesVisiblePage: Bool = false) {
        fundingOutcome = nil
        fundingAttempt = FundingAttempt(reusesVisiblePage: reusesVisiblePage)
    }

    @ViewBuilder private func activity(_ phase: Phase) -> some View {
        switch phase {
        case .loaded(let receipt):
            switch receipt.status {
            case .available, .empty:
                if let start = receipt.startDate, let end = receipt.endDate {
                    let clippedStart = max(start, interval?.firstIncludedDay ?? start)
                    if clippedStart != interval?.firstIncludedDay || end != interval?.through {
                        Kicker(text: "\(ResearchDate.display(clippedStart)) – \(ResearchDate.display(end))")
                    }
                }
                if let pagination = receipt.pagination { historyControls(receipt, pagination: pagination) }
                if let through = receipt.synchronization?.syncedThrough {
                    Text("Brokerage transactions synced through \(ResearchDate.display(through)).")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.activity.syncedThrough")
                }
                if receipt.synchronization?.initialSyncCompleted == false {
                    Text("SnapTrade’s initial transaction sync is incomplete.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                } else if receipt.syncPendingForWindow {
                    Text("Newer activity in this date range may still be syncing.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.activity.syncPending")
                }
                if let interval {
                    switch fundingOutcome {
                    case .reported: EmptyView()
                    case .unavailable, nil: reportedFunding(receipt.transactions, interval: interval)
                    }
                }
                let scoped = rowsInScope(receipt.transactions)
                if scoped.isEmpty {
                    Text(emptyActivityMessage(receipt))
                        .font(.kea(.subheadline))
                } else {
                    filteredTransactions(scoped)
                }
                if receipt.hasMore && receipt.pagination == nil {
                    Text("Showing the 100 most recent transactions reported for this period.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Text("SnapTrade · activity typically updates daily.\(receipt.retrievedAt.map { " Checked \(ownerClock($0))." } ?? "")")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            case .accountUnavailable:
                status("Account unavailable", "Open the linked accounts list to check this connection.")
            case .notConfigured:
                status("Brokerage connection unavailable", "Activity appears when the account is connected.")
            case .unavailable:
                failedActivity
            }
        case .unsupported:
            status("Activity unavailable", "This version of the private service doesn’t supply account activity.")
        case .failed:
            failedActivity
        }
    }

    private func emptyActivityMessage(_ receipt: BrokerageActivity) -> String {
        if receipt.syncPendingForWindow { return "No matching transactions in the data received so far." }
        if interval != nil { return "No dated transactions in this balance interval on the current page." }
        return receipt.transactions.isEmpty ? "No transactions were reported for this period."
            : "No transactions for this ticker were reported in this list."
    }

    private func historyControls(_ receipt: BrokerageActivity, pagination: BrokerageActivity.Pagination) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { periodControls(receipt, pagination: pagination) }
                VStack(alignment: .leading, spacing: 6) { periodControls(receipt, pagination: pagination) }
            }
            if pagination.offset > 0 || receipt.hasMore {
                Text("Page \(pagination.offset / BrokerageActivity.Window.pageSize + 1)")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("brokerage.activity.page")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { pageControls(receipt, pagination: pagination) }
                    VStack(alignment: .leading, spacing: 6) { pageControls(receipt, pagination: pagination) }
                }
            }
        }
    }

    @ViewBuilder private func periodControls(_ receipt: BrokerageActivity, pagination: BrokerageActivity.Pagination) -> some View {
        if let interval {
            if let earlier = interval.earlierWindow(ending: pagination.previousWindowEnd) {
                Button("Earlier in this interval") { selectedWindow = earlier }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.activity.earlier")
            }
            if let later = interval.laterWindow(from: receipt.endDate) {
                Button("Later in this interval") { selectedWindow = later }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.activity.later")
            }
        } else {
            unscopedPeriods(receipt, pagination: pagination)
        }
    }

    @ViewBuilder private func unscopedPeriods(_ receipt: BrokerageActivity, pagination: BrokerageActivity.Pagination) -> some View {
        if let end = pagination.previousWindowEnd, let earlier = BrokerageActivity.Window(through: end) {
            Button("Earlier 90 days") { selectedWindow = earlier }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("brokerage.activity.earlier")
        }
        if window.through != nil {
            if let end = receipt.endDate.flatMap(BrokerageActivity.day),
               let checked = receipt.retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }) {
                let recent = end.addingTimeInterval(90 * 86_400)
                if checked.timeIntervalSince(recent) >= 86_400,
                   let later = BrokerageActivity.Window(through: recent.formatted(.iso8601.year().month().day().dateSeparator(.dash))) {
                    Button("Later 90 days") { selectedWindow = later }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("brokerage.activity.later")
                }
            }
            latestButton
        }
    }

    @ViewBuilder private func pageControls(_ receipt: BrokerageActivity, pagination: BrokerageActivity.Pagination) -> some View {
        if let end = receipt.endDate {
            if pagination.offset > 0,
               let previous = BrokerageActivity.Window(through: end, offset: pagination.offset - BrokerageActivity.Window.pageSize) {
                Button("Newer page") { selectedWindow = previous }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.activity.newerPage")
            }
            if receipt.hasMore,
               let next = BrokerageActivity.Window(through: end, offset: pagination.offset + BrokerageActivity.Window.pageSize) {
                Button("Older page") { selectedWindow = next }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.activity.olderPage")
            }
        }
    }

    private var latestButton: some View {
        Button("Latest 90 days") { selectedWindow = nil }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("brokerage.activity.latest")
    }

    private var failedActivity: some View {
        VStack(alignment: .leading, spacing: 8) {
            status("Activity couldn’t load", "Try checking this account’s recent transactions again.")
            Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            if selectedWindow != nil {
                if interval != nil {
                    Button("Back to closing date") { selectedWindow = nil }.buttonStyle(SecondaryButtonStyle())
                } else {
                    latestButton
                }
            }
        }
    }

    private func status(_ title: String, _ message: String) -> some View {
        SectionStatusView(status: .unavailable, title: title, message: message)
    }

    /// Rows within the chart interval, or for the scoped stock (options excluded), or all rows.
    private func rowsInScope(_ rows: [BrokerageActivity.Transaction]) -> [BrokerageActivity.Transaction] {
        if let interval { return rows.filter { interval.contains($0.date) } }
        guard let scopedTicker else { return rows }
        return rows.filter { !$0.isOption && $0.ticker == scopedTicker }
    }

    /// Net deposits and withdrawals on the visible page only, before the full-interval review.
    @ViewBuilder private func reportedFunding(_ rows: [BrokerageActivity.Transaction], interval: BrokerageActivity.BalanceInterval) -> some View {
        let funding = interval.reportedFunding(in: rows)
        let net = funding.netByCurrency
        if !net.isEmpty || funding.omitted > 0 {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(net.keys.sorted(), id: \.self) { currency in
                    if let amount = net[currency] {
                        LabeledContent("Net deposits and withdrawals", value: formattedActivityAmount(amount, currency: currency))
                            .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                    }
                }
                Text("Reported activity on this page")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if funding.omitted > 0 {
                    Text("\(funding.omitted) without a reported date or amount")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("brokerage.activity.balanceFunding")
        }
    }

    @ViewBuilder private func filteredTransactions(_ rows: [BrokerageActivity.Transaction]) -> some View {
        Picker("Activity type", selection: $filter) {
            ForEach(ImportedBrokerageActivity.Filter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("brokerage.activity.filter")
        let filtered = rows.filter(matches)
        if filtered.isEmpty {
            Text("No matching transactions in this list.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            Button("Show all activity") { filter = .all }.buttonStyle(SecondaryButtonStyle())
        } else {
            cashBreakdown(filtered)
            transactions(filtered)
        }
    }

    @ViewBuilder private func cashBreakdown(_ rows: [BrokerageActivity.Transaction]) -> some View {
        let kinds: [BrokerageActivity.Transaction.Kind] = switch filter {
        case .dividends: [.dividend, .substituteDividend, .capitalGainDistribution]
        case .cash: [.deposit, .withdrawal, .interest, .fee, .tax]
        case .all, .trades: []
        }
        let breakdown = BrokerageActivity.CashBreakdown(rows: rows, kinds: kinds)
        if !breakdown.amounts.isEmpty || breakdown.omitted > 0 {
            let buckets = kinds.flatMap { kind in
                breakdown.amounts.keys.filter { $0.kind == kind }.sorted { $0.currency < $1.currency }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(filter == .dividends ? "Cash distributions on this page" : "Cash movement on this page")
                    .font(.kea(.subheadline, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(buckets, id: \.self) { bucket in
                    if let amount = breakdown.amounts[bucket] {
                        LabeledContent(bucket.kind.title, value: formattedActivityAmount(amount, currency: bucket.currency))
                            .font(.kea(.subheadline)).monospacedDigit()
                    }
                }
                if breakdown.omitted > 0 {
                    Text("\(breakdown.omitted) without a reported date or cash amount")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("brokerage.activity.cashBreakdown")
        }
    }

    /// Filter rules. A transfer counts as cash only when it has an amount and no ticker or units.
    private func matches(_ row: BrokerageActivity.Transaction) -> Bool {
        switch (filter, row.kind) {
        case (.all, _), (.trades, .buy), (.trades, .sell),
             (.dividends, .dividend), (.dividends, .substituteDividend), (.dividends, .stockDividend),
             (.dividends, .reinvestment), (.dividends, .capitalGainDistribution),
             (.cash, .deposit), (.cash, .withdrawal), (.cash, .interest), (.cash, .fee), (.cash, .tax):
            return true
        case (.cash, .transfer):
            return row.ticker == nil && row.amountValue != nil && (row.unitsValue ?? 0) == 0
        default:
            return false
        }
    }

    private func transactions(_ rows: [BrokerageActivity.Transaction]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        identity(row)
                        Spacer(minLength: 0)
                        amount(row).fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        identity(row)
                        amount(row)
                    }
                }
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
                Hairline()
            }
        }
    }

    private func identity(_ row: BrokerageActivity.Transaction) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                if let ticker = row.ticker { Text(ticker).font(.mono(.caption)).foregroundStyle(Palette.muted) }
            }
            let day = row.date.map { ResearchDate.display($0) } ?? "Date unavailable"
            let units = row.unitsValue.flatMap { value in
                value == 0 ? nil : value.formatted(.number.precision(.fractionLength(0...12)).locale(locale))
            }
            Text(day + (units.map { " · \($0) units" } ?? ""))
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder private func amount(_ row: BrokerageActivity.Transaction) -> some View {
        if let amount = row.amountValue, let currency = row.currency {
            Text(formattedActivityAmount(amount, currency: currency))
                .font(.kea(.subheadline, weight: .medium)).monospacedDigit()
        }
    }

    private func formattedActivityAmount(_ amount: Decimal, currency: String) -> String {
        let text = amount.formatted(.number.precision(.fractionLength(2...12)).sign(strategy: .always(includingZero: false)).locale(locale))
        return "\(text) \(currency)"
    }

    private static let sample: [BrokerageActivity.Transaction] = [
        .init(id: "sample-dividend", date: "2026-11-18", kind: .dividend, ticker: "AAPL", isOption: false,
              currency: "USD", amount: "1.25", units: nil),
        .init(id: "sample-buy", date: "2026-11-12", kind: .buy, ticker: "NVDA", isOption: false,
              currency: "USD", amount: "-120.50", units: "1"),
        .init(id: "sample-deposit", date: "2026-11-09", kind: .deposit, ticker: nil, isOption: false,
              currency: "USD", amount: "200", units: nil),
    ]
}

/// The interval's dates, opening and closing balances and the change between them.
private struct BrokerageBalanceActivitySummary: View {
    @Environment(\.locale) private var locale
    let context: BrokerageActivityView.BalanceContext

    static func dateLabel(_ interval: BrokerageActivity.BalanceInterval) -> String {
        "\(ResearchDate.display(interval.firstIncludedDay)) through \(ResearchDate.display(interval.through)) UTC"
    }

    var body: some View {
        let interval = context.interval
        let change = PortfolioValueDifference(amount: context.closing, date: interval.through,
                                              baseline: context.opening, baselineDate: interval.after)
        let format = Decimal.FormatStyle.Currency.currency(code: context.currency).locale(locale)
            .presentation(context.currency == "USD" ? .standard : .isoCode)
        let closingLabel = context.closingIsBrokerageSnapshot ? "Brokerage snapshot" : "Closing"
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.dateLabel(interval))
                .font(.kea(.subheadline, weight: .semibold))
                .accessibilityIdentifier("brokerage.activity.balanceInterval")
            if let change {
                let parts = change.formattedParts(currency: context.currency, locale: locale, useCurrencySymbol: true)
                ChangeTint.paired(amount: parts.amount, percent: parts.percent, amountChange: change.amount,
                                  percentChange: change.fraction.map { $0 * 100 })
                    .font(.display(.title2, weight: .light)).monospacedDigit()
                    .accessibilityLabel("Balance change \(change.formatted(currency: context.currency, locale: locale, useCurrencySymbol: true))")
                    .accessibilityIdentifier("brokerage.activity.balanceChange")
            }
            LabeledContent("Opening · \(ResearchDate.display(interval.after))", value: context.opening.formatted(format))
                .accessibilityIdentifier("brokerage.activity.openingBalance")
            LabeledContent("\(closingLabel) · \(ResearchDate.display(interval.through))", value: context.closing.formatted(format))
                .accessibilityIdentifier("brokerage.activity.closingBalance")
            Text("Balance change includes cash flows, transfers and market moves.").foregroundStyle(Palette.muted)
            if context.closingIsBrokerageSnapshot {
                Text("Activity from the last date may include transactions after the balance snapshot.").foregroundStyle(Palette.muted)
            }
        }
        .font(.kea(.footnote))
    }
}

/// Deposits, withdrawals, net funding and, when it can be isolated, the change less funding.
private struct BrokerageFundingAmounts: View {
    let funding: BrokerageActivity.BalanceFundingReview
    let context: BrokerageActivityView.BalanceContext

    var body: some View {
        if funding.deposits != 0 || funding.withdrawals != 0 {
            BrokerageFundingLine(label: "Deposits", amount: funding.deposits, currency: context.currency)
            BrokerageFundingLine(label: "Withdrawals", amount: funding.withdrawals, currency: context.currency)
        }
        BrokerageFundingLine(label: "Net deposits and withdrawals", amount: funding.netDepositsAndWithdrawals, currency: context.currency)
        if let remaining = funding.changeLessFunding(opening: context.opening, closing: context.closing,
                                                     isSnapshot: context.closingIsBrokerageSnapshot) {
            BrokerageFundingLine(label: "Change less reported funding", amount: remaining, currency: context.currency,
                                 relativePercent: ChangeMagnitude.relativePercent(change: remaining, baseline: context.opening))
            Text("Includes changes in market value, dividends, fees and other activity.").foregroundStyle(Palette.muted)
        } else if funding.hasOtherMovements {
            Text("Transfers, adjustments or uncategorized activity may also have changed this balance.").foregroundStyle(Palette.muted)
        }
        Text("Entire selected interval · Activity synced through \(ResearchDate.display(funding.syncedThrough))")
            .foregroundStyle(Palette.muted)
    }
}

/// One signed currency amount row, tinted by direction.
struct BrokerageFundingLine: View {
    @Environment(\.locale) private var locale
    let label: String
    let amount: Decimal
    let currency: String
    var relativePercent: Decimal? = nil

    var body: some View {
        LabeledContent(label) {
            let style = Decimal.FormatStyle.Currency.currency(code: currency).locale(locale)
                .presentation(currency == "USD" ? .standard : .isoCode)
            let text = amount.formatted(amount == 0 ? style : style.sign(strategy: .always()))
            ChangeTint.amountAndRate(text, change: amount, relativePercent: relativePercent, locale: locale).monospacedDigit()
        }
        .font(.kea(.subheadline, weight: .semibold))
    }
}

extension BrokerageActivity.BalanceFundingReview.Unavailable {
    var activityMessage: String {
        switch self {
        case .missingActivity: "The complete transaction history couldn’t be read."
        case .syncIncomplete: "The brokerage hasn’t confirmed a full activity sync through the closing date."
        case .tooManyPages: "This interval has too many transaction pages to check at once. Choose a shorter range on the chart."
        case .ambiguousFunding: "Some deposits or withdrawals have missing dates, conflicting amounts or another currency."
        }
    }
}

/// The funding review across several linked accounts in one currency. Only accounts not yet
/// reported are re-read on retry; results are recorded in the store.
struct CombinedBrokerageFundingView: View {
    @EnvironmentObject private var owner: OwnerResearchStore

    @State private var accounts: [CombinedBrokerageHistory.Account]
    @State private var linkedCount: Int
    @State private var context: BrokerageActivityView.BalanceContext

    init(accounts: [CombinedBrokerageHistory.Account], linkedCount: Int, context: BrokerageActivityView.BalanceContext) {
        _accounts = State(initialValue: accounts)
        _linkedCount = State(initialValue: linkedCount)
        _context = State(initialValue: context)
    }

    private typealias Review = BrokerageActivity.BalanceFundingReview
    @State private var outcomes: [String: Review.Outcome] = [:]
    @State private var attempt = 0
    @State private var completedAttempt: Int?
    private var sameSession: Bool { owner.isConnected && owner.sessionID == context.session }
    private var active: Bool { sameSession && owner.hasBrokerageAccounts(accounts.map(\.id)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if active {
                    let count = accounts.count == linkedCount ? "\(accounts.count) linked accounts" : "\(accounts.count) of \(linkedCount) linked accounts"
                    Text("\(count) · \(context.currency)").font(.kea(.subheadline, weight: .semibold))
                        .accessibilityIdentifier("brokerage.activity.combinedScope")
                    BrokerageBalanceActivitySummary(context: context)
                    if let total = Review.combined(accounts: accounts.map(\.id), outcomes: outcomes) {
                        VStack(alignment: .leading, spacing: 6) {
                            BrokerageFundingAmounts(funding: total, context: context)
                            if accounts.count > 1 {
                                Text("Transfers between accounts can appear in both cash totals.").foregroundStyle(Palette.muted)
                            }
                        }
                        .font(.kea(.caption))
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("brokerage.activity.combinedFunding")
                    } else if completedAttempt != attempt {
                        ProgressView("Checking deposits and withdrawals").font(.kea(.footnote))
                    } else {
                        Text("Combined funding needs a complete activity check for every account in this chart.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        Button("Retry incomplete accounts") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                    }
                    Hairline()
                    SectionHeader(title: "Activity by account")
                    ForEach(accounts) { account in
                        NavigationLink {
                            BrokerageActivityView(accountName: account.name, accountID: account.id, session: context.session,
                                                  isSample: false, accountInterval: context.interval)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(account.name).font(.kea(.headline))
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Palette.muted).accessibilityHidden(true)
                                }
                                switch outcomes[account.id] {
                                case .reported(let report):
                                    BrokerageFundingLine(label: "Reported net funding", amount: report.netDepositsAndWithdrawals,
                                                         currency: context.currency)
                                case .unavailable(let reason):
                                    Text(reason.activityMessage).font(.kea(.caption)).foregroundStyle(Palette.muted)
                                case nil:
                                    Text("Checking activity").font(.kea(.caption)).foregroundStyle(Palette.muted)
                                }
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityIdentifier("brokerage.activity.combinedAccount.\(account.id)")
                        Hairline()
                    }
                } else {
                    Text(sameSession ? "A brokerage account in this chart is no longer available. Return to Portfolio to open the current chart."
                         : "Return to Portfolio to open activity for the current connection.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("brokerage.activity.combinedUnavailable")
                }
            }
            .padding(20).readableWidth()
        }
        .canvasBackground().privacySensitive()
        .navigationTitle("Balance activity")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: active ? attempt : nil) { if active { await review(attempt) } }
        .onChange(of: active) { _, enabled in
            if !enabled { outcomes = [:]; completedAttempt = nil }
        }
    }

    @MainActor private func review(_ current: Int) async {
        guard active, completedAttempt != current else { return }
        if current > 0 {
            _ = try? await owner.readBrokeragePortfolio()
            guard !Task.isCancelled, active, current == attempt else { return }
        }
        let remaining = accounts.map(\.id).filter {
            if case .reported = outcomes[$0] { return false }
            return true
        }
        guard let checked = try? await Review.readCombined(accounts: remaining, interval: context.interval, currency: context.currency,
                                                          load: { try await owner.readBrokerageActivity(account: $0, window: $1) }),
              !Task.isCancelled, active, current == attempt else { return }
        outcomes.merge(checked) { _, new in new }
        completedAttempt = current
        owner.recordBrokerageFunding(checked, interval: context.interval, currency: context.currency, session: context.session)
    }
}

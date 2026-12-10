//
//  PriceAlertsViews.swift
//  Kea
//
//  In-app price alerts (no push notifications). `PriceAlertRule` is a USD price target for a ticker or
//  exact SEC listing; `StoredPriceAlerts` keeps up to 100 rules as JSON in UserDefaults
//  (`kea.price-alerts.live.v1`, sample rules under `kea.price-alerts.sample.v1`). `PriceAlertChecks`
//  holds check results for the current owner session, fed by explicit checks and by any live quote the
//  app reads (see KeaApp.observeMarketReads). `PriceAlertsView` is the alerts screen.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/tools.md
//

import Foundation

// MARK: - Rules and storage

/// One price target: at-or-above or at-or-below `threshold` (USD, up to 1 billion). `quoteKey` is the
/// listing id for exact listings, else the symbol.
struct PriceAlertRule: Codable, Equatable, Identifiable {
    enum Direction: String, Codable, CaseIterable { case above, below
        var label: String { self == .above ? "At or above" : "At or below" }
    }
    let id: UUID
    var symbol: String
    var direction: Direction
    var threshold: Decimal
    var enabled: Bool
    var listing: SECListing? = nil

    var quoteKey: String { listing?.id ?? symbol }

    var valid: Bool {
        let validTicker = listing.map { $0.valid && $0.symbol == symbol }
            ?? (symbol.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil)
        return validTicker && !threshold.isNaN && threshold > 0 && threshold <= 1_000_000_000
    }

    /// Parses a typed price (up to 10 integer and 6 fraction digits) using the locale's decimal separator.
    static func parseUSD(_ text: String, locale: Locale) -> Decimal? {
        let canonical = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard canonical.range(of: #"\A[0-9]{1,10}(?:\.[0-9]{1,6})?\z"#, options: .regularExpression) != nil,
              let value = Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX")),
              value > 0, value <= 1_000_000_000 else { return nil }
        return value
    }

    enum Outcome: Equatable { case paused, awaiting, oldQuote, matched, outside }
    static let freshness: TimeInterval = 15 * 60
    /// Judges a quote against the rule. Only an available USD trade with a feed name counts; a trade older
    /// than 15 minutes is `oldQuote`, never a match.
    func evaluate(_ snapshot: MarketSnapshot?, at now: Date, listing pricedListing: SECListing? = nil) -> Outcome {
        guard enabled else { return .paused }
        // The trade is independent of the selected chart range. Never use a historical bar as a quote.
        guard listing?.id == pricedListing?.id, let snapshot, snapshot.ticker == symbol, snapshot.availability == .available,
              snapshot.currency == "USD", let price = snapshot.price?.value, price > 0, !price.isNaN,
              let time = snapshot.asOf, let feed = snapshot.feed, !feed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              time <= now else { return .awaiting }
        guard now.timeIntervalSince(time) <= Self.freshness else { return .oldQuote }
        let hit = direction == .above ? price >= threshold : price <= threshold
        return hit ? .matched : .outside
    }
}

/// The saved rule list. `read` rejects the whole list (returns nil) if any rule is invalid or ids repeat.
struct StoredPriceAlerts: Codable {
    static let limit = 100
    static let liveStorageKey = "kea.price-alerts.live.v1"
    var rules: [PriceAlertRule]

    func visible(symbol: String?, listing: SECListing?) -> [PriceAlertRule] {
        if let listing { return rules.filter { $0.listing?.id == listing.id } }
        if let symbol { return rules.filter { $0.symbol == symbol && $0.listing == nil } }
        return rules
    }

    static func read(_ bytes: Data) -> Self? {
        if bytes.isEmpty { return .init(rules: []) }
        guard let list = try? JSONDecoder().decode(Self.self, from: bytes), list.rules.count <= limit,
              list.rules.allSatisfy(\.valid), Set(list.rules.map(\.id)).count == list.rules.count else { return nil }
        return list
    }

    mutating func put(_ rule: PriceAlertRule) -> Bool {
        guard rule.valid else { return false }
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule }
        else if rules.count < Self.limit { rules.append(rule) }
        else { return false }
        return true
    }
}

/// A check is separate from a saved target. Only completed reads belong in the current session.
struct PriceAlertCheckResult {
    enum Origin { case requested, appQuote }

    let checkedAt: Date
    let quote: MarketSnapshot?
    var origin: Origin = .requested

    struct Summary {
        let active: Int
        let matches: Int
        let lastChecked: Date?
        let lastSeen: Date?
    }

    static func summarize(_ rules: [PriceAlertRule], checks: [String: Self], now: Date) -> Summary {
        let active = rules.filter(\.enabled)
        let matches = active.filter { rule in
            rule.evaluate(checks[rule.quoteKey]?.quote, at: now, listing: rule.listing) == .matched
        }.count
        let observed = active.compactMap { checks[$0.quoteKey] }
        return .init(active: active.count, matches: matches,
                     lastChecked: observed.filter { $0.origin == .requested }.map(\.checkedAt).max(),
                     lastSeen: observed.filter { $0.origin == .appQuote }.map(\.checkedAt).max())
    }

    /// Accept only a fresh trade for an active identity. An unrelated or unavailable quote
    /// cannot supersede an explicitly checked result.
    static func fromAppQuote(_ quote: MarketSnapshot, listing: SECListing?, rules: StoredPriceAlerts,
                             at now: Date) -> (key: String, result: Self)? {
        let key = listing?.id ?? quote.ticker
        guard let rule = rules.rules.first(where: { $0.enabled && $0.quoteKey == key }),
              [.matched, .outside].contains(rule.evaluate(quote, at: now, listing: listing)) else { return nil }
        return (key, .init(checkedAt: now, quote: quote, origin: .appQuote))
    }

    func shouldReplace(_ previous: Self, at now: Date) -> Bool {
        if let previousTrade = previous.quote?.asOf,
           now.timeIntervalSince(previousTrade) <= PriceAlertRule.freshness {
            guard let trade = quote?.asOf, trade >= previousTrade else { return false }
            if trade == previousTrade && origin == .appQuote { return false }
        }
        return checkedAt >= previous.checkedAt
    }
}

// MARK: - Checking

/// Which quotes a check must read: enabled valid rules, one per quote key, with exact listings batched
/// to the listing-quotes request limit.
struct PriceAlertReadPlan {
    let rules: [PriceAlertRule]

    init(_ rules: [PriceAlertRule]) {
        var seen = Set<String>()
        self.rules = rules.filter { $0.valid && $0.enabled && seen.insert($0.quoteKey).inserted }
    }

    var directorySymbols: [String] { rules.filter { $0.listing == nil }.map(\.symbol) }
    var exactListings: [SECListing] { rules.compactMap(\.listing) }

    var listingRequests: [[HeldSECListing]] {
        var seen = Set<String>()
        let requested = exactListings.map { HeldSECListing(symbol: $0.symbol, exchange: $0.exchange) }
            .filter { $0.valid && seen.insert($0.id).inserted }
        let limit = SECListingQuoteReceipt.limit
        return stride(from: 0, to: requested.count, by: limit).map { offset in
            Array(requested[offset..<min(offset + limit, requested.count)])
        }
    }

    func matchingListingQuotes(_ values: [String: SECListingQuoteReceipt.Quote]) -> [String: MarketSnapshot] {
        var checked: [String: MarketSnapshot] = [:]
        for listing in exactListings {
            let held = HeldSECListing(symbol: listing.symbol, exchange: listing.exchange)
            if let quote = values[held.id], quote.held == held, quote.listing.id == listing.id {
                checked[listing.id] = quote.snapshot
            }
        }
        return checked
    }
}

#if os(iOS)
import SwiftUI

/// Latest check per quote key for one scope (owner session, market source, sample). Changing scope
/// clears results; an older trade never replaces a fresher one.
@MainActor final class PriceAlertChecks: ObservableObject {
    struct Scope: Equatable {
        let session: UUID
        let source: String?
        let sample: Bool
    }

    @Published private var results: [String: PriceAlertCheckResult] = [:]
    private var scope: Scope?

    func results(in scope: Scope) -> [String: PriceAlertCheckResult] {
        self.scope == scope ? results : [:]
    }

    func store(_ check: PriceAlertCheckResult, for key: String, in scope: Scope) {
        if self.scope != scope {
            self.scope = scope
            results = [:]
        }
        if let previous = results[key], !check.shouldReplace(previous, at: check.checkedAt) { return }
        results[key] = check
    }

    func remove(_ key: String, in scope: Scope) {
        if self.scope == scope { results.removeValue(forKey: key) }
    }

    func reset() {
        scope = nil
        results.removeAll()
    }
}

// MARK: - Views

/// The price alerts screen for all rules, one company, or one exact listing. Sample mode uses fictional
/// prices and its own rule list; the desk is rebuilt when the mode or owner session changes.
struct PriceAlertsView: View {
    var initialSymbol: String? = nil
    var initialListing: SECListing? = nil
    var localHoldingNavigation = false
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let sample = store.mode == .demo
        PriceAlertDesk(initialSymbol: initialSymbol, initialListing: sample ? nil : initialListing, sample: sample,
                       directory: sample || !owner.isConnected ? store.companies : owner.companies,
                       localHoldingNavigation: localHoldingNavigation)
            .id("\(sample)|\(owner.sessionID)")
    }
}

/// Lists rules with their current outcome, runs checks, and adds, edits or removes rules.
private struct PriceAlertDesk: View {
    let initialSymbol: String?
    let initialListing: SECListing?
    let sample: Bool
    let directory: [ResearchCompany]
    let localHoldingNavigation: Bool
    @Environment(\.companyMarketSource) private var source
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var checks: PriceAlertChecks
    @AppStorage("kea.price-alerts.sample.v1") private var demoData = Data()
    @AppStorage(StoredPriceAlerts.liveStorageKey) private var liveData = Data()
    @State private var editing: PriceAlertRule?
    @State private var showsEditor = false
    @State private var checking = Set<String>()
    @State private var activeCheck: Task<Void, Never>?
    @State private var runID: UUID?
    @State private var confirmingRemoval: PriceAlertRule?

    private var list: StoredPriceAlerts? { StoredPriceAlerts.read(sample ? demoData : liveData) }
    private var editableDirectory: [ResearchCompany] {
        initialSymbol.map { symbol in directory.filter { $0.symbol == symbol } } ?? directory
    }
    private var firstSymbol: String? { initialListing?.symbol ?? editableDirectory.first?.symbol }
    private var scopeLabel: String? {
        if let listing = initialListing { return "\(listing.symbol) · \(listing.exchange)" }
        return initialSymbol.map { symbol in directory.first { $0.symbol == symbol }?.displayName ?? symbol }
    }

    private var checkScope: PriceAlertChecks.Scope {
        .init(session: owner.sessionID, source: source?.id, sample: sample)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if sample { SampleBanner(text: "Fictional USD prices and sample rules.") }
                if let scopeLabel { Text(scopeLabel).font(.display(.title2)) }
                Text(sample ? "Tap to check a target against fictional prices."
                     : "Kea checks targets as you view current prices in the app. You can also check here. A match uses a verified USD trade from the last 15 minutes.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if let list {
                    let visible = list.visible(symbol: initialSymbol, listing: initialListing)
                    if let symbol = firstSymbol, list.rules.count < StoredPriceAlerts.limit {
                        Button("Add price alert") {
                            openEditor(.init(id: UUID(), symbol: symbol, direction: .above, threshold: 0, enabled: true, listing: initialListing))
                        }.buttonStyle(SecondaryButtonStyle())
                        if sample { Button("Try a matching sample rule") { trySample(symbol) }.font(.kea(.footnote, weight: .semibold)) }
                    }
                    if visible.isEmpty {
                        Text("No price alerts yet.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                    if PriceAlertReadPlan(visible).rules.count > 1 {
                        Button(activeCheck == nil ? "Check active alerts" : "Checking active alerts…") { check(visible) }
                            .buttonStyle(PrimaryButtonStyle()).disabled(activeCheck != nil)
                            .accessibilityIdentifier("priceAlerts.checkActive")
                    }
                    let groups = Dictionary(grouping: visible, by: \.quoteKey)
                    ForEach(groups.keys.sorted(), id: \.self) { key in
                        if let rules = groups[key], let identity = rules.first {
                            Hairline()
                            ruleGroup(rules, identity: identity)
                        }
                    }
                } else { Text("Saved price alerts could not be read.").foregroundStyle(Palette.caution) }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Price alerts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(editing == nil ? .automatic : .hidden, for: .navigationBar, .tabBar)
        .keaSidePanel(isPresented: $showsEditor, onDismiss: { editing = nil }) { close in
            if let rule = editing {
                PriceRuleEditor(original: rule, directory: editableDirectory, fixedSymbol: initialSymbol != nil, close: close) { updated in
                    guard showsEditor, put(updated) else { return }
                    clearQuote(rule.quoteKey)
                    if updated.quoteKey != rule.quoteKey { clearQuote(updated.quoteKey) }
                    close()
                }
            }
        }
        .alert("Remove price alert?", isPresented: Binding(get: { confirmingRemoval != nil }, set: { if !$0 { confirmingRemoval = nil } }),
               presenting: confirmingRemoval) { rule in
            Button("Remove", role: .destructive) {
                if var updated = list {
                    updated.rules.removeAll { $0.id == rule.id }
                    if save(updated) { clearQuote(rule.quoteKey) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear(perform: stopCheck)
        .onChange(of: checkScope) { _, _ in stopCheck() }
    }

    private func openEditor(_ rule: PriceAlertRule) {
        editing = rule
        showsEditor = true
    }

    @ViewBuilder private func ruleRow(_ rule: PriceAlertRule) -> some View {
        let key = rule.quoteKey
        HStack {
            Text("\(rule.direction.label) \(rule.threshold.formatted(.currency(code: "USD").precision(.fractionLength(2...6))))")
                .font(.kea(.subheadline)).monospacedDigit()
            Spacer()
            Menu {
                Button("Edit rule") { openEditor(rule) }
                Button(rule.enabled ? "Pause" : "Resume") {
                    var updated = rule
                    updated.enabled.toggle()
                    if put(updated) { clearQuote(key) }
                }
                Button("Remove", role: .destructive) { confirmingRemoval = rule }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }.accessibilityLabel("Manage \(rule.symbol) price alert")
        }
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let result = checks.results(in: checkScope)[key]
            let status = rule.evaluate(result?.quote, at: sample ? SampleMarketSeries.end : clock.date, listing: rule.listing)
            VStack(alignment: .leading, spacing: 4) {
                Text(statusText(status, didCheck: result != nil)).font(.kea(.subheadline, weight: .semibold))
                    .foregroundStyle(status == .matched ? Palette.focus : Palette.ink)
                if status == .outside, let price = result?.quote?.price?.value {
                    Text(distanceText(rule.threshold - price)).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                }
            }
        }
    }

    private func distanceText(_ difference: Decimal) -> String {
        let style = Decimal.FormatStyle.number.precision(.fractionLength(2...6)).sign(strategy: .always(includingZero: false))
        return "USD \(difference.formatted(style)) to target"
    }

    private func ruleGroup(_ rules: [PriceAlertRule], identity: PriceAlertRule) -> some View {
        let key = identity.quoteKey
        return VStack(alignment: .leading, spacing: 8) {
            Text(identity.listing.map { "\($0.symbol) · \($0.exchange)" } ?? identity.symbol).font(.kea(.headline))
            ForEach(rules) { rule in ruleRow(rule) }
            if let enabled = rules.first(where: \.enabled) {
                if let result = checks.results(in: checkScope)[key] { checkAttribution(result, for: enabled) }
                Button(checking.contains(key) ? "Checking quote…" : "Check \(enabled.symbol) quote") { check([enabled]) }
                    .font(.kea(.footnote, weight: .semibold)).disabled(activeCheck != nil)
                    .frame(minHeight: 44, alignment: .leading)
            }
            if let route = researchRoute(identity) {
                researchLink("Open \(identity.symbol) research", route: route)
                    .font(.kea(.footnote, weight: .semibold))
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("priceAlerts.research.\(key)")
            }
        }
    }

    @ViewBuilder private func researchLink(_ title: String, route: Route) -> some View {
        if localHoldingNavigation {
            // Keep research inside Position details, which owns its own navigation stack.
            switch route {
            case .company(let symbol):
                NavigationLink(title) { CompanyView(symbol: symbol, originTab: .portfolio) }
            case .secListing(let listing):
                NavigationLink(title) { SECListingView(listing: listing, originTab: .portfolio) }
            default: EmptyView()
            }
        } else {
            NavigationLink(title, value: route)
        }
    }

    private func researchRoute(_ rule: PriceAlertRule) -> Route? {
        if let listing = rule.listing { return .secListing(listing) }
        guard directory.contains(where: { $0.symbol == rule.symbol }) else { return nil }
        return .company(rule.symbol)
    }

    private func checkAttribution(_ result: PriceAlertCheckResult, for rule: PriceAlertRule) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let quote = result.quote, let time = quote.asOf, let price = quote.price, let feed = quote.feed,
               [.matched, .outside, .oldQuote].contains(rule.evaluate(quote, at: sample ? SampleMarketSeries.end : .now, listing: rule.listing)) {
                Text("\(MarketFormat.money(price, currency: quote.currency)) · \(MarketFormat.instant(time, range: .day)) · \(feed)")
            }
            Text("\(result.origin == .appQuote ? "Quote seen" : "Checked") \(MarketFormat.instant(result.checkedAt, range: .day))")
                .accessibilityIdentifier("priceAlerts.checked.\(rule.quoteKey)")
        }
        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
    }

    private func statusText(_ outcome: PriceAlertRule.Outcome, didCheck: Bool) -> String {
        switch outcome {
        case .paused: return "Paused"
        case .awaiting: return didCheck ? "Awaiting a verified USD quote" : "Ready to check"
        case .oldQuote: return "Awaiting a newer trade"
        case .matched: return sample ? "Sample threshold met" : "Threshold met"
        case .outside: return "Threshold not reached"
        }
    }

    private func clearQuote(_ key: String) {
        checking.remove(key)
        checks.remove(key, in: checkScope)
    }

    private func stopCheck() {
        activeCheck?.cancel()
        activeCheck = nil
        runID = nil
        checking = []
    }

    @MainActor private func check(_ rules: [PriceAlertRule]) {
        let plan = PriceAlertReadPlan(rules)
        guard activeCheck == nil, !plan.rules.isEmpty else { return }
        let id = UUID(), scope = checkScope
        runID = id
        checking = Set(plan.rules.map(\.quoteKey))
        activeCheck = Task {
            let received = await readQuotes(plan, session: scope.session)
            guard !Task.isCancelled, runID == id, checkScope == scope else { return }
            let now = Date.now
            for rule in plan.rules where checking.contains(rule.quoteKey) {
                let quote = received[rule.quoteKey]
                let tested = rule.evaluate(quote, at: sample ? SampleMarketSeries.end : now, listing: rule.listing)
                checks.store(.init(checkedAt: now, quote: tested == .awaiting ? nil : quote), for: rule.quoteKey, in: scope)
            }
            stopCheck()
        }
    }

    private func readQuotes(_ plan: PriceAlertReadPlan, session: UUID) async -> [String: MarketSnapshot] {
        if sample {
            return Dictionary(uniqueKeysWithValues: plan.directorySymbols.map { ($0, SampleMarketSeries.snapshot(symbol: $0, range: .day)) })
        }
        let allowed = Set(directory.map(\.symbol))
        let symbols = plan.directorySymbols.filter(allowed.contains)
        async let directoryQuotes = readDirectoryQuotes(symbols)
        async let listingQuotes = readExactQuotes(plan, session: session)
        let (directory, listings) = await (directoryQuotes, listingQuotes)
        return directory.merging(listings) { first, _ in first }
    }

    private func readDirectoryQuotes(_ symbols: [String]) async -> [String: MarketSnapshot] {
        guard !symbols.isEmpty else { return [:] }
        var received: [String: MarketSnapshot] = [:]
        let limit = ResearchCompany.initial.count
        for offset in stride(from: 0, to: symbols.count, by: limit) {
            guard !Task.isCancelled else { return [:] }
            let batch = Array(symbols[offset..<min(offset + limit, symbols.count)])
            do {
                if let quotes = try await owner.readMarketQuotes(batch) {
                    for quote in quotes { received[quote.ticker] = quote }
                } else if let source {
                    for symbol in batch where !Task.isCancelled { received[symbol] = try? await source.load(symbol, .day) }
                }
            } catch {
                if Task.isCancelled { return [:] }
            }
        }
        return received
    }

    private func readExactQuotes(_ plan: PriceAlertReadPlan, session: UUID) async -> [String: MarketSnapshot] {
        guard owner.isConnected else { return [:] }
        var priced: [String: SECListingQuoteReceipt.Quote] = [:]
        for batch in plan.listingRequests {
            guard !Task.isCancelled else { return [:] }
            do {
                if let quotes = try await owner.readListingQuotes(batch) {
                    priced.merge(quotes) { _, latest in latest }
                } else {
                    guard owner.canReadListingMarket else { return [:] }
                    var fallback: [String: MarketSnapshot] = [:]
                    for listing in plan.exactListings where !Task.isCancelled {
                        fallback[listing.id] = try? await owner.readListingMarket(listing, range: .day, session: session)
                    }
                    return fallback
                }
            } catch {
                if Task.isCancelled { return [:] }
            }
        }
        return plan.matchingListingQuotes(priced)
    }

    @MainActor private func trySample(_ symbol: String) {
        guard sample, let value = SampleMarketSeries.snapshot(symbol: symbol, range: .day).price?.value else { return }
        var rule = list?.rules.first { $0.symbol == symbol && $0.direction == .above && $0.threshold == value }
            ?? .init(id: UUID(), symbol: symbol, direction: .above, threshold: value, enabled: true)
        rule.enabled = true
        if put(rule) { check([rule]) }
    }

    @discardableResult private func put(_ rule: PriceAlertRule) -> Bool {
        guard var updated = list, updated.put(rule) else { return false }
        return save(updated)
    }

    @discardableResult private func save(_ list: StoredPriceAlerts) -> Bool {
        guard let bytes = try? JSONEncoder().encode(list) else { return false }
        if sample { demoData = bytes } else { liveData = bytes }
        return true
    }
}

/// "Price alerts" link on a wider SEC listing page.
struct ListingPriceAlertsLink: View {
    let listing: SECListing

    var body: some View {
        NavigationLink(value: Route.listingPriceAlerts(listing)) {
            Label("Price alerts", systemImage: "bell")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("company.listing.priceAlerts")
    }
}

/// Editor for a single rule's ticker, direction, threshold and enabled state.
private struct PriceRuleEditor: View {
    let original: PriceAlertRule
    let directory: [ResearchCompany]
    let fixedSymbol: Bool
    let close: () -> Void
    let save: (PriceAlertRule) -> Void
    @Environment(\.locale) private var locale
    @FocusState private var amountFocused: Bool
    @State private var symbol = ""
    @State private var direction = PriceAlertRule.Direction.above
    @State private var amount = ""

    private var threshold: Decimal? { PriceAlertRule.parseUSD(amount, locale: locale) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                companyField
                Hairline()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Trigger").font(.kea(.subheadline, weight: .semibold))
                    TextTabs(options: PriceAlertRule.Direction.allCases.map { ($0, $0.label) }, selection: $direction)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Target price").font(.kea(.subheadline, weight: .semibold))
                    HStack {
                        Text("USD").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                        TextField("Threshold in USD", text: $amount)
                            .font(.kea(.body)).monospacedDigit()
                            .keyboardType(.decimalPad).focused($amountFocused)
                    }
                    .padding(12)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
                }
                Button("Save") {
                    guard let threshold else { return }
                    amountFocused = false
                    save(.init(id: original.id, symbol: symbol, direction: direction, threshold: threshold,
                               enabled: original.enabled, listing: original.listing))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(threshold == nil || (original.listing == nil && !directory.contains(where: { $0.symbol == symbol })))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            KeaPanelBar(title: original.threshold > 0 ? "Edit price alert" : "New price alert") {
                amountFocused = false
                close()
            }
        }
        .onAppear {
            symbol = original.symbol
            direction = original.direction
            if original.threshold > 0 {
                amount = original.threshold.formatted(.number.grouping(.never).precision(.fractionLength(0...6)).locale(locale))
            }
        }
    }

    @ViewBuilder private var companyField: some View {
        if let listing = original.listing {
            SettingsRow(title: "Company", trailing: .value("\(listing.symbol) · \(listing.exchange)"))
                .accessibilityElement(children: .combine)
        } else if fixedSymbol {
            SettingsRow(title: "Company", trailing: .value(original.symbol))
                .accessibilityElement(children: .combine)
        } else {
            Picker(selection: $symbol) {
                ForEach(directory) { Text("\($0.symbol) · \($0.displayName)").tag($0.symbol) }
            } label: {
                Text("Company").font(.kea(.body, weight: .semibold))
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
        }
    }
}
#endif

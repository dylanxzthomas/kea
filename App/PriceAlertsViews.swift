import Foundation

struct PriceAlertRule: Codable, Equatable, Identifiable {
    enum Direction: String, Codable, CaseIterable { case above, below
        var label: String { self == .above ? "At or above" : "At or below" }
    }
    let id: UUID
    var symbol: String
    var direction: Direction
    var threshold: Decimal
    var enabled: Bool

    var valid: Bool {
        symbol.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil
            && !threshold.isNaN && threshold > 0 && threshold <= 1_000_000_000
    }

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
    func evaluate(_ snapshot: MarketSnapshot?, at now: Date) -> Outcome {
        guard enabled else { return .paused }
        guard let snapshot, snapshot.ticker == symbol, snapshot.range == .day, snapshot.availability == .available,
              snapshot.currency == "USD", let price = snapshot.price?.value, price > 0, !price.isNaN,
              let time = snapshot.asOf, let feed = snapshot.feed, !feed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              time <= now else { return .awaiting }
        guard now.timeIntervalSince(time) <= Self.freshness else { return .oldQuote }
        let hit = direction == .above ? price >= threshold : price <= threshold
        return hit ? .matched : .outside
    }
}

struct StoredPriceAlerts: Codable {
    static let limit = 100
    var rules: [PriceAlertRule]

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

#if os(iOS)
import SwiftUI

struct PriceAlertsView: View {
    var initialSymbol: String? = nil
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let sample = store.mode == .demo
        PriceAlertDesk(initialSymbol: initialSymbol, sample: sample, directory: sample || !owner.isConnected ? store.companies : owner.companies)
            .id("\(sample)|\(owner.sessionID)")
    }
}

private struct PriceAlertDesk: View {
    let initialSymbol: String?
    let sample: Bool
    let directory: [ResearchCompany]
    @Environment(\.companyMarketSource) private var source
    @AppStorage("kea.price-alerts.sample.v1") private var demoData = Data()
    @AppStorage("kea.price-alerts.live.v1") private var liveData = Data()
    @State private var editing: PriceAlertRule?
    @State private var quotes: [String: MarketSnapshot] = [:]
    @State private var tasks: [String: Task<Void, Never>] = [:]
    @State private var checked: Set<String> = []
    @State private var confirmingRemoval: PriceAlertRule?

    private var list: StoredPriceAlerts? { StoredPriceAlerts.read(sample ? demoData : liveData) }
    private var firstSymbol: String? { directory.first(where: { $0.symbol == initialSymbol })?.symbol ?? directory.first?.symbol }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if sample { SampleBanner(text: "Fictional USD prices and sample rules.") }
                Text("Check a rule to compare its USD threshold with the latest trade. A live match requires a trade from the last 15 minutes.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if let list {
                    if let symbol = firstSymbol, list.rules.count < StoredPriceAlerts.limit {
                        Button("Add price alert") {
                            editing = .init(id: UUID(), symbol: symbol, direction: .above, threshold: 0, enabled: true)
                        }.buttonStyle(SecondaryButtonStyle())
                        if sample { Button("Try a matching sample rule") { trySample(symbol) }.font(.kea(.footnote, weight: .semibold)) }
                    }
                    if list.rules.isEmpty {
                        Text("No price alerts yet.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                    ForEach(list.rules) { rule in
                        Hairline()
                        ruleRow(rule)
                    }
                } else { Text("Saved price alerts could not be read.").foregroundStyle(Palette.caution) }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Price alerts")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { rule in
            PriceRuleEditor(original: rule, directory: directory) { updated in
                if put(updated) { checked.remove(updated.symbol); quotes.removeValue(forKey: updated.symbol); editing = nil }
            }
        }
        .alert("Remove price alert?", isPresented: Binding(get: { confirmingRemoval != nil }, set: { if !$0 { confirmingRemoval = nil } }),
               presenting: confirmingRemoval) { rule in
            Button("Remove", role: .destructive) {
                if var updated = list {
                    updated.rules.removeAll { $0.id == rule.id }
                    save(updated)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear {
            for task in tasks.values { task.cancel() }
            tasks.removeAll()
        }
        .onChange(of: source?.id) { _, _ in
            for task in tasks.values { task.cancel() }
            tasks.removeAll(); quotes.removeAll(); checked.removeAll()
        }
    }

    @ViewBuilder private func ruleRow(_ rule: PriceAlertRule) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(rule.symbol).font(.kea(.headline))
                Text("\(rule.direction.label) \(rule.threshold.formatted(.currency(code: "USD").precision(.fractionLength(2...6))))")
                    .font(.kea(.subheadline)).monospacedDigit()
            }
            Spacer()
            Menu {
                Button("Edit rule") { editing = rule }
                Button(rule.enabled ? "Pause" : "Resume") {
                    var updated = rule
                    updated.enabled.toggle()
                    if put(updated) { quotes.removeValue(forKey: rule.symbol); checked.remove(rule.symbol) }
                }
                Button("Remove", role: .destructive) { confirmingRemoval = rule }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }.accessibilityLabel("Manage \(rule.symbol) price alert")
        }
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let quote = quotes[rule.symbol]
            let status = rule.evaluate(quote, at: sample ? SampleMarketSeries.end : clock.date)
            VStack(alignment: .leading, spacing: 4) {
                Text(statusText(status, symbol: rule.symbol)).font(.kea(.subheadline, weight: .semibold))
                if [.matched, .outside, .oldQuote].contains(status), let quote, let time = quote.asOf, let price = quote.price, let feed = quote.feed {
                    Text("\(MarketFormat.money(price, currency: quote.currency)) · \(MarketFormat.instant(time, range: .day)) · \(feed)")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                }
            }
        }
        if rule.enabled {
            Button(tasks[rule.symbol] == nil ? "Check \(rule.symbol) quote" : "Checking quote…") { check(rule.symbol) }
                .font(.kea(.footnote, weight: .semibold)).disabled(tasks[rule.symbol] != nil)
        }
    }

    private func statusText(_ outcome: PriceAlertRule.Outcome, symbol: String) -> String {
        switch outcome {
        case .paused: return "Paused"
        case .awaiting: return checked.contains(symbol) ? "Awaiting a verified USD quote" : "Ready to check"
        case .oldQuote: return "Awaiting a newer trade"
        case .matched: return sample ? "Sample threshold met" : "Threshold met"
        case .outside: return "Threshold not reached"
        }
    }

    @MainActor private func check(_ symbol: String) {
        guard tasks[symbol] == nil else { return }
        checked.insert(symbol)
        quotes.removeValue(forKey: symbol)
        if sample {
            quotes[symbol] = SampleMarketSeries.snapshot(symbol: symbol, range: .day)
        } else if let source, directory.contains(where: { $0.symbol == symbol }) {
            tasks[symbol] = Task {
                let quote = try? await source.load(symbol, .day)
                guard !Task.isCancelled else { return }
                quotes[symbol] = quote
                tasks[symbol] = nil
            }
        }
    }

    @MainActor private func trySample(_ symbol: String) {
        guard sample, let value = SampleMarketSeries.snapshot(symbol: symbol, range: .day).price?.value else { return }
        var rule = list?.rules.first { $0.symbol == symbol && $0.direction == .above && $0.threshold == value }
            ?? .init(id: UUID(), symbol: symbol, direction: .above, threshold: value, enabled: true)
        rule.enabled = true
        if put(rule) { check(symbol) }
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

private struct PriceRuleEditor: View {
    let original: PriceAlertRule
    let directory: [ResearchCompany]
    let save: (PriceAlertRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var symbol = ""
    @State private var direction = PriceAlertRule.Direction.above
    @State private var amount = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Company", selection: $symbol) {
                    ForEach(directory) { Text("\($0.symbol) · \($0.displayName)").tag($0.symbol) }
                }
                Picker("Condition", selection: $direction) {
                    ForEach(PriceAlertRule.Direction.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                TextField("Threshold in USD", text: $amount).keyboardType(.decimalPad)
            }
            .navigationTitle(original.threshold > 0 ? "Edit price alert" : "New price alert")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let threshold = PriceAlertRule.parseUSD(amount, locale: locale) else { return }
                        save(.init(id: original.id, symbol: symbol, direction: direction, threshold: threshold, enabled: original.enabled))
                    }.disabled(PriceAlertRule.parseUSD(amount, locale: locale) == nil || !directory.contains(where: { $0.symbol == symbol }))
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
    }
}
#endif

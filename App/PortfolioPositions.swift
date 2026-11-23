import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

struct PortfolioPosition: Codable, Equatable, Identifiable {
    let symbol: String
    let shares: Decimal
    let averageCost: Decimal
    let currency: String
    var id: String { symbol }
    var cost: Decimal { shares * averageCost }

    var valid: Bool {
        !symbol.isEmpty && symbol.count <= 15 && symbol == symbol.uppercased()
            && shares > 0 && shares <= 1_000_000_000 && averageCost >= 0 && averageCost <= 1_000_000_000
            && Self.currencies.contains(currency)
    }

    static let currencies = ["USD", "CAD", "EUR", "GBP", "JPY", "TWD", "CHF", "AUD", "HKD", "MXN"]
    static let samples: [Self] = [
        .init(symbol: "NVDA", shares: 4, averageCost: 100, currency: "USD"),
        .init(symbol: "AAPL", shares: 2.5, averageCost: 120, currency: "USD")
    ]

    func valuation(price: Decimal, currency quoteCurrency: String) -> (market: Decimal, change: Decimal)? {
        guard quoteCurrency == currency, price > 0 else { return nil }
        let value = shares * price
        guard !value.isNaN else { return nil }
        return (value, value - cost)
    }

    static func costs(_ positions: [Self]) -> [String: Decimal] {
        positions.reduce(into: [:]) { totals, position in totals[position.currency, default: 0] += position.cost }
    }

    /// A strict, locale-aware decimal entry. Grouping and scientific notation are ambiguous in a position form.
    static func input(_ text: String, locale: Locale) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let normalized = trimmed.replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: #"^[0-9]{1,10}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil,
              separator == "." || !trimmed.contains(".") else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Separate device-local positions from followed symbols and saved reading. A failed write never mutates the book.
struct PositionBook {
    private let files: ResearchFileStore
    private(set) var positions: [PortfolioPosition] = []
    private(set) var loadError = false
    init(files: ResearchFileStore = .standard) {
        self.files = files
        switch files.load([PortfolioPosition].self, from: "portfolio-positions.json") {
        case .missing: break
        case .loaded(let rows):
            guard rows.allSatisfy(\.valid), Set(rows.map(\.symbol)).count == rows.count else { loadError = true; return }
            positions = rows
        case .unreadable: loadError = true
        }
    }

    mutating func replace(with rows: [PortfolioPosition]) throws {
        guard !loadError, rows.allSatisfy(\.valid), Set(rows.map(\.symbol)).count == rows.count else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let saved = files.url("portfolio-positions.json")
        if FileManager.default.fileExists(atPath: saved.path) {
            let current = try ResearchFileStore.decoder.decode([PortfolioPosition].self, from: Data(contentsOf: saved))
            guard current == positions else { throw CocoaError(.fileWriteFileExists) }
        } else if !positions.isEmpty {
            throw CocoaError(.fileNoSuchFile)
        }
        let ordered = rows.sorted { $0.symbol < $1.symbol }
        try files.save(ordered, to: "portfolio-positions.json")
        positions = ordered
    }
}

#if os(iOS)
struct PortfolioPositionsView: View {
    var openCompany: ((String) -> Void)? = nil
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.companyMarketSource) private var market
    @Environment(\.dismiss) private var dismiss
    @State private var book = PositionBook()
    @State private var isSample = false
    @State private var samplePositions = PortfolioPosition.samples
    @State private var editor: Editor?
    @State private var error: String?
    @State private var deleting: PortfolioPosition?
    @State private var quotes: [String: MarketSnapshot] = [:]
    @State private var quotedSession: String?
    @State private var refresh = 0
    private struct Editor: Identifiable { let id = UUID(); let existing: PortfolioPosition? }
    private var positions: [PortfolioPosition] { isSample ? samplePositions : book.positions }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Portfolio", selection: $isSample) {
                        Text("My positions").tag(false)
                        Text("Sample").tag(true)
                    }.pickerStyle(.segmented)
                    if isSample { SampleBanner(text: "Fictional holdings and prices. Changes here last until you close Portfolio.") }
                    if book.loadError && !isSample {
                        Text("Kea couldn’t read the saved positions on this device. Reopen Portfolio to try again.")
                    } else {
                        if !positions.isEmpty {
                            totals
                            ForEach(positions) { position in
                                positionRow(position)
                                Hairline()
                            }
                        } else {
                            Text("Track the shares you own").font(.title2.bold())
                            Text("Enter a stock, share count and average cost. Your positions are stored on this device.")
                                .foregroundStyle(Palette.muted)
                        }
                        if !availableCompanies.isEmpty {
                            Button("Add position") { editor = Editor(existing: nil) }.buttonStyle(PrimaryButtonStyle())
                                .accessibilityIdentifier("portfolio.add")
                        }
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(Palette.muted) }
                }.padding(20).readableWidth()
            }.canvasBackground()
            .navigationTitle("Portfolio").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editor) { form in
                PositionEditor(existing: form.existing, choices: availableCompanies) { updated in
                    let rows = positions.filter { $0.symbol != updated.symbol } + [updated]
                    if save(rows) { editor = nil }
                    else { throw CocoaError(.fileWriteUnknown) }
                }
            }
            .confirmationDialog("Remove \(deleting?.symbol ?? "") from this portfolio?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                if let deleting {
                    Button("Remove position", role: .destructive) { _ = save(positions.filter { $0.symbol != deleting.symbol }) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .task(id: QuoteRequest(sample: isSample, session: market?.id, symbols: positions.map(\.symbol).sorted(), refresh: refresh)) { await fetchQuotes() }
            .refreshable { refresh += 1 }
        }
    }

    private var availableCompanies: [ResearchCompany] {
        store.companies.filter { company in !positions.contains { $0.symbol == company.symbol } }
    }

    private func save(_ rows: [PortfolioPosition]) -> Bool {
        if isSample { samplePositions = rows.sorted { $0.symbol < $1.symbol }; return true }
        do { try book.replace(with: rows); error = nil; return true }
        catch { self.error = "Couldn’t save this change. Reopen Portfolio to reload the saved positions."; return false }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Total cost basis").font(.subheadline).foregroundStyle(Palette.muted)
            let sums = PortfolioPosition.costs(positions)
            ForEach(sums.keys.sorted(), id: \.self) { currency in
                Text(money(sums[currency] ?? 0, currency)).font(.title2.bold()).monospacedDigit()
            }
        }
    }

    private func money(_ value: Decimal, _ currency: String) -> String {
        "\(currency) \(value.formatted(.number.precision(.fractionLength(2...4))))"
    }

    private func quote(_ position: PortfolioPosition) -> (price: Decimal, currency: String, attribution: String)? {
        let expected = isSample ? "sample" : market?.id
        guard let expected, quotedSession == expected, let snapshot = quotes[position.symbol],
              let price = snapshot.price?.value, let feed = snapshot.feed, let date = snapshot.asOf else { return nil }
        return (price, snapshot.currency, "\(feed) · \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    private func positionRow(_ position: PortfolioPosition) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let openCompany, store.company(position.symbol) != nil {
                    Button { openCompany(position.symbol) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(position.symbol).font(.headline)
                            Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("Open \(position.symbol) research")
                } else {
                    Text(position.symbol).font(.headline)
                }
                Spacer()
                Menu("Manage") {
                    Button("Edit position") { editor = Editor(existing: position) }
                    Button("Remove position", role: .destructive) { deleting = position }
                }.accessibilityLabel("Manage \(position.symbol)")
            }
            Text("\(position.shares.formatted()) shares · average cost \(money(position.averageCost, position.currency))")
                .font(.subheadline)
            Text("Cost basis  \(money(position.cost, position.currency))").font(.subheadline)
            if let quote = quote(position), let value = position.valuation(price: quote.price, currency: quote.currency) {
                Text("Market value  \(money(value.market, position.currency))").font(.subheadline.weight(.semibold))
                Text("Unrealized gain/loss  \(money(value.change, position.currency))").font(.subheadline)
                Text("\(money(quote.price, quote.currency)) per share · \(quote.attribution)").font(.caption).foregroundStyle(Palette.muted)
            } else {
                Text("Awaiting a \(position.currency) quote").font(.caption).foregroundStyle(Palette.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct QuoteRequest: Hashable { let sample: Bool; let session: String?; let symbols: [String]; let refresh: Int }

    @MainActor private func fetchQuotes() async {
        quotes = [:]
        if isSample {
            quotedSession = "sample"
            quotes = Dictionary(uniqueKeysWithValues: positions.map {
                ($0.symbol, SampleMarketSeries.snapshot(symbol: $0.symbol, range: .day))
            })
            return
        }
        quotedSession = market?.id
        guard let market else { return }
        for position in positions {
            let snapshot = try? await market.load(position.symbol, .day)
            guard !Task.isCancelled, quotedSession == market.id else { return }
            if let snapshot, snapshot.ticker == position.symbol, snapshot.availability == .available {
                quotes[position.symbol] = snapshot
            }
        }
    }
}

private struct PositionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let existing: PortfolioPosition?
    let choices: [ResearchCompany]
    let commit: (PortfolioPosition) throws -> Void
    @State private var ticker = ""
    @State private var shares = ""
    @State private var price = ""
    @State private var currency = "USD"
    @State private var error: String?

    private var result: PortfolioPosition? {
        guard let units = PortfolioPosition.input(shares, locale: locale),
              let cost = PortfolioPosition.input(price, locale: locale) else { return nil }
        let position = PortfolioPosition(symbol: ticker, shares: units, averageCost: cost, currency: currency)
        return position.valid ? position : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let existing { LabeledContent("Stock", value: existing.symbol) }
                else {
                    Picker("Stock", selection: $ticker) {
                        ForEach(choices) { company in Text("\(company.symbol) · \(company.displayName)").tag(company.symbol) }
                    }
                }
                TextField("Number of shares", text: $shares).keyboardType(.decimalPad)
                TextField("Average cost per share", text: $price).keyboardType(.decimalPad)
                Picker("Cost currency", selection: $currency) {
                    ForEach(PortfolioPosition.currencies, id: \.self) { Text($0).tag($0) }
                }
                if let result { LabeledContent("Cost basis", value: "\(result.currency) \(result.cost.formatted())") }
                if let error { Text(error) }
            }.navigationTitle(existing == nil ? "Add position" : "Edit position").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let result else { return }
                        do { try commit(result) } catch { self.error = "Couldn’t save this position. Try again." }
                    }.disabled(result == nil)
                }
            }
            .onAppear {
                ticker = existing?.symbol ?? choices.first?.symbol ?? ""
                if let existing {
                    let format = Decimal.FormatStyle.number.grouping(.never).precision(.fractionLength(0...8)).locale(locale)
                    shares = existing.shares.formatted(format)
                    price = existing.averageCost.formatted(format)
                    currency = existing.currency
                }
            }
        }
    }
}
#endif

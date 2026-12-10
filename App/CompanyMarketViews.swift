//
//  CompanyMarketViews.swift
//  Kea
//
//  Company price views: `CompanyMarketSection` (price, change, range chart with scrub, filing
//  markers, benchmark comparison), the range picker and a Debug gallery of synthetic states.
//  Reads through a `CompanyMarketSource` injected in the environment per server session.
//  Refreshes every 15 seconds while visible; the benchmark every 25 s (1D) or 120 s.
//  Design: docs/ui/company.md
//  Design: docs/design/company-research.md
//

import Charts
import SwiftUI

// Company price presentation: price first, a range chart with scrub, and the feed and time
// that make the number readable. Shows only what a connected feed returned and validated
// (CompanyMarket.swift). Without a feed it says so in one compact block; nothing is estimated,
// carried over or drawn as a placeholder chart. No trading or brokerage controls.

typealias CompanyMarketLoader = @Sendable (_ symbol: String, _ range: MarketRange) async throws -> MarketSnapshot

/// One market read path for one private session. `id` changes with the session, so a reply
/// from an earlier session is never drawn and nothing priced outlives it on screen.
struct CompanyMarketSource {
    let id: String
    var benchmark: (@Sendable (MarketRange, MarketBenchmark.Fund) async throws -> MarketSnapshot?)? = nil
    let load: CompanyMarketLoader
}

private struct CompanyMarketSourceKey: EnvironmentKey { static let defaultValue: CompanyMarketSource? = nil }

extension EnvironmentValues {
    /// Nil while the private desk is not connected: the compact "No market price" state.
    var companyMarketSource: CompanyMarketSource? {
        get { self[CompanyMarketSourceKey.self] }
        set { self[CompanyMarketSourceKey.self] = newValue }
    }
}

/// Hands every company screen the connected private session's market read, through the same
/// client, bearer session and origin policy as Financials. Nothing is read until a screen asks.
private struct OwnerMarketSourceModifier: ViewModifier {
    @EnvironmentObject private var owner: OwnerResearchStore

    func body(content: Content) -> some View {
        content.environment(\.companyMarketSource, source)
    }

    private var source: CompanyMarketSource? {
        guard owner.isConnected, owner.canReadMarket else { return nil }
        let session = owner.sessionID
        var source = CompanyMarketSource(id: session.uuidString) { [weak owner] symbol, range in
            guard let owner else { throw CancellationError() }
            return try await owner.readMarket(symbol: symbol, range: range, session: session)
        }
        if owner.canReadMarketBenchmark {
            source.benchmark = { [weak owner] range, fund in
                guard let owner else { throw CancellationError() }
                return try await owner.readMarketBenchmark(range: range, fund: fund, session: session)
            }
        }
        return source
    }
}

extension View {
    /// Apply once at the app root, inside the owner store's environment.
    func ownerMarketSource() -> some View { modifier(OwnerMarketSourceModifier()) }
}

/// Iced ultramarine identifies the selected range.
enum MarketTint {
    static let line = Color(light: 0x1D45D8, dark: 0x6FC6FF)
}

/// The research step offered directly beneath a compact no-price state.
struct MarketNextAction {
    let title: String
    let symbol: String
    let action: () -> Void
}

/// The price block on a company page.
struct CompanyMarketSection: View {
    /// The ticker this section prices: a directory company's symbol, or a wider listing's exact SEC ticker.
    private let symbol: String
    private let isSample: Bool
    private let nextAction: MarketNextAction?
    private let route: PriceRoute
    private let filingCompany: ResearchCompany?

    /// Where prices come from. A wider listing never uses the directory's ticker route.
    private enum PriceRoute {
        case directory
        case listing(CompanyMarketSource?)
    }

    /// Told whether a price chart is showing, so the page can let the price lead or step aside.
    private var onPriced: ((Bool) -> Void)?

    init(company: ResearchCompany, isSample: Bool = false, nextAction: MarketNextAction? = nil,
         onPriced: ((Bool) -> Void)? = nil) {
        symbol = company.symbol
        self.isSample = isSample
        self.nextAction = nextAction
        route = .directory
        filingCompany = company
        self.onPriced = onPriced
    }

    /// A wider SEC listing, priced only through its own exact-identity source for the current session.
    init(listing: SECListing, source: CompanyMarketSource?) {
        symbol = listing.symbol
        isSample = false
        nextAction = nil
        route = .listing(source)
        filingCompany = nil
    }

    @Environment(\.companyMarketSource) private var directorySource
    private var source: CompanyMarketSource? {
        switch route {
        case .directory: directorySource
        case .listing(let source): source
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var owner: OwnerResearchStore
    /// Kept across companies, so switching compares like with like.
    @AppStorage("company.market.range") private var rangeRaw = MarketRange.month.rawValue
    /// Set when the server prices from daily closes (no intraday), so 1D is not offered.
    @AppStorage("company.market.dailyOnly") private var dailyOnly = false
    @State private var result: (key: String, phase: Phase)?
    @State private var attempt = 0
    @State private var selectedBenchmark: MarketBenchmark.Fund?
    @State private var benchmarkResult: (key: String, snapshot: MarketSnapshot?)?
    @State private var filings: (session: UUID, items: [OwnerFilingWatch.Item])?

    private enum Phase {
        case loaded(MarketSnapshot, retention: RetainedPrice? = nil)
        case notConfigured
        /// The desk has no price route for this listing; as compact as no feed.
        case noPath
        case unavailable(MarketSnapshot)
        case failed(String)
    }

    private enum RetainedPrice {
        case chart, prices

        var message: String {
            switch self {
            case .chart: "Couldn’t refresh the chart. The last verified chart is shown."
            case .prices: "Couldn’t refresh prices. The last verified prices are shown."
            }
        }
    }

    private var range: MarketRange {
        let chosen = MarketRange(rawValue: rangeRaw) ?? .month
        return dailyOnly && chosen == .day ? .month : chosen
    }
    private var key: String { "\(isSample ? "sample" : source?.id ?? "none")|\(symbol)|\(range.rawValue)" }
    private var refreshID: String { key + "|\(attempt)" }
    private var phase: Phase? {
        guard let result, result.key == key else { return nil }
        return result.phase
    }
    private var verified: MarketSnapshot? {
        guard case .loaded(let snapshot, _) = phase else { return nil }
        return snapshot
    }

    private var benchmarkKey: String? {
        guard let selectedBenchmark, availableBenchmarks.contains(selectedBenchmark),
              let verified, verified.points.count >= 2 else { return nil }
        return key + "|" + selectedBenchmark.rawValue
    }

    private var availableBenchmarks: [MarketBenchmark.Fund] {
        guard isSample || directorySource?.benchmark != nil else { return [] }
        return MarketBenchmark.Fund.allCases.filter { $0.rawValue != symbol }
    }

    private var filingSession: UUID? {
        guard !isSample, let filingCompany, owner.isConnected,
              owner.companies.contains(where: { $0.symbol == filingCompany.symbol && $0.cik == filingCompany.cik }),
              let verified, verified.points.count >= 2 else { return nil }
        return owner.sessionID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isSample {
                Text("Sample chart · fictional USD prices").font(.kea(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                if let snapshot = verified {
                    priceChart(snapshot).id(key)
                    Text("Through \(MarketFormat.instant(SampleMarketSeries.end, range: .day))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            } else if source == nil {
                noFeed
            } else {
                switch phase {
                case nil:
                    // Compact on purpose: most answers today are "not configured", and a
                    // chart-sized placeholder would collapse when that arrives.
                    ProgressView("Checking for a price").tint(Palette.accent).foregroundStyle(Palette.muted).font(.kea(.footnote))
                        .frame(minHeight: 44, alignment: .leading)
                case .notConfigured?:
                    noFeed
                case .noPath?:
                    compact(title: "Market data unavailable", message: "This private desk has no price for \(symbol).")
                case .loaded(let snapshot, let retention)?:
                    if let retention {
                        Text(retention.message).font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.caution)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("company.market.retained")
                    }
                    priceChart(snapshot).id(key)
                    MarketSourceLine(snapshot: snapshot)
                    if retention != nil {
                        Button("Refresh prices") { attempt += 1 }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("company.market.refresh")
                    }
                case .unavailable(let snapshot)?:
                    compact(title: "No \(range.spoken) price for \(symbol)", message: unavailableMessage(snapshot))
                    rangePicker
                case .failed(let message)?:
                    compact(title: "Price couldn't load", message: message, retry: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: scenePhase == .active ? refreshID : nil) {
            guard scenePhase == .active else { return }
            if isSample {
                result = (key, .loaded(SampleMarketSeries.snapshot(symbol: symbol, range: range)))
            } else if source != nil {
                await refreshWhileVisible()
            }
        }
        .task(id: scenePhase == .active ? benchmarkKey : nil) {
            guard scenePhase == .active, let requested = benchmarkKey, let selectedBenchmark else { return }
            await loadBenchmark(key: requested, range: range, fund: selectedBenchmark)
        }
        .task(id: scenePhase == .active ? filingSession : nil) {
            guard scenePhase == .active, let session = filingSession, filings?.session != session,
                  let receipt = try? await owner.readFilingWatch(), !Task.isCancelled,
                  owner.isConnected, session == owner.sessionID else { return }
            filings = (session, receipt.items)
        }
        // A new or ended session drops whatever was shown for the previous one.
        .onChange(of: source?.id) { _, _ in if !isSample { result = nil } }
        .onChange(of: priced, initial: true) { _, value in if let value { onPriced?(value) } }
    }

    /// Whether a genuine price is showing; nil while the answer isn't known yet, so loading never
    /// moves the page. Without a feed the answer is a definite no.
    private var priced: Bool? {
        if isSample { return phase.map { if case .loaded = $0 { true } else { false } } }
        guard source != nil else { return false }
        switch phase {
        case nil: return nil
        case .loaded(let snapshot, _)?: return snapshot.points.count >= 2 || snapshot.price != nil
        default: return false
        }
    }

    private func priceChart(_ snapshot: MarketSnapshot) -> some View {
        let receipt = benchmarkResult.flatMap { $0.key == benchmarkKey ? $0 : nil }
        let comparison = selectedBenchmark.flatMap { benchmark in
            receipt?.snapshot.flatMap { MarketBenchmark(stock: snapshot, fund: $0, benchmark: benchmark) }
        }
        let markers: [MarketFilingMarker] = if comparison == nil, let filingCompany, let filings, filings.session == filingSession {
            MarketFilingMarker.visible(in: snapshot, company: filingCompany, items: filings.items)
        } else { [] }
        return VStack(alignment: .leading, spacing: 12) {
            // The range sits directly under the line it changes.
            MarketPriceChart(snapshot: snapshot, comparison: comparison, filingMarkers: markers, ranges: AnyView(rangePicker),
                             benchmarkFunds: availableBenchmarks, selectedBenchmark: $selectedBenchmark)
            if !markers.isEmpty { filingLinks(markers) }
            if let fund = selectedBenchmark, comparison == nil, benchmarkKey != nil {
                if receipt == nil {
                    ProgressView("Loading \(fund.rawValue) prices").font(.kea(.footnote))
                } else {
                    Text("No matching \(fund.rawValue) prices for this range.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func filingLinks(_ markers: [MarketFilingMarker]) -> some View {
        DisclosureGroup("Filings on this chart") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(markers) { marker in
                    CompactSECFilingLink(title: "\(marker.label) · \(ResearchDate.display(String(marker.publishedAt.prefix(10))))",
                                         url: marker.source)
                        .accessibilityIdentifier("company.market.filing.\(marker.id)")
                }
            }
        }
        .font(.kea(.footnote, weight: .semibold))
        .tint(Palette.focus)
        .accessibilityIdentifier("company.market.filings")
    }

    /// Loads the benchmark fund's series and re-reads it every 25 seconds (1D) or 120 seconds while
    /// the key is unchanged and the feed has data.
    private func loadBenchmark(key: String, range: MarketRange, fund: MarketBenchmark.Fund) async {
        if isSample {
            benchmarkResult = (key, SampleMarketSeries.snapshot(symbol: fund.rawValue, range: range))
            return
        }
        guard let load = directorySource?.benchmark else { return }
        while !Task.isCancelled && benchmarkKey == key {
            do {
                let snapshot = try await load(range, fund)
                try Task.checkCancellation()
                guard benchmarkKey == key else { return }
                benchmarkResult = (key, snapshot)
                guard snapshot?.availability == .available else { return }
                try await Task.sleep(for: .seconds(range == .day ? 25 : 120))
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, benchmarkKey == key { benchmarkResult = (key, nil) }
                return
            }
        }
    }

    /// The same compact state whether the app has no market path or the service has no feed set up.
    private var noFeed: some View {
        compact(title: "Market data unavailable", message: "No quote feed is connected.")
    }

    @ViewBuilder
    private func compact(title: String, message: String, retry: Bool = false) -> some View {
        SectionStatusView(status: .unavailable, title: title, message: message)
        // The next research step sits directly under the state, so a missing price is never a dead end.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { compactActions(retry: retry) }
            VStack(alignment: .leading, spacing: 10) { compactActions(retry: retry) }
        }
    }

    @ViewBuilder
    private func compactActions(retry: Bool) -> some View {
        if let nextAction {
            // A compact link, so the unavailable state never pushes the first real fact down.
            Button(action: nextAction.action) {
                Label(nextAction.title, systemImage: nextAction.symbol)
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if retry {
            Button("Try again") {
                result = nil
                attempt += 1
            }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private var rangePicker: some View {
        MarketRangePicker(selection: Binding(
            get: { range },
            set: { new in withMotion(reduceMotion: reduceMotion) { rangeRaw = new.rawValue } }),
                          ranges: dailyOnly ? MarketRange.allCases.filter { $0 != .day } : MarketRange.allCases)
    }

    private func unavailableMessage(_ snapshot: MarketSnapshot) -> String {
        if case .unavailable(let reason?) = snapshot.availability { return "The service says: \(reason)" }
        return "The feed returned no price for this range."
    }

    /// Reloads the price every 15 seconds while the section is visible and the last read succeeded.
    private func refreshWhileVisible() async {
        while !Task.isCancelled {
            await load()
            guard case .loaded = phase else { return }
            do { try await Task.sleep(for: .seconds(15)) }
            catch { return }
        }
    }

    private func load() async {
        guard let loader = source?.load, !isSample else { return }
        let requested = key
        let refresh = refreshID
        let symbol = symbol
        let range = range
        do {
            let snapshot = try await loader(symbol, range)
            guard !Task.isCancelled, refresh == refreshID else { return }
            // A response for another company or range is never drawn under this one.
            guard snapshot.ticker.uppercased() == symbol.uppercased(), snapshot.range == range else {
                result = (requested, .failed(MarketDataError.mismatchedTicker.errorDescription ?? ""))
                return
            }
            // A daily-close source (feed names a "close") can't draw intraday; drop 1D from the picker.
            if let feed = snapshot.feed { dailyOnly = feed.localizedCaseInsensitiveContains("close") }
            switch snapshot.availability {
            case .notConfigured:
                result = (requested, .notConfigured)
            case .available where snapshot.hasDisplayablePrice:
                if let prior = verified, let combined = snapshot.retainingChart(from: prior) {
                    result = (requested, .loaded(combined, retention: .chart))
                } else {
                    result = (requested, .loaded(snapshot))
                }
            default:
                if let prior = verified, snapshot.sharesSeries(with: prior) {
                    result = (requested, .loaded(prior, retention: .prices))
                } else {
                    result = (requested, .unavailable(snapshot))
                }
            }
        } catch is CancellationError {
            return
        } catch is MarketPathUnavailable {
            guard !Task.isCancelled, refresh == refreshID else { return }
            result = (requested, .noPath)
        } catch {
            guard !Task.isCancelled, refresh == refreshID else { return }
            if let prior = verified, Self.canRetainPrices(after: error) {
                result = (requested, .loaded(prior, retention: .prices))
            } else {
                let message = (error as? MarketDataError)?.errorDescription
                    ?? ((error as? OwnerResearchError) == .authenticationRequired
                        ? "Reconnect Kea’s research service to see prices." : "Couldn’t read a price from the quote feed.")
                result = (requested, .failed(message))
            }
        }
    }

    private static func canRetainPrices(after error: Error) -> Bool {
        guard let failure = error as? OwnerResearchError else { return false }
        switch failure {
        case .offline, .timedOut: return true
        case .serverStatus(let status): return status == 429 || (500...599).contains(status)
        default: return false
        }
    }
}

// MARK: - Price, change and chart

/// The price line with touch scrubbing, the selected point's readout and filing markers.
private struct MarketPriceChart: View {
    static let chartHeight: CGFloat = 190

    let snapshot: MarketSnapshot
    let comparison: MarketBenchmark?
    let filingMarkers: [MarketFilingMarker]
    var ranges: AnyView? = nil
    let benchmarkFunds: [MarketBenchmark.Fund]
    @Binding var selectedBenchmark: MarketBenchmark.Fund?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize: CGFloat = 46
    @State private var scrubDate: Date?
    @State private var voiceIndex: Int?

    private var points: [MarketSnapshot.Point] { snapshot.points }
    private var scrubIndex: Int? { scrubDate.flatMap { MarketScrub.nearestIndex(to: $0, in: points) } }
    private var spokenIndex: Int? { voiceIndex.flatMap { points.indices.contains($0) ? $0 : nil } }
    private var selectedIndex: Int? { scrubIndex ?? spokenIndex }
    private var selected: MarketSnapshot.Point? { selectedIndex.map { points[$0] } }
    private var scrubSelection: Binding<Date?> {
        Binding(get: { scrubDate }, set: { date in
            let next = date.flatMap { MarketScrub.nearestIndex(to: $0, in: points) }.map { points[$0].time }
            if scrubDate != next { scrubDate = next }
        })
    }

    /// The current price, or else the newest genuine chart point, labeled as such.
    private var headline: (amount: MarketDecimal, isLastPoint: Bool)? {
        if let price = snapshot.price { return (price, false) }
        return points.last.map { ($0.price, true) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if points.count >= 2, !benchmarkFunds.isEmpty { benchmarkPicker }
            if let comparison {
                MarketBenchmarkChart(comparison: comparison, ticker: snapshot.ticker, range: snapshot.range)
                    .id(snapshot.ticker + snapshot.range.rawValue + comparison.benchmark.rawValue)
                ranges
            } else if points.count >= 2 {
                chart
                ranges
                if let change = snapshot.chartMove(through: points.count - 1), let first = points.first, let last = points.last {
                    chartChange(change, from: first.time, through: last.time)
                }
            } else {
                Text("No \(snapshot.range.spoken) chart from this feed.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                ranges
            }
        }
        .onChange(of: comparison != nil) { _, _ in
            scrubDate = nil
            voiceIndex = nil
        }
    }

    private var benchmarkPicker: some View {
        Menu {
            ForEach(benchmarkFunds) { fund in
                Button {
                    selectedBenchmark = fund
                } label: {
                    if selectedBenchmark == fund { Label(fund.label, systemImage: "checkmark") }
                    else { Text(fund.label) }
                }
            }
            if selectedBenchmark != nil {
                Button("Price only") { selectedBenchmark = nil }
            }
        } label: {
            Label(selectedBenchmark.map { "Compare with \($0.rawValue)" } ?? "Compare performance",
                  systemImage: "chart.line.uptrend.xyaxis")
                .font(.kea(.footnote, weight: .semibold))
                .foregroundStyle(Palette.focus)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("company.market.benchmark")
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let selected, let index = selectedIndex {
                priceAndMovement(selected.price, context: "scrub-\(index)") {
                    if let move = snapshot.chartMove(through: index) {
                        chartMovementText(move)
                            .font(.mono(.subheadline, weight: .semibold))
                            .accessibilityLabel("Change from first chart point, \(chartAmount(move)), \(MarketFormat.percent(move.percent))")
                            .accessibilityIdentifier("company.market.selectedMove")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(MarketFormat.point(selected.time, range: snapshot.range))
                            .font(.kea(.subheadline))
                        if let first = points.first {
                            Text(index == 0 ? "Start of chart" : "Compared with \(MarketFormat.point(first.time, range: snapshot.range))")
                                .font(.kea(.caption))
                        }
                    }
                    .foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Latest") { scrubDate = nil; voiceIndex = nil }
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityLabel("Return to latest price")
                }
            } else if let headline {
                if !headline.isLastPoint, let change = snapshot.change ?? snapshot.changePercent {
                    priceAndMovement(headline.amount, context: "current") { changeText(change) }
                    Text("vs. previous close").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .frame(minHeight: 44, alignment: .leading)
                } else {
                    priceText(headline.amount, context: "current")
                    Text(headline.isLastPoint ? "Last chart point · no latest trade from this feed" : "Previous close comparison unavailable")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func priceAndMovement<Movement: View>(_ amount: MarketDecimal, context: String,
                                                  @ViewBuilder movement: () -> Movement) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                priceText(amount, context: context).fixedSize(horizontal: true, vertical: false)
                movement().fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                priceText(amount, context: context)
                movement().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func priceText(_ amount: MarketDecimal, context: String) -> some View {
        // Final exact string only: no count-up. The fraction is set lighter so the whole units
        // read first; VoiceOver hears the single exact amount.
        let text = MarketFormat.money(amount, currency: snapshot.currency)
        let parts = MarketFormat.splitFraction(text)
        return (Text(parts.whole).foregroundStyle(Palette.ink) + Text(parts.fraction).foregroundStyle(Palette.muted))
            .font(.display(size: priceSize, weight: .light))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .id("market|\(snapshot.ticker)|\(snapshot.currency)|\(snapshot.range.rawValue)|\(context)")
            .transition(.identity)
            .accessibilityLabel(text)
            .accessibilityIdentifier("company.market.headlinePrice")
    }

    @ViewBuilder private func changeText(_ change: MarketDecimal) -> some View {
        if change.value == 0 {
            Text("Unchanged").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("company.market.dailyMove")
        } else {
            let amount = snapshot.change.map { MarketFormat.money($0, currency: snapshot.currency, signed: true) }
            let percent = snapshot.changePercent.map { MarketFormat.percent($0) }
            let spoken = [amount, percent].compactMap { $0 }.joined(separator: ", ")
            let down = change.value.sign == .minus
            let percentValue = snapshot.changePercent?.value
            let arrowTint = snapshot.change.map { ChangeTint.forAmount($0.value, relativePercent: percentValue) }
                ?? ChangeTint.forPercent(change.value)
            (Text(Image(systemName: down ? "arrow.down.right" : "arrow.up.right")).font(.kea(.caption, weight: .semibold))
                .foregroundStyle(arrowTint) + Text(" ")
             + ChangeTint.paired(amount: amount, percent: percent, amountChange: snapshot.change?.value, percentChange: percentValue))
                .font(.mono(.subheadline, weight: .semibold))
                .accessibilityLabel("\(down ? "Down" : "Up") \(spoken)")
                .accessibilityIdentifier("company.market.dailyMove")
        }
    }

    // MARK: Chart

    private func chartAmount(_ move: MarketSnapshot.ChartMove) -> String {
        MarketFormat.money(move.amount, currency: snapshot.currency, signed: move.amount.value != 0)
    }

    private func chartMovementText(_ move: MarketSnapshot.ChartMove) -> Text {
        ChangeTint.paired(amount: chartAmount(move), percent: MarketFormat.percent(move.percent),
                          amountChange: move.amount.value, percentChange: move.percent)
    }

    private func chartChange(_ change: MarketSnapshot.ChartMove, from start: Date, through end: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            (Text("Full chart ").foregroundStyle(Palette.muted) + chartMovementText(change))
                .font(.kea(.footnote, weight: .semibold)).monospacedDigit()
            Text("\(MarketFormat.point(start, range: snapshot.range)) to \(MarketFormat.point(end, range: snapshot.range))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("company.market.chartChange")
    }

    private var chart: some View {
        let extremes = MarketScrub.extremes(points)
        let low = extremes?.low.price.double ?? 0, high = extremes?.high.price.double ?? 1
        let pad = max((high - low) * 0.12, high * 0.001)
        let split = selectedIndex
        let tint = snapshot.chartMove(through: split ?? points.count - 1).map {
            ChangeTint.forAmount($0.amount.value, relativePercent: $0.percent)
        } ?? Palette.muted
        return priceChart(floor: low - pad, split: split, tint: tint)
        .chartYScale(domain: (low - pad)...(high + pad))
        // Room for the end-point glow and the bubble at either edge.
        .chartXScale(range: .plotDimension(padding: 10))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .keaChartDateSelection(scrubSelection)
        .frame(height: Self.chartHeight)
        .sensoryFeedback(.selection, trigger: selectedIndex)
        .onChange(of: scrubDate) { _, date in if date != nil { voiceIndex = nil } }
        // One adjustable element: swipe up or down to step through the genuine points.
        .accessibilityElement()
        .accessibilityLabel("\(snapshot.ticker) price chart, \(snapshot.range.spoken)")
        .accessibilityValue(spokenValue(extremes))
        .accessibilityHint("Swipe up or down to move through prices")
        .accessibilityIdentifier("company.market.pricePlot")
        .accessibilityAdjustableAction { direction in
            let last = points.count - 1
            let current = spokenIndex
            switch direction {
            case .increment: voiceIndex = min(last, current.map { $0 + 1 } ?? last)
            case .decrement: voiceIndex = max(0, current.map { $0 - 1 } ?? last)
            @unknown default: break
            }
        }
    }

    @ViewBuilder private func priceChart(floor: Double, split: Int?, tint: Color) -> some View {
        let fill = LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.04), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
        let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        let halo = StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)
        if #available(iOS 18.0, *) {
            Chart {
                AreaPlot(points, x: .value("Time", \.time), yStart: .value("Floor", floor), yEnd: .value("Price", \.price.double))
                    .foregroundStyle(fill)
                filingLines
                pricePlots(through: split, tint: tint, stroke: stroke, halo: halo)
                pricePoints(floor: floor, tint: tint)
            }
        } else {
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("Time", point.time), yStart: .value("Floor", floor), yEnd: .value("Price", point.price.double))
                        .foregroundStyle(fill)
                }
                filingLines
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    if split.map({ index <= $0 }) ?? true {
                        LineMark(x: .value("Time", point.time), y: .value("Price", point.price.double), series: .value("Part", "glow"))
                            .foregroundStyle(tint.opacity(0.14)).lineStyle(halo)
                        LineMark(x: .value("Time", point.time), y: .value("Price", point.price.double), series: .value("Part", "through"))
                            .foregroundStyle(tint).lineStyle(stroke)
                    }
                    if let split, index >= split {
                        LineMark(x: .value("Time", point.time), y: .value("Price", point.price.double), series: .value("Part", "after"))
                            .foregroundStyle(tint.opacity(0.3)).lineStyle(stroke)
                    }
                }
                pricePoints(floor: floor, tint: tint)
            }
        }
    }

    @ChartContentBuilder private var filingLines: some ChartContent {
        ForEach(filingMarkers) { marker in
            RuleMark(x: .value("Filing", marker.chartTime))
                .foregroundStyle(Palette.focus.opacity(0.42))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
        }
    }

    @ChartContentBuilder private func pricePoints(floor: Double, tint: Color) -> some ChartContent {
        if let selected {
            RectangleMark(x: .value("Selected", selected.time), yStart: .value("Floor", floor),
                          yEnd: .value("Price", selected.price.double), width: 26)
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
            PointMark(x: .value("Selected", selected.time), y: .value("Price", selected.price.double))
                .foregroundStyle(tint.opacity(0.25)).symbolSize(260)
            PointMark(x: .value("Selected", selected.time), y: .value("Price", selected.price.double))
                .foregroundStyle(tint).symbolSize(60)
                .annotation(position: .top, spacing: 10, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                    Text(MarketFormat.money(selected.price, currency: snapshot.currency))
                        .font(.kea(.caption, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Palette.raised, in: Capsule())
                        .accessibilityHidden(true)
                }
        } else if let last = points.last {
            PointMark(x: .value("Time", last.time), y: .value("Price", last.price.double))
                .foregroundStyle(tint.opacity(0.25)).symbolSize(180)
            PointMark(x: .value("Time", last.time), y: .value("Price", last.price.double))
                .foregroundStyle(tint).symbolSize(36)
        }
    }

    @available(iOS 18.0, *)
    @ChartContentBuilder private func pricePlots(through split: Int?, tint: Color, stroke: StrokeStyle, halo: StrokeStyle) -> some ChartContent {
        let leading = split.map { points[...$0] } ?? points[...]
        LinePlot(leading, x: .value("Time", \.time), y: .value("Price", \.price.double), series: .value("Part", "glow"))
            .foregroundStyle(tint.opacity(0.14)).lineStyle(halo)
        LinePlot(leading, x: .value("Time", \.time), y: .value("Price", \.price.double), series: .value("Part", "through"))
            .foregroundStyle(tint).lineStyle(stroke)
        if let split, split + 1 < points.endIndex {
            LinePlot(points[split...], x: .value("Time", \.time), y: .value("Price", \.price.double), series: .value("Part", "after"))
                .foregroundStyle(tint.opacity(0.3)).lineStyle(stroke)
        }
    }

    private func spokenValue(_ extremes: (low: MarketSnapshot.Point, high: MarketSnapshot.Point)?) -> String {
        let money = { (amount: MarketDecimal) in MarketFormat.money(amount, currency: snapshot.currency) }
        if let selected, let index = selectedIndex {
            let price = "\(money(selected.price)), \(MarketFormat.point(selected.time, range: snapshot.range))"
            guard let move = snapshot.chartMove(through: index), let first = points.first else { return price }
            if index == 0 { return price + ". Start of chart." }
            return "\(price). Change \(chartAmount(move)), \(MarketFormat.percent(move.percent)) from \(MarketFormat.point(first.time, range: snapshot.range))."
        }
        guard let first = points.first, let last = points.last, let extremes else { return "" }
        return "From \(money(first.price)), \(MarketFormat.point(first.time, range: snapshot.range)), to \(money(last.price)), \(MarketFormat.point(last.time, range: snapshot.range)). Low \(money(extremes.low.price)), high \(money(extremes.high.price))."
    }
}

/// The stock's percent change against SPY or QQQ over the selected range.
private struct MarketBenchmarkChart: View {
    let comparison: MarketBenchmark
    let ticker: String
    let range: MarketRange
    @State private var scrubDate: Date?
    @State private var spokenIndex: Int?

    private var selectedIndex: Int? {
        if let scrubDate {
            return MarketScrub.nearestIndex(to: scrubDate, in: comparison.points, time: \.time)
        }
        return spokenIndex.flatMap { comparison.points.indices.contains($0) ? $0 : nil }
    }

    private var scrubSelection: Binding<Date?> {
        Binding(get: { scrubDate }, set: { date in
            let next = date.flatMap { MarketScrub.nearestIndex(to: $0, in: comparison.points, time: \.time) }
                .map { comparison.points[$0].time }
            if scrubDate != next { scrubDate = next }
        })
    }

    var body: some View {
        let selected = selectedIndex.map { comparison.points[$0] }
        let point = selected ?? comparison.points[comparison.points.count - 1]
        let stockTint = ChangeTint.forPercent(point.stockChange)
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { readings(point) }
                VStack(alignment: .leading, spacing: 5) { readings(point) }
            }
            Chart {
                RuleMark(y: .value("Starting price", 0))
                    .foregroundStyle(Palette.muted.opacity(0.4))
                ForEach(comparison.points) { entry in
                    LineMark(x: .value("Time", entry.time), y: .value("Price change", decimalValue(entry.stockChange)),
                             series: .value("Series", ticker))
                        .foregroundStyle(stockTint)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    LineMark(x: .value("Time", entry.time), y: .value("Price change", decimalValue(entry.benchmarkChange)),
                             series: .value("Series", comparison.benchmark.rawValue))
                        .foregroundStyle(Palette.muted)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
                }
                if let selected {
                    RuleMark(x: .value("Selected time", selected.time))
                        .foregroundStyle(Palette.muted.opacity(0.45))
                    PointMark(x: .value("Time", selected.time), y: .value("Price change", decimalValue(selected.stockChange)))
                        .foregroundStyle(stockTint)
                    PointMark(x: .value("Time", selected.time), y: .value("Price change", decimalValue(selected.benchmarkChange)))
                        .foregroundStyle(Palette.muted)
                }
            }
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXScale(range: .plotDimension(padding: 8))
            .chartXSelection(value: scrubSelection)
            .frame(height: MarketPriceChart.chartHeight)
            .onChange(of: scrubDate) { _, date in if date != nil { spokenIndex = nil } }
            .accessibilityElement()
            .accessibilityIdentifier("company.market.benchmark.chart")
            .accessibilityLabel("\(ticker) and \(comparison.benchmark.rawValue) price changes")
            .accessibilityValue("\(ticker) \(MarketFormat.percent(point.stockChange)), \(comparison.benchmark.rawValue) \(MarketFormat.percent(point.benchmarkChange)), \(MarketFormat.point(point.time, range: range))")
            .accessibilityAdjustableAction { direction in
                let last = comparison.points.count - 1
                let current = selectedIndex ?? last
                switch direction {
                case .increment: spokenIndex = min(last, current + 1)
                case .decrement: spokenIndex = max(0, current - 1)
                @unknown default: break
                }
            }
            Text("Since \(MarketFormat.point(comparison.points[0].time, range: range)) · Through \(MarketFormat.point(point.time, range: range))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            Text("\(comparison.benchmark.rawValue) tracks the \(comparison.benchmark.index). Price changes use matching timestamps and exclude dividends.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder
    private func readings(_ point: MarketBenchmark.Point) -> some View {
        Text("\(ticker) \(MarketFormat.percent(point.stockChange))")
            .foregroundStyle(ChangeTint.forPercent(point.stockChange))
        Text("\(comparison.benchmark.rawValue) \(MarketFormat.percent(point.benchmarkChange))")
            .foregroundStyle(ChangeTint.forPercent(point.benchmarkChange))
    }

    private func decimalValue(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
}

/// "Last trade Nov 20, 3:59 PM CST · Alpaca IEX · USD". A price never appears without its trade
/// time and feed. Session shows only when the service states one; it is never inferred.
private struct MarketSourceLine: View {
    let snapshot: MarketSnapshot

    var body: some View {
        let parts = [snapshot.asOf.map { "Last trade \(MarketFormat.instant($0, range: .day))" },
                     MarketFormat.session(snapshot.session),
                     snapshot.feed,
                     snapshot.currency]
            .compactMap { $0 }
        Text(parts.joined(separator: " · "))
            .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Price source: " + parts.joined(separator: ", "))
    }
}

// MARK: - Range control

/// Segmented 1D/1W/1M/3M/1Y control.
struct MarketRangePicker: View {
    @Binding var selection: MarketRange
    /// Ranges the current price source can draw; daily-close sources have no intraday 1D.
    var ranges: [MarketRange] = MarketRange.allCases
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Wraps at accessibility sizes so every range, including the selected one, stays visible.
        FlowLayout(spacing: 4) { buttons }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chart range")
    }

    private var buttons: some View {
        ForEach(ranges) { range in
            let selected = range == selection
            Button { selection = range } label: {
                Text(range.rawValue)
                    .font(.kea(.subheadline, weight: selected ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(selected ? MarketTint.line : Palette.muted)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 52, minHeight: 34)
                    .background(selected ? MarketTint.line.opacity(0.16) : .clear, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(range.spoken)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

// MARK: - Debug synthetic states

#if DEBUG
/// Debug-only chart states driven through the real validator and section. Ticker SAMPLE,
/// currency XXX (the ISO code for "no currency") and an invented series: never a price.
enum MarketSyntheticScenario: String, CaseIterable, Identifiable {
    case available, chartOnly, snapshotOnly, notConfigured, unavailable, failure, wrongTicker, slow

    var id: String { rawValue }
    var title: String {
        switch self {
        case .available: "Latest trade, change and chart"
        case .chartOnly: "Chart only, no latest trade"
        case .snapshotOnly: "Latest trade, no chart points"
        case .notConfigured: "Service has no feed set up"
        case .unavailable: "Service answers unavailable"
        case .failure: "Request fails"
        case .wrongTicker: "Response for another ticker"
        case .slow: "Slow response"
        }
    }

    static let company = ResearchCompany(symbol: "SAMPLE", name: "Synthetic chart check", cik: "")

    var loader: CompanyMarketLoader {
        let scenario = self
        return { symbol, range in
            try await Task.sleep(for: .milliseconds(scenario == .slow ? 4_000 : 350))
            if scenario == .failure { throw URLError(.timedOut) }
            let data = Self.json(ticker: scenario == .wrongTicker ? "OTHER" : symbol, range: range, scenario: scenario)
            return try MarketSnapshotValidator.decode(data, symbol: symbol, range: range)
        }
    }

    /// Same field set and JSON-number types as the confirmed contract.
    private static func json(ticker: String, range: MarketRange, scenario: Self) -> Data {
        let base = ISO8601DateFormatter().date(from: "2026-11-20T21:00:00Z")!
        let (count, step): (Int, TimeInterval) = switch range {
        case .day: (78, 300)
        case .week: (65, 1_800)
        case .month: (22, 86_400)
        case .quarter: (63, 86_400)
        case .year: (252, 86_400)
        }
        let iso = ISO8601DateFormatter()
        let prices = (0..<count).map { index -> String in
            let x = Double(index)
            return String(format: "%.2f", 100 + 6 * sin(x / 7) + 2.5 * sin(x / 2.3) + x * 0.04)
        }
        let points = prices.enumerated().map { index, price in
            #"{"time":"\#(iso.string(from: base.addingTimeInterval(-Double(count - 1 - index) * step)))","price":\#(price)}"#
        }.joined(separator: ",")
        // A fixed invented previous close, so the change does not depend on the chart range.
        let latest = 102.41, previousClose = 101.12
        let snapshot = #""as_of":"2026-11-20T21:00:00Z","price":\#(latest),"change":\#(String(format: "%.2f", latest - previousClose)),"change_percent":\#(String(format: "%.2f", (latest - previousClose) / previousClose * 100))"#
        let empty = #""as_of":null,"price":null,"change":null,"change_percent":null"#
        let head = #""ticker":"\#(ticker)","currency":"XXX","range":"\#(range.rawValue)","session":null"#
        let body: String = switch scenario {
        case .notConfigured: #""status":"not_configured","feed":null,\#(empty),"points":[]"#
        case .unavailable: #""status":"unavailable","feed":"Synthetic fixture, not a price",\#(empty),"points":[]"#
        case .chartOnly: #""status":"available","feed":"Synthetic fixture, not a price",\#(empty),"points":[\#(points)]"#
        case .snapshotOnly: #""status":"available","feed":"Synthetic fixture, not a price",\#(snapshot),"points":[]"#
        default: #""status":"available","feed":"Synthetic fixture, not a price",\#(snapshot),"points":[\#(points)]"#
        }
        return Data("{\(head),\(body)}".utf8)
    }
}

/// Debug gallery of `MarketSyntheticScenario` states (priced, partial, unavailable, failing,
/// wrong ticker, slow).
struct MarketPreviewGallery: View {
    var body: some View {
        List {
            Section {
                Text("An invented series under the ticker SAMPLE in currency XXX, run through the real validator and price section. Never a company price.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
            ForEach(MarketSyntheticScenario.allCases) { scenario in
                NavigationLink(scenario.title) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            NoticeView(text: "SYNTHETIC FIXTURE. Invented values, not a price.", symbol: "testtube.2", tone: .sample)
                            CompanyMarketSection(company: MarketSyntheticScenario.company,
                                                 nextAction: .init(title: "Open Financials", symbol: "chart.bar.xaxis", action: {}))
                                .environment(\.companyMarketSource, .init(id: scenario.rawValue, load: scenario.loader))
                        }
                        .padding(20)
                        .readableWidth()
                    }
                    .canvasBackground()
                    .navigationTitle(scenario.title)
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .navigationTitle("Price chart states")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

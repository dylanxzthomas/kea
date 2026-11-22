import Charts
import SwiftUI

// Company price presentation: price first, a range chart with scrub, and the feed and time
// that make the number readable. Shows only what a connected feed returned and validated
// (CompanyMarket.swift). Without a feed it says so in one compact block; nothing is estimated,
// carried over or drawn as a placeholder chart. No trading or brokerage controls.

typealias CompanyMarketLoader = @Sendable (_ symbol: String, _ range: MarketRange) async throws -> MarketSnapshot

private struct CompanyMarketLoaderKey: EnvironmentKey { static let defaultValue: CompanyMarketLoader? = nil }

extension EnvironmentValues {
    /// Nil until a market read path is confirmed and connected. Nil means "no feed connected".
    var companyMarketLoader: CompanyMarketLoader? {
        get { self[CompanyMarketLoaderKey.self] }
        set { self[CompanyMarketLoaderKey.self] = newValue }
    }
}

/// Iced ultramarine for price lines and the selected range only (sky-to-ice in dark,
/// deeper ultramarine in light for contrast). Direction is never colored good or bad.
enum MarketTint {
    static let line = Color(light: 0x1D45D8, dark: 0x6FC6FF)
    static let dot = Color(light: 0x1D45D8, dark: 0xE8F6FF)
}

struct CompanyMarketSection: View {
    let company: ResearchCompany
    var isSample = false

    @Environment(\.companyMarketLoader) private var loader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept across companies, so switching compares like with like.
    @AppStorage("company.market.range") private var rangeRaw = MarketRange.month.rawValue
    @State private var result: (key: String, phase: Phase)?
    @State private var attempt = 0

    private enum Phase {
        case loaded(MarketSnapshot)
        case unavailable(MarketSnapshot)
        case failed(String)
    }

    private var range: MarketRange { MarketRange(rawValue: rangeRaw) ?? .month }
    private var key: String { "\(company.symbol)|\(range.rawValue)|\(attempt)" }
    private var phase: Phase? {
        guard let result, result.key == key else { return nil }
        return result.phase
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isSample {
                SectionStatusView(status: .unavailable, title: "Prices aren't part of the sample",
                                  message: "The fictional sample has no price or chart. Kea shows a price only from a connected feed, with its time.")
            } else if loader == nil {
                SectionStatusView(status: .unavailable, title: "No price feed connected",
                                  message: "Kea shows a price only with its feed and time, and never estimates one. Reported figures for \(company.symbol) are in Financials.")
            } else {
                switch phase {
                case nil:
                    loading
                case .loaded(let snapshot):
                    MarketPriceChart(snapshot: snapshot)
                case .unavailable(let snapshot):
                    SectionStatusView(status: .unavailable, title: "No \(range.spoken) price for \(company.symbol)",
                                      message: unavailableMessage(snapshot))
                case .failed(let message):
                    SectionStatusView(status: .unavailable, title: "Price couldn't load",
                                      message: "\(message) Nothing is shown in its place.")
                    Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                }
                MarketRangePicker(selection: Binding(
                    get: { range },
                    set: { new in withMotion(reduceMotion: reduceMotion) { rangeRaw = new.rawValue } }))
                switch phase {
                case .loaded(let snapshot)?, .unavailable(let snapshot)?:
                    MarketSourceLine(snapshot: snapshot, showsTime: true)
                default:
                    EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: loader == nil || isSample ? "none" : key) { await load() }
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView("Loading \(range.spoken) price").tint(Palette.accent).foregroundStyle(Palette.muted).font(.footnote)
            // Reserves the chart's height so the page doesn't jump when the price arrives.
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface)
                .frame(height: MarketPriceChart.chartHeight).accessibilityHidden(true)
        }
    }

    private func unavailableMessage(_ snapshot: MarketSnapshot) -> String {
        if case .unavailable(let reason?) = snapshot.availability { return "The feed says: \(reason)" }
        return "The feed returned no price for this range. Nothing is estimated in its place."
    }

    private func load() async {
        guard let loader, !isSample else { return }
        let requested = key
        let symbol = company.symbol
        let range = range
        do {
            let snapshot = try await loader(symbol, range)
            guard !Task.isCancelled else { return }
            // A response for another company or range is never drawn under this one.
            guard snapshot.ticker.uppercased() == symbol.uppercased(), snapshot.range == range else {
                result = (requested, .failed(MarketDataError.mismatchedTicker.errorDescription ?? ""))
                return
            }
            result = (requested, snapshot.hasDisplayablePrice ? .loaded(snapshot) : .unavailable(snapshot))
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            let message = (error as? LocalizedError)?.errorDescription ?? "The price service didn't answer."
            result = (requested, .failed(message))
        }
    }
}

// MARK: - Price, change and chart

private struct MarketPriceChart: View {
    static let chartHeight: CGFloat = 190

    let snapshot: MarketSnapshot
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize: CGFloat = 46
    @State private var scrubDate: Date?
    @State private var voiceIndex: Int?

    private var points: [MarketSnapshot.Point] { snapshot.points }
    private var scrubIndex: Int? { scrubDate.flatMap { MarketScrub.nearestIndex(to: $0, in: points) } }
    private var selectedIndex: Int? { scrubIndex ?? voiceIndex }
    private var selected: MarketSnapshot.Point? { selectedIndex.map { points[$0] } }

    /// The current price, or else the newest genuine chart point, labeled as such.
    private var headline: (amount: MarketDecimal, isLastPoint: Bool)? {
        if let price = snapshot.price { return (price, false) }
        return points.last.map { ($0.price, true) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if points.count >= 2 {
                chart
            } else {
                Text("No \(snapshot.range.spoken) chart from this feed.").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let selected {
                priceText(selected.price, context: "scrub-\(selectedIndex ?? -1)")
                Text(MarketFormat.instant(selected.time, range: snapshot.range))
                    .font(.subheadline).foregroundStyle(Palette.muted).monospacedDigit()
            } else if let headline {
                priceText(headline.amount, context: "current")
                changeLine(lastPoint: headline.isLastPoint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func priceText(_ amount: MarketDecimal, context: String) -> some View {
        // Final exact string only: no count-up. The fraction is set lighter so the whole units
        // read first; VoiceOver hears the single exact amount.
        let text = MarketFormat.money(amount, currency: snapshot.currency)
        let parts = MarketFormat.splitFraction(text)
        return (Text(parts.whole).foregroundStyle(Palette.ink) + Text(parts.fraction).foregroundStyle(Palette.muted))
            .font(.system(size: priceSize, weight: .light))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .id("market|\(snapshot.ticker)|\(snapshot.currency)|\(snapshot.range.rawValue)|\(context)")
            .transition(.identity)
            .accessibilityLabel(text)
    }

    @ViewBuilder private func changeLine(lastPoint: Bool) -> some View {
        if lastPoint {
            Text("Last chart point · no current price from this feed").font(.subheadline).foregroundStyle(Palette.muted)
        } else if snapshot.change != nil || snapshot.changePercent != nil {
            let parts = [snapshot.change.map { MarketFormat.money($0, currency: snapshot.currency, signed: true) },
                         snapshot.changePercent.map { "(\(MarketFormat.percent($0)))" }].compactMap { $0 }
            let direction = (snapshot.change ?? snapshot.changePercent)?.value.sign == .minus ? "arrow.down.right" : "arrow.up.right"
            // One flowing text, so it wraps as a sentence at large sizes.
            (Text(Image(systemName: direction)).font(.caption.weight(.semibold))
             + Text(" " + parts.joined(separator: " ")).monospacedDigit()
             + Text(" " + snapshot.range.rawValue).foregroundStyle(Palette.muted))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\((snapshot.change ?? snapshot.changePercent)?.value.sign == .minus ? "Down" : "Up") \(parts.joined(separator: " ")) over \(snapshot.range.spoken)")
        } else {
            Text("No change reported for \(snapshot.range.spoken)").font(.subheadline).foregroundStyle(Palette.muted)
        }
    }

    // MARK: Chart

    private var chart: some View {
        let extremes = MarketScrub.extremes(points)
        let low = extremes?.low.price.double ?? 0, high = extremes?.high.price.double ?? 1
        let pad = max((high - low) * 0.12, high * 0.001)
        let split = selectedIndex
        return Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.time), yStart: .value("Floor", low - pad), yEnd: .value("Price", point.price.double))
                    .foregroundStyle(LinearGradient(colors: [MarketTint.line.opacity(0.22), MarketTint.line.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            // While scrubbing, time after the selected moment steps back, so the line reads
            // "up to here". Two series share the selected point, so the line stays continuous.
            ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                if split.map({ index <= $0 }) ?? true {
                    LineMark(x: .value("Time", point.time), y: .value("Price", point.price.double), series: .value("Part", "through"))
                        .foregroundStyle(MarketTint.line)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let split, index >= split {
                    LineMark(x: .value("Time", point.time), y: .value("Price", point.price.double), series: .value("Part", "after"))
                        .foregroundStyle(MarketTint.line.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            if let selected {
                RectangleMark(x: .value("Selected", selected.time), yStart: .value("Floor", low - pad),
                              yEnd: .value("Price", selected.price.double), width: 26)
                    .foregroundStyle(LinearGradient(colors: [MarketTint.line.opacity(0.28), MarketTint.line.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                PointMark(x: .value("Selected", selected.time), y: .value("Price", selected.price.double))
                    .foregroundStyle(MarketTint.line.opacity(0.25))
                    .symbolSize(260)
                PointMark(x: .value("Selected", selected.time), y: .value("Price", selected.price.double))
                    .foregroundStyle(MarketTint.dot)
                    .symbolSize(60)
                    .annotation(position: .top, spacing: 10,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text(MarketFormat.money(selected.price, currency: snapshot.currency))
                            .font(.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Palette.raised, in: Capsule())
                            .accessibilityHidden(true)
                    }
            } else if let last = points.last {
                // The newest genuine point, marked so "now" is findable on the line.
                PointMark(x: .value("Time", last.time), y: .value("Price", last.price.double))
                    .foregroundStyle(MarketTint.line.opacity(0.25))
                    .symbolSize(180)
                PointMark(x: .value("Time", last.time), y: .value("Price", last.price.double))
                    .foregroundStyle(MarketTint.dot)
                    .symbolSize(36)
            }
        }
        .chartYScale(domain: (low - pad)...(high + pad))
        // Room for the end-point glow and the bubble at either edge.
        .chartXScale(range: .plotDimension(padding: 10))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXSelection(value: $scrubDate)
        .frame(height: Self.chartHeight)
        .sensoryFeedback(.selection, trigger: selectedIndex)
        .onChange(of: scrubDate) { _, date in if date != nil { voiceIndex = nil } }
        // One adjustable element: swipe up or down to step through the genuine points.
        .accessibilityElement()
        .accessibilityLabel("\(snapshot.ticker) price chart, \(snapshot.range.spoken)")
        .accessibilityValue(spokenValue(extremes))
        .accessibilityHint("Swipe up or down to move through prices")
        .accessibilityAdjustableAction { direction in
            let last = points.count - 1
            let current = voiceIndex ?? last
            switch direction {
            case .increment: voiceIndex = min(last, voiceIndex == nil ? last : current + 1)
            case .decrement: voiceIndex = max(0, voiceIndex == nil ? last : current - 1)
            @unknown default: break
            }
        }
    }

    private func spokenValue(_ extremes: (low: MarketSnapshot.Point, high: MarketSnapshot.Point)?) -> String {
        let money = { (amount: MarketDecimal) in MarketFormat.money(amount, currency: snapshot.currency) }
        if let selected {
            return "\(money(selected.price)), \(MarketFormat.instant(selected.time, range: snapshot.range))"
        }
        guard let first = points.first, let last = points.last, let extremes else { return "" }
        return "From \(money(first.price)) on \(MarketFormat.instant(first.time, range: snapshot.range)) to \(money(last.price)) on \(MarketFormat.instant(last.time, range: snapshot.range)). Low \(money(extremes.low.price)), high \(money(extremes.high.price))."
    }
}

/// "As of Nov 21, 3:59 PM CST · Regular session · Feed". Every price carries its time and source.
private struct MarketSourceLine: View {
    let snapshot: MarketSnapshot
    var showsTime: Bool

    var body: some View {
        let parts = [showsTime ? "As of \(MarketFormat.instant(snapshot.asOf, range: .day))" : nil,
                     MarketFormat.session(snapshot.session),
                     snapshot.feed,
                     snapshot.currency]
        Text(parts.compactMap { $0 }.joined(separator: " · "))
            .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Price source: " + parts.compactMap { $0 }.joined(separator: ", "))
    }
}

// MARK: - Range control

struct MarketRangePicker: View {
    @Binding var selection: MarketRange
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Wraps at accessibility sizes so every range, including the selected one, stays visible.
        FlowLayout(spacing: 4) { buttons }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chart range")
    }

    private var buttons: some View {
        ForEach(MarketRange.allCases) { range in
            let selected = range == selection
            Button { selection = range } label: {
                Text(range.rawValue)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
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
    case available, noChange, feedUnavailable, failure, wrongTicker, slow

    var id: String { rawValue }
    var title: String {
        switch self {
        case .available: "Price, change and chart"
        case .noChange: "Chart only, no current price"
        case .feedUnavailable: "Feed answers unavailable"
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
            #"{"time":"\#(iso.string(from: base.addingTimeInterval(-Double(count - 1 - index) * step)))","price":"\#(price)"}"#
        }.joined(separator: ",")
        let first = Double(prices.first!)!, last = Double(prices.last!)!
        let head = #""ticker":"\#(ticker)","currency":"XXX","range":"\#(range.rawValue)","feed":"Synthetic fixture, not a price","as_of":"2026-11-20T21:00:00Z","session":"closed""#
        let body: String = switch scenario {
        case .feedUnavailable: #""status":"unavailable","reason":"Synthetic: this feed has no history for the requested range.""#
        case .noChange: #""status":"available","points":[\#(points)]"#
        default: #""status":"available","price":"\#(prices.last!)","change":"\#(String(format: "%.2f", last - first))","change_percent":"\#(String(format: "%.2f", (last - first) / first * 100))","points":[\#(points)]"#
        }
        return Data("{\(head),\(body)}".utf8)
    }
}

struct MarketPreviewGallery: View {
    var body: some View {
        List {
            Section {
                Text("An invented series under the ticker SAMPLE in currency XXX, run through the real validator and price section. Never a company price.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(MarketSyntheticScenario.allCases) { scenario in
                NavigationLink(scenario.title) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            NoticeView(text: "SYNTHETIC FIXTURE. Invented values, not a price.", symbol: "testtube.2", tone: .sample)
                            CompanyMarketSection(company: MarketSyntheticScenario.company)
                                .environment(\.companyMarketLoader, scenario.loader)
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

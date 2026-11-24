import Foundation

/// The Today watchlist as a heatmap of the day's moves (after the reference watchlist heatmap and the Cosmos
/// board's bento tiles). Every tile is the same size: Kea has no market-cap source, so only color carries
/// the move. Only quotes from the newest Eastern market day are compared, the same rule as the ranked
/// list; anything else is named as not priced rather than shown as flat. Foundation only, for checks.
enum WatchlistHeatmap {
    enum Direction: Equatable { case up, down, flat }

    struct Tile: Equatable, Identifiable {
        let symbol: String
        let name: String
        /// Percent, as reported (2.35 means +2.35%).
        let changePercent: Decimal
        let direction: Direction
        /// 0.2...1, by the size of the move against `fullScale`.
        let intensity: Double
        var id: String { symbol }
    }

    struct Map: Equatable {
        let tiles: [Tile]
        /// Watchlist members with no price from that market day, in watchlist order.
        let unpriced: [String]
        let asOf: Date?
        let feed: String?
    }

    /// A 5% move or more takes the full color.
    static let fullScale: Decimal = 5

    static func map(quotes: [MarketSnapshot], companies: [(symbol: String, name: String)]) -> Map {
        let priced = quotes.filter { $0.availability == .available && $0.price != nil && $0.changePercent != nil && $0.asOf != nil }
        let newest = priced.compactMap(\.asOf).max()
        let day = newest.flatMap(WatchlistMarketRanking.marketDay)
        let sameDay = priced.filter { quote in quote.asOf.flatMap(WatchlistMarketRanking.marketDay) == day }
        let names = Dictionary(companies.map { ($0.symbol, $0.name) }, uniquingKeysWith: { first, _ in first })
        let tiles = sameDay.compactMap { quote -> Tile? in
            guard let name = names[quote.ticker], let change = quote.changePercent?.value else { return nil }
            return Tile(symbol: quote.ticker, name: name, changePercent: change, direction: direction(change), intensity: intensity(change))
        }
        // Largest gain first, largest loss last, so the colors run from one end of the scale to the other.
        .sorted { $0.changePercent == $1.changePercent ? $0.symbol < $1.symbol : $0.changePercent > $1.changePercent }
        let shown = Set(tiles.map(\.symbol))
        var seen = Set<String>()
        let unpriced = companies.map(\.symbol).filter { !shown.contains($0) && seen.insert($0).inserted }
        let feed = sameDay.first(where: { $0.asOf == newest })?.feed
        return Map(tiles: tiles, unpriced: unpriced, asOf: tiles.isEmpty ? nil : newest, feed: tiles.isEmpty ? nil : feed)
    }

    static func direction(_ change: Decimal) -> Direction { change > 0 ? .up : change < 0 ? .down : .flat }

    static func intensity(_ change: Decimal) -> Double {
        let ratio = NSDecimalNumber(decimal: min(abs(change), fullScale) / fullScale).doubleValue
        return 0.2 + 0.8 * ratio
    }

    static func percentText(_ change: Decimal, locale: Locale) -> String {
        (change / 100).formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)).locale(locale))
    }

    static func spoken(_ tile: Tile, locale: Locale) -> String {
        // The direction word carries the sign, so the amount is read without one.
        let amount = (abs(tile.changePercent) / 100).formatted(.percent.precision(.fractionLength(2)).locale(locale))
        let move = switch tile.direction {
        case .up: "up \(amount)"
        case .down: "down \(amount)"
        case .flat: "unchanged"
        }
        return "\(tile.name), \(tile.symbol), \(move) since previous close"
    }

    static func legend(unpriced: [String]) -> String {
        let base = "Equal tiles. Color shows each move since the previous close, full at ±5%."
        return unpriced.isEmpty ? base : base + " Not priced for this market day: \(unpriced.joined(separator: ", "))."
    }
}

#if canImport(UIKit)
import SwiftUI

/// Tiles or list, remembered for the Today market section.
enum WatchlistMarketLayout: String, CaseIterable, Identifiable {
    case tiles, list
    var id: Self { self }
    var title: String { self == .tiles ? "Tiles" : "List" }
    static let storageKey = "kea.today.marketMoves.layout"
}

struct WatchlistHeatmapGrid: View {
    let map: WatchlistHeatmap.Map
    let open: (String) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 104), spacing: 8)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(map.tiles) { tile in
                    Button { open(tile.symbol) } label: { tileView(tile) }
                        .buttonStyle(RowPressStyle())
                        .accessibilityLabel(WatchlistHeatmap.spoken(tile, locale: locale))
                        .accessibilityHint("Opens \(tile.name)")
                        .accessibilityIdentifier("today.heatmap.\(tile.symbol)")
                }
            }
            Text(WatchlistHeatmap.legend(unpriced: map.unpriced))
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.heatmap.legend")
        }
    }

    private func tileView(_ tile: WatchlistHeatmap.Tile) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            Text(tile.symbol).font(.mono(.caption, weight: .semibold)).tracking(0.4)
            Text(WatchlistHeatmap.percentText(tile.changePercent, locale: locale))
                .font(.display(.title3, weight: .light)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(foreground(tile))
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .padding(12)
        .background { fill(tile, shape: shape) }
        .overlay { shape.strokeBorder(Color.white.opacity(tile.direction == .up ? 0.14 : 0.06), lineWidth: 1) }
        .contentShape(shape)
    }

    @ViewBuilder private func fill(_ tile: WatchlistHeatmap.Tile, shape: RoundedRectangle) -> some View {
        switch tile.direction {
        case .up:
            // The brand field's ultramarine, lit toward ice cyan as the gain grows.
            shape.fill(LinearGradient(colors: [KeaField.ultramarine.opacity(0.35 + 0.65 * tile.intensity),
                                               KeaField.cyan.opacity(0.15 + 0.55 * tile.intensity)],
                                      startPoint: .bottomTrailing, endPoint: .topLeading))
                .background(shape.fill(KeaField.shadow))
        case .down:
            // Solid caution, brighter as the loss grows; low opacity over the dark surface read as brown.
            shape.fill(LinearGradient(colors: [Palette.caution.opacity(0.62 + 0.38 * tile.intensity), Palette.caution.opacity(0.5 + 0.3 * tile.intensity)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(shape.fill(Palette.canvas))
        case .flat:
            shape.fill(Palette.raised)
        }
    }

    private func foreground(_ tile: WatchlistHeatmap.Tile) -> Color {
        switch tile.direction {
        case .up: KeaField.onField
        case .down: Palette.canvas
        case .flat: Palette.ink
        }
    }
}

/// Two-option pill switch for a section's layout. Selected fills with ink; the other stays outlined.
struct WatchlistLayoutToggle: View {
    @Binding var selection: WatchlistMarketLayout

    var body: some View {
        HStack(spacing: 6) {
            ForEach(WatchlistMarketLayout.allCases) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(option.title).font(.kea(.footnote, weight: .semibold))
                        .foregroundStyle(selected ? Palette.canvas : Palette.ink)
                        .padding(.horizontal, 14).frame(minHeight: 32)
                        .background { Capsule().fill(selected ? Palette.ink : Color.clear) }
                        .overlay { Capsule().strokeBorder(selected ? Color.clear : Palette.raised, lineWidth: 1) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("today.marketLayout.\(option.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Market layout")
    }
}

/// A filled change pill (the reference holdings list), labeled with what the change measures.
/// Gains take the brand ultramarine, losses the caution color, no change the raised neutral.
struct KeaChangePill: View {
    let change: Decimal
    let text: String

    var body: some View {
        Text(text).font(.kea(.caption, weight: .semibold)).monospacedDigit()
            .foregroundStyle(change > 0 ? KeaField.onField : change < 0 ? Palette.canvas : Palette.ink)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background {
                Capsule().fill(change > 0 ? KeaField.ultramarine : change < 0 ? Palette.caution : Palette.raised)
            }
            .fixedSize()
    }
}

/// The brand field's three colors (brand kit: blue shadow, ultramarine, ice cyan) for surfaces that sit
/// on the field rather than the reading palette. Text on them uses `onField`.
enum KeaField {
    static let shadow = Color(red: 0x04 / 255, green: 0x05 / 255, blue: 0x25 / 255)
    static let ultramarine = Color(red: 0x12 / 255, green: 0x1F / 255, blue: 0x9B / 255)
    static let cyan = Color(red: 0x24 / 255, green: 0xC5 / 255, blue: 0xFA / 255)
    static let onField = Color(red: 0xF1 / 255, green: 0xF8 / 255, blue: 0xFF / 255)
}
#endif

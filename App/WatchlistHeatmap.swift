//
//  WatchlistHeatmap.swift
//  Kea
//
//  The watchlist heatmap: `WatchlistHeatmap` turns quotes into equal-size tiles colored by the day's move
//  (Foundation-only logic so checks can run it), and `WatchlistHeatmapGrid`, the layout toggle and
//  `KeaChangePill` draw it on Today. Quotes come from the owner server's market reads.
//  Design: docs/ui/today-and-updates.md
//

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

/// Grid of heatmap tiles; tapping a tile opens that company.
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
        .overlay { shape.strokeBorder(foreground(tile).opacity(0.12), lineWidth: 1) }
        .contentShape(shape)
    }

    @ViewBuilder private func fill(_ tile: WatchlistHeatmap.Tile, shape: RoundedRectangle) -> some View {
        if tile.direction == .flat {
            shape.fill(Palette.raised)
        } else {
            let tint = foreground(tile)
            shape.fill(LinearGradient(colors: [tint.opacity(0.10 + 0.12 * tile.intensity),
                                               tint.opacity(0.05 + 0.14 * tile.intensity)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(shape.fill(Palette.canvas))
        }
    }

    private func foreground(_ tile: WatchlistHeatmap.Tile) -> Color {
        switch tile.direction {
        case .up, .down: ChangeTint.forPercent(tile.changePercent)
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

/// A signed change with the same financial colors as the chart and watchlist.
struct KeaChangePill: View {
    let change: Decimal
    let text: String
    var measure: ChangeTint.Measure = .percent
    var percentText: String? = nil
    var relativePercent: Decimal? = nil

    var body: some View {
        let tint = measure == .amount ? ChangeTint.forAmount(change, relativePercent: relativePercent) : ChangeTint.forPercent(change)
        let label = measure == .amount ? ChangeTint.paired(amount: text, percent: percentText, amountChange: change, percentChange: relativePercent)
            : Text(text).foregroundStyle(tint)
        label.font(.kea(.caption, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background {
                Capsule().fill(tint.opacity(0.12))
            }
            .fixedSize()
    }
}

/// Foreground on a blue brand field.
enum KeaField {
    static let onField = Color(red: 0xF1 / 255, green: 0xF8 / 255, blue: 0xFF / 255)
}
#endif

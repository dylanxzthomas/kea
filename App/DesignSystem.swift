//
//  DesignSystem.swift
//  Kea
//
//  Kea's design system: colors (`Palette`, `ChangeTint`, `KeaSignal` rating hues, `KeaBrand`), type
//  (Geist via `Font.kea`, `.display`, `.mono`, and UIKit chrome), surfaces and backgrounds, labels,
//  buttons, the follow control, evidence tokens, motion rules, the exact financial-number
//  transition, skeletons, the wordmark and layout helpers. Used by every screen. Two FOUNDATION
//  blocks (change magnitude, Kea type) are checked off-device.
//  Design: docs/ui/design-system.md
//

import SwiftUI
import UIKit

// MARK: - Direction
// Quiet reading surfaces, light tabular figures and the blue spectral field
// carry the Cosmos direction across Welcome and featured financial screens.

/// Hex colors, optionally with separate light and dark values resolved per trait collection.
extension Color {
    init(hex: UInt32) {
        self.init(Self.platformColor(hex))
    }

    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            Self.platformColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private static func platformColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The app's neutral surface and text colors, each with light and dark values.
enum Palette {
    static let canvas = Color(light: 0xF6F8FC, dark: 0x0B0C0F)
    static let surface = Color(light: 0xEDF1F8, dark: 0x151821)
    static let raised = Color(light: 0xE4E9F2, dark: 0x222634)
    static let hairline = Color(light: 0xDADFEA, dark: 0x333640)
    static let ink = Color(light: 0x10121A, dark: 0xF1F3F8)
    static let muted = Color(light: 0x515B6F, dark: 0xA5ACBC)
    /// Decorative only (dividers, chevrons) — never body text.
    static let faint = Color(light: 0xB7BFCD, dark: 0x565C69)
    static let accent = ink
    static let onAccent = canvas
    static let accentWash = raised
    /// Restrained cool accent for focus, selection and links.
    static let focus = Color(light: 0x263FBA, dark: 0xA5BAFF)
    static let caution = Color(light: 0x9A5800, dark: 0xF0B357)
    static let cautionWash = Color(light: 0xFBF4E8, dark: 0x1C1710)
    /// Sample marking is neutral; the words carry the meaning.
    static let sample = Color(light: 0x45454A, dark: 0xC2C2C7)
    static let sampleWash = surface
}

/// Colors and tinted text for gains and losses. One green and one red app-wide; a zero or NaN
/// change is muted.
enum ChangeTint {
    enum Measure: Equatable { case amount, percent }

    static func forAmount(_ amount: Decimal) -> Color {
        forAmount(amount, relativePercent: nil)
    }

    static func forAmount(_ amount: Decimal, relativePercent: Decimal?) -> Color {
        resolve(amount, relativePercent: relativePercent, measure: .amount)
    }

    static func forPercent(_ percent: Decimal) -> Color {
        resolve(percent, relativePercent: percent, measure: .percent)
    }

    static func forFraction(_ fraction: Decimal) -> Color {
        forPercent(fraction * 100)
    }

    private static func resolve(_ change: Decimal, relativePercent: Decimal?, measure: Measure) -> Color {
        guard let band = ChangeMagnitude.band(change, relativePercent: relativePercent) else { return Palette.muted }
        let shades = switch (measure, change > 0) {
        case (.amount, true): amountGain
        case (.amount, false): amountLoss
        case (.percent, true): percentGain
        case (.percent, false): percentLoss
        }
        return shades[band.rawValue]
    }

    // One green and one red across the whole app, the same hues as the analyst's Strong Buy and
    // Strong Avoid. Magnitude no longer changes the hue: readers saw the shades as different colors.
    private static let gain = Color(light: 0x0A7A4E, dark: 0x3DDC97)
    private static let loss = Color(light: 0xB3261E, dark: 0xFF6B6B)
    private static let amountGain: [Color] = [gain, gain, gain]
    private static let amountLoss: [Color] = [loss, loss, loss]
    private static let percentGain: [Color] = [gain, gain, gain]
    private static let percentLoss: [Color] = [loss, loss, loss]

    static func paired(amount: String?, percent: String?, amountChange: Decimal?, percentChange: Decimal?) -> Text {
        let amountTint = amountChange.map { forAmount($0, relativePercent: percentChange) } ?? Palette.muted
        let percentTint = percentChange.map(forPercent) ?? Palette.muted
        let amountText = Text(amount ?? "").foregroundStyle(amountTint)
        guard let percent else { return amountText }
        let percentText = Text(percent).foregroundStyle(percentTint)
        guard amount != nil else { return percentText }
        return amountText + Text(" (").foregroundStyle(Palette.muted) + percentText + Text(")").foregroundStyle(Palette.muted)
    }

    static func amountAndRate(_ text: String, change: Decimal, relativePercent: Decimal?, locale: Locale) -> Text {
        paired(amount: text, percent: relativePercent.map { MarketFormat.percent($0, locale: locale) },
               amountChange: change, percentChange: relativePercent)
    }
}

// BEGIN FOUNDATION CHANGE MAGNITUDE
enum ChangeMagnitude {
    enum Band: Int { case subtle, regular, strong }

    /// Relative changes use percent units: 5 means five percent. Absolute changes without a baseline use regular.
    static func band(_ change: Decimal, relativePercent: Decimal?) -> Band? {
        guard !change.isNaN, change != 0 else { return nil }
        guard let relativePercent, !relativePercent.isNaN else { return .regular }
        let magnitude = abs(relativePercent)
        if magnitude < 1 { return .subtle }
        return magnitude < 5 ? .regular : .strong
    }

    static func relativePercent(change: Decimal, baseline: Decimal) -> Decimal? {
        guard !change.isNaN, !baseline.isNaN, baseline > 0 else { return nil }
        let percent = change / baseline * 100
        return percent.isNaN ? nil : percent
    }
}
// END FOUNDATION CHANGE MAGNITUDE

/// Meaning-bearing hues. Each rating has its own hue so the call reads at a glance: green to go,
/// the brand cyan for a positive lean, slate for neutral, amber for caution, red to stop. The word is
/// always shown beside the color, so nothing depends on hue alone.
enum KeaSignal {
    static let strongBuy = Color(light: 0x0A7A4E, dark: 0x3DDC97)
    static let buy = Color(light: 0x0B6FA8, dark: 0x4CC9F0)
    static let hold = Color(light: 0x515B6F, dark: 0xA5ACBC)
    static let avoid = Color(light: 0x9A5800, dark: 0xF0B357)
    static let strongAvoid = Color(light: 0xB3261E, dark: 0xFF6B6B)
    /// A favorable or unfavorable figure, such as a case's return.
    static let favorable = strongBuy
    static let unfavorable = strongAvoid

    static func rating(_ label: String) -> Color {
        switch label.lowercased() {
        case "strong buy": strongBuy
        case "buy": buy
        case "avoid": avoid
        case "strong avoid": strongAvoid
        default: hold
        }
    }

    static func ratingSymbol(_ label: String) -> String {
        switch label.lowercased() {
        case "strong buy": "arrow.up.right.circle.fill"
        case "buy": "arrow.up.right.circle"
        case "avoid": "arrow.down.right.circle"
        case "strong avoid": "arrow.down.right.circle.fill"
        default: "equal.circle"
        }
    }

    static func figure(_ value: Double) -> Color { value > 0 ? favorable : value < 0 ? unfavorable : Palette.ink }
}

/// Fixed brand colors for the welcome screens and brand field; they don't change with dark mode.
enum KeaBrand {
    static let ink = Color(hex: 0x0B0C0F)
    static let ice = Color(hex: 0xF1F8FF)
    static let welcomeMuted = Color(hex: 0xC7D2EF)
    static let welcomeShadow = Color(hex: 0x030517)
    static let welcomePanel = Color(hex: 0x101B3D)
    static let welcomeRule = Color(hex: 0x405481)
}

// MARK: - Type

extension Font {
    /// Display sizes use iOS text styles as their Dynamic Type scaling reference.
    static func display(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        let points: CGFloat
        switch style {
        case .largeTitle: points = 34
        case .title: points = 28
        case .title2: points = 22
        case .title3: points = 20
        case .subheadline: points = 15
        default: return .system(style).weight(weight)
        }

        guard let name = displayFace(weight), UIFont(name: name, size: points) != nil else {
            return .system(style).weight(weight)
        }
        return .custom(name, size: points, relativeTo: style)
    }

    /// Use a size already scaled by the calling view's ScaledMetric.
    static func display(size: CGFloat, weight: Font.Weight) -> Font {
        guard let name = displayFace(weight), UIFont(name: name, size: size) != nil else {
            return .system(size: size, weight: weight)
        }
        return .custom(name, fixedSize: size)
    }

    private static func displayFace(_ weight: Font.Weight) -> String? {
        switch weight {
        case .light: "Geist-Light"
        case .regular: "Geist-Regular"
        case .semibold: "Geist-SemiBold"
        case .bold: "Geist-Bold"
        default: nil
        }
    }
    /// Retained name for the onboarding lane; now renders the sans display style (the serif
    /// direction was retired in COSMOS-02).
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font { display(style, weight: weight) }
    /// Geist with aligned digits and a plain zero for figures, tickers and short identifiers.
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .medium) -> Font {
        kea(style, weight: weight).monospacedDigit()
    }

    /// Body, label and caption text in Geist at the iOS text style's size, scaled with Dynamic Type from that
    /// style. Headline defaults to SemiBold as the system style does; every other style defaults to Regular.
    static func kea(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let resolved = weight ?? (style == .headline ? .semibold : .regular)
        let name = KeaType.textFace(resolved)
        guard UIFont(name: name, size: 12) != nil else { return .system(style).weight(resolved) }
        return .custom(name, size: KeaType.points(style), relativeTo: style)
    }
}

// BEGIN FOUNDATION KEA TYPE
/// Kea ships four upright Geist faces. This mapping can be checked off-device.
enum KeaType {
    /// The iOS default (Large) size of each text style, so Geist starts where the system font would.
    static func points(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
    }

    /// The nearest bundled Geist Sans face. Medium has no static cut, so it takes SemiBold to keep its emphasis.
    static func textFace(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light: "Geist-Light"
        case .medium, .semibold: "Geist-SemiBold"
        case .bold, .heavy, .black: "Geist-Bold"
        default: "Geist-Regular"
        }
    }

    /// UIKit chrome (navigation titles, tab labels) in the same faces.
    static let navigationLargeTitle = "Geist-Light"
    static let navigationTitle = "Geist-SemiBold"
    static let tabLabel = "Geist-SemiBold"
}
// END FOUNDATION KEA TYPE

/// Navigation titles and tab labels are UIKit chrome; they take Geist once at launch and keep their
/// system colors. Sizes follow Dynamic Type through UIFontMetrics. Missing faces leave the system font.
enum KeaChrome {
    static func applyTypography() {
        func font(_ name: String, _ size: CGFloat, _ style: UIFont.TextStyle) -> UIFont? {
            UIFont(name: name, size: size).map { UIFontMetrics(forTextStyle: style).scaledFont(for: $0) }
        }
        let bar = UINavigationBar.appearance()
        let large = font(KeaType.navigationLargeTitle, 34, .largeTitle)
        let inline = font(KeaType.navigationTitle, 17, .headline)
        let standard = UINavigationBarAppearance()
        standard.configureWithDefaultBackground()
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        for appearance in [standard, edge] {
            if let large { appearance.largeTitleTextAttributes[.font] = large }
            if let inline {
                appearance.titleTextAttributes[.font] = inline
                appearance.buttonAppearance.normal.titleTextAttributes[.font] = inline
                appearance.backButtonAppearance.normal.titleTextAttributes[.font] = inline
                appearance.doneButtonAppearance.normal.titleTextAttributes[.font] = inline
            }
        }
        bar.standardAppearance = standard
        bar.scrollEdgeAppearance = edge
        if let tab = font(KeaType.tabLabel, 10, .caption2) {
            UITabBarItem.appearance().setTitleTextAttributes([.font: tab], for: .normal)
            UITabBarItem.appearance().setTitleTextAttributes([.font: tab], for: .selected)
        }
        if let segmented = font(KeaType.navigationTitle, 13, .footnote) {
            UISegmentedControl.appearance().setTitleTextAttributes([.font: segmented], for: .normal)
            UISegmentedControl.appearance().setTitleTextAttributes([.font: segmented], for: .selected)
        }
    }
}

extension View {
    /// Tab roots share one title: a large light Geist title that settles into the bar on scroll,
    /// matching the in-page titles on Today, Kea and Settings.
    func keaTabTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
    }
}

/// Compact Geist label for section context and source metadata.
struct Kicker: View {
    let text: String
    var tint: Color = Palette.muted
    var body: some View {
        Text(text)
            .font(.mono(.caption, weight: .medium))
            .foregroundStyle(tint)
    }
}

/// A section title with optional kicker, detail line and trailing button.
struct SectionHeader: View {
    var kicker: String?
    let title: String
    var detail: String?
    var trailing: (label: String, action: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let trailing {
                    Button(trailing.label, action: trailing.action)
                        .font(.kea(.subheadline, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .frame(minHeight: 44)
                }
            }
            if let kicker { Kicker(text: kicker) }
            if let detail { Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Surfaces

/// Padded rounded card background. Use `.surface()`.
struct Surface: ViewModifier {
    var padding: CGFloat = 16
    var fill: Color = Palette.surface
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func surface(padding: CGFloat = 16, fill: Color = Palette.surface) -> some View { modifier(Surface(padding: padding, fill: fill)) }
    /// Caps content width (700 pt by default) and centers it, for iPad and landscape.
    func readableWidth(_ max: CGFloat = 700) -> some View { frame(maxWidth: max).frame(maxWidth: .infinity) }
    func canvasBackground() -> some View { background(Palette.canvas.ignoresSafeArea()) }

    func overviewBackground(_ enabled: Bool = true) -> some View {
        background {
            if enabled {
                KeaOverviewBackdrop().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            } else {
                Palette.canvas.ignoresSafeArea()
            }
        }
    }
}

/// A dim reflection of the spectral field that fades out before the data rows.
private struct KeaOverviewBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Palette.canvas
                KeaSpectralLight()
                    .opacity(scheme == .dark ? 0.55 : 0.19)
                    .frame(height: min(430, proxy.size.height * 0.61))
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                 .init(color: .black, location: 0.24),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

/// Deep blue spreads in from the trailing edge. A much smaller cold highlight
/// supplies the optical edge and leaves the leading text away from the brightest color.
private struct KeaSpectralLight: View {
    var body: some View {
        GeometryReader { geometry in
            let radius = max(geometry.size.width, geometry.size.height)
            ZStack {
                RadialGradient(stops: [
                    .init(color: Color(hex: 0x284FE5).opacity(0.89), location: 0),
                    .init(color: Color(hex: 0x121EAF).opacity(0.74), location: 0.4),
                    .init(color: Color(hex: 0x10104A).opacity(0.65), location: 0.74),
                    .init(color: .clear, location: 1)
                ], center: UnitPoint(x: 1.03, y: 0.94), startRadius: 0, endRadius: radius)
                RadialGradient(stops: [
                    .init(color: Color(hex: 0xC8F3FF).opacity(0.86), location: 0),
                    .init(color: Color(hex: 0x5FBFFF).opacity(0.70), location: 0.23),
                    .init(color: Color(hex: 0x1C85EE).opacity(0.34), location: 0.59),
                    .init(color: .clear, location: 1)
                ], center: UnitPoint(x: 1.09, y: 1.03), startRadius: 0, endRadius: radius * 0.58)
            }
        }
    }
}

/// The concentrated spectral field for a featured number or research result.
private struct KeaFluidField: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false
    private static let shadow = Color(hex: 0x080A16)
    private static let edge = Color(hex: 0x7C9EFF)

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .environment(\.colorScheme, .dark)
            .background {
                ZStack {
                    shape.fill(Self.shadow)
                    KeaSpectralLight()
                        .opacity(reduceMotion || hasArrived ? 1 : 0.72)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: hasArrived)
                        .onAppear { hasArrived = true }
                    shape.fill(LinearGradient(stops: [
                        .init(color: Self.shadow.opacity(0.80), location: 0),
                        .init(color: Self.shadow.opacity(0.38), location: 0.52),
                        .init(color: .clear, location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(Self.edge.opacity(0.24), lineWidth: 1)
                }
                .clipShape(shape)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

extension View {
    func keaFluidField(cornerRadius: CGFloat = 22) -> some View {
        modifier(KeaFluidField(cornerRadius: cornerRadius))
    }

    @ViewBuilder func keaFeaturedSurface(_ hasLead: Bool, cornerRadius: CGFloat = 22) -> some View {
        if hasLead { keaFluidField(cornerRadius: cornerRadius) }
        else { background(Palette.surface, in: RoundedRectangle(cornerRadius: cornerRadius)) }
    }
}

/// Keeps pinned overview controls legible while letting the surrounding color carry through.
struct OverviewBarBackground: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
            .overlay(Palette.canvas.opacity(0.26))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Fine full-width divider used between list rows.
struct Hairline: View {
    var inset: CGFloat = 0
    var body: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, inset).accessibilityHidden(true) }
}

// MARK: - Identity

/// A ticker in a small rounded chip, read letter by letter by VoiceOver.
struct TickerChip: View {
    let symbol: String
    var prominent = false
    var body: some View {
        Text(symbol)
            .font(.mono(prominent ? .subheadline : .caption, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel("Ticker \(symbol.map(String.init).joined(separator: " "))")
    }
}

// MARK: - Labels

/// One wrapping line of metadata: "NVDA · Earnings · 4 days ago". Never forces row width.
func metaLine(_ parts: [String], emphasizeFirst: Bool = false) -> Text {
    var text = Text("")
    for (i, part) in parts.enumerated() {
        if i > 0 { text = text + Text("  ·  ").foregroundStyle(Palette.faint) }
        let piece = Text(part)
        text = text + (i == 0 && emphasizeFirst ? piece.font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.ink) : piece)
    }
    return text
}


/// A small icon-and-text label.
struct Badge: View {
    let text: String
    let symbol: String
    var tint: Color = Palette.muted
    var fill: Color = .clear
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
            Text(text)
        }
            .font(.kea(.caption, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, fill == .clear ? 0 : 8).padding(.vertical, fill == .clear ? 0 : 3)
            .background(fill, in: Capsule())
    }
}

/// Quiet outlined "Sample" mark used on every fictional row, brief and snapshot.
struct SampleTag: View {
    var text = "Sample"
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "flask").imageScale(.small)
            Text(text)
        }
            .font(.kea(.caption, weight: .semibold))
            .foregroundStyle(Palette.sample)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Palette.sample.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .accessibilityLabel("Fictional sample")
    }
}

/// The coverage label for a brief, or the sample tag for demo briefs.
struct CoverageBadge: View {
    let brief: ResearchBrief
    var body: some View {
        if brief.isDemo {
            SampleTag()
        } else {
            Badge(text: brief.coverageLabel, symbol: brief.coverageSymbol, tint: Palette.muted)
        }
    }
}

/// Full-width sample explanation (reader, company sections). Outline only; no colored panel.
struct SampleBanner: View {
    var text = "Fictional samples: invented scenarios under real tickers. No actual company information, documents or prices."
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "flask").foregroundStyle(Palette.sample).accessibilityHidden(true)
            (Text("Sample. ").fontWeight(.semibold) + Text(text))
                .font(.kea(.footnote)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.sample.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}

/// Persistent compact sample-mode control; the explanation expands on demand.
struct SampleModeLabel: View {
    var title = "Sample data · fictional"
    let detail: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "flask").accessibilityHidden(true)
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "info.circle").imageScale(.small).accessibilityHidden(true)
                }
                .font(.kea(.footnote, weight: .semibold))
                .foregroundStyle(Palette.sample)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(minHeight: 32)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.sample.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Explains what is fictional")
            if expanded {
                Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
    }
}

/// Inline notice: icon + text on the canvas, no boxed panel. Caution tone colors the icon only.
struct NoticeView: View {
    enum Tone { case neutral, caution, sample }
    let text: String
    var symbol = "info.circle"
    var tone: Tone = .neutral
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true).padding(.top, 1)
            Text(text).foregroundStyle(tone == .neutral ? Palette.muted : Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .font(.kea(.footnote))
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private var tint: Color { switch tone { case .neutral: Palette.muted; case .caution: Palette.caution; case .sample: Palette.sample } }
}

/// Section-level availability, stated in place. One quiet row, no dashed box.
struct SectionStatusView: View {
    enum Status { case unavailable, fictional, empty }
    @Environment(\.dynamicTypeSize) private var typeSize
    let status: Status
    let title: String
    let message: String
    var body: some View {
        // The icon sat in a fixed 22 pt column and ran into the title at accessibility sizes; stack it there.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            Image(systemName: icon).font(.kea(.body)).foregroundStyle(Palette.muted).frame(minWidth: 22, alignment: .leading).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(message).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private var icon: String { switch status { case .unavailable: "circle.dashed"; case .fictional: "flask"; case .empty: "tray" } }
}

// MARK: - Controls

/// Filled main action button; becomes a rounded rectangle at accessibility text sizes.
struct PrimaryButtonStyle: ButtonStyle {
    var ink = Palette.onAccent
    var fill = Palette.accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        // A capsule clips wrapped labels at accessibility sizes; use a rounded rectangle there.
        let shape = RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 20 : 25, style: .continuous)
        configuration.label
            .font(.kea(.body, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 20)
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(fill, in: shape)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Outlined secondary action button.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    func makeBody(configuration: Configuration) -> some View {
        // Same rule as the primary style: a capsule clips labels that wrap at accessibility sizes.
        let shape = RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 18 : 22, style: .continuous)
        configuration.label
            .font(.kea(.subheadline, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
            .frame(minHeight: 44)
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
            .contentShape(shape)
            .background(shape.fill(Palette.surface).opacity(configuration.isPressed ? 1 : 0))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Follow / unfollow control for a company, in full or compact form.
struct FollowButton: View {
    let isFollowing: Bool
    let name: String
    var compact = false
    let action: () -> Void
    /// Circle and glyph scale together (capped) so the glyph never outgrows its circle at AX sizes.
    @ScaledMetric(relativeTo: .subheadline) private var circle: CGFloat = 34
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            withMotion(reduceMotion: reduceMotion) { action() }
            AccessibilityNotification.Announcement(isFollowing ? "Stopped following \(name)" : "Following \(name)").post()
        } label: {
            Group {
                if compact {
                    let side = min(circle, 56)
                    Image(systemName: isFollowing ? "checkmark" : "plus")
                        .font(.system(size: side * 0.42, weight: .bold))
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .frame(width: side, height: side)
                        .background(isFollowing ? Palette.raised : Palette.accent, in: Circle())
                        .foregroundStyle(isFollowing ? Palette.ink : Palette.onAccent)
                        .frame(width: max(44, side + 10), height: max(44, side + 10))
                } else {
                    Label(isFollowing ? "Following" : "Follow", systemImage: isFollowing ? "checkmark" : "plus")
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .font(.kea(.subheadline, weight: .semibold))
                        .padding(.horizontal, 16).frame(minHeight: 36)
                        .foregroundStyle(isFollowing ? Palette.ink : Palette.onAccent)
                        .background(isFollowing ? Palette.raised : Palette.accent, in: Capsule())
                        .frame(minHeight: 44)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFollowing ? "Following \(name)" : "Follow \(name)")
        .accessibilityHint(isFollowing ? "Double-tap to stop following. Saved research is kept." : "Adds this company to Today.")
        .accessibilityAddTraits(isFollowing ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isFollowing)
    }
}

/// Text tabs with an underline indicator (board: "Order Book · History · Notes · Info").
struct TextTabs<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the row is wider than the screen; keep the selected tab visible.
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(options, id: \.value) { option in
                    let selected = option.value == selection
                    Button {
                        withMotion(reduceMotion: reduceMotion) { selection = option.value }
                    } label: {
                        VStack(spacing: 8) {
                            Text(option.title)
                                .font(.display(.subheadline, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Palette.ink : Palette.muted)
                                .fixedSize()
                            ZStack {
                                Rectangle().fill(Color.clear).frame(height: 2)
                                if selected { Rectangle().fill(Palette.ink).frame(height: 2).matchedGeometryEffect(id: "underline", in: underline) }
                            }
                        }
                        .padding(.top, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    .id(option.value)
                }
            }
        }
        .onChange(of: selection) { _, value in
            withMotion(reduceMotion: reduceMotion) { proxy.scrollTo(value, anchor: .center) }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .onAppear { proxy.scrollTo(selection, anchor: .center) }
        .onChange(of: typeSize) { _, _ in proxy.scrollTo(selection, anchor: .center) }
        }
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Pill selector (evidence source switcher).
struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.mono(.subheadline, weight: .semibold))
                .padding(.horizontal, 14).frame(minHeight: 34)
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.ink)
                .background(isSelected ? Palette.accent : Palette.raised, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Citation token. Tapping opens the evidence sheet over the current reading position.
private struct EvidenceLabelsKey: EnvironmentKey {
    static let defaultValue: [String: String] = [:]
}

extension EnvironmentValues {
    var evidenceLabels: [String: String] {
        get { self[EvidenceLabelsKey.self] }
        set { self[EvidenceLabelsKey.self] = newValue }
    }
}

/// A tappable source label under a claim; shows a check once that source has been viewed.
struct EvidenceToken: View {
    @Environment(\.evidenceLabels) private var labels
    let id: String
    let viewed: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(displayLabel).font(.mono(.caption, weight: .semibold))
                Image(systemName: viewed ? "checkmark" : "arrow.up.right").font(.kea(.caption2, weight: .bold))
            }
            .foregroundStyle(viewed ? Palette.muted : Palette.focus)
            .padding(.horizontal, 9).frame(minWidth: 44, minHeight: 28)
            .overlay(Capsule().strokeBorder(viewed ? Palette.hairline : Palette.focus.opacity(0.45), lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Source \(displayLabel)\(viewed ? ", viewed" : "")")
        .accessibilityHint("Opens the supporting evidence")
    }

    private var displayLabel: String { labels[id] ?? (id.unicodeScalars.count <= 8 ? id : "Source") }
}

// MARK: - Motion

/// One motion vocabulary for the app. Motion confirms a real state change (press, follow, save,
/// filter, disclosure, loading to content); it never decorates idle content or loops.
/// With Reduce Motion, layout/scroll interpolation is disabled and press scaling is off.
enum Motion {
    static let press = Animation.snappy(duration: 0.16)
    static let select = Animation.snappy(duration: 0.24)
    static let disclose = Animation.easeInOut(duration: 0.22)
    static let fade = Animation.easeInOut(duration: 0.18)
    // Deliberately shorter than the observed SingleStore count-up. Native glyph replacement
    // preserves actual financial strings rather than displaying invented intermediate values.
    static let financialNumber = Animation.easeOut(duration: 0.5)

    // An easeInOut curve alone does not turn scroll/rotation/matched-geometry movement
    // into a cross-fade. Disable the interpolation for reduced-motion transactions.
    static func animation(_ base: Animation, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : base }

    /// Content that expands in place: slides from its header and fades; fades only with Reduce Motion.
    static func disclosure(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}

// MARK: - Exact financial-number replacement

/// The displayed string, its numeric identity and the context it belongs to.
struct FinancialNumberSnapshot: Equatable {
    let text: String
    let value: Decimal?
    let contextID: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.text == rhs.text, lhs.contextID == rhs.contextID else { return false }
        switch (lhs.value, rhs.value) {
        case (nil, nil): return true
        // Decimal NaN is not equal to itself. Treat two unavailable numeric identities as
        // stable so SwiftUI's onChange cannot repeatedly invalidate the same final string.
        case (.some(let a), .some(let b)): return (a.isNaN && b.isNaN) || a == b
        default: return false
        }
    }
}

/// How a number change should render: replaced at once, or as a numeric glyph transition.
enum FinancialNumberChange: Equatable {
    case replace
    case numeric(countsDown: Bool)
}

/// No parsing or formatting: the caller supplies the authoritative string and its optional
/// Decimal identity. Formatting-only changes and context replacements are never price ticks.
enum FinancialNumberMotionPolicy {
    static func change(from previous: FinancialNumberSnapshot, to next: FinancialNumberSnapshot,
                       reduceMotion: Bool) -> FinancialNumberChange {
        guard !reduceMotion, previous.contextID == next.contextID, previous.text != next.text,
              let old = previous.value, let new = next.value,
              !old.isNaN, !new.isNaN, old != new else { return .replace }
        return .numeric(countsDown: new < old)
    }
}

/// Exact text with one finite native glyph transition on a genuine same-context value change.
/// Include company/mode/version/metric/unit/scale/period/basis in contextID. Context changes,
/// first mounting and reopening render the final string immediately. Apply font/color outside.
struct FinancialNumberText: View {
    let text: String
    let value: Decimal?
    let contextID: String

    var body: some View {
        FinancialNumberRenderer(target: .init(text: text, value: value, contextID: contextID))
            // State belongs to the keyed child. A new brief/company/version cannot briefly
            // display the old context while waiting for an onChange callback.
            .id(contextID)
            .transition(.identity)
            .accessibilityLabel(Text(text))
    }
}

/// Holds the last shown snapshot and applies the motion policy when the target changes.
private struct FinancialNumberRenderer: View {
    let target: FinancialNumberSnapshot
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    #if DEBUG
    @Environment(\.financialNumberReduceMotionOverride) private var debugReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || debugReduceMotion }
    #else
    private var reduceMotion: Bool { systemReduceMotion }
    #endif
    @State private var rendered: FinancialNumberSnapshot
    @State private var change = FinancialNumberChange.replace

    init(target: FinancialNumberSnapshot) {
        self.target = target
        _rendered = State(initialValue: target)
    }

    var body: some View {
        Text(rendered.text)
            .monospacedDigit()
            .contentTransition(contentTransition)
            // Rebuilding this text layer cancels an in-flight glyph transition when the
            // preference changes. The replacement still starts at the final exact string.
            .id(reduceMotion)
            .transition(.identity)
            .transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .onChange(of: target) { _, next in apply(next) }
            .onChange(of: reduceMotion) { _, _ in replace(target) }
    }

    private var contentTransition: ContentTransition {
        guard !reduceMotion, case .numeric(let countsDown) = change else { return .identity }
        return .numericText(countsDown: countsDown)
    }

    private func apply(_ next: FinancialNumberSnapshot) {
        let nextChange = FinancialNumberMotionPolicy.change(from: rendered, to: next, reduceMotion: reduceMotion)
        switch nextChange {
        case .replace:
            replace(next)
        case .numeric:
            // Synchronous replacement, not a counter/timer: interruptions retarget to the
            // newest exact text instead of queuing fabricated or stale numeric observations.
            withAnimation(Motion.financialNumber) {
                change = nextChange
                rendered = next
            }
        }
    }

    private func replace(_ next: FinancialNumberSnapshot) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            change = .replace
            rendered = next
        }
    }
}

#if DEBUG
private struct FinancialNumberReduceMotionOverrideKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var financialNumberReduceMotionOverride: Bool {
        get { self[FinancialNumberReduceMotionOverrideKey.self] }
        set { self[FinancialNumberReduceMotionOverrideKey.self] = newValue }
    }
}

/// Isolated local animation QA. Root may expose this in Debug settings; never a Release flow.
/// No stores, samples, requests, market data or application settings are read or mutated.
struct FinancialNumberMotionPreview: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var value = Decimal(string: "1250.05")!
    @State private var alternateContext = false
    @State private var localReduceMotion = false
    @State private var redraws = 0

    private var text: String { NSDecimalNumber(decimal: value).stringValue }
    private var period: String { alternateContext ? "Fictional year" : "Fictional quarter" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Fictional number motion").font(.kea(.title2, weight: .semibold))
                Text("Local animation check only. This is never a market quote or company result.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                Text(period).font(.kea(.caption)).foregroundStyle(Palette.muted)
                FinancialNumberText(text: text, value: value, contextID: "debug-\(alternateContext)")
                    .font(.display(.largeTitle, weight: .light))
                    .foregroundStyle(Palette.ink)
                    .environment(\.financialNumberReduceMotionOverride, localReduceMotion)
                Text("Illustrative units").font(.kea(.caption)).foregroundStyle(Palette.muted)
                VStack(alignment: .leading, spacing: 12) {
                    Button("Increase by 100.01") { value += Decimal(string: "100.01")! }
                    Button("Decrease by 100.01") { value -= Decimal(string: "100.01")! }
                    Button("Replace period and value") {
                        alternateContext.toggle()
                        value = Decimal(string: alternateContext ? "2098.04" : "1250.05")!
                    }
                    Button("Unchanged refresh") { redraws += 1 }
                    Button("Negative / zero / long precision") {
                        value = value == 0 ? Decimal(string: "9007199254740993.01")! : (value < 0 ? 0 : Decimal(string: "-12.75")!)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                Toggle("Local Reduce Motion", isOn: $localReduceMotion)
                Text(systemReduceMotion ? "System Reduce Motion is on." : "System Reduce Motion is off.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                Text("Unchanged refreshes: \(redraws). Scroll away and return; the value should not replay.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .padding(20)
        }
        .canvasBackground()
        .navigationTitle("Number motion QA")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

/// `withAnimation` that follows the Reduce Motion setting.
@discardableResult
func withMotion<Result>(_ base: Animation = Motion.select, reduceMotion: Bool, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.animation(base, reduceMotion: reduceMotion), body)
}

/// Quiet press feedback for full-width rows: a surface wash behind the row, no scaling.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.surface)
                    .padding(.horizontal, -8).padding(.vertical, -4)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
            .animation(Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Loading

/// A static loading placeholder row.
struct SkeletonCard: View {
    // Static on purpose: no looping motion. The "Checking…" line beside it carries the status.
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Circle().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 9) {
                RoundedRectangle(cornerRadius: 4).frame(width: 120, height: 10)
                RoundedRectangle(cornerRadius: 4).frame(height: 16)
                RoundedRectangle(cornerRadius: 4).frame(width: 200, height: 16)
            }
        }
        .foregroundStyle(Palette.raised)
        .padding(.vertical, 14)
        .accessibilityHidden(true)
    }
}

// MARK: - Brand

/// The Kea wordmark image, scaled with Dynamic Type up to 34 pt high.
struct Wordmark: View {
    var onBrandField = false
    @ScaledMetric(relativeTo: .headline) private var scaledHeight: CGFloat = 28
    var body: some View {
        let height = min(scaledHeight, 34)
        Image("KeaWordmark")
            .renderingMode(onBrandField ? .template : .original)
            .resizable()
            .scaledToFit()
            .frame(width: height * 320 / 112, height: height)
            .foregroundStyle(KeaBrand.ice)
            .accessibilityLabel("Kea")
            .accessibilityAddTraits(.isHeader)
    }
}

/// Wrapping layout for evidence tokens under large Dynamic Type sizes.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    /// A child wider than the row (a long label at AX sizes) is clamped to the row width so it
    /// wraps instead of running into the gutter.
    private func size(of view: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard maxWidth.isFinite, ideal.width > maxWidth else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = size(of: view, maxWidth: width)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = size(of: view, maxWidth: bounds.width)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}


/// Kea's own search field: a rounded surface with the same hairline as cards, instead of the
/// system search bar (which also fought the large title for the scroll position).
struct KeaSearchField: View {
    @Binding var text: String
    var prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.muted)
            TextField(prompt, text: $text)
                .font(.kea(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? Palette.focus.opacity(0.6) : Palette.hairline.opacity(0.6), lineWidth: 1))
    }
}

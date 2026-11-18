import SwiftUI
import UIKit

// MARK: - Palette
// Cosmos-led neutral system: charcoal, cool whites and restrained source-link blue.
// Color never carries source status or meaning alone. Typography and spacing lead.

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum Palette {
    static let canvas = Color(light: 0xF7F8FA, dark: 0x0C0D10)
    static let surface = Color(light: 0xFFFFFF, dark: 0x14161A)
    static let raised = Color(light: 0xEBEEF2, dark: 0x202329)
    static let ink = Color(light: 0x111418, dark: 0xF2F3F5)
    static let muted = Color(light: 0x606773, dark: 0xA0A6B0)
    static let hairline = Color(light: 0xE1E4EA, dark: 0x2B2E35)
    static let accent = Color(light: 0x171A21, dark: 0xF0F2F5)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x101216)
    static let accentWash = Color(light: 0xECEFF4, dark: 0x23262D)
    static let focus = Color(light: 0x395C9E, dark: 0xA1B5E2)
    static let caution = Color(light: 0x805416, dark: 0xDAB77B)
    static let cautionWash = Color(light: 0xF5F0E7, dark: 0x262219)
    static let sample = Color(light: 0x555D69, dark: 0xB2B8C2)
    static let sampleWash = Color(light: 0xF0F2F5, dark: 0x1B1E23)
}

// MARK: - Type

extension Font {
    /// Legacy call-site name retained for compatibility; now clean system-sans headings.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font { .system(style, design: .default).weight(weight) }
    /// Mono for tickers, IDs, accession numbers and labels.
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .medium) -> Font { .system(style, design: .monospaced).weight(weight) }
}

struct Kicker: View {
    let text: String
    var tint: Color = Palette.muted
    var body: some View {
        Text(text.uppercased())
            .font(.system(.caption2, design: .default).weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(tint)
    }
}

struct SectionHeader: View {
    var kicker: String?
    let title: String
    var detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let kicker { Kicker(text: kicker, tint: Palette.accent) }
            Text(title).font(.serif(.title2)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Surfaces

struct Surface: ViewModifier {
    var padding: CGFloat = 18
    var fill: Color = Palette.surface
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.6))
    }
}

extension View {
    func surface(padding: CGFloat = 18, fill: Color = Palette.surface) -> some View { modifier(Surface(padding: padding, fill: fill)) }

    /// Comfortable reading measure on iPad / large widths.
    func readableWidth(_ max: CGFloat = 700) -> some View { frame(maxWidth: max).frame(maxWidth: .infinity) }

    func canvasBackground() -> some View { background(Palette.canvas.ignoresSafeArea()) }
}

// MARK: - Labels and badges

struct TickerChip: View {
    let symbol: String
    var prominent = false
    var body: some View {
        Text(symbol)
            .font(.mono(prominent ? .subheadline : .caption, weight: .bold))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityLabel("Ticker \(symbol.map(String.init).joined(separator: " "))")
    }
}

struct Badge: View {
    let text: String
    let symbol: String
    var tint: Color = Palette.muted
    var fill: Color = .clear
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: symbol).imageScale(.small) }
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, fill == .clear ? 0 : 8).padding(.vertical, fill == .clear ? 0 : 4)
            .background(fill, in: Capsule())
    }
}

struct CoverageBadge: View {
    let brief: ResearchBrief
    var body: some View {
        if brief.isDemo {
            Badge(text: "Fictional sample", symbol: "flask", tint: Palette.sample, fill: Palette.sampleWash)
        } else {
            Badge(text: brief.coverageLabel, symbol: brief.coverageSymbol, tint: Palette.muted, fill: Palette.raised)
        }
    }
}

struct SampleBanner: View {
    var text = "Fictional samples. Invented scenarios under real tickers — no actual company information, documents or prices."
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "flask").font(.body.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Kicker(text: "Sample mode", tint: Palette.sample)
                Text(text).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Palette.sample)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sampleWash, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.sample.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}

/// Permanent, compact sample-mode label. The label itself always says "fictional"; the
/// explanation expands on demand so it doesn't push research below the fold.
struct SampleModeLabel: View {
    var title = "Sample mode · fictional"
    let detail: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
                HStack(spacing: 7) {
                    Image(systemName: "flask").accessibilityHidden(true)
                    Text(title).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                .foregroundStyle(Palette.sample)
                .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 44)
                .background(Palette.sampleWash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Explains what is fictional")
            if expanded {
                Text(detail).font(.footnote).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
    }
}

struct NoticeView: View {
    enum Tone { case neutral, caution, sample }
    let text: String
    var symbol = "info.circle"
    var tone: Tone = .neutral
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true).padding(.top, 1)
            Text(text).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
    private var tint: Color { switch tone { case .neutral: Palette.accent; case .caution: Palette.caution; case .sample: Palette.sample } }
    private var fill: Color { switch tone { case .neutral: Palette.raised.opacity(0.7); case .caution: Palette.cautionWash; case .sample: Palette.sampleWash } }
}

/// Section-level availability, so one missing section never collapses the page.
struct SectionStatusView: View {
    enum Status { case unavailable, fictional, empty }
    let status: Status
    let title: String
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(tint).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text(message).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .accessibilityElement(children: .combine)
    }
    private var icon: String { switch status { case .unavailable: "square.dashed"; case .fictional: "flask"; case .empty: "tray" } }
    private var tint: Color { status == .fictional ? Palette.sample : Palette.muted }
}

// MARK: - Controls

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.onAccent)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(minHeight: 50)
            .frame(maxWidth: .infinity)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 46)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct FollowButton: View {
    let isFollowing: Bool
    let name: String
    var compact = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            if compact {
                Image(systemName: isFollowing ? "checkmark" : "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isFollowing ? Palette.ink : Palette.onAccent)
                    .frame(width: 44, height: 44)
                    .background(isFollowing ? Palette.raised : Palette.accent, in: Circle())
            } else {
                Label(isFollowing ? "Following" : "Follow", systemImage: isFollowing ? "checkmark" : "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFollowing ? Palette.ink : Palette.onAccent)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(isFollowing ? Palette.raised : Palette.accent, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFollowing ? "Following \(name)" : "Follow \(name)")
        .accessibilityHint(isFollowing ? "Double-tap to stop following. Saved research is kept." : "Adds this company to Today.")
        .accessibilityAddTraits(isFollowing ? .isSelected : [])
    }
}

struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.ink)
                .background(isSelected ? Palette.accent : Palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(isSelected ? .clear : Palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Citation token. Tapping opens the evidence sheet over the current reading position.
struct EvidenceToken: View {
    let id: String
    let viewed: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(id).font(.mono(.caption, weight: .bold))
                Image(systemName: viewed ? "checkmark" : "arrow.up.right").font(.caption2.weight(.bold))
            }
            .foregroundStyle(Palette.focus)
            .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
            .background(Palette.accentWash, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Source \(id)\(viewed ? ", viewed" : "")")
        .accessibilityHint("Opens the supporting evidence")
    }
}

// MARK: - Loading

struct SkeletonCard: View {
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).frame(width: 80, height: 14)
            RoundedRectangle(cornerRadius: 6).frame(height: 22)
            RoundedRectangle(cornerRadius: 6).frame(width: 220, height: 22)
            RoundedRectangle(cornerRadius: 6).frame(height: 12)
            RoundedRectangle(cornerRadius: 6).frame(width: 160, height: 12)
        }
        .foregroundStyle(Palette.raised)
        .opacity(pulse ? 0.55 : 1)
        .surface()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Brand

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.accent).frame(width: 10, height: 10).rotationEffect(.degrees(45))
            Text("Research").font(.serif(.title3, weight: .semibold)).tracking(-0.3).foregroundStyle(Palette.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Research")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Vertical flow layout for evidence tokens that wraps under large Dynamic Type sizes.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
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
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

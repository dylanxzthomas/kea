import SwiftUI

/// Kea's approved one-piece bird (scripts/render_brand.swift), with an eye so it reads as a
/// character when it is the analyst. Drawn from the same path data as the brand exports.
struct KeaBirdShape: Shape {
    var showsEye = true

    // Brand silhouette, in its 120 x 100 design space.
    private static let silhouette = "M10 90 C25 72 41 53 57 38 C70 26 82 21 93 24 C103 27 109 34 109 44 C109 50 106 55 100 59 C101 54 98 48 94 46 C89 44 84 47 81 52 C75 66 66 74 51 80 L35 85 L55 69 Q57 67 54 68 C41 72 28 82 22 90 L14 94 C11 95 8 93 10 90 Z"
    private static let bounds = CGRect(x: 7, y: 19, width: 104, height: 78)

    func path(in rect: CGRect) -> Path {
        var path = Self.parse(Self.silhouette)
        if showsEye { path.addEllipse(in: CGRect(x: 92, y: 31.5, width: 7.2, height: 7.2)) }
        let scale = min(rect.width / Self.bounds.width, rect.height / Self.bounds.height)
        let width = Self.bounds.width * scale, height = Self.bounds.height * scale
        let transform = CGAffineTransform(translationX: rect.midX - width / 2, y: rect.midY - height / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -Self.bounds.minX, y: -Self.bounds.minY)
        return path.applying(transform)
    }

    /// Absolute M, L, C, Q and Z only: all the brand path uses.
    private static func parse(_ data: String) -> Path {
        var path = Path()
        let tokens = data.replacingOccurrences(of: ",", with: " ")
            .map { "MLCQZ".contains($0) ? " \($0) " : String($0) }.joined()
            .split(separator: " ").map(String.init)
        var index = 0, command = "M"
        func number() -> CGFloat { defer { index += 1 }; return CGFloat(Double(tokens[index]) ?? 0) }
        func point() -> CGPoint { CGPoint(x: number(), y: number()) }
        while index < tokens.count {
            if "MLCQZ".contains(tokens[index]) { command = tokens[index]; index += 1 }
            switch command {
            case "M": path.move(to: point()); command = "L"
            case "L": path.addLine(to: point())
            case "C": let c1 = point(), c2 = point(), end = point(); path.addCurve(to: end, control1: c1, control2: c2)
            case "Q": let control = point(), end = point(); path.addQuadCurve(to: end, control: control)
            default: path.closeSubpath()
            }
        }
        return path
    }
}

/// The analyst as a small living character: it settles when idle, cocks its head while it
/// thinks, and glows while an analysis runs. Static under Reduce Motion.
struct KeaBirdAvatar: View {
    enum Mood { case idle, thinking, working }
    var size: CGFloat = 30
    var mood: Mood = .idle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let bob = sin(t * (mood == .idle ? 1.6 : 3.2)) * size * 0.025
            let tilt = mood == .thinking ? sin(t * 4.2) * 7 : sin(t * 0.9) * 2
            let glow = mood == .working ? 0.55 + 0.35 * sin(t * 2.4) : 0.3
            ZStack {
                Circle().fill(RadialGradient(colors: [AnalystStyle.ice.opacity(0.95), AnalystStyle.ultramarine, Color(hex: 0x040525)],
                                             center: UnitPoint(x: 0.78, y: 0.86), startRadius: 0, endRadius: size * 0.85))
                Circle().strokeBorder(AnalystStyle.edge.opacity(glow), lineWidth: max(1, size * 0.03))
                KeaBirdShape()
                    .fill(KeaBrand.ice, style: FillStyle(eoFill: true))
                    .frame(width: size * 0.66, height: size * 0.66)
                    .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.3, y: 0.85))
                    .offset(x: -size * 0.02, y: bob)
                    .shadow(color: AnalystStyle.ice.opacity(mood == .working ? 0.6 : 0.25), radius: size * 0.08)
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}

/// Kea's own tab bar: flush with the canvas, one hairline, quiet labels, and the analyst raised in
/// the middle. Replaces the floating system bar, which read as a separate object on every screen.
struct KeaTabBar: View {
    /// The bar's height above the home indicator, which each tab reserves.
    static let reservedHeight: CGFloat = 60
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var analyst: AnalystDeskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable { let tab: AppTab; let title: String; let symbol: String; var id: AppTab { tab } }
    private let leading = [Item(tab: .portfolio, title: "Portfolio", symbol: "chart.pie"), Item(tab: .today, title: "Today", symbol: "newspaper")]
    private let trailing = [Item(tab: .companies, title: "Companies", symbol: "list.bullet"), Item(tab: .settings, title: "Settings", symbol: "gearshape")]

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(leading) { button($0) }
            center
            ForEach(trailing) { button($0) }
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .background {
            Palette.canvas.opacity(0.97)
                .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 0.5) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func button(_ item: Item) -> some View {
        let selected = router.tabBarSelection == item.tab
        return Button { select(item.tab) } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .font(.system(size: 19, weight: selected ? .semibold : .regular))
                    .symbolVariant(selected ? .fill : .none)
                    .frame(height: 24)
                Text(item.title).font(.kea(.caption2, weight: selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? Palette.ink : Palette.muted)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var center: some View {
        let selected = router.tabBarSelection == .analyst
        let working = analyst.runs.values.contains(where: \.isActive)
        return Button { select(.analyst) } label: {
            VStack(spacing: 3) {
                KeaBirdAvatar(size: 50, mood: working ? .working : .idle)
                    .overlay(Circle().strokeBorder(selected ? AnalystStyle.ice : Color.clear, lineWidth: 2).padding(-3))
                    .shadow(color: AnalystStyle.ultramarine.opacity(0.5), radius: 10, y: 4)
                    .offset(y: -6)
                    .padding(.bottom, -6)
                Text("Kea").font(.kea(.caption2, weight: .semibold)).foregroundStyle(selected ? Palette.ink : Palette.muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Kea, your analyst")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func select(_ tab: AppTab) {
        if router.tabBarSelection == tab {
            // A second tap returns to the top of that tab, as the system bar did.
            switch tab {
            case .portfolio: router.portfolio = []
            case .today, .updates: router.today = []; router.updates = []
            case .analyst: router.analyst = []
            case .companies: router.companies = []
            default: break
            }
        }
        router.tabBarSelection = tab
    }
}

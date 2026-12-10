//
//  KeaBird.swift
//  Kea
//
//  Kea's bird mark and the pieces built on it: the bird shape and avatar, the character sheet, the
//  custom bottom tab bar (`KeaTabBar`) that replaces the hidden system bar, the analyst personas and
//  `KeaSymbol`. Pure drawing and navigation chrome; no data of its own.
//  Design: docs/ui/design-system.md
//  Design: docs/ui/navigation.md
//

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

/// The analyst as a small living character. Every mood is tied to something real (a run in
/// progress, a call's word, a failure) so the bird's manner never claims more than the evidence.
struct KeaBirdAvatar: View {
    enum Mood: String, CaseIterable, Identifiable {
        case idle, listening, thinking, working, bullish, cautious, celebrating, puzzled, sleeping
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        /// When the app uses it. Shown on the character sheet.
        var use: String {
            switch self {
            case .idle: "Resting state: tab bar, greetings."
            case .listening: "While you type to Kea."
            case .thinking: "Waiting on a reply."
            case .working: "An analysis is running."
            case .bullish: "Speaking about a Buy or Strong Buy call."
            case .cautious: "Speaking about an Avoid call or low conviction."
            case .celebrating: "A new analysis just passed its checks."
            case .puzzled: "A request failed or Kea can't answer."
            case .sleeping: "Offline: no server connected."
            }
        }
        var ring: Color {
            switch self {
            case .bullish, .celebrating: KeaSignal.strongBuy
            case .cautious: KeaSignal.avoid
            case .puzzled: KeaSignal.hold
            case .sleeping: Palette.faint
            default: AnalystStyle.edge
            }
        }
    }
    var size: CGFloat = 30
    var mood: Mood = .idle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || mood == .sleeping)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let motion = Self.motion(mood, t: t, size: size)
            ZStack {
                Circle().fill(RadialGradient(colors: [AnalystStyle.ice.opacity(mood == .sleeping ? 0.35 : 0.95), AnalystStyle.ultramarine, Color(hex: 0x040525)],
                                             center: UnitPoint(x: 0.78, y: 0.86), startRadius: 0, endRadius: size * 0.85))
                Circle().strokeBorder(mood.ring.opacity(motion.glow), lineWidth: max(1, size * 0.035))
                KeaBirdShape(showsEye: mood != .sleeping)
                    .fill(KeaBrand.ice.opacity(mood == .sleeping ? 0.7 : 1), style: FillStyle(eoFill: true))
                    .frame(width: size * 0.66, height: size * 0.66)
                    .scaleEffect(x: 1, y: motion.squash, anchor: .bottom)
                    .rotationEffect(.degrees(motion.tilt), anchor: UnitPoint(x: 0.3, y: 0.85))
                    .offset(x: -size * 0.02, y: motion.bob)
                    .shadow(color: mood.ring.opacity(0.35), radius: size * 0.08)
                accent(t: t)
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }

    private struct Motion { var bob: CGFloat; var tilt: Double; var glow: Double; var squash: CGFloat }

    private static func motion(_ mood: Mood, t: Double, size: CGFloat) -> Motion {
        switch mood {
        case .idle: return .init(bob: sin(t * 1.6) * size * 0.025, tilt: sin(t * 0.9) * 2, glow: 0.35, squash: 1)
        case .listening: return .init(bob: 0, tilt: -8 + sin(t * 1.2) * 1.5, glow: 0.55, squash: 1)
        case .thinking: return .init(bob: sin(t * 3.2) * size * 0.02, tilt: sin(t * 4.2) * 7, glow: 0.45, squash: 1)
        case .working: return .init(bob: sin(t * 3.2) * size * 0.02, tilt: sin(t * 1.3) * 3, glow: 0.55 + 0.35 * sin(t * 2.4), squash: 1)
        case .bullish: return .init(bob: -abs(sin(t * 2.6)) * size * 0.05, tilt: -4, glow: 0.7, squash: 1)
        case .cautious: return .init(bob: size * 0.02, tilt: 9, glow: 0.65, squash: 0.94)
        case .celebrating:
            let hop = abs(sin(t * 4.0))
            return .init(bob: -hop * size * 0.08, tilt: sin(t * 4.0) * 6, glow: 0.9, squash: 1 - (1 - hop) * 0.06)
        case .puzzled: return .init(bob: 0, tilt: 14 + sin(t * 2) * 2, glow: 0.5, squash: 1)
        case .sleeping: return .init(bob: size * 0.03, tilt: 18, glow: 0.25, squash: 0.92)
        }
    }

    @ViewBuilder private func accent(t: Double) -> some View {
        let glyph: String? = switch mood {
        case .bullish: "arrow.up.right"
        case .cautious: "exclamationmark"
        case .celebrating: "sparkles"
        case .puzzled: "questionmark"
        case .sleeping: "zzz"
        case .listening: "ellipsis"
        default: nil
        }
        if let glyph, size >= 28 {
            Image(systemName: glyph)
                .font(.system(size: size * 0.2, weight: .bold))
                .foregroundStyle(mood == .sleeping || mood == .listening ? KeaBrand.welcomeMuted : mood.ring)
                .padding(size * 0.05)
                .background(Circle().fill(Color(hex: 0x040525)))
                .offset(x: size * 0.36, y: -size * 0.36)
                .opacity(mood == .celebrating ? 0.6 + 0.4 * sin(t * 5) : 1)
        }
    }
}

/// Every mood side by side, at chat and hero sizes. Debug builds open it from Settings; it is
/// also the source for the brand sheet's screenshots.
struct KeaCharacterSheet: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Kea, the analyst").font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
                    Text("A kea is a clever, curious alpine parrot. Kea the analyst is warm and direct, and its manner always matches the evidence: it never looks more confident than the call.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack { Spacer(); KeaBirdAvatar(size: 120, mood: .idle); Spacer() }
                    .padding(.vertical, 18)
                    .keaFluidField(cornerRadius: 22)
                Text("THE RESEARCH TEAM").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    ForEach(KeaPersona.allCases) { persona in
                        VStack(spacing: 8) {
                            KeaPersonaAvatar(persona: persona, size: 64)
                            Text(persona.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(persona.job).font(.kea(.caption2)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 170, alignment: .top)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                Text("MOODS").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    ForEach(KeaBirdAvatar.Mood.allCases) { mood in
                        VStack(spacing: 8) {
                            KeaBirdAvatar(size: 64, mood: mood)
                            Text(mood.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(mood.use).font(.kea(.caption2)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 170, alignment: .top)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Kea's own tab bar: flush with the canvas, one hairline, quiet labels, and the analyst raised in
/// the middle. Replaces the floating system bar, which read as a separate object on every screen.
struct KeaTabBar: View {
    /// The bar's height above the home indicator, which each tab reserves.
    static let reservedHeight: CGFloat = 74
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var analyst: AnalystDeskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    /// The bar's own copy of the selection, so only the bar animates when the tab changes.
    @State private var highlighted: AppTab?

    private struct Item: Identifiable { let tab: AppTab; let title: String; let symbol: String; var id: AppTab { tab } }
    private let leading = [Item(tab: .portfolio, title: "Portfolio", symbol: "chart.pie"), Item(tab: .today, title: "Today", symbol: "newspaper")]
    private let trailing = [Item(tab: .companies, title: "Companies", symbol: "list.bullet"), Item(tab: .settings, title: "Settings", symbol: "gearshape")]

    /// The same spring the system tab bar's glass uses to settle: quick to leave, soft to land.
    private var flow: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78, blendDuration: 0.1) }
    private var current: AppTab { highlighted ?? router.tabBarSelection }

    var body: some View {
        // One floating piece of glass, like the system bar it replaces; content flows beneath it.
        HStack(alignment: .center, spacing: 0) {
            ForEach(leading) { button($0) }
            center
            ForEach(trailing) { button($0) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background { barGlass }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .onAppear { highlighted = router.tabBarSelection }
        .onChange(of: router.tabBarSelection) { _, tab in
            withAnimation(flow) { highlighted = tab }
        }
    }

    @ViewBuilder private var barGlass: some View {
        let shape = Capsule()
        if #available(iOS 26.0, *) {
            shape.fill(Color.clear).glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        } else {
            shape.fill(.regularMaterial)
                .overlay(shape.strokeBorder(Palette.hairline.opacity(0.7), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        }
    }

    private func button(_ item: Item) -> some View {
        let selected = current == item.tab
        return Button { select(item.tab) } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .font(.system(size: 19, weight: selected ? .semibold : .regular))
                    .symbolVariant(selected ? .fill : .none)
                    .symbolEffect(.bounce.down.byLayer, options: .speed(1.4), value: selected && !reduceMotion)
                    .frame(height: 24)
                Text(item.title).font(.kea(.caption, weight: selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? Palette.ink : Palette.muted)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                if selected { SelectionLens(namespace: glass).padding(.horizontal, 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KeaTabPress())
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var center: some View {
        let selected = current == .analyst
        let working = analyst.runs.values.contains(where: \.isActive)
        let mood: KeaBirdAvatar.Mood = working ? .working : analyst.isThinking ? .thinking : analyst.deskState == .idle || analyst.desk != nil ? .idle : .sleeping
        return Button { select(.analyst) } label: {
            VStack(spacing: 3) {
                KeaBirdAvatar(size: 46, mood: mood)
                    .background {
                        if selected { SelectionLens(namespace: glass).padding(-5) }
                    }
                    .shadow(color: AnalystStyle.ultramarine.opacity(0.5), radius: 10, y: 4)
                    .scaleEffect(selected && !reduceMotion ? 1.05 : 1)
                    .offset(y: -10)
                    .padding(.bottom, -10)
                Text("Kea").font(.kea(.caption, weight: .semibold)).foregroundStyle(selected ? Palette.ink : Palette.muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeaTabPress())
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

/// The lens under the selected tab: a lighter pane of glass that slides and stretches between tabs
/// on the bar's spring (one view moved with matchedGeometryEffect, so it travels instead of fading).
private struct SelectionLens: View {
    let namespace: Namespace.ID
    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.05)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            .shadow(color: AnalystStyle.ice.opacity(0.18), radius: 8)
            .matchedGeometryEffect(id: "kea.tab.selection", in: namespace)
    }
}

/// A soft squeeze under the finger, like the system bar's glass.
private struct KeaTabPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Kea's research team: the four roles that write every call, each a variant of the same bird.
enum KeaPersona: String, CaseIterable, Identifiable {
    case lead, forensic, opposing, chair
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lead: "Lead analyst"
        case .forensic: "Forensic checker"
        case .opposing: "Opposing analyst"
        case .chair: "Chair"
        }
    }
    var job: String {
        switch self {
        case .lead: "Builds the three cases from the filings, calls and news."
        case .forensic: "Re-checks every figure and quote against the source."
        case .opposing: "Argues the other side and hunts for what the lead missed."
        case .chair: "Weighs both, settles the cases and signs the call."
        }
    }
    var badge: String {
        switch self {
        case .lead: "pencil"
        case .forensic: "magnifyingglass"
        case .opposing: "arrow.left.arrow.right"
        case .chair: "checkmark.seal.fill"
        }
    }
    var tint: Color {
        switch self {
        case .lead: AnalystStyle.ice
        case .forensic: Color(hex: 0xA5BAFF)
        case .opposing: KeaSignal.avoid
        case .chair: KeaSignal.strongBuy
        }
    }
    /// Matches a role name from the trace ("lead", "forensic checker", "opposing analyst", "chair").
    static func from(role: String) -> KeaPersona? {
        let r = role.lowercased()
        if r.contains("lead") { return .lead }
        if r.contains("forensic") || r.contains("check") { return .forensic }
        if r.contains("oppos") || r.contains("bear") { return .opposing }
        if r.contains("chair") { return .chair }
        return nil
    }
}

/// The bird avatar ringed in a persona's tint with that persona's badge in the top corner.
struct KeaPersonaAvatar: View {
    let persona: KeaPersona
    var size: CGFloat = 36
    var body: some View {
        ZStack(alignment: .topTrailing) {
            KeaBirdAvatar(size: size, mood: .idle)
                .overlay(Circle().strokeBorder(persona.tint.opacity(0.85), lineWidth: max(1.5, size * 0.04)))
            Image(systemName: persona.badge)
                .font(.system(size: size * 0.2, weight: .bold))
                .foregroundStyle(persona.tint)
                .padding(size * 0.06)
                .background(Circle().fill(Color(hex: 0x040525)))
                .offset(x: size * 0.08, y: -size * 0.06)
        }
        .accessibilityLabel(persona.title)
    }
}

/// An icon slot that takes an SF Symbol name, or "kea.bird" for Kea's own mark, so every place the
/// analyst appears uses the same bird.
struct KeaSymbol: View {
    let name: String
    var size: CGFloat = 17
    var body: some View {
        if name == "kea.bird" {
            KeaBirdShape()
                .fill(style: FillStyle(eoFill: true))
                .frame(width: size * 1.3, height: size * 1.3)
        } else {
            Image(systemName: name)
        }
    }
}

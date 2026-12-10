//
//  KeaAurora.swift
//  Kea
//
//  The animated background field used behind onboarding and the analyst (`KeaAurora`, driven by a
//  `KeaAuroraMood` per step), plus the `KeaGlass` card surface and the step-rise transition.
//  Pure drawing: no data or persistence.
//  Design: docs/ui/design-system.md
//

import SwiftUI

/// Kea's living field: saturated ultramarine, electric blue and cyan light pooling and slowly
/// swirling over near-black, after the Cosmos board. It is one continuous surface behind the whole
/// first-time experience; each step moves it to a new mood, so screens flow into each other rather
/// than cutting. iOS 18 draws a moving mesh gradient; iOS 17 draws blurred light pools on orbits.
/// Reduce Motion holds a still frame.
enum KeaAuroraMood: Equatable {
    case launch, welcome, question, picks, win, account, alerts

    /// Nine colors, row by row (top, middle, bottom), for a 3x3 mesh. The top row stays dark so
    /// headings read; the light lives low and at the edges.
    var palette: [KeaRGB] {
        typealias C = KeaRGB
        switch self {
        case .launch:
            return [C.night, C.navy, C.night, C.navy, C.ultramarine, C.navy, C.night, C.navy, C.night]
        case .welcome:
            return [C.night, C.navy, C.violetDeep, C.ultramarine, C.electric, C.violet, C.cyan, C.electric, C.ultramarine]
        case .question:
            return [C.night, C.night, C.navy, C.navy, C.ultramarine, C.violet, C.ultramarine, C.cyan, C.electric]
        case .picks:
            return [C.night, C.navy, C.night, C.violet, C.ultramarine, C.electric, C.electric, C.ultramarine, C.cyan]
        case .win:
            // Bright, but the near-white ice stays out: the footer caption sits on the bottom row.
            return [C.navy, C.ultramarine, C.violetDeep, C.violet, C.electric, C.cyan, C.cyan, C.electric, C.ultramarine]
        case .account:
            return [C.night, C.navy, C.night, C.ultramarine, C.violetDeep, C.navy, C.electric, C.cyan, C.ultramarine]
        case .alerts:
            return [C.night, C.violetDeep, C.navy, C.violet, C.ultramarine, C.electric, C.ultramarine, C.electric, C.cyan]
        }
    }
}

/// A plain color value that can be blended frame by frame.
struct KeaRGB: Equatable {
    var r: Double, g: Double, b: Double
    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255; g = Double((hex >> 8) & 0xFF) / 255; b = Double(hex & 0xFF) / 255
    }
    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    func mix(_ other: KeaRGB, _ t: Double) -> KeaRGB {
        KeaRGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    static let night = KeaRGB(0x020313)
    static let navy = KeaRGB(0x060A3A)
    static let violetDeep = KeaRGB(0x1A0B5C)
    static let violet = KeaRGB(0x4B2BE8)
    static let ultramarine = KeaRGB(0x1631E6)
    static let electric = KeaRGB(0x2F6BFF)
    static let cyan = KeaRGB(0x45D6F5)
    static let ice = KeaRGB(0xA9F1FF)
}

/// Draws the field for `mood`, cross-fading over `blendSeconds` when the mood changes. Renders at up
/// to 30 fps through a TimelineView that pauses (one fixed frame) under Reduce Motion.
struct KeaAurora: View {
    var mood: KeaAuroraMood
    /// 0 shows the launch screen's dark field; 1 the full field. Animate it to make the light arrive.
    var ignition: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var from: KeaAuroraMood = .launch
    @State private var to: KeaAuroraMood = .launch
    @State private var changedAt = Date.distantPast
    private static let blendSeconds = 1.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = reduceMotion ? 7.0 : context.date.timeIntervalSinceReferenceDate
            let raw = min(1, max(0, context.date.timeIntervalSince(changedAt) / Self.blendSeconds))
            let eased = raw * raw * (3 - 2 * raw)
            let colors = zip(from.palette, to.palette).map { a, b in
                KeaRGB.night.mix(a.mix(b, reduceMotion ? 1 : eased), ignition)
            }
            field(colors: colors, time: time)
        }
        .overlay {
            // A soft dark veil at the top keeps headings legible on the brightest moods.
            LinearGradient(stops: [.init(color: KeaRGB.night.color.opacity(0.55), location: 0),
                                   .init(color: .clear, location: 0.42)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { from = mood; to = mood; changedAt = .distantPast }
        .onChange(of: mood) { _, next in
            from = currentBlend()
            to = next
            changedAt = .now
        }
    }

    /// The mood we're visibly closest to when a new one arrives mid-blend.
    private func currentBlend() -> KeaAuroraMood {
        Date.now.timeIntervalSince(changedAt) < Self.blendSeconds / 2 ? from : to
    }

    @ViewBuilder private func field(colors: [KeaRGB], time: Double) -> some View {
        if #available(iOS 18.0, *) {
            MeshGradient(width: 3, height: 3, points: Self.points(time), colors: colors.map(\.color),
                         background: KeaRGB.night.color, smoothsColors: true)
        } else {
            KeaAuroraPools(colors: colors, time: time)
        }
    }

    /// Edge points slide along their edges and the centre orbits, so the light swirls. Periods are
    /// long (12–20 s) and out of step with each other, so it never visibly loops.
    static func points(_ t: Double) -> [SIMD2<Float>] {
        func w(_ period: Double, _ phase: Double, _ amp: Double) -> Float { Float(sin(t * 2 * .pi / period + phase) * amp) }
        let cx = 0.5 + Double(w(17, 0, 0.16)), cy = 0.56 + Double(w(13, 1.3, 0.14))
        return [
            [0, 0], [0.5 + w(19, 0.4, 0.22), 0], [1, 0],
            [0, 0.5 + w(15, 2.1, 0.2)], [Float(cx), Float(cy)], [1, 0.5 + w(12, 0.9, 0.22)],
            [0, 1], [0.5 + w(16, 3.0, 0.24), 1], [1, 1],
        ]
    }
}

/// iOS 17: the same nine colors as large blurred pools drifting on slow orbits.
private struct KeaAuroraPools: View {
    let colors: [KeaRGB]
    let time: Double

    var body: some View {
        GeometryReader { geo in
            let size = max(geo.size.width, geo.size.height)
            let points = KeaAurora.points(time)
            ZStack {
                KeaRGB.night.color
                ForEach(0..<9, id: \.self) { i in
                    Circle()
                        .fill(colors[i].color)
                        .frame(width: size * 0.75, height: size * 0.75)
                        .position(x: CGFloat(points[i].x) * geo.size.width, y: CGFloat(points[i].y) * geo.size.height)
                }
            }
            .blur(radius: size * 0.12)
        }
        .drawingGroup()
    }
}

// MARK: - Glass

/// Frosted glass over the field, with a light catch on the top-left edge. `lit` adds the cyan
/// glow used for a selected answer.
struct KeaGlass: ViewModifier {
    var cornerRadius: CGFloat = 20
    var lit = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(lit ? KeaRGB.cyan.color.opacity(0.16) : Color.white.opacity(0.04))
                }
                .environment(\.colorScheme, .dark)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(lit ? 0.85 : 0.32), Color.white.opacity(0.04),
                                                           KeaRGB.cyan.color.opacity(lit ? 0.7 : 0.12)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing),
                                   lineWidth: lit ? 1.5 : 1)
            }
            .shadow(color: KeaRGB.cyan.color.opacity(lit ? 0.45 : 0), radius: lit ? 18 : 0)
            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
    }
}

extension View {
    func keaGlass(cornerRadius: CGFloat = 20, lit: Bool = false) -> some View {
        modifier(KeaGlass(cornerRadius: cornerRadius, lit: lit))
    }
}

// MARK: - Step transition

/// Steps rise into place out of a soft blur and leave the same way, so the field seems to carry them.
private struct KeaRiseModifier: ViewModifier {
    let offset: CGFloat
    let blur: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.offset(y: offset).blur(radius: blur).opacity(opacity)
    }
}

extension AnyTransition {
    static var keaRise: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: KeaRiseModifier(offset: 28, blur: 14, opacity: 0),
                                 identity: KeaRiseModifier(offset: 0, blur: 0, opacity: 1)),
            removal: .modifier(active: KeaRiseModifier(offset: -18, blur: 10, opacity: 0),
                               identity: KeaRiseModifier(offset: 0, blur: 0, opacity: 1)))
    }
    static var keaFall: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: KeaRiseModifier(offset: -28, blur: 14, opacity: 0),
                                 identity: KeaRiseModifier(offset: 0, blur: 0, opacity: 1)),
            removal: .modifier(active: KeaRiseModifier(offset: 18, blur: 10, opacity: 0),
                               identity: KeaRiseModifier(offset: 0, blur: 0, opacity: 1)))
    }
}

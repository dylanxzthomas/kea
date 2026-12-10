//
//  KeaComponents.swift
//  Kea
//
//  Small shared UI components: the chart date-scrub modifier (`keaChartDateSelection`, backed by a
//  UIKit gesture surface so horizontal scrubs don't steal vertical scrolling), `KeaGlanceCard` and
//  `KeaGlanceRail`. UIKit-only (wrapped in `#if canImport(UIKit)`).
//  Design: docs/ui/design-system.md
//

#if canImport(UIKit)
import Charts
import SwiftUI
import UIKit

extension View {
    /// Tap a date or scrub horizontally without taking vertical swipes away from the page.
    func keaChartDateSelection(_ selection: Binding<Date?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    let plot = geometry[plotFrame]
                    ChartScrubSurface { x in
                        selection.wrappedValue = proxy.value(atX: min(max(x, 0), plot.width), as: Date.self)
                    }
                    .frame(width: plot.width, height: plot.height)
                    .position(x: plot.midX, y: plot.midY)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

/// A clear UIView with a one-finger pan and a tap recognizer. The pan only begins when the gesture is
/// more horizontal than vertical, so the enclosing ScrollView keeps vertical swipes.
private struct ChartScrubSurface: UIViewRepresentable {
    let select: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(select: select) }

    func makeUIView(context: Context) -> UIView {
        let surface = UIView()
        surface.backgroundColor = .clear
        let handler = context.coordinator
        let pan = UIPanGestureRecognizer(target: handler, action: #selector(Coordinator.scrub(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = handler
        surface.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: handler, action: #selector(Coordinator.tap(_:)))
        surface.addGestureRecognizer(tap)
        return surface
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.select = select
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var select: (CGFloat) -> Void

        init(select: @escaping (CGFloat) -> Void) {
            self.select = select
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        @objc func scrub(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began || pan.state == .changed {
                select(pan.location(in: pan.view).x)
            }
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            select(tap.location(in: tap.view).x)
        }
    }
}

/// A compact shortcut card (the reference home's glance cards, the Cosmos board's small bento tiles):
/// an icon, a title and what it opens. It shows no figure of its own.
struct KeaGlanceCard: View {
    let title: String
    let detail: Text
    let symbol: String
    let width: CGFloat
    let action: () -> Void

    init(title: String, detail: String, symbol: String, width: CGFloat = 150, action: @escaping () -> Void) {
        self.init(title: title, detail: Text(detail), symbol: symbol, width: width, action: action)
    }

    init(title: String, detail: Text, symbol: String, width: CGFloat = 150, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.width = width
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                KeaSymbol(name: symbol, size: 16).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(height: 22, alignment: .leading)   // one icon slot, so titles share a baseline
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    detail.font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: width, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background { shape.fill(Palette.surface) }
            .overlay { shape.strokeBorder(Palette.raised, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// A horizontal rail of glance cards that bleeds past the page edge, signalling it scrolls.
struct KeaGlanceRail<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Equal heights, content from the top, however the titles and details wrap.
            HStack(alignment: .top, spacing: 10) { content }
                .fixedSize(horizontal: false, vertical: true)
        }
        .scrollClipDisabled()
    }
}
#endif

//
//  AnalyticsScreenTracking.swift
//  Kea
//
//  The `.trackScreen(_:)` view modifier: records `$screen` on appear and `screen_viewed` with
//  visible seconds on disappear, pausing while the app is backgrounded. Also keeps
//  `KeaScreenContext` current for taps and feedback.
//  Design: docs/design/accounts-analytics-growth.md
//

import SwiftUI

/// Reports a screen when it appears (`$screen`) and its visible time when it leaves
/// (`screen_viewed` with `seconds`). Time pauses while the app is in the background.
private struct ScreenTracking: ViewModifier {
    let name: String
    let properties: [String: AnalyticsValue]
    @Environment(\.scenePhase) private var scenePhase
    @State private var timer = ScreenTimer()
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                visible = true
                KeaScreenContext.enter(name)
                KeaAnalytics.shared.screen(name, properties)
                timer.start(at: .now)
            }
            .onDisappear {
                visible = false
                KeaScreenContext.leave(name)
                report()
            }
            .onChange(of: scenePhase) { _, phase in
                guard visible else { return }
                if phase == .active { timer.start(at: .now) } else { timer.pause(at: .now) }
            }
    }

    private func report() {
        let seconds = timer.stop(at: .now)
        guard seconds >= 0.5 else { return }
        var props = properties
        props["screen"] = .string(name)
        props["seconds"] = .number(seconds)
        KeaAnalytics.shared.track("screen_viewed", props)
    }
}

extension View {
    /// Tracks this screen's appearances and visible time, e.g. `.trackScreen("memo", ["ticker": "NVDA"])`.
    func trackScreen(_ name: String, _ properties: [String: AnalyticsValue] = [:]) -> some View {
        modifier(ScreenTracking(name: name, properties: properties))
    }
}

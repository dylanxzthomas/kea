//
//  AnalyticsTaps.swift
//  Kea
//
//  Shared names for tracked taps (`KeaTap`) and the screen currently in front
//  (`KeaScreenContext`). Tap events carry `button_name` and `screen`; some also record activation
//  milestones in KeaActivation.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

/// Which screen is in front, for feedback reports and event context. The most recent appearance wins.
@MainActor
enum KeaScreenContext {
    private static var stack: [String] = []
    static var current: String { stack.last ?? "unknown" }
    static func enter(_ name: String) { stack.removeAll { $0 == name }; stack.append(name) }
    static func leave(_ name: String) { stack.removeAll { $0 == name } }
}

/// Named taps on calls to action. One vocabulary, so funnels and heatmaps line up.
enum KeaTap: String {
    case analyze, askKea = "ask_kea", openMemo = "open_memo", openSources = "open_sources", scanNews = "scan_news",
         follow, unfollow, shareInvite = "share_invite", openTrace = "open_trace", openLens = "open_lens",
         openAllCalls = "open_all_calls", reportProblem = "report_problem"

    @MainActor
    func log(_ properties: [String: AnalyticsValue] = [:]) {
        var props = properties
        props["button_name"] = .string(rawValue)
        props["screen"] = .string(KeaScreenContext.current)
        KeaAnalytics.shared.track(rawValue, props)
        switch self {
        case .openMemo: KeaActivation.record(.openedMemo, properties)
        case .askKea: KeaActivation.record(.askedKea, properties)
        case .analyze: KeaActivation.record(.requestedAnalysis, properties)
        default: break
        }
    }
}

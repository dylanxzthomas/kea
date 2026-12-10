//
//  KeaActivation.swift
//  Kea
//
//  Retention and activation analytics: `KeaSession` sends `app_opened` and `app_backgrounded` and
//  measures launch time; `KeaActivation` sends `core_action` every time and `activated` once per
//  install. Dates are kept in UserDefaults (`kea.analytics.*`).
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation
import os

/// App opens and session length: the events retention is measured on. Every foreground fires
/// `app_opened` (with how long since install and since the last open); every background fires
/// `app_backgrounded` with the session length. Stored dates stay on this iPhone.
@MainActor
enum KeaSession {
    private static let installKey = "kea.analytics.installedAt"
    private static let lastOpenKey = "kea.analytics.lastOpenedAt"
    private static let openCountKey = "kea.analytics.openCount"
    private static var startedAt: Date?
    private static var launchReported = false
    /// Set by the notification delegate just before the app comes forward, so the open is attributed.
    static var pendingSource: String?
    /// Set once providers are registered at launch, so the first open isn't sent to nobody.
    static var analyticsReady = false

    /// When the process started, from the kernel, so launch time covers dyld and static init too.
    static let processStart: Date? = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }()
    /// Milliseconds from process start to Kea's first drawn frame, set once.
    private(set) static var launchMilliseconds: Double?
    private static let log = Logger(subsystem: "com.dylanszeto.kea", category: "launch")

    /// Call from the first view's onAppear.
    static func markFirstFrame(_ label: String, now: Date = .now) {
        guard let start = processStart else { return }
        let ms = (now.timeIntervalSince(start) * 1000).rounded()
        log.notice("launch \(label, privacy: .public) \(ms, privacy: .public) ms")
        if label == "first_frame", launchMilliseconds == nil { launchMilliseconds = ms }
    }

    /// Starts a session and sends `app_opened` with first-open, open count, days since install,
    /// hours since the last open, source and (once) launch milliseconds. Ignored until analytics is
    /// ready or while a session is already running.
    static func didBecomeActive(now: Date = .now, defaults: UserDefaults = .standard) {
        guard analyticsReady, startedAt == nil else { return }
        startedAt = now
        let installed = defaults.object(forKey: installKey) as? Date
        if installed == nil { defaults.set(now, forKey: installKey) }
        let last = defaults.object(forKey: lastOpenKey) as? Date
        let count = defaults.integer(forKey: openCountKey) + 1
        defaults.set(count, forKey: openCountKey)
        defaults.set(now, forKey: lastOpenKey)
        var properties: [String: AnalyticsValue] = [
            "is_first_open": .bool(installed == nil),
            "open_count": .number(Double(count)),
            "days_since_install": .number(Double(days(from: installed ?? now, to: now))),
            "source": .string(pendingSource ?? "direct"),
        ]
        if !launchReported, let ms = launchMilliseconds {
            properties["launch_ms"] = .number(ms)
            launchReported = true
        }
        if let last { properties["hours_since_last_open"] = .number((now.timeIntervalSince(last) / 360).rounded() / 10) }
        pendingSource = nil
        KeaAnalytics.shared.track("app_opened", properties)
    }

    /// Ends the session, sends `app_backgrounded` with its length and flushes analytics.
    static func didEnterBackground(now: Date = .now) {
        guard let started = startedAt else { return }
        startedAt = nil
        KeaAnalytics.shared.track("app_backgrounded", ["session_seconds": .number(now.timeIntervalSince(started).rounded())])
        KeaAnalytics.shared.flush()
    }

    /// Calendar days since the first recorded open.
    static func daysSinceInstall(now: Date = .now, defaults: UserDefaults = .standard) -> Int {
        days(from: (defaults.object(forKey: installKey) as? Date) ?? now, to: now)
    }

    private static func days(from start: Date, to end: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
    }
}

/// Activation: the first time someone gets real value from Kea (opens a memo, asks Kea a question,
/// asks for a new analysis). `activated` fires once per install; `core_action` fires every time, so
/// the "came back and did something" retention curve is measurable too.
@MainActor
enum KeaActivation {
    enum Trigger: String { case openedMemo = "opened_memo", askedKea = "asked_kea", requestedAnalysis = "requested_analysis" }
    private static let activatedKey = "kea.analytics.activatedAt"
    /// Set by the app to tell Supabase the referral activated (kept out of this file so it stays Foundation-only).
    static var afterFirstActivation: (() -> Void)?

    /// Sends `core_action`; the first time on this install also sends `activated` and calls
    /// `afterFirstActivation`.
    static func record(_ trigger: Trigger, _ properties: [String: AnalyticsValue] = [:], defaults: UserDefaults = .standard) {
        var props = properties
        props["trigger"] = .string(trigger.rawValue)
        props["days_since_install"] = .number(Double(KeaSession.daysSinceInstall(defaults: defaults)))
        KeaAnalytics.shared.track("core_action", props)
        guard defaults.object(forKey: activatedKey) == nil else { return }
        defaults.set(Date.now, forKey: activatedKey)
        KeaAnalytics.shared.track("activated", props)
        afterFirstActivation?()
    }
}


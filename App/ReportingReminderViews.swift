//
//  ReportingReminderViews.swift
//  Kea
//
//  Local reminders for upcoming earnings/reporting events from the earnings calendar. `ReportingReminder`
//  builds and parses notification requests (ids prefixed `kea.reporting.v1:`); `ReportingReminderStore`
//  tracks authorization and pending reminders through `ReportingReminderCenter` (UNUserNotificationCenter
//  in the app, a fake in checks); `ReportingReminderControl` is the remind-me button on an event page.
//  A tapped reminder opens the event through KeaApp's notification delegate.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import Foundation
import Combine

// MARK: - Model

/// One on-device reminder for a verified, future reporting event shown in the earnings calendar.
///
/// The reminder is a local notification only. Kea never sends it remotely, never re-reads a
/// schedule in the background, and never books anything. The issuer can move an event after
/// publication, so the control keeps the issuer's source in view.
enum ReportingReminder {
    /// Prefix that scopes every Kea reporting reminder in the app's notification store.
    static let prefix = "kea.reporting.v1:"
    /// Minimum lead between scheduling and the reminder firing.
    static let margin: TimeInterval = 60

    enum Lead: Int, CaseIterable, Identifiable {
        case atEvent = 0, oneHour = 3_600, oneDay = 86_400
        var id: Int { rawValue }
        var interval: TimeInterval { TimeInterval(rawValue) }
        var label: String {
            switch self {
            case .atEvent: return "At the listed time"
            case .oneHour: return "1 hour before"
            case .oneDay: return "1 day before"
            }
        }
    }

    enum Eligibility: Equatable {
        case eligible
        /// Fictional calendar or a sample event id.
        case sample
        /// Already reported (release or filing), not a scheduled date.
        case notUpcoming
        /// No original issuer https source to check the schedule against.
        case unverified
        /// The event time has passed or is too close for any reminder.
        case past
        /// Symbol or event id can't form a safe identifier.
        case invalidIdentity
    }

    static func eligibility(_ event: EarningsCalendarEvent, sample: Bool, now: Date) -> Eligibility {
        if sample || event.id.hasPrefix("sample-") { return .sample }
        guard event.kind.isUpcoming else { return .notUpcoming }
        guard event.scheduleIsCurrent, event.scheduleCheckedAt.map({ now.timeIntervalSince($0) < 31 * 60 }) ?? true,
              let source = event.source, source.scheme == "https", let host = source.host, host.contains("."),
              source.user == nil, source.password == nil else { return .unverified }
        guard identifier(symbol: event.symbol, eventID: event.id) != nil else { return .invalidIdentity }
        guard !leads(for: event, now: now).isEmpty else { return .past }
        return .eligible
    }

    /// Reminder times that are still at least a minute in the future.
    static func leads(for event: EarningsCalendarEvent, now: Date) -> [Lead] {
        Lead.allCases.filter { fireDate(for: event, lead: $0) > now.addingTimeInterval(margin) }
    }

    /// The event's fixed instant minus the lead. Independent of the device time zone.
    static func fireDate(for event: EarningsCalendarEvent, lead: Lead) -> Date { event.date.addingTimeInterval(-lead.interval) }

    /// Exact symbol and event identity only.
    static func identifier(symbol: String, eventID: String) -> String? {
        guard symbol.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil,
              !eventID.isEmpty, eventID.count <= 200,
              !eventID.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return "\(prefix)\(symbol):\(eventID)"
    }

    /// The app routing context carried by the notification: exact symbol and event id, nothing else.
    static func routing(symbol: String, eventID: String) -> [String: String] {
        ["kea.route": "reporting-event.v1", "symbol": symbol, "eventId": eventID]
    }

    /// A reminder carries the issuer's listing at the time it was scheduled. Once the time
    /// passes, an upcoming-only feed may no longer include the event.
    struct Snapshot: Codable, Hashable {
        let symbol: String
        let eventID: String
        let kind: EarningsCalendarEvent.Kind
        let date: Date
        let source: URL
        let name: String?
        let periodEnd: String?
        let fiscalPeriod: String?

        init?(_ event: EarningsCalendarEvent) {
            guard let source = event.source else { return nil }
            symbol = event.symbol
            eventID = event.id
            kind = event.kind
            date = event.date
            self.source = source
            name = event.name
            periodEnd = event.periodEnd
            fiscalPeriod = event.fiscalPeriod
            guard valid else { return nil }
        }

        private var valid: Bool {
            let issuer = IssuerCalendarReceipt.sourcesBySymbol[symbol].flatMap(URL.init(string:))
            return kind.isUpcoming && !eventID.hasPrefix("sample-")
                && ReportingReminder.identifier(symbol: symbol, eventID: eventID) != nil
                && date.timeIntervalSince1970.isFinite
                && source.scheme == "https" && issuer?.host != nil && source.host == issuer?.host
                && source.user == nil && source.password == nil && source.port == nil
                && source.absoluteString.utf8.count <= 500
                && [name, fiscalPeriod].compactMap { $0 }.allSatisfy {
                    !$0.isEmpty && $0.count <= 120 && !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
                }
                && (periodEnd.map { $0.count == 10 && OwnerFilingCheckValidator.timestamp($0, dateAllowed: true) != nil } ?? true)
        }

        var event: EarningsCalendarEvent? {
            guard valid else { return nil }
            return .init(id: eventID, symbol: symbol, date: date, kind: kind, periodEnd: periodEnd, source: source,
                         fiscalPeriod: fiscalPeriod, name: name, scheduleIsCurrent: false)
        }
    }

    private static func routing(_ event: EarningsCalendarEvent) -> [String: String] {
        var info = routing(symbol: event.symbol, eventID: event.id)
        if let snapshot = Snapshot(event), let data = try? ResearchFileStore.encoder.encode(snapshot), data.count <= 2_048 {
            info["kea.route"] = "reporting-event.v2"
            info["snapshot"] = String(decoding: data, as: UTF8.self)
        }
        return info
    }

    /// Reads a routing context back from a notification response, or nil if it isn't a Kea reminder.
    static func route(from userInfo: [AnyHashable: Any]) -> (symbol: String, eventID: String, snapshot: Snapshot?)? {
        guard let symbol = userInfo["symbol"] as? String, let eventID = userInfo["eventId"] as? String,
              identifier(symbol: symbol, eventID: eventID) != nil else { return nil }
        switch userInfo["kea.route"] as? String {
        case "reporting-event.v1" where userInfo.count == 3:
            return (symbol, eventID, nil)
        case "reporting-event.v2" where userInfo.count == 4:
            guard let content = userInfo["snapshot"] as? String, content.utf8.count <= 2_048,
                  let snapshot = try? ResearchFileStore.decoder.decode(Snapshot.self, from: Data(content.utf8)),
                  snapshot.symbol == symbol, snapshot.eventID == eventID, snapshot.event != nil else { return nil }
            return (symbol, eventID, snapshot)
        default:
            return nil
        }
    }

    /// Calendar trigger components pinned to UTC, so a later time-zone change still fires at the
    /// same moment rather than at the same wall-clock time.
    static func triggerComponents(for date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return components
    }

    static func request(for event: EarningsCalendarEvent, lead: Lead, now: Date, timeZone: TimeZone = .autoupdatingCurrent,
                        locale: Locale = .current) -> Request? {
        guard eligibility(event, sample: false, now: now) == .eligible, leads(for: event, now: now).contains(lead),
              let identifier = identifier(symbol: event.symbol, eventID: event.id) else { return nil }
        let listed = event.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)
            .timeZone(.specificName(.short)))
        let host = event.source?.host ?? "the issuer"
        return Request(identifier: identifier, title: "\(event.symbol) · \(event.title)",
                       body: "Listed for \(listed). The issuer can move this date; check \(host).",
                       fireDate: fireDate(for: event, lead: lead),
                       userInfo: routing(event))
    }

    struct Request: Equatable {
        let identifier: String
        let title: String
        let body: String
        let fireDate: Date
        let userInfo: [String: String]
    }

    /// A reminder read back from the system's pending store.
    struct Pending: Equatable {
        let identifier: String
        /// Nil when the system has no future trigger date (fired or expired).
        let fireDate: Date?
    }

    enum Status: Equatable {
        case none
        case scheduled(Lead, Date)
        /// A reminder exists but no longer lines up with the event's listed time.
        case moved(Date)
        /// The reminder's time has passed and it will not fire again.
        case expired
    }

    static func status(of event: EarningsCalendarEvent, pending: [Pending], now: Date) -> Status {
        guard let id = identifier(symbol: event.symbol, eventID: event.id),
              let match = pending.first(where: { $0.identifier == id }) else { return .none }
        guard let fire = match.fireDate, fire > now else { return .expired }
        if let lead = Lead.allCases.first(where: { abs(fireDate(for: event, lead: $0).timeIntervalSince(fire)) < 1 }) {
            return .scheduled(lead, fire)
        }
        return .moved(fire)
    }

    /// Kea reminders whose event is no longer among the given verified upcoming events,
    /// for example after the issuer moved a date and the event id changed.
    static func orphans(pending: [Pending], events: [EarningsCalendarEvent], now: Date) -> [Pending] {
        let current = Set(events.filter { eligibility($0, sample: false, now: now) != .sample && $0.kind.isUpcoming }
            .compactMap { identifier(symbol: $0.symbol, eventID: $0.id) })
        return pending.filter { $0.identifier.hasPrefix(prefix) && !current.contains($0.identifier) }
    }
}

// MARK: - Notification store

/// Notification permission as the reminder flow needs it.
enum ReportingReminderAuthorization: Equatable { case notDetermined, denied, allowed }

/// The system notification store, or a fake in checks.
protocol ReportingReminderCenter: AnyObject {
    func authorization() async -> ReportingReminderAuthorization
    /// Shows the system prompt. Only ever called from an explicit user action.
    func requestAuthorization() async throws -> Bool
    func pending() async -> [ReportingReminder.Pending]
    func add(_ request: ReportingReminder.Request) async throws
    func remove(_ identifiers: [String]) async
}

/// Pending reminders, permission state and per-event problems for the reminder controls.
@MainActor
final class ReportingReminderStore: ObservableObject {
    enum Problem: Equatable { case denied, failed, ineligible }

    @Published private(set) var pending: [ReportingReminder.Pending] = []
    @Published private(set) var authorization: ReportingReminderAuthorization?
    @Published private(set) var loaded = false
    @Published private(set) var problems: [String: Problem] = [:]
    @Published private(set) var working: Set<String> = []

    private let center: ReportingReminderCenter
    private let clock: () -> Date

    init(center: ReportingReminderCenter, clock: @escaping () -> Date = Date.init) {
        self.center = center
        self.clock = clock
    }

    /// Reads actual pending status from the system store. Safe at launch: never prompts.
    func refresh() async {
        let status = await center.authorization()
        let requests = await center.pending()
        authorization = status
        pending = requests.filter { $0.identifier.hasPrefix(ReportingReminder.prefix) }
        loaded = true
    }

    func status(of event: EarningsCalendarEvent) -> ReportingReminder.Status {
        ReportingReminder.status(of: event, pending: pending, now: clock())
    }

    /// Schedules (or replaces) the one reminder for this event. Asks for permission only here.
    @discardableResult
    func schedule(_ event: EarningsCalendarEvent, lead: ReportingReminder.Lead, sample: Bool,
                  timeZone: TimeZone = .autoupdatingCurrent, locale: Locale = .current) async -> Bool {
        guard let id = ReportingReminder.identifier(symbol: event.symbol, eventID: event.id), !working.contains(id) else { return false }
        working.insert(id)
        defer { working.remove(id) }
        problems[id] = nil
        let started = clock()
        guard ReportingReminder.eligibility(event, sample: sample, now: started) == .eligible,
              ReportingReminder.leads(for: event, now: started).contains(lead) else {
            problems[id] = .ineligible
            return false
        }
        var status = await center.authorization()
        if status == .notDetermined {
            status = ((try? await center.requestAuthorization()) ?? false) ? .allowed : .denied
        }
        authorization = status
        guard status == .allowed else { problems[id] = .denied; return false }
        // Both the verification and the requested time can expire during permission.
        guard let request = ReportingReminder.request(for: event, lead: lead, now: clock(), timeZone: timeZone, locale: locale) else {
            problems[id] = .ineligible
            await refresh()
            return false
        }
        do {
            try await center.add(request)
        } catch {
            problems[id] = .failed
            await refresh()
            return false
        }
        await refresh()
        return true
    }

    func cancel(_ event: EarningsCalendarEvent) async {
        guard let id = ReportingReminder.identifier(symbol: event.symbol, eventID: event.id) else { return }
        await cancel(identifiers: [id])
    }

    func cancel(identifiers: [String]) async {
        let scoped = identifiers.filter { $0.hasPrefix(ReportingReminder.prefix) }
        guard !scoped.isEmpty else { return }
        await center.remove(scoped)
        for id in scoped { problems[id] = nil }
        await refresh()
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import UserNotifications

// MARK: - System adapter

/// `ReportingReminderCenter` backed by UNUserNotificationCenter.
final class SystemReportingReminderCenter: ReportingReminderCenter {
    private let center = UNUserNotificationCenter.current()

    func authorization() async -> ReportingReminderAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        default: return .allowed
        }
    }

    func requestAuthorization() async throws -> Bool { try await center.requestAuthorization(options: [.alert, .sound]) }

    func pending() async -> [ReportingReminder.Pending] {
        await center.pendingNotificationRequests().compactMap { request in
            guard request.identifier.hasPrefix(ReportingReminder.prefix) else { return nil }
            return .init(identifier: request.identifier, fireDate: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate())
        }
    }

    func add(_ request: ReportingReminder.Request) async throws {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.sound = .default
        content.threadIdentifier = "kea.reporting"
        content.userInfo = request.userInfo
        let trigger = UNCalendarNotificationTrigger(dateMatching: ReportingReminder.triggerComponents(for: request.fireDate), repeats: false)
        try await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
    }

    func remove(_ identifiers: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

extension ReportingReminderStore {
    static let shared = ReportingReminderStore(center: SystemReportingReminderCenter())
}

// MARK: - Control

/// Embeds under one calendar event row. Shows nothing for sample or already-reported events.
struct ReportingReminderControl: View {
    let event: EarningsCalendarEvent
    let sample: Bool
    /// Pass false where the row already links the issuer source.
    var showsSource = true
    @ObservedObject var store: ReportingReminderStore = .shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @State private var zoneChange = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let eligibility = ReportingReminder.eligibility(event, sample: sample, now: clock.date)
            if eligibility == .eligible || (store.status(of: event) != .none && eligibility != .sample) {
                content(now: clock.date, eligible: eligibility == .eligible)
                    .id(zoneChange)
            }
        }
        .task { await store.refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await store.refresh() } } }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in zoneChange += 1 }
    }

    private var identifier: String { ReportingReminder.identifier(symbol: event.symbol, eventID: event.id) ?? "" }

    @ViewBuilder private func content(now: Date, eligible: Bool) -> some View {
        let status = store.status(of: event)
        let busy = store.working.contains(identifier)
        VStack(alignment: .leading, spacing: 6) {
            switch status {
            case .scheduled(let lead, let fire):
                Label("Reminder \(moment(fire))", systemImage: "bell.fill")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("\(lead.label) the \(event.kind.rawValue.lowercased()) listed for \(moment(event.date)).")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                removeButton(busy)
            case .moved(let fire):
                Label("Reminder \(moment(fire)) no longer matches", systemImage: "bell.badge")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.caution)
                Text("The \(event.kind.rawValue.lowercased()) is now listed for \(moment(event.date)).")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                HStack(spacing: 16) {
                    if eligible { leadMenu(now: now, title: "Update reminder", busy: busy) }
                    removeButton(busy)
                }
            case .expired:
                Text("The reminder time has passed.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                removeButton(busy)
            case .none:
                if eligible { leadMenu(now: now, title: "Remind me", busy: busy) }
            }
            problem
            if showsSource, let source = event.source {
                SafariLinkButton(title: "Check the issuer schedule", url: source, prominent: false)
            } else if status != .none {
                Text("The issuer can move this date. Check its source before relying on the reminder.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 2)
    }

    private func leadMenu(now: Date, title: String, busy: Bool) -> some View {
        Menu {
            Section("On this iPhone, for the time listed now") {
                ForEach(ReportingReminder.leads(for: event, now: now)) { lead in
                    Button("\(lead.label) · \(moment(ReportingReminder.fireDate(for: event, lead: lead)))") {
                        Task { await store.schedule(event, lead: lead, sample: sample, locale: locale) }
                    }
                }
            }
        } label: {
            Label(busy ? "Setting reminder…" : title, systemImage: "bell")
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44, alignment: .leading)
        }
        .disabled(busy)
        .accessibilityHint("Schedules one local notification for \(event.symbol) \(event.kind.rawValue)")
    }

    private func removeButton(_ busy: Bool) -> some View {
        Button("Remove reminder", role: .destructive) { Task { await store.cancel(event) } }
            .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44, alignment: .leading).disabled(busy)
    }

    @ViewBuilder private var problem: some View {
        switch store.problems[identifier] {
        case .denied:
            Text("Notifications are off for Kea, so no reminder was set.").font(.kea(.caption)).foregroundStyle(Palette.caution)
            if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("Open notification settings", destination: settings).font(.kea(.caption, weight: .semibold))
            }
        case .failed:
            Text("The reminder couldn’t be set. Try again.").font(.kea(.caption)).foregroundStyle(Palette.caution)
        case .ineligible:
            Text("Check the latest issuer schedule and choose a future reminder time.")
                .font(.kea(.caption)).foregroundStyle(Palette.caution)
        case nil:
            EmptyView()
        }
    }

    /// Precise local date and time with the current zone name, re-rendered when the zone changes.
    private func moment(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: .autoupdatingCurrent)
            .weekday(.abbreviated).timeZone(.specificName(.short)))
    }
}

/// Optional calendar-level cleanup for reminders whose event the issuer moved or removed.
struct ReportingReminderCleanup: View {
    let events: [EarningsCalendarEvent]
    let sample: Bool
    @ObservedObject var store: ReportingReminderStore = .shared

    var body: some View {
        let orphans = ReportingReminder.orphans(pending: store.pending, events: events, now: Date())
        if !sample, store.loaded, !orphans.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(orphans.count == 1 ? "1 reminder is for an event no longer listed." : "\(orphans.count) reminders are for events no longer listed.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                Button("Remove \(orphans.count == 1 ? "it" : "them")", role: .destructive) {
                    Task { await store.cancel(identifiers: orphans.map(\.identifier)) }
                }.font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44, alignment: .leading)
            }
        }
    }
}
#endif

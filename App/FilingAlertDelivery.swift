import Foundation

/// Local filing notifications. Kea notices a new eligible filing only when it reads the private
/// filing monitor on this iPhone; there is no push service or background refresh. The first read for
/// an origin, and for each newly followed issuer, records the current filings quietly.
enum FilingAlert {
    static let prefix = "kea.filing.v1:"
    static let route = "filing-update.v1"
    /// Newly seen filings published earlier than this are recorded quietly, never announced.
    static let freshness: TimeInterval = 7 * 86_400
    /// Remembered filing identities. The monitor returns at most 100 items per read.
    static let capacity = 400

    enum Kind: String, Codable, Equatable, CaseIterable, Identifiable {
        case earningsRelease, quarterlyReport, annualReport, monthlyRevenue
        var id: Self { self }
        /// The topic as the reader chooses it.
        var topic: String {
            switch self {
            case .earningsRelease: "Earnings releases"
            case .quarterlyReport: "Quarterly reports"
            case .annualReport: "Annual reports"
            case .monthlyRevenue: "Monthly revenue reports"
            }
        }
        var forms: String {
            switch self {
            case .earningsRelease: "8-K earnings release"
            case .quarterlyReport: "10-Q"
            case .annualReport: "10-K, 20-F"
            case .monthlyRevenue: "TSMC 6-K"
            }
        }
        var label: String {
            switch self {
            case .earningsRelease: "Earnings release"
            case .quarterlyReport: "Quarterly report"
            case .annualReport: "Annual report"
            case .monthlyRevenue: "Monthly revenue report"
            }
        }
    }

    /// Designated filing types only: an 8-K the monitor labels an earnings release, original 10-Q,
    /// 10-K and 20-F periodic reports, and TSMC's verified monthly revenue 6-K. Amendments,
    /// other current reports and offering documents never notify.
    static func kind(of item: OwnerFilingWatch.Item, now: Date) -> Kind? {
        switch item.form {
        case "8-K": item.noticeKind == .earningsRelease ? .earningsRelease : nil
        case "10-Q": .quarterlyReport
        case "10-K", "20-F": .annualReport
        case "6-K": item.verifiedMonthlyRevenue(now: now) != nil ? .monthlyRevenue : nil
        default: nil
        }
    }

    /// Which filing types may notify. Stored apart from the on/off setting and the filing record.
    /// No saved value means every type, so readers from before topics keep all four.
    enum Topics {
        static let key = "kea.filingAlerts.topics.v1"
        static let all = Set(Kind.allCases)

        /// Unknown names are ignored; unreadable data keeps every type rather than silencing alerts.
        static func decode(_ data: Data?) -> Set<Kind> {
            guard let data, let names = try? JSONDecoder().decode([String].self, from: data) else { return all }
            return Set(names.compactMap(Kind.init(rawValue:)))
        }

        static func encode(_ topics: Set<Kind>) -> Data? {
            try? JSONEncoder().encode(Kind.allCases.filter(topics.contains).map(\.rawValue))
        }
    }

    /// `sec:<10-digit CIK>:<accession>`; the SEC issuer and accession, never the share-class ticker.
    static func issuer(of eventID: String) -> String? {
        let parts = eventID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "sec",
              parts[1].range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil,
              parts[2].range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil else { return nil }
        return String(parts[1])
    }

    /// One identifier per issuer filing, so a retry or a second share class replaces rather than repeats.
    static func identifier(eventID: String) -> String { prefix + eventID }

    static func routing(symbol: String, eventID: String) -> [String: String] {
        ["kea.route": route, "symbol": symbol, "eventId": eventID]
    }

    /// For the root notification delegate: the exact Filing update to open, or nil for anything else.
    static func route(from userInfo: [AnyHashable: Any]) -> (symbol: String, eventID: String)? {
        guard userInfo.count == 3, userInfo["kea.route"] as? String == route,
              let symbol = userInfo["symbol"] as? String, let eventID = userInfo["eventId"] as? String,
              symbol.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil,
              issuer(of: eventID) != nil else { return nil }
        return (symbol, eventID)
    }

    struct Notice: Equatable {
        let identifier: String
        let title: String
        let body: String
        let userInfo: [String: String]
        let eventID: String
    }

    static func notice(for entry: Baseline.Entry, timeZone: TimeZone = .current, locale: Locale = .current) -> Notice {
        let published = OwnerFilingCheckValidator.timestamp(entry.publishedAt, dateAllowed: true)
        var style = Date.FormatStyle(date: .abbreviated, time: entry.publishedAt.count == 10 ? .omitted : .shortened)
        style.timeZone = entry.publishedAt.count == 10 ? TimeZone(secondsFromGMT: 0)! : timeZone
        let day = published.map { $0.formatted(style.locale(locale)) } ?? entry.publishedAt
        let label = entry.kind?.label ?? "Filing"
        return Notice(identifier: identifier(eventID: entry.eventID),
                      title: "\(entry.symbol) · \(label) (\(entry.form))",
                      body: "Filed with the SEC \(day). Kea found it when it checked your filing monitor.",
                      userInfo: routing(symbol: entry.symbol, eventID: entry.eventID), eventID: entry.eventID)
    }

    /// Whose filings may notify: the exact authenticated origin and the followed SEC issuers.
    /// nil while setting up, in sample mode, disconnected or without an origin, so nothing is read or recorded.
    struct Scope: Equatable {
        let origin: String
        let issuers: Set<String>

        static func make(origin: String?, connected: Bool, sampleMode: Bool, setupComplete: Bool,
                         followed: [ResearchCompany]) -> Self? {
            guard connected, !sampleMode, setupComplete, let origin, !origin.isEmpty else { return nil }
            let issuers = Set(followed.map(\.cik).filter { $0.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil })
            return .init(origin: origin, issuers: issuers)
        }
    }

    /// The bounded local record of filings already seen, for one origin.
    struct Baseline: Codable, Equatable {
        enum State: String, Codable { case seen, queued, sent }
        struct Entry: Codable, Equatable {
            let eventID: String
            let issuer: String
            let symbol: String
            let form: String
            let publishedAt: String
            let kind: Kind?
            var state: State
        }
        var version = 1
        let origin: String
        /// Issuers whose current filings were recorded quietly. Unfollowing drops one, so following again restarts quietly.
        var issuers: [String] = []
        var entries: [Entry] = []
        var monitorCheckedAt: String?
        var processedAt: Date?

        var queued: [Entry] { entries.filter { $0.state == .queued } }
        var sentCount: Int { entries.filter { $0.state == .sent }.count }
    }

    /// Pure planning step. Returns the next baseline and the entries to deliver now (state `.queued`).
    /// Nothing announces on a read that isn't an active monitor check, on an issuer's first checked
    /// read, for an issuer outside the scope, or for a filing that's stale or ineligible.
    /// A filing whose type is off is still recorded as seen, so turning the type back on never
    /// announces it later; only filings first seen while their type is on can notify.
    static func plan(_ receipt: OwnerFilingWatch, scope: Scope, baseline previous: Baseline?, now: Date,
                     deliver: Bool = true, topics: Set<Kind> = Topics.all) -> (baseline: Baseline, deliver: [Baseline.Entry]) {
        func wanted(_ kind: Kind?) -> Bool { kind.map(topics.contains) ?? false }
        var next = previous?.origin == scope.origin && previous?.version == 1 ? previous! : Baseline(origin: scope.origin)
        next.issuers = next.issuers.filter(scope.issuers.contains)
        guard receipt.status == .active else { return (next, []) }
        let baselined = Set(next.issuers)
        let present = Set(receipt.items.map(\.eventId))
        var due: [Baseline.Entry] = []

        func fresh(_ publishedAt: String) -> Bool {
            guard let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true) else { return false }
            return published >= now.addingTimeInterval(-freshness) && published <= now.addingTimeInterval(5 * 60)
        }

        for item in receipt.items {
            guard let issuer = issuer(of: item.eventId), scope.issuers.contains(issuer) else { continue }
            if let index = next.entries.firstIndex(where: { $0.eventID == item.eventId }) {
                // A delivery that didn't complete is retried with the same identifier while still fresh.
                if next.entries[index].state == .queued {
                    if deliver && fresh(next.entries[index].publishedAt) && wanted(next.entries[index].kind) { due.append(next.entries[index]) }
                    else { next.entries[index].state = .seen }
                }
                continue
            }
            let kind = kind(of: item, now: now)
            let announce = deliver && baselined.contains(issuer) && wanted(kind) && fresh(item.publishedAt)
            let entry = Baseline.Entry(eventID: item.eventId, issuer: issuer, symbol: item.symbol, form: item.form,
                                       publishedAt: item.publishedAt, kind: kind, state: announce ? .queued : .seen)
            next.entries.append(entry)
            if announce { due.append(entry) }
        }
        // Queued entries the monitor no longer lists still retry while fresh.
        for index in next.entries.indices where next.entries[index].state == .queued && !present.contains(next.entries[index].eventID) {
            if deliver && fresh(next.entries[index].publishedAt) && scope.issuers.contains(next.entries[index].issuer)
                && wanted(next.entries[index].kind) {
                due.append(next.entries[index])
            } else {
                next.entries[index].state = .seen
            }
        }
        // An issuer is baselined only after the monitor has actually checked it.
        let checked = receipt.issuers.filter { scope.issuers.contains($0.cik) && $0.checkedAt != nil }.map(\.cik)
        next.issuers = Array(Set(next.issuers).union(checked)).sorted()
        next.monitorCheckedAt = receipt.lastCheckedAt
        next.processedAt = now

        // Bounded: forget the oldest delivered or quiet entries that the current read no longer lists.
        if next.entries.count > capacity {
            let removable = next.entries.enumerated()
                .filter { $0.element.state != .queued && !present.contains($0.element.eventID) }
                .sorted { $0.element.publishedAt < $1.element.publishedAt }
                .prefix(next.entries.count - capacity).map(\.offset)
            let drop = Set(removable)
            next.entries = next.entries.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
        }
        return (next, due)
    }
}

enum FilingAlertAuthorization: Equatable { case notDetermined, denied, allowed }

/// The notification seam; the app uses UNUserNotificationCenter, the check uses a fake.
@MainActor protocol FilingAlertCenter: AnyObject {
    func authorization() async -> FilingAlertAuthorization
    func requestAuthorization() async -> Bool
    func deliveredIdentifiers() async -> Set<String>
    func pendingIdentifiers() async -> Set<String>
    func add(_ notice: FilingAlert.Notice) async throws
}

@MainActor final class FilingAlertStore: ObservableObject {
    enum Outcome: Equatable {
        case baselineRecorded(Date)
        case delivered(count: Int, at: Date)
        case nothingNew(Date)
        case retryPending(count: Int, at: Date)
        case notificationsOff(Date)
        case saveFailed(Date)
    }

    static let enabledKey = "kea.filingAlerts.enabled.v1"
    static let filename = "filing-alert-baseline.json"

    @Published private(set) var enabled: Bool
    /// Filing types that may notify. Changing them keeps the filing record, so nothing replays.
    @Published private(set) var topics: Set<FilingAlert.Kind>
    @Published private(set) var authorization: FilingAlertAuthorization = .notDetermined
    @Published private(set) var baseline: FilingAlert.Baseline?
    @Published private(set) var outcome: Outcome?
    @Published private(set) var working = false

    private let center: FilingAlertCenter
    private let files: ResearchFileStore
    private let defaults: UserDefaults
    private let now: () -> Date
    private var tail: Task<Void, Never>?
    private var blocked = false
    private var settingsVersion = UUID()

    init(center: FilingAlertCenter, files: ResearchFileStore, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.center = center; self.files = files; self.defaults = defaults; self.now = now
        enabled = defaults.bool(forKey: Self.enabledKey)
        topics = FilingAlert.Topics.decode(defaults.data(forKey: FilingAlert.Topics.key))
        switch files.load(FilingAlert.Baseline.self, from: Self.filename) {
        case .loaded(let value): baseline = value
        case .missing: baseline = nil
        // An unreadable record starts over quietly. If it couldn't be moved aside it's never overwritten.
        case .unreadable(let preserved): baseline = nil; blocked = preserved == nil
        }
    }

    /// Never prompts.
    func refresh() async { authorization = await center.authorization() }

    /// The only place Kea asks for notification permission: the reader turning the setting on.
    /// Turning it on or off clears the record, so the next monitor read starts quietly.
    func setEnabled(_ on: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        settingsVersion = UUID()
        if on {
            var current = await center.authorization()
            if current == .notDetermined { current = await center.requestAuthorization() ? .allowed : .denied }
            authorization = current
            guard current == .allowed else { persist(enabled: false); return }
        }
        persist(enabled: on)
        files.remove(Self.filename)
        baseline = nil
        outcome = nil
    }

    /// Turns one filing type on or off. Never prompts and never clears the record: filings seen while
    /// a type was off stay seen, so turning it back on doesn't announce them.
    func setTopic(_ kind: FilingAlert.Kind, on: Bool) {
        var next = topics
        if on { next.insert(kind) } else { next.remove(kind) }
        guard next != topics else { return }
        topics = next
        if let data = FilingAlert.Topics.encode(next) { defaults.set(data, forKey: FilingAlert.Topics.key) }
    }

    private func persist(enabled value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
    }

    /// Call after a successful, validated `readFilingWatch()`. A failed read should not call this, so the record is kept.
    /// Reads are processed one at a time.
    func observe(_ receipt: OwnerFilingWatch, scope: FilingAlert.Scope?, isCurrent: @escaping () -> Bool = { true }) async {
        guard enabled, let scope else { return }
        let version = settingsVersion
        let canDeliver = { self.enabled && self.settingsVersion == version && isCurrent() }
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await self.process(receipt, scope: scope, isCurrent: canDeliver)
        }
        tail = task
        await task.value
    }

    private func process(_ receipt: OwnerFilingWatch, scope: FilingAlert.Scope, isCurrent: () -> Bool) async {
        guard !blocked, isCurrent() else { return }
        let moment = now()
        let currentAuthorization = await center.authorization()
        guard isCurrent() else { return }
        authorization = currentAuthorization
        let allowed = authorization == .allowed
        let firstRead = baseline?.origin != scope.origin
        let before = firstRead ? [] : Set(baseline?.issuers ?? [])
        let planned = FilingAlert.plan(receipt, scope: scope, baseline: baseline, now: moment, deliver: allowed, topics: topics)
        var next = planned.baseline
        // Record the queue before any delivery so a crash or retry can never announce a filing twice.
        do { try files.save(next, to: Self.filename) } catch { outcome = .saveFailed(moment); return }
        baseline = next
        guard allowed else { outcome = .notificationsOff(moment); return }

        var delivered = 0, failed = 0, saveFailed = false
        if !planned.deliver.isEmpty {
            let existing = (await center.deliveredIdentifiers()).union(await center.pendingIdentifiers())
            for entry in planned.deliver {
                guard isCurrent() else { return }
                // A type turned off while this read was processing doesn't notify; its filing stays recorded as seen.
                guard entry.kind.map(topics.contains) == true else {
                    if let index = next.entries.firstIndex(where: { $0.eventID == entry.eventID }) { next.entries[index].state = .seen }
                    continue
                }
                let notice = FilingAlert.notice(for: entry)
                var sent = existing.contains(notice.identifier)
                if !sent {
                    do { try await center.add(notice); sent = true; delivered += 1 } catch { failed += 1 }
                }
                if sent, let index = next.entries.firstIndex(where: { $0.eventID == entry.eventID }) {
                    next.entries[index].state = .sent
                }
            }
            guard isCurrent() else { return }
            // If this save fails the file still says `queued`; the next read finds the delivered identifier and doesn't repeat it.
            do { try files.save(next, to: Self.filename) } catch { saveFailed = true }
            baseline = next
        }
        if saveFailed { outcome = .saveFailed(moment) }
        else if failed > 0 { outcome = .retryPending(count: failed, at: moment) }
        else if delivered > 0 { outcome = .delivered(count: delivered, at: moment) }
        else if firstRead || !Set(next.issuers).subtracting(before).isEmpty { outcome = .baselineRecorded(moment) }
        else { outcome = .nothingNew(moment) }
    }

    /// One short, accurate sentence for the setting.
    func status(sampleMode: Bool, connected: Bool) -> String {
        if sampleMode { return "Off in sample mode. Sample filings never notify." }
        if !enabled {
            return authorization == .denied
                ? "Off. Notifications for Kea are turned off in Settings."
                : "Off. Turn on to be notified about new earnings releases and periodic reports."
        }
        if authorization == .denied { return "Notifications for Kea are turned off in Settings, so nothing is delivered." }
        if topics.isEmpty {
            return "On, but every filing type is off, so nothing will notify. Kea still records new filings, so turning a type back on won't announce ones it has already seen."
        }
        if !connected { return "On. Kea checks for new filings only when it reads your private filing monitor on this iPhone." }
        func time(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
        switch outcome {
        case .saveFailed: return "Kea couldn’t save its filing record on this iPhone, so no notifications were sent."
        case .retryPending(let count, _): return "\(count == 1 ? "1 notification" : "\(count) notifications") couldn’t be scheduled. Kea retries on its next monitor check."
        case .delivered(let count, let at): return "Sent \(count == 1 ? "1 notification" : "\(count) notifications") at \(time(at)). New filings notify when Kea next checks the monitor on this iPhone."
        case .notificationsOff: return "Notifications are off for Kea, so new filings were recorded without notifying."
        case .baselineRecorded(let at), .nothingNew(let at):
            return "On. Current filings recorded at \(time(at)). Kea notifies you about new ones when it next checks the monitor on this iPhone, not in the background."
        case nil:
            return baseline == nil
                ? "On. Kea records current filings at its next monitor check on this iPhone and notifies you only about later ones."
                : "On. Kea notifies you about new filings when it next checks the monitor on this iPhone, not in the background."
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import UserNotifications

@MainActor final class SystemFilingAlertCenter: FilingAlertCenter {
    private let center = UNUserNotificationCenter.current()

    func authorization() async -> FilingAlertAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func deliveredIdentifiers() async -> Set<String> {
        Set(await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(FilingAlert.prefix) })
    }

    func pendingIdentifiers() async -> Set<String> {
        Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(FilingAlert.prefix) })
    }

    func add(_ notice: FilingAlert.Notice) async throws {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        content.threadIdentifier = "kea.filing"
        content.userInfo = notice.userInfo
        // Deliver now; the stable identifier replaces rather than repeats.
        try await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
    }
}

extension FilingAlertStore {
    /// The record names the private origin and filing identities, so it lives with private owner data.
    static let shared = FilingAlertStore(center: SystemFilingAlertCenter(), files: .privateOwner)
}

/// The visible opt-in. Place it in Alerts; it never prompts until the reader turns it on.
struct FilingAlertSetting: View {
    let sampleMode: Bool
    let connected: Bool
    @ObservedObject var store: FilingAlertStore = .shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Filing notifications", isOn: Binding(get: { store.enabled && !sampleMode }, set: { on in
                Task { await store.setEnabled(on) }
            }))
            .disabled(sampleMode || store.working)
            .accessibilityIdentifier("alerts.filingNotifications")
            Text(store.status(sampleMode: sampleMode, connected: connected))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.enabled && !sampleMode {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notify about").font(.footnote.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(FilingAlert.Kind.allCases) { kind in
                        Toggle(isOn: Binding(get: { store.topics.contains(kind) }, set: { store.setTopic(kind, on: $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.topic).font(.subheadline)
                                Text(kind.forms).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(store.working)
                        .accessibilityIdentifier("alerts.filingTopic.\(kind.rawValue)")
                    }
                }
                .padding(.leading, 12)
            }
            if !sampleMode && store.authorization == .denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Button("Open notification settings") { openURL(url) }.font(.footnote.weight(.semibold))
            }
        }
        .task { await store.refresh() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await store.refresh() } } }
    }
}
#endif

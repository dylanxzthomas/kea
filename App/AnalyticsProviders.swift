//
//  AnalyticsProviders.swift
//  Kea
//
//  Analytics providers plugged into `KeaAnalytics`: `PostHogProvider` (HTTP batch API, disk queue,
//  30-second flush timer and flush on background, feature flags) and `SupabaseMirrorProvider`
//  (funnel events into `events_mirror` with the user's token). `KeaAnalyticsSetup` wires them from
//  KeaConfig at launch; `KeaAnalyticsConsent` holds the on-device opt-out; `KeaAccountHooks` lets the
//  account lane share the user id and token.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// Sends a request and returns its body and status. Injected so providers are testable offline.
typealias AnalyticsTransport = @Sendable (URLRequest) async throws -> (Data, Int)

/// The real transport over `URLSession.shared`.
enum AnalyticsHTTP {
    static let live: AnalyticsTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// Account details the account lane fills in after sign-in, read by analytics, feedback and Settings.
@MainActor
final class KeaAccountHooks: ObservableObject {
    static let shared = KeaAccountHooks()
    @Published var userID: String?
    @Published var email: String?
    /// A fresh Supabase access token, or nil when signed out.
    var accessToken: (() async -> String?)?
    var signOut: (() async -> Void)?
    var deleteAccount: (() async throws -> Void)?
    var isSignedIn: Bool { userID != nil }
}

/// Opt-out lives on the device; when off, nothing is queued or sent and the queue is cleared.
enum KeaAnalyticsConsent {
    static let key = "kea.analytics.enabled"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// MARK: - PostHog

/// PostHog over its HTTP API (no SDK): events and screens batched to `/batch/`, a disk-backed
/// queue, retry with backoff, and feature flags for onboarding experiments.
final class PostHogProvider: KeaAnalyticsProvider, @unchecked Sendable {
    private let apiKey: String
    private let host: URL
    private let transport: AnalyticsTransport
    private let storeURL: URL
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var queue: AnalyticsQueue
    private var backoff = AnalyticsBackoff()
    private var lastFailure: Date?
    private var sending = false
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private let flushInterval: TimeInterval
    private let batchSize: Int

    static let anonymousKey = "kea.analytics.anonymousID"
    static let identifiedKey = "kea.analytics.identifiedID"

    init(apiKey: String, host: URL, transport: @escaping AnalyticsTransport = AnalyticsHTTP.live,
         storeURL: URL = PostHogProvider.defaultStoreURL, defaults: UserDefaults = .standard,
         flushInterval: TimeInterval = 30, batchSize: Int = 100, startTimers: Bool = true) {
        self.apiKey = apiKey
        self.host = host
        self.transport = transport
        self.storeURL = storeURL
        self.defaults = defaults
        self.flushInterval = flushInterval
        self.batchSize = batchSize
        queue = AnalyticsQueue.load(from: storeURL)
        if startTimers { startFlushing() }
    }

    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    static var defaultStoreURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Analytics/posthog-queue.json")
    }

    /// The id events are sent under: the signed-in user's id once known, else a persisted anonymous id.
    var distinctID: String {
        if let identified = defaults.string(forKey: Self.identifiedKey) { return identified }
        if let anonymous = defaults.string(forKey: Self.anonymousKey) { return anonymous }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: Self.anonymousKey)
        return fresh
    }

    var pendingCount: Int { lock.withLock { queue.events.count } }

    // MARK: KeaAnalyticsProvider

    func identify(userID: String, traits: [String: AnalyticsValue]) {
        let anonymous = defaults.string(forKey: Self.anonymousKey) ?? distinctID
        guard defaults.string(forKey: Self.identifiedKey) != userID else { return }
        defaults.set(userID, forKey: Self.identifiedKey)
        // $identify links the anonymous pre-sign-up funnel to the account. Traits ride along as
        // ordinary (sanitized) properties; profile details live in Supabase, not PostHog.
        var properties = AnalyticsSanitizer.clean(traits)
        properties["$anon_distinct_id"] = .string(anonymous)
        enqueue(event: "$identify", properties: properties, distinctID: userID)
    }

    func track(_ event: String, properties: [String: AnalyticsValue]) {
        enqueue(event: event, properties: AnalyticsSanitizer.clean(properties), distinctID: distinctID)
    }

    func screen(_ name: String, properties: [String: AnalyticsValue]) {
        var cleaned = AnalyticsSanitizer.clean(properties)
        cleaned["$screen_name"] = .string(name)
        enqueue(event: "$screen", properties: cleaned, distinctID: distinctID)
    }

    func reset() {
        defaults.removeObject(forKey: Self.identifiedKey)
        defaults.set(UUID().uuidString.lowercased(), forKey: Self.anonymousKey)
        KeaAnalyticsFlags.shared.clear()
    }

    func flush() { Task { await send() } }

    // MARK: Queue

    private func enqueue(event: String, properties: [String: AnalyticsValue], distinctID: String) {
        guard KeaAnalyticsConsent.isEnabled else { return }
        var properties = properties
        properties["$lib"] = "kea-ios"
        properties["$process_person_profile"] = true
        let item = QueuedAnalyticsEvent(event: event, distinctID: distinctID, properties: properties, timestamp: Date())
        lock.withLock {
            queue.append(item)
            try? queue.save(to: storeURL)
        }
    }

    /// Clears everything waiting, for opt-out or account deletion.
    func discardQueue() {
        lock.withLock {
            queue.removeAll()
            try? queue.save(to: storeURL)
        }
    }

    /// Sends queued batches until empty or a send fails. Returns the number of events sent.
    @discardableResult
    func send(now: Date = Date()) async -> Int {
        guard KeaAnalyticsConsent.isEnabled else { discardQueue(); return 0 }
        let start: Bool = lock.withLock {
            guard !sending, backoff.allowsAttempt(now: now, lastFailure: lastFailure) else { return false }
            sending = true
            return true
        }
        guard start else { return 0 }
        defer { lock.withLock { sending = false } }
        var sent = 0
        while true {
            let batch = lock.withLock { queue.nextBatch(limit: batchSize) }
            guard !batch.isEmpty, let body = try? PostHogBatch.body(apiKey: apiKey, events: batch) else { break }
            var request = URLRequest(url: host.appendingPathComponent("batch/"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            request.timeoutInterval = 20
            do {
                let (_, status) = try await transport(request)
                if (200..<300).contains(status) {
                    lock.withLock {
                        queue.acknowledge(batch)
                        backoff.succeed()
                        lastFailure = nil
                        try? queue.save(to: storeURL)
                    }
                    sent += batch.count
                } else if (400..<500).contains(status) && status != 429 {
                    // Rejected as malformed: drop it rather than retry forever.
                    lock.withLock {
                        queue.acknowledge(batch)
                        try? queue.save(to: storeURL)
                    }
                } else {
                    lock.withLock { backoff.fail(); lastFailure = now }
                    break
                }
            } catch {
                lock.withLock { backoff.fail(); lastFailure = now }
                break
            }
        }
        return sent
    }

    /// Starts the repeating flush timer and flushes whenever the app enters the background.
    private func startFlushing() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: self.flushInterval, repeats: true) { [weak self] _ in self?.flush() }
            #if canImport(UIKit)
            self.observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                         object: nil, queue: .main) { [weak self] _ in self?.flush() })
            #endif
        }
    }

    // MARK: Flags

    /// Loads this user's feature flags (onboarding experiments) and caches them.
    func loadFlags() async {
        guard KeaAnalyticsConsent.isEnabled else { return }
        struct Body: Encodable { let api_key: String; let distinct_id: String }
        var request = URLRequest(url: host.appendingPathComponent("decide/").appending(queryItems: [URLQueryItem(name: "v", value: "3")]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(api_key: apiKey, distinct_id: distinctID))
        request.timeoutInterval = 10
        guard let (data, status) = try? await transport(request), (200..<300).contains(status) else { return }
        KeaAnalyticsFlags.shared.store(KeaAnalyticsFlags.parse(data))
    }
}

/// Feature flags (onboarding experiments), cached so the first screen can read them synchronously.
final class KeaAnalyticsFlags: @unchecked Sendable {
    static let shared = KeaAnalyticsFlags()
    private let lock = NSLock()
    private let defaultsKey = "kea.analytics.flags"
    private var values: [String: AnalyticsValue]

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let stored = try? JSONDecoder().decode([String: AnalyticsValue].self, from: data) { values = stored }
        else { values = [:] }
    }

    func value(_ key: String) -> AnalyticsValue? { lock.withLock { values[key] } }

    func store(_ flags: [String: AnalyticsValue]) {
        lock.withLock { values = flags }
        if let data = try? JSONEncoder().encode(flags) { UserDefaults.standard.set(data, forKey: defaultsKey) }
    }

    func clear() { store([:]) }

    /// Reads `featureFlags` from a /decide or /flags response: booleans, or variant names as strings.
    static func parse(_ data: Data) -> [String: AnalyticsValue] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: AnalyticsValue] = [:]
        if let flags = object["featureFlags"] as? [String: Any] {
            for (key, value) in flags {
                if let bool = value as? Bool { out[key] = .bool(bool) }
                else if let string = value as? String { out[key] = .string(string) }
            }
        } else if let flags = object["flags"] as? [String: Any] {
            for (key, value) in flags {
                guard let detail = value as? [String: Any] else { continue }
                if let variant = detail["variant"] as? String { out[key] = .string(variant) }
                else if let enabled = detail["enabled"] as? Bool { out[key] = .bool(enabled) }
            }
        }
        return out
    }
}

extension KeaAnalytics {
    /// The current value of a feature flag, e.g. `flag("onboarding-questions-first")`.
    nonisolated static func flag(_ key: String) -> AnalyticsValue? { KeaAnalyticsFlags.shared.value(key) }
    /// The variant name of a multivariate experiment, or `fallback` until flags load.
    nonisolated static func variant(_ key: String, fallback: String = "control") -> String {
        switch flag(key) {
        case .string(let name)?: name
        case .bool(true)?: "test"
        default: fallback
        }
    }
}

// MARK: - Supabase mirror

/// Kea's own copy of funnel events in Supabase (`events_mirror`). Sends only when signed in;
/// events from before sign-in wait (up to 200) and go out with the first token.
final class SupabaseMirrorProvider: KeaAnalyticsProvider, @unchecked Sendable {
    private let baseURL: URL
    private let anonKey: String
    private let tokenProvider: () async -> String?
    private let transport: AnalyticsTransport
    private let lock = NSLock()
    private var waiting = AnalyticsQueue(cap: 200)
    private var sending = false

    init(baseURL: URL, anonKey: String, tokenProvider: @escaping () async -> String?, transport: @escaping AnalyticsTransport = AnalyticsHTTP.live) {
        self.baseURL = baseURL
        self.anonKey = anonKey
        self.tokenProvider = tokenProvider
        self.transport = transport
    }

    var pendingCount: Int { lock.withLock { waiting.events.count } }

    func identify(userID: String, traits: [String: AnalyticsValue]) { flush() }

    func track(_ event: String, properties: [String: AnalyticsValue]) {
        guard KeaAnalyticsConsent.isEnabled, AnalyticsMirrorPolicy.mirrors(event) else { return }
        let item = QueuedAnalyticsEvent(event: event, distinctID: "", properties: AnalyticsSanitizer.clean(properties), timestamp: Date())
        lock.withLock { waiting.append(item) }
        flush()
    }

    func screen(_ name: String, properties: [String: AnalyticsValue]) {}
    func reset() { lock.withLock { waiting.removeAll() } }
    func flush() { Task { await send() } }

    /// Inserts waiting events with the user's token. Columns: event, properties (jsonb), occurred_at,
    /// client_event_id; user_id defaults to auth.uid() on the server.
    @discardableResult
    func send() async -> Int {
        let start: Bool = lock.withLock {
            guard !sending, !waiting.isEmpty else { return false }
            sending = true
            return true
        }
        guard start else { return 0 }
        defer { lock.withLock { sending = false } }
        guard let token = await tokenProvider() else { return 0 }
        let batch = lock.withLock { waiting.nextBatch(limit: 50) }
        struct Row: Encodable {
            let event: String
            let properties: [String: AnalyticsValue]
            let occurred_at: Date
            let client_event_id: String
        }
        guard let body = try? AnalyticsQueue.encoder.encode(batch.map { Row(event: $0.event, properties: $0.properties, occurred_at: $0.timestamp, client_event_id: $0.uuid) }) else { return 0 }
        var request = URLRequest(url: baseURL.appendingPathComponent("rest/v1/events_mirror"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal,resolution=ignore-duplicates", forHTTPHeaderField: "Prefer")
        request.httpBody = body
        request.timeoutInterval = 20
        guard let (_, status) = try? await transport(request) else { return 0 }
        if (200..<300).contains(status) || status == 409 {
            lock.withLock { waiting.acknowledge(batch) }
            return batch.count
        }
        return 0
    }
}

// MARK: - Setup

/// Called once at launch (and after sign-in/out) to plug providers into KeaAnalytics.
@MainActor
enum KeaAnalyticsSetup {
    private(set) static var postHog: PostHogProvider?
    private(set) static var mirror: SupabaseMirrorProvider?

    static func configure(config: KeaConfig = .shared) {
        let analytics = KeaAnalytics.shared
        analytics.removeAll()
        postHog = nil
        mirror = nil
        var base: [String: AnalyticsValue] = [:]
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String { base["app_version"] = .string(version) }
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String { base["app_build"] = .string(build) }
        // Test traffic is tagged so dashboards can filter it out (PostHog: internal and test users).
        #if DEBUG
        base["build_type"] = "debug"
        #else
        base["build_type"] = "release"
        #endif
        #if targetEnvironment(simulator)
        base["is_simulator"] = true
        #endif
        analytics.superProperties.merge(base) { _, new in new }
        if config.analyticsEnabled, let key = config.postHogKey, let host = config.postHogHost {
            let provider = PostHogProvider(apiKey: key, host: host)
            analytics.register(provider)
            postHog = provider
            Task { await provider.loadFlags() }
        }
        if config.accountsEnabled, let url = config.supabaseURL, let anon = config.supabaseAnonKey {
            let provider = SupabaseMirrorProvider(baseURL: url, anonKey: anon) {
                await KeaAccountHooks.shared.accessToken?()
            }
            analytics.register(provider)
            mirror = provider
        }
    }

    /// Turning analytics off clears anything waiting and stops sending.
    static func setEnabled(_ enabled: Bool) {
        KeaAnalyticsConsent.isEnabled = enabled
        if !enabled { postHog?.discardQueue(); mirror?.reset() }
    }
}

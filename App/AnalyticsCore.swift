//
//  AnalyticsCore.swift
//  Kea
//
//  Foundation-only analytics plumbing, testable offline: the on-disk event queue
//  (`AnalyticsQueue`), retry backoff, the privacy filter (`AnalyticsSanitizer`), the screen timer,
//  the PostHog batch body and which events are mirrored to Supabase. Providers in
//  AnalyticsProviders.swift use these; nothing here touches UI or the network.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

// Foundation-only analytics plumbing: the event queue, its file, batching, retry backoff, the
// privacy filter and the screen timer. No UI and no network here, so it is checked offline.

/// Decodes a property value as Bool, then Double, then String, so queued events reload from disk.
extension AnalyticsValue: Decodable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else { self = .string(try container.decode(String.self)) }
    }
}

/// One event waiting to be sent, in PostHog's batch shape.
struct QueuedAnalyticsEvent: Codable, Equatable, Sendable {
    let uuid: String
    let event: String
    var distinctID: String
    let properties: [String: AnalyticsValue]
    let timestamp: Date

    init(event: String, distinctID: String, properties: [String: AnalyticsValue], timestamp: Date, uuid: String = UUID().uuidString) {
        self.uuid = uuid
        self.event = event
        self.distinctID = distinctID
        self.properties = properties
        self.timestamp = timestamp
    }
}

/// Events in arrival order, kept on disk so nothing is lost when the app quits offline.
/// The oldest events are dropped past the cap; a batch leaves the queue only after it was sent.
/// Default cap 1,000; dropped events are counted in `dropped`.
struct AnalyticsQueue: Equatable {
    static let defaultCap = 1_000
    private(set) var events: [QueuedAnalyticsEvent] = []
    let cap: Int
    private(set) var dropped = 0

    init(events: [QueuedAnalyticsEvent] = [], cap: Int = AnalyticsQueue.defaultCap) {
        self.cap = max(cap, 1)
        self.events = Array(events.suffix(self.cap))
    }

    mutating func append(_ event: QueuedAnalyticsEvent) {
        events.append(event)
        if events.count > cap {
            let excess = events.count - cap
            events.removeFirst(excess)
            dropped += excess
        }
    }

    /// The next batch to send, oldest first.
    func nextBatch(limit: Int = 100) -> [QueuedAnalyticsEvent] { Array(events.prefix(max(limit, 1))) }

    /// Removes exactly the events that were sent (by uuid), leaving anything queued meanwhile.
    mutating func acknowledge(_ sent: [QueuedAnalyticsEvent]) {
        let ids = Set(sent.map(\.uuid))
        events.removeAll { ids.contains($0.uuid) }
    }

    mutating func removeAll() { events.removeAll() }

    var isEmpty: Bool { events.isEmpty }

    // MARK: File

    static func load(from url: URL, cap: Int = AnalyticsQueue.defaultCap) -> AnalyticsQueue {
        guard let data = try? Data(contentsOf: url),
              let events = try? Self.decoder.decode([QueuedAnalyticsEvent].self, from: data) else { return AnalyticsQueue(cap: cap) }
        return AnalyticsQueue(events: events, cap: cap)
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(events).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Exponential backoff after failed sends: 30 s, 60 s, 120 s … capped at 15 minutes.
struct AnalyticsBackoff: Equatable {
    var failures = 0
    var base: TimeInterval = 30
    var cap: TimeInterval = 15 * 60

    var delay: TimeInterval { failures == 0 ? 0 : min(base * pow(2, Double(failures - 1)), cap) }
    mutating func fail() { failures += 1 }
    mutating func succeed() { failures = 0 }

    /// Whether a send may be attempted now, given when the last failure happened.
    func allowsAttempt(now: Date, lastFailure: Date?) -> Bool {
        guard failures > 0, let lastFailure else { return true }
        return now.timeIntervalSince(lastFailure) >= delay
    }
}

/// Keeps typed text, money and secrets out of analytics. Keys that name such things are dropped,
/// and long strings (likely free text) are reduced to their length.
enum AnalyticsSanitizer {
    static let blockedFragments = ["text", "email", "message", "note", "comment", "body", "query", "search",
                                   "amount", "balance", "price", "cost", "dollar", "money", "value_usd", "portfolio_value",
                                   "token", "secret", "password", "key", "phone", "address", "name"]
    /// Keys allowed even though they contain a blocked fragment.
    static let allowedKeys: Set<String> = ["screen", "screen_name", "$screen_name", "event_name", "step_name", "question_key",
                                           "lens_key", "button_name", "variant_key", "flag_key"]
    static let maxStringLength = 64

    static func clean(_ properties: [String: AnalyticsValue]) -> [String: AnalyticsValue] {
        var out: [String: AnalyticsValue] = [:]
        for (key, value) in properties {
            let lower = key.lowercased()
            if !allowedKeys.contains(lower), blockedFragments.contains(where: { lower.contains($0) }) { continue }
            if case .string(let text) = value, text.count > maxStringLength {
                out[key + "_length"] = .number(Double(text.count))
                continue
            }
            out[key] = value
        }
        return out
    }
}

/// Visible time on one screen: running while the screen is shown and the app is active.
struct ScreenTimer: Equatable {
    private(set) var accumulated: TimeInterval = 0
    private(set) var runningSince: Date?

    mutating func start(at date: Date) { if runningSince == nil { runningSince = date } }

    mutating func pause(at date: Date) {
        guard let since = runningSince else { return }
        accumulated += max(0, date.timeIntervalSince(since))
        runningSince = nil
    }

    /// Ends the visit and returns whole seconds shown (rounded to 0.1 s), resetting for the next visit.
    mutating func stop(at date: Date) -> TimeInterval {
        pause(at: date)
        let seconds = (accumulated * 10).rounded() / 10
        accumulated = 0
        return seconds
    }

    var isRunning: Bool { runningSince != nil }
}

/// PostHog's `/batch/` request body. Timestamps are ISO 8601 so late sends keep their real time.
enum PostHogBatch {
    static func body(apiKey: String, events: [QueuedAnalyticsEvent]) throws -> Data {
        struct Item: Encodable {
            let uuid: String
            let event: String
            let distinct_id: String
            let properties: [String: AnalyticsValue]
            let timestamp: Date
        }
        struct Body: Encodable { let api_key: String; let batch: [Item] }
        let items = events.map { Item(uuid: $0.uuid, event: $0.event, distinct_id: $0.distinctID, properties: $0.properties, timestamp: $0.timestamp) }
        return try AnalyticsQueue.encoder.encode(Body(api_key: apiKey, batch: items))
    }
}

/// Events Kea keeps its own copy of in Supabase: the funnel, not general browsing.
enum AnalyticsMirrorPolicy {
    static let prefixes = ["onboarding_", "signup_", "referral_"]
    static let exact: Set<String> = ["activation", "activated", "feedback_submitted", "account_deleted"]
    static func mirrors(_ event: String) -> Bool {
        exact.contains(event) || prefixes.contains(where: { event.hasPrefix($0) })
    }
}

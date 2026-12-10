//
//  KeaAnalytics.swift
//  Kea
//
//  The app-wide analytics fan-out. Screens and funnel steps call `KeaAnalytics.shared`, which merges
//  super properties into every event and forwards it to each registered `KeaAnalyticsProvider`
//  (PostHog, Kea's Supabase event mirror). With no provider registered, every call is a no-op.
//  Providers are registered at launch by KeaAnalyticsSetup.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

/// One place every screen and funnel step reports to. Providers (PostHog, Kea's own Supabase
/// mirror) plug in behind it; with none configured, calls do nothing. Property values must be
/// plain strings, numbers or booleans. Never send free text a user typed, money figures, or keys.
protocol KeaAnalyticsProvider: AnyObject {
    func identify(userID: String, traits: [String: AnalyticsValue])
    func track(_ event: String, properties: [String: AnalyticsValue])
    func screen(_ name: String, properties: [String: AnalyticsValue])
    func reset()
    func flush()
}

/// A property value an analytics provider accepts: string, number or boolean only, so no
/// structured user content can be attached to an event. Literal-expressible for call-site brevity.
enum AnalyticsValue: Equatable, Sendable, Encodable {
    case string(String), number(Double), bool(Bool)
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

extension AnalyticsValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
}

/// The shared analytics hub. Main-actor only; it holds no queue of its own, so whatever each
/// provider does with `track`/`flush` (batching, retries) is up to that provider.
@MainActor
final class KeaAnalytics {
    static let shared = KeaAnalytics()
    private(set) var providers: [KeaAnalyticsProvider] = []
    /// Properties added to every event: onboarding variant, referral vs default, app build.
    var superProperties: [String: AnalyticsValue] = [:]

    func register(_ provider: KeaAnalyticsProvider) { providers.append(provider) }
    func removeAll() { providers.removeAll() }

    func identify(userID: String, traits: [String: AnalyticsValue] = [:]) {
        providers.forEach { $0.identify(userID: userID, traits: traits) }
    }
    func track(_ event: String, _ properties: [String: AnalyticsValue] = [:]) {
        let merged = superProperties.merging(properties) { _, new in new }
        providers.forEach { $0.track(event, properties: merged) }
    }
    func screen(_ name: String, _ properties: [String: AnalyticsValue] = [:]) {
        let merged = superProperties.merging(properties) { _, new in new }
        providers.forEach { $0.screen(name, properties: merged) }
    }
    func reset() { providers.forEach { $0.reset() } }
    func flush() { providers.forEach { $0.flush() } }
}

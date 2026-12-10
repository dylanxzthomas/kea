//
//  KeaConfig.swift
//  Kea
//
//  Client-safe service settings read once from the bundled KeaConfig.plist (`KeaConfig.shared`):
//  Supabase URL and anon key, PostHog key/host, Sign in with Apple switch, invite base URL and the
//  member analyst URL. Read by accounts, analytics, the cloud analyst and invite code.
//  Design: docs/design/ios-app.md
//

import Foundation

/// Public service settings that ship in the app. Only client-safe values belong here: the Supabase
/// URL and anon key (row-level security protects the data), the PostHog project key, and switches.
/// Values come from KeaConfig.plist when present; missing values leave the feature off.
struct KeaConfig: Equatable, Sendable {
    var supabaseURL: URL?
    var supabaseAnonKey: String?
    var postHogKey: String?
    var postHogHost: URL?
    /// Off until the Apple Developer Program enrollment adds the Sign in with Apple capability.
    var appleSignInEnabled: Bool
    /// Base for invite links, e.g. https://kea.app/i/ ; the kea://invite/ scheme always works.
    var inviteBaseURL: URL?
    /// Public route to the Kea analyst server for signed-in users (friends beta).
    var analystURL: URL?

    static let shared = KeaConfig.load()

    var accountsEnabled: Bool { supabaseURL != nil && supabaseAnonKey?.isEmpty == false }
    var analyticsEnabled: Bool { postHogKey?.isEmpty == false && postHogHost != nil }

    /// Missing file or unreadable plist yields every feature off. Blank or whitespace-only strings are
    /// treated as unset (the shipped plist leaves AnalystURL empty, so member connection is off).
    static func load(bundle: Bundle = .main) -> KeaConfig {
        guard let url = bundle.url(forResource: "KeaConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return KeaConfig(appleSignInEnabled: false)
        }
        func string(_ key: String) -> String? {
            (plist[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
        return KeaConfig(supabaseURL: string("SupabaseURL").flatMap(URL.init(string:)),
                         supabaseAnonKey: string("SupabaseAnonKey"),
                         postHogKey: string("PostHogKey"),
                         postHogHost: string("PostHogHost").flatMap(URL.init(string:)),
                         appleSignInEnabled: plist["AppleSignInEnabled"] as? Bool ?? false,
                         inviteBaseURL: string("InviteBaseURL").flatMap(URL.init(string:)),
                         analystURL: string("AnalystURL").flatMap(URL.init(string:)))
    }
}

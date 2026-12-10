//
//  KeaLaunchAnalytics.swift
//  Kea
//
//  Referral pieces that talk to Supabase directly: `KeaReferralActivation` (calls the
//  `record_activation` RPC after first activation), `KeaInvite` (reads the user's `referral_code` from
//  the `profiles` table and builds the share message) and `KeaInviteCard` (Settings and analyst tab).
//  Design: docs/design/accounts-analytics-growth.md
//

import SwiftUI

/// Tells Supabase the invitee activated, so the inviter's referral row shows it.
enum KeaReferralActivation {
    /// Fire-and-forget: does nothing when signed out or unconfigured, and ignores the response.
    static func record(config: KeaConfig = .shared) async {
        guard let base = config.supabaseURL, let anon = config.supabaseAnonKey,
              let token = await KeaAccountHooks.shared.accessToken?() else { return }
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/record_activation"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue(anon, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        _ = try? await URLSession.shared.data(for: request)
    }
}

// MARK: - Invite a friend

/// The signed-in user's own invite code (from their Supabase profile) and the share message.
@MainActor
final class KeaInvite: ObservableObject {
    static let shared = KeaInvite()
    @Published private(set) var code: String?

    /// Loads once per launch (skips when a code is already loaded); needs a signed-in user with a UUID id.
    func load(config: KeaConfig = .shared) async {
        guard code == nil, let base = config.supabaseURL, let anon = config.supabaseAnonKey,
              let userID = KeaAccountHooks.shared.userID, UUID(uuidString: userID) != nil,
              let token = await KeaAccountHooks.shared.accessToken?(),
              var components = URLComponents(url: base.appendingPathComponent("rest/v1/profiles"), resolvingAgainstBaseURL: false)
        else { return }
        components.queryItems = [.init(name: "select", value: "referral_code"), .init(name: "id", value: "eq." + userID.lowercased())]
        guard let url = components.url else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(anon, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        struct Row: Decodable { let referral_code: String? }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let row = try? JSONDecoder().decode([Row].self, from: data).first else { return }
        code = row.referral_code
    }

    /// Share text with the https invite link when `InviteBaseURL` is set, else the `kea://invite/` link.
    func message(config: KeaConfig = .shared) -> String? {
        guard let code else { return nil }
        let link = config.inviteBaseURL.map { $0.appendingPathComponent(code).absoluteString } ?? "kea://invite/\(code)"
        return "I've been using Kea, an AI analyst that reads the filings and tells you which stocks it would buy and why. Join me: \(link) (invite code \(code))"
    }
}

/// A full-width invite row for Settings and the analyst tab: the code in tabular digits and a share button.
struct KeaInviteCard: View {
    @ObservedObject private var invite = KeaInvite.shared
    @ObservedObject private var hooks = KeaAccountHooks.shared

    var body: some View {
        if hooks.isSignedIn {
            VStack(alignment: .leading, spacing: 12) {
                Text("Invite a friend").font(.kea(.headline))
                Text("Friends you invite start with your watchlist, and you'll see when they join.")
                    .font(.kea(.subheadline)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Text(invite.code ?? "······").font(.kea(.title3, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    if let message = invite.message() {
                        ShareLink(item: message) { Text("Share").font(.kea(.subheadline, weight: .semibold)) }
                            .buttonStyle(.borderedProminent).tint(AnalystStyle.ice).foregroundStyle(KeaBrand.ink)
                            .simultaneousGesture(TapGesture().onEnded { KeaTap.shareInvite.log() })
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .task { await invite.load() }
            .animation(.snappy, value: invite.code)
        }
    }
}

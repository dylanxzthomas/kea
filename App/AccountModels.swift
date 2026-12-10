//
//  AccountModels.swift
//  Kea
//
//  Value types for accounts and onboarding: the Supabase session, auth errors with user-facing
//  copy, the investor profile, onboarding flow/variant assignment, recorded answers and invite-link
//  parsing. Used by AccountStore, AccountAuthClient and the onboarding views.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

// MARK: - Session

/// A signed-in Supabase session. Only the tokens and the user's id live here; the email is kept
/// for display on Settings and is never sent to analytics.
struct AccountSession: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    /// Seconds since 1970 at which the access token expires.
    let expiresAt: TimeInterval
    let userID: String
    let email: String?

    /// Refresh a minute early so a request never races the expiry.
    func needsRefresh(now: Date = .now) -> Bool { now.timeIntervalSince1970 >= expiresAt - 60 }
}

/// Every sign-in failure the funnel can show. `errorDescription` is the exact on-screen text.
enum AccountAuthError: LocalizedError, Equatable {
    case notConfigured
    case invalidEmail
    case invalidCode
    case codeExpired
    case rateLimited
    case appleSignInUnavailable
    case sessionExpired
    case offline
    case server(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Accounts aren't switched on in this build yet."
        case .invalidEmail: "That email address doesn't look right. Check it and try again."
        case .invalidCode: "That code didn't match. Check the latest email from Kea and try again."
        case .codeExpired: "That code has expired. Send a new one."
        case .rateLimited: "Too many tries in a short time. Wait a minute, then try again."
        case .appleSignInUnavailable: "Sign in with Apple isn't available in this build. Use your email instead."
        case .sessionExpired: "You've been signed out. Sign in again to continue."
        case .offline: "You're offline. Connect to the internet and try again."
        case .server(let status): "Kea's sign-in service had a problem (\(status)). Try again in a moment."
        case .invalidResponse: "Kea couldn't read the sign-in response. Try again."
        }
    }
}

// MARK: - Investor profile

/// What a user told Kea about themselves. Kea reads it to choose which calls to show first and how
/// much to explain; the calls themselves are the same for everyone.
struct InvestorProfile: Codable, Equatable, Sendable {
    var firstName: String?
    var experience: String?
    var goals: [String] = []
    var horizon: String?
    /// What they'd do after a 20% drop: 'sell', 'wait' or 'buy_more' (the schema's risk_comfort).
    var riskComfort: String?
    var holdings: [String] = []
    var brokerageLinked: Bool = false

    var isEmpty: Bool { firstName == nil && experience == nil && goals.isEmpty && horizon == nil && riskComfort == nil }
}

// MARK: - Onboarding

/// `.referral` when the user arrived through an invite link or code; `.standard` otherwise.
enum OnboardingFlow: String, Codable, Sendable { case standard = "default", referral }

/// The A/B arm a new user lands in. Assigned once before the first screen, persisted, recorded on
/// every event and on the profile. A PostHog feature flag can replace the local assignment later.
enum OnboardingVariant: String, Codable, CaseIterable, Sendable {
    /// Dec 9 launch default: value before the account. A real call on the first screen, one
    /// question, pick companies, see Kea's calls on them, then an account to save it all.
    case valueFirst = "default-value-first"
    /// Earlier arms, kept so stored assignments and old funnel data still decode.
    case accountFirst = "default-account-first"
    case questionsFirst = "default-questions-first"
    /// Word-of-mouth sign-ups: the inviter's name and watchlist, then the same value-first path.
    case referral = "referral-v1"

    /// Everyone new gets the value-first order. A PostHog flag (`onboarding-order`) can move an
    /// install to an earlier arm for a test; the split is deterministic per install id.
    static func assign(installID: String, flag: String? = nil) -> OnboardingVariant {
        if let flag, let forced = OnboardingVariant(rawValue: flag), forced != .referral { return forced }
        return .valueFirst
    }
}

/// One answer row for `onboarding_responses`. Answers are fixed option keys, never free text,
/// except the first name, which is stored on the profile and not in analytics.
struct OnboardingAnswer: Codable, Equatable, Sendable {
    let questionKey: String
    let answer: [String]
    let stepIndex: Int
    let secondsOnStep: Double
    let skipped: Bool
}

/// What `referral_preview` returns for a valid invite code: the inviter's first name and the
/// tickers on their watchlist, offered as a starting list.
struct ReferralPreview: Codable, Equatable, Sendable {
    let inviterFirstName: String?
    let tickers: [String]
}

/// Where a referral came from: an invite link (deep link or https) or a typed code.
enum ReferralSource: String, Codable, Sendable { case link, code }

/// Parsing and normalising invite codes from deep links, universal links and typed input.
enum InviteLink {
    /// `kea://invite/CODE`, or `<InviteBaseURL>/CODE` (e.g. https://kea.app/i/CODE).
    static func code(from url: URL, inviteBase: URL?) -> String? {
        let candidate: String?
        if url.scheme?.lowercased() == "kea", url.host?.lowercased() == "invite" {
            candidate = url.pathComponents.dropFirst().first
        } else if let base = inviteBase, url.host?.lowercased() == base.host?.lowercased(),
                  url.path.lowercased().hasPrefix(base.path.lowercased()) {
            candidate = url.lastPathComponent
        } else {
            candidate = nil
        }
        return candidate.flatMap(normalize)
    }

    /// Codes are 4–16 letters or digits, case-insensitive; stored uppercase.
    static func normalize(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (4...16).contains(code.count), code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return code
    }
}

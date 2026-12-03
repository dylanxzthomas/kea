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

enum OnboardingFlow: String, Codable, Sendable { case standard = "default", referral }

/// The A/B arm a new user lands in. Assigned once before the first screen, persisted, recorded on
/// every event and on the profile. A PostHog feature flag can replace the local assignment later.
enum OnboardingVariant: String, Codable, CaseIterable, Sendable {
    /// Account first, then the questions (the plan's default order).
    case accountFirst = "default-account-first"
    /// Questions first, then "create an account to save your answers".
    case questionsFirst = "default-questions-first"
    /// Word-of-mouth sign-ups: shorter, with the inviter's name and watchlist.
    case referral = "referral-v1"

    /// Deterministic 50/50 split from a per-install id, so a relaunch never reshuffles a user.
    static func assign(installID: String) -> OnboardingVariant {
        let sum = installID.unicodeScalars.reduce(UInt32(0)) { ($0 &* 31) &+ $1.value }
        return sum % 2 == 0 ? .accountFirst : .questionsFirst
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

struct ReferralPreview: Codable, Equatable, Sendable {
    let inviterFirstName: String?
    let tickers: [String]
}

/// Where a referral came from: an invite link (deep link or https) or a typed code.
enum ReferralSource: String, Codable, Sendable { case link, code }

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

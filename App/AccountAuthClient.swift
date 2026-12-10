//
//  AccountAuthClient.swift
//  Kea
//
//  Network clients for Kea accounts. `SupabaseAuthClient` talks to Supabase Auth (email codes,
//  magic links, Sign in with Apple, refresh, sign-out); `SupabaseDataClient` writes onboarding rows
//  through PostgREST with the user's own token. `AccountTransport` wraps both as closures so
//  `AccountStore` can run against a fake in Debug builds and native checks.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

/// Supabase Auth over plain HTTPS (no SDK): email one-time codes, Sign in with Apple id tokens,
/// refresh and sign-out. Only the project URL and anon key are used; the service key never ships.
struct SupabaseAuthClient: Sendable {
    let baseURL: URL
    let anonKey: String
    var session: URLSession = .shared

    // MARK: Email code

    /// Where the email's sign-in link returns to. Must be in Supabase's Redirect URLs allow list.
    static let linkRedirect = "kea://auth"

    /// Sends a 6-digit code (and a sign-in link back to `kea://auth`), creating the user on first use.
    func requestEmailCode(_ email: String) async throws {
        guard let address = Self.normalizedEmail(email) else { throw AccountAuthError.invalidEmail }
        struct Body: Encodable { let email: String; let create_user: Bool }
        let _: EmptyReply = try await post("auth/v1/otp", query: [URLQueryItem(name: "redirect_to", value: Self.linkRedirect)],
                                           body: Body(email: address, create_user: true))
    }

    /// The email's sign-in link lands on `kea://auth#access_token=…&refresh_token=…&expires_at=…`.
    /// Reads the tokens, then asks Supabase who they belong to (the fragment carries no user).
    func session(fromLink url: URL) async throws -> AccountSession {
        let fields = Self.linkFields(url)
        if fields["error"] != nil || fields["error_code"] != nil { throw AccountAuthError.invalidCode }
        guard let access = fields["access_token"], !access.isEmpty, let refresh = fields["refresh_token"], !refresh.isEmpty
        else { throw AccountAuthError.invalidResponse }
        let user: SessionReply.User = try await get("auth/v1/user", bearer: access)
        let expiry = fields["expires_at"].flatMap(TimeInterval.init)
            ?? Date.now.timeIntervalSince1970 + (fields["expires_in"].flatMap(TimeInterval.init) ?? 3_600)
        guard !user.id.isEmpty else { throw AccountAuthError.invalidResponse }
        return AccountSession(accessToken: access, refreshToken: refresh, expiresAt: expiry, userID: user.id, email: user.email)
    }

    /// Fragment (implicit flow) and query fields of a `kea://auth` link.
    static func linkFields(_ url: URL) -> [String: String] {
        var fields: [String: String] = [:]
        let parts = [URLComponents(url: url, resolvingAgainstBaseURL: false)?.query, url.fragment]
        for part in parts.compactMap({ $0 }) {
            var c = URLComponents(); c.percentEncodedQuery = part
            for item in c.queryItems ?? [] { if let v = item.value { fields[item.name] = v } }
        }
        return fields
    }

    static func isAuthLink(_ url: URL) -> Bool { url.scheme?.lowercased() == "kea" && url.host?.lowercased() == "auth" }

    /// Verifies the six-digit code from the sign-in email. Non-digits are stripped first, so a pasted
    /// "123 456" still works.
    func verifyEmailCode(_ email: String, code: String) async throws -> AccountSession {
        guard let address = Self.normalizedEmail(email) else { throw AccountAuthError.invalidEmail }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { throw AccountAuthError.invalidCode }
        let reply: SessionReply = try await post("auth/v1/verify", body: ["type": "email", "email": address, "token": digits])
        return try reply.session()
    }

    // MARK: Apple

    /// Exchanges an Apple identity token (with the raw nonce whose SHA-256 went to Apple) for a session.
    func signInWithApple(idToken: String, rawNonce: String) async throws -> AccountSession {
        let reply: SessionReply = try await post("auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "id_token")],
                                                 body: ["provider": "apple", "id_token": idToken, "nonce": rawNonce])
        return try reply.session()
    }

    // MARK: Session

    /// Trades the refresh token for a new session. A rejected refresh token (400/403/422) is reported
    /// as `.sessionExpired` so the store signs the user out instead of asking for a code.
    func refresh(_ current: AccountSession) async throws -> AccountSession {
        do {
            let reply: SessionReply = try await post("auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                                     body: ["refresh_token": current.refreshToken])
            return try reply.session(fallbackEmail: current.email)
        } catch AccountAuthError.invalidCode { throw AccountAuthError.sessionExpired }
    }

    /// Revokes the session on the server. Callers clear local state whether or not this succeeds.
    func signOut(_ current: AccountSession) async throws {
        let _: EmptyReply = try await post("auth/v1/logout", body: [String: String](), bearer: current.accessToken)
    }

    // MARK: Transport

    static func normalizedEmail(_ raw: String) -> String? {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard email.count <= 254, parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."), !email.contains(" ") else { return nil }
        return email
    }

    func get<Reply: Decodable>(_ path: String, bearer: String) async throws -> Reply {
        var request = URLRequest(url: baseURL.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 20)
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await Self.perform(request, session: session)
    }

    func post<Body: Encodable, Reply: Decodable>(_ path: String, query: [URLQueryItem] = [], body: Body,
                                                 bearer: String? = nil) async throws -> Reply {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw AccountAuthError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + (bearer ?? anonKey), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)
        return try await Self.perform(request, session: session)
    }

    static func perform<Reply: Decodable>(_ request: URLRequest, session: URLSession) async throws -> Reply {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw AccountAuthError.offline }
        guard let http = response as? HTTPURLResponse else { throw AccountAuthError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw mapError(status: http.statusCode, body: data) }
        if Reply.self == EmptyReply.self { return EmptyReply() as! Reply }
        do { return try JSONDecoder().decode(Reply.self, from: data) }
        catch { throw AccountAuthError.invalidResponse }
    }

    /// Supabase answers errors as `{error_code, msg}` (Auth v2) or `{error, error_description}` (token endpoint).
    static func mapError(status: Int, body: Data) -> AccountAuthError {
        struct Problem: Decodable { let error_code: String?; let error: String?; let msg: String?; let error_description: String? }
        let problem = try? JSONDecoder().decode(Problem.self, from: body)
        let code = (problem?.error_code ?? problem?.error ?? "").lowercased()
        if status == 429 || code.contains("rate_limit") { return .rateLimited }
        if code.contains("email_address_invalid") || code == "validation_failed" { return .invalidEmail }
        if code == "otp_expired" || code == "invalid_grant" || code.contains("invalid_credentials") || code.contains("otp") {
            return .invalidCode
        }
        if code == "provider_disabled" || code.contains("apple") { return .appleSignInUnavailable }
        if status == 401 { return .sessionExpired }
        if status >= 500 { return .server(status) }
        return status == 400 || status == 403 || status == 422 ? .invalidCode : .server(status)
    }
}

struct EmptyReply: Decodable {}

/// The token response shared by verify, Apple and refresh calls. Uses `expires_at` when present,
/// otherwise `expires_in` from now (default one hour).
struct SessionReply: Decodable {
    struct User: Decodable { let id: String; let email: String? }
    let access_token: String?
    let refresh_token: String?
    let expires_at: TimeInterval?
    let expires_in: TimeInterval?
    let user: User?

    func session(fallbackEmail: String? = nil, now: Date = .now) throws -> AccountSession {
        guard let access = access_token, !access.isEmpty, let refresh = refresh_token, !refresh.isEmpty,
              let user, !user.id.isEmpty else { throw AccountAuthError.invalidResponse }
        let expiry = expires_at ?? (now.timeIntervalSince1970 + (expires_in ?? 3_600))
        return AccountSession(accessToken: access, refreshToken: refresh, expiresAt: expiry, userID: user.id,
                              email: user.email ?? fallbackEmail)
    }
}

// MARK: - PostgREST

/// The rows onboarding writes, through PostgREST with the user's own token (row-level security
/// limits every call to the signed-in user). Matches supabase/migrations/20261203000000_kea_accounts.sql:
/// the auth trigger creates the profile and the default watchlist; users may only update three
/// profile columns; the inviter is recorded by `accept_referral`.
struct SupabaseDataClient: Sendable {
    let baseURL: URL
    let anonKey: String
    var session: URLSession = .shared

    /// The only profile columns a user may change.
    struct ProfileUpdate: Encodable {
        let first_name: String?
        /// "<flow>/<variant>", at most 40 characters.
        let onboarding_variant: String
        let onboarding_completed_at: String?
    }

    struct ResponseRow: Encodable {
        let user_id: String
        let question_key: String
        let answer: [String]
        let step_index: Int
        let seconds_on_step: Double
        let skipped: Bool
        /// "<flow>/<variant>"
        let variant: String
    }

    struct InvestorRow: Encodable {
        let user_id: String
        let experience: String?
        let goals: [String]
        let horizon: String?
        let risk_comfort: String?
        let check_in_frequency: String?
        let holdings: [String]
        let brokerage_linked: Bool
    }

    struct NewWatchlistRow: Encodable { let user_id: String; let name: String; let is_default: Bool }
    struct WatchlistRow: Decodable { let id: String }
    struct WatchlistItemRow: Encodable { let watchlist_id: String; let user_id: String; let ticker: String; let cik: String?; let source: String }

    func updateProfile(userID: String, _ update: ProfileUpdate, token: String) async throws {
        try await write("rest/v1/profiles", method: "PATCH", query: [URLQueryItem(name: "id", value: "eq." + userID)], body: update,
                        token: token, prefer: "return=minimal")
    }

    func insertResponses(_ rows: [ResponseRow], token: String) async throws {
        guard !rows.isEmpty else { return }
        try await write("rest/v1/onboarding_responses", body: rows, token: token, prefer: "return=minimal")
    }

    func upsertInvestorProfile(_ row: InvestorRow, token: String) async throws {
        try await write("rest/v1/investor_profiles", query: [URLQueryItem(name: "on_conflict", value: "user_id")], body: [row],
                        token: token, prefer: "resolution=merge-duplicates,return=minimal")
    }

    static let itemSources: Set<String> = ["manual", "onboarding", "company_page", "kea_suggestion", "inviter", "brokerage"]

    /// `^[A-Z][A-Z0-9.\-]{0,9}$`, the schema's ticker rule.
    static func validTicker(_ ticker: String) -> Bool {
        guard let first = ticker.first, first.isASCII, first.isUppercase, first.isLetter, (1...10).contains(ticker.count) else { return false }
        return ticker.dropFirst().allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "." || $0 == "-") }
    }

    /// Adds the first companies to the default watchlist the sign-up trigger created
    /// (creating one only if it is somehow missing).
    func createDefaultWatchlist(userID: String, items: [(ticker: String, cik: String?, source: String)], token: String) async throws {
        let existing: [WatchlistRow] = try await get("rest/v1/watchlists",
                                                     query: [URLQueryItem(name: "select", value: "id"), URLQueryItem(name: "is_default", value: "eq.true")],
                                                     token: token)
        var id = existing.first?.id
        if id == nil {
            let created: [WatchlistRow] = try await send("rest/v1/watchlists", method: "POST",
                                                         body: [NewWatchlistRow(user_id: userID, name: "My watchlist", is_default: true)],
                                                         token: token, prefer: "return=representation")
            id = created.first?.id
        }
        guard let id, !id.isEmpty else { throw AccountAuthError.invalidResponse }
        var seen = Set<String>()
        let rows = items.compactMap { item -> WatchlistItemRow? in
            let ticker = item.ticker.uppercased()
            guard Self.validTicker(ticker), Self.itemSources.contains(item.source), seen.insert(ticker).inserted else { return nil }
            let cik = item.cik.flatMap { $0.count == 10 && $0.allSatisfy(\.isNumber) ? $0 : nil }
            return WatchlistItemRow(watchlist_id: id, user_id: userID, ticker: ticker, cik: cik, source: item.source)
        }
        if !rows.isEmpty { try await write("rest/v1/watchlist_items", body: rows, token: token, prefer: "return=minimal") }
    }

    /// Anyone (even signed out) may preview an invite: the inviter's first name and a few tickers.
    func referralPreview(code: String) async throws -> ReferralPreview {
        struct Reply: Decodable { let valid: Bool?; let first_name: String?; let tickers: [String]? }
        let reply: Reply = try await send("rest/v1/rpc/referral_preview", method: "POST", body: ["code": code], token: nil, prefer: nil)
        guard reply.valid != false else { return ReferralPreview(inviterFirstName: nil, tickers: []) }
        return ReferralPreview(inviterFirstName: reply.first_name ?? "A friend", tickers: reply.tickers ?? [])
    }

    func acceptReferral(code: String, source: ReferralSource, token: String) async throws {
        try await write("rest/v1/rpc/accept_referral", body: ["code": code, "via": source.rawValue], token: token, prefer: nil)
    }

    func deleteMyAccount(token: String) async throws {
        try await write("rest/v1/rpc/delete_my_account", body: [String: String](), token: token, prefer: nil)
    }

    // MARK: Transport

    private func write<Body: Encodable>(_ path: String, method: String = "POST", query: [URLQueryItem] = [], body: Body, token: String,
                                        prefer: String?) async throws {
        let _: EmptyReply = try await send(path, method: method, query: query, body: body, token: token, prefer: prefer)
    }

    private func get<Reply: Decodable>(_ path: String, query: [URLQueryItem], token: String) async throws -> Reply {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = query
        guard let url = components?.url else { throw AccountAuthError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await SupabaseAuthClient.perform(request, session: session)
    }

    private func send<Body: Encodable, Reply: Decodable>(_ path: String, method: String, query: [URLQueryItem] = [], body: Body,
                                                         token: String?, prefer: String?) async throws -> Reply {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw AccountAuthError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + (token ?? anonKey), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        request.httpBody = try JSONEncoder().encode(body)
        return try await SupabaseAuthClient.perform(request, session: session)
    }
}

// MARK: - Transport seam

/// Everything AccountStore needs from the network, as closures, so a Debug build and the native
/// checks can run the whole funnel with a fake.
/// `supabase(url:anonKey:)` builds the live transport from the two clients above.
struct AccountTransport: Sendable {
    var requestEmailCode: @Sendable (String) async throws -> Void
    var verifyEmailCode: @Sendable (String, String) async throws -> AccountSession
    var sessionFromLink: @Sendable (URL) async throws -> AccountSession
    var signInWithApple: @Sendable (String, String) async throws -> AccountSession
    var refresh: @Sendable (AccountSession) async throws -> AccountSession
    var signOut: @Sendable (AccountSession) async throws -> Void
    var updateProfile: @Sendable (String, SupabaseDataClient.ProfileUpdate, String) async throws -> Void
    var insertResponses: @Sendable ([SupabaseDataClient.ResponseRow], String) async throws -> Void
    var upsertInvestorProfile: @Sendable (SupabaseDataClient.InvestorRow, String) async throws -> Void
    var createDefaultWatchlist: @Sendable (String, [(ticker: String, cik: String?, source: String)], String) async throws -> Void
    var referralPreview: @Sendable (String) async throws -> ReferralPreview
    var acceptReferral: @Sendable (String, ReferralSource, String) async throws -> Void
    var deleteMyAccount: @Sendable (String) async throws -> Void

    static func supabase(url: URL, anonKey: String, session: URLSession = .shared) -> AccountTransport {
        let auth = SupabaseAuthClient(baseURL: url, anonKey: anonKey, session: session)
        let data = SupabaseDataClient(baseURL: url, anonKey: anonKey, session: session)
        return AccountTransport(
            requestEmailCode: { try await auth.requestEmailCode($0) },
            verifyEmailCode: { try await auth.verifyEmailCode($0, code: $1) },
            sessionFromLink: { try await auth.session(fromLink: $0) },
            signInWithApple: { try await auth.signInWithApple(idToken: $0, rawNonce: $1) },
            refresh: { try await auth.refresh($0) },
            signOut: { try await auth.signOut($0) },
            updateProfile: { try await data.updateProfile(userID: $0, $1, token: $2) },
            insertResponses: { try await data.insertResponses($0, token: $1) },
            upsertInvestorProfile: { try await data.upsertInvestorProfile($0, token: $1) },
            createDefaultWatchlist: { try await data.createDefaultWatchlist(userID: $0, items: $1, token: $2) },
            referralPreview: { try await data.referralPreview(code: $0) },
            acceptReferral: { try await data.acceptReferral(code: $0, source: $1, token: $2) },
            deleteMyAccount: { try await data.deleteMyAccount(token: $0) })
    }

    /// Debug and checks: accepts any 6-digit code, stores nothing, knows one invite code (KEA2026, or DYLAN).
    static func fake(delay: Duration = .milliseconds(450)) -> AccountTransport {
        let session = AccountSession(accessToken: "fake-access", refreshToken: "fake-refresh",
                                     expiresAt: Date.now.timeIntervalSince1970 + 3_600, userID: "00000000-0000-4000-8000-000000000001",
                                     email: "you@example.com")
        return AccountTransport(
            requestEmailCode: { email in
                try await Task.sleep(for: delay)
                guard SupabaseAuthClient.normalizedEmail(email) != nil else { throw AccountAuthError.invalidEmail }
            },
            verifyEmailCode: { email, code in
                try await Task.sleep(for: delay)
                guard code.filter(\.isNumber).count == 6 else { throw AccountAuthError.invalidCode }
                guard code != "000000" else { throw AccountAuthError.invalidCode }
                return AccountSession(accessToken: session.accessToken, refreshToken: session.refreshToken, expiresAt: session.expiresAt,
                                      userID: session.userID, email: email)
            },
            sessionFromLink: { url in
                try await Task.sleep(for: delay)
                guard SupabaseAuthClient.linkFields(url)["access_token"] != nil else { throw AccountAuthError.invalidCode }
                return session
            },
            signInWithApple: { _, _ in try await Task.sleep(for: delay); return session },
            refresh: { _ in session },
            signOut: { _ in },
            updateProfile: { _, _, _ in },
            insertResponses: { _, _ in },
            upsertInvestorProfile: { _, _ in },
            createDefaultWatchlist: { _, _, _ in },
            referralPreview: { code in
                try await Task.sleep(for: delay)
                guard ["KEA2026", "DYLAN"].contains(code) else { return ReferralPreview(inviterFirstName: nil, tickers: []) }
                return ReferralPreview(inviterFirstName: "Dylan", tickers: ["NVDA", "MSFT", "GOOGL"])
            },
            acceptReferral: { _, _, _ in },
            deleteMyAccount: { _ in })
    }
}

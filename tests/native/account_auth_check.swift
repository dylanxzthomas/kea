import Foundation

/// Supabase Auth and PostgREST requests and error mapping, against an in-memory URLProtocol.
/// No network, no keys: the anon key here is a placeholder.
final class AuthStubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var copy = request
        if copy.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            while stream.hasBytesAvailable { let read = stream.read(buffer, maxLength: 4096); if read <= 0 { break }; data.append(buffer, count: read) }
            buffer.deallocate()
            stream.close()
            copy.httpBody = data
        }
        Self.seen.append(copy)
        let (status, body) = Self.handler?(copy) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum AccountAuthCheck {
    static func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    static func body(_ request: URLRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
    }

    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthStubProtocol.self]
        let session = URLSession(configuration: configuration)
        let base = URL(string: "https://example.supabase.co")!
        let auth = SupabaseAuthClient(baseURL: base, anonKey: "anon-placeholder", session: session)
        let sessionReply = json(["access_token": "a1", "refresh_token": "r1", "expires_at": 2_000_000_000,
                                 "user": ["id": "u-1", "email": "dylan@example.com"]])

        // Email code request: normalized address, create_user, anon headers.
        AuthStubProtocol.handler = { _ in (200, Data("{}".utf8)) }
        try await auth.requestEmailCode("  Dylan@Example.com ")
        var request = AuthStubProtocol.seen.last!
        precondition(request.url?.path == "/auth/v1/otp")
        precondition(request.value(forHTTPHeaderField: "apikey") == "anon-placeholder")
        precondition(body(request)["email"] as? String == "dylan@example.com")
        precondition(body(request)["create_user"] as? Bool == true)

        // Invalid email never reaches the network.
        let before = AuthStubProtocol.seen.count
        do { try await auth.requestEmailCode("not-an-email"); preconditionFailure("accepted a bad email") }
        catch AccountAuthError.invalidEmail {}
        precondition(AuthStubProtocol.seen.count == before)

        // Verify: six digits only, decodes the session.
        AuthStubProtocol.handler = { _ in (200, sessionReply) }
        let signedIn = try await auth.verifyEmailCode("dylan@example.com", code: "12 34 56")
        request = AuthStubProtocol.seen.last!
        precondition(request.url?.path == "/auth/v1/verify" && body(request)["token"] as? String == "123456")
        precondition(body(request)["type"] as? String == "email")
        precondition(signedIn == AccountSession(accessToken: "a1", refreshToken: "r1", expiresAt: 2_000_000_000, userID: "u-1", email: "dylan@example.com"))
        do { _ = try await auth.verifyEmailCode("dylan@example.com", code: "123"); preconditionFailure("short code accepted") }
        catch AccountAuthError.invalidCode {}

        // Wrong or expired code, rate limits and server errors map to plain messages.
        AuthStubProtocol.handler = { _ in (403, json(["code": 403, "error_code": "otp_expired", "msg": "Token has expired or is invalid"])) }
        do { _ = try await auth.verifyEmailCode("dylan@example.com", code: "999999"); preconditionFailure() } catch AccountAuthError.invalidCode {}
        AuthStubProtocol.handler = { _ in (429, json(["error_code": "over_email_send_rate_limit", "msg": "slow down"])) }
        do { try await auth.requestEmailCode("dylan@example.com"); preconditionFailure() } catch AccountAuthError.rateLimited {}
        AuthStubProtocol.handler = { _ in (503, Data()) }
        do { try await auth.requestEmailCode("dylan@example.com"); preconditionFailure() } catch AccountAuthError.server(503) {}

        // Refresh: grant type, keeps the email when the reply omits it, and a dead refresh token signs out.
        AuthStubProtocol.handler = { _ in (200, json(["access_token": "a2", "refresh_token": "r2", "expires_in": 3600, "user": ["id": "u-1"]])) }
        let refreshed = try await auth.refresh(signedIn)
        request = AuthStubProtocol.seen.last!
        precondition(request.url?.query == "grant_type=refresh_token" && body(request)["refresh_token"] as? String == "r1")
        precondition(refreshed.accessToken == "a2" && refreshed.email == "dylan@example.com")
        AuthStubProtocol.handler = { _ in (400, json(["error": "invalid_grant", "error_description": "Invalid Refresh Token"])) }
        do { _ = try await auth.refresh(signedIn); preconditionFailure() } catch AccountAuthError.sessionExpired {}

        // Apple: id_token grant with the raw nonce.
        AuthStubProtocol.handler = { _ in (200, sessionReply) }
        _ = try await auth.signInWithApple(idToken: "apple-jwt", rawNonce: "raw-nonce")
        request = AuthStubProtocol.seen.last!
        precondition(request.url?.query == "grant_type=id_token" && body(request)["provider"] as? String == "apple")
        precondition(body(request)["nonce"] as? String == "raw-nonce")

        // PostgREST writes carry the user's token, upsert preferences and the plan's column names.
        let data = SupabaseDataClient(baseURL: base, anonKey: "anon-placeholder", session: session)
        AuthStubProtocol.handler = { _ in (201, Data()) }
        // Profiles: the trigger creates the row; users PATCH only their three columns.
        try await data.updateProfile(userID: "u-1", .init(first_name: "Dylan", onboarding_variant: "default/default-account-first",
                                                          onboarding_completed_at: "2026-12-03T10:00:00Z"), token: "a1")
        request = AuthStubProtocol.seen.last!
        precondition(request.httpMethod == "PATCH" && request.url?.path == "/rest/v1/profiles" && request.url?.query == "id=eq.u-1")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer a1")
        precondition(request.value(forHTTPHeaderField: "Prefer") == "return=minimal")
        precondition(Set(body(request).keys) == ["first_name", "onboarding_variant", "onboarding_completed_at"])

        // Investor profile uses the schema's column names.
        try await data.upsertInvestorProfile(.init(user_id: "u-1", experience: "few_years", goals: ["find_stocks"], horizon: "five_plus",
                                                   risk_comfort: "buy_more", check_in_frequency: nil, holdings: [], brokerage_linked: false), token: "a1")
        request = AuthStubProtocol.seen.last!
        let investor = (try JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as! [[String: Any]]
        precondition(investor.first?["risk_comfort"] as? String == "buy_more" && investor.first?["brokerage_linked"] as? Bool == false)
        precondition(investor.first?["drawdown_response"] == nil && investor.first?["linked_brokerage"] == nil)

        // The trigger's default watchlist is found and reused; bad tickers and sources never go out.
        AuthStubProtocol.handler = { request in
            request.url?.path == "/rest/v1/watchlists" && request.httpMethod == "GET" ? (200, json([["id": "w-1"]])) : (201, Data())
        }
        let beforeWatchlist = AuthStubProtocol.seen.count
        try await data.createDefaultWatchlist(userID: "u-1", items: [("nvda", "0001045810", "onboarding"), ("MSFT", nil, "inviter"),
                                                                     ("bad ticker", nil, "onboarding"), ("AAPL", nil, "nonsense"),
                                                                     ("NVDA", nil, "inviter")], token: "a1")
        let watchlistCalls = Array(AuthStubProtocol.seen[beforeWatchlist...])
        precondition(watchlistCalls.count == 2, "lookup then items; no second default list")
        precondition(watchlistCalls[0].httpMethod == "GET" && watchlistCalls[0].url?.query == "select=id&is_default=eq.true")
        let rows = (try JSONSerialization.jsonObject(with: watchlistCalls[1].httpBody ?? Data())) as! [[String: Any]]
        precondition(rows.map { $0["ticker"] as? String } == ["NVDA", "MSFT"])
        precondition(rows.first?["watchlist_id"] as? String == "w-1" && rows.first?["cik"] as? String == "0001045810")
        // Only when no default exists is one created.
        AuthStubProtocol.handler = { request in
            if request.url?.path == "/rest/v1/watchlists" { return request.httpMethod == "GET" ? (200, json([])) : (201, json([["id": "w-2"]])) }
            return (201, Data())
        }
        try await data.createDefaultWatchlist(userID: "u-1", items: [("TSM", nil, "onboarding")], token: "a1")
        let created = AuthStubProtocol.seen[AuthStubProtocol.seen.count - 2]
        precondition(created.httpMethod == "POST" && created.url?.path == "/rest/v1/watchlists")
        let createdRows = (try JSONSerialization.jsonObject(with: created.httpBody ?? Data())) as! [[String: Any]]
        precondition(createdRows.first?["id"] == nil)
        precondition(SupabaseDataClient.validTicker("BRK.B") && !SupabaseDataClient.validTicker("1ABC") && !SupabaseDataClient.validTicker("ABCDEFGHIJK"))

        // Referral preview works signed out (anon bearer) and reads {valid, first_name, tickers}.
        AuthStubProtocol.handler = { _ in (200, json(["valid": true, "first_name": "Dylan", "tickers": ["NVDA", "MSFT"]])) }
        let preview = try await data.referralPreview(code: "DYLAN")
        request = AuthStubProtocol.seen.last!
        precondition(request.url?.path == "/rest/v1/rpc/referral_preview" && request.value(forHTTPHeaderField: "Authorization") == "Bearer anon-placeholder")
        precondition(preview == ReferralPreview(inviterFirstName: "Dylan", tickers: ["NVDA", "MSFT"]))
        AuthStubProtocol.handler = { _ in (200, json(["valid": false])) }
        let unknown = try await data.referralPreview(code: "NOPE123")
        precondition(unknown.inviterFirstName == nil)

        // Invite links and codes.
        precondition(InviteLink.code(from: URL(string: "kea://invite/dylan")!, inviteBase: nil) == "DYLAN")
        precondition(InviteLink.code(from: URL(string: "https://kea.app/i/Kea2026")!, inviteBase: URL(string: "https://kea.app/i")) == "KEA2026")
        precondition(InviteLink.code(from: URL(string: "https://evil.example/i/KEA2026")!, inviteBase: URL(string: "https://kea.app/i")) == nil)
        precondition(InviteLink.normalize("ab") == nil && InviteLink.normalize("bad code!") == nil)
        precondition(OnboardingVariant.assign(installID: "A") == .valueFirst && OnboardingVariant.assign(installID: "B") == .valueFirst)
        precondition(OnboardingVariant.assign(installID: "A", flag: "default-account-first") == .accountFirst)
        precondition(OnboardingVariant.assign(installID: "A", flag: "referral-v1") == .valueFirst
                     && OnboardingVariant.assign(installID: "A", flag: "nonsense") == .valueFirst)
        precondition(AccountSession(accessToken: "", refreshToken: "", expiresAt: 100, userID: "u", email: nil)
                        .needsRefresh(now: Date(timeIntervalSince1970: 50)))

        print("Account auth checks passed: email code, verify, refresh, Apple, errors, PostgREST rows, invites.")
    }
}

//
//  KeaCloudAnalyst.swift
//  Kea
//
//  The Supabase-backed analyst transport used at launch. Builds an `OwnerAnalystTransport` whose
//  calls read the `kea_calls`, `kea_desk`, `kea_memos` and `kea_news` tables over PostgREST, queue
//  `analysis_requests`, call the `analysis_status` RPC and the `kea-chat` Edge Function. KeaApp adopts
//  it when no owner server is connected and the app is not in sample mode. Also defines `JSONValue`.
//  Design: docs/design/supabase-and-launch-serving.md
//

import Foundation

/// Kea's analyst served from Supabase (Dec 9, 2026 launch decision): the private Mac researches and
/// pushes finished calls, memos and news scans to Supabase; every reader, signed in or not, reads them
/// there. Nobody connects to the Mac. Calls are public (they're what a new user sees before signing
/// up); memos, news, lenses and chat need an account. Chat runs in the `kea-chat` Edge Function.
enum KeaCloudAnalyst {
    enum CloudError: LocalizedError {
        case limit(String), signInRequired, unavailable
        var errorDescription: String? {
            switch self {
            case .limit(let message): message
            case .signInRequired: "Sign in to read Kea's full analysis."
            case .unavailable: "Kea can't be reached right now. Check your connection and try again."
            }
        }
    }

    /// The transport the analyst store adopts. `accessToken` returns the signed-in user's token, or nil.
    static func transport(baseURL: URL, anonKey: String,
                          accessToken: @escaping () async -> String? = { await KeaAccountHooks.shared.accessToken?() },
                          session: URLSession = .shared) -> OwnerAnalystTransport {
        let client = Client(baseURL: baseURL, anonKey: anonKey, accessToken: accessToken, session: session)
        return OwnerAnalystTransport(
            desk: { try await client.desk() },
            memo: { try await client.memo(ticker: $0) },
            startRun: { try await client.requestAnalysis(ticker: $0, cik: $1) },
            run: { try await client.analysisStatus(ticker: $0) },
            chat: { try await client.chat(messages: $0, focus: $1) },
            trace: nil,
            news: { try await client.news(ticker: $0) },
            startNews: nil,
            lenses: { try await client.lenses() })
    }

    /// Nil when KeaConfig has no Supabase URL or anon key, so the caller falls back to no analyst.
    static func transport(config: KeaConfig = .shared) -> OwnerAnalystTransport? {
        guard let url = config.supabaseURL, let anon = config.supabaseAnonKey else { return nil }
        return transport(baseURL: url, anonKey: anon)
    }

    /// Uppercase ticker shape check (letter first, up to 10 chars of A-Z, 0-9, '.', '-') applied
    /// before any ticker is put in a PostgREST filter.
    static func validTicker(_ ticker: String) -> Bool {
        ticker.range(of: #"^[A-Z][A-Z0-9.\-]{0,9}$"#, options: .regularExpression) != nil
    }

    /// PostgREST/Edge Function client. Sends the anon key as `apikey` and the user's token (or the
    /// anon key when signed out) as the bearer, so row-level security decides what each reader sees.
    struct Client {
        let baseURL: URL
        let anonKey: String
        let accessToken: () async -> String?
        let session: URLSession

        /// Rebuilds the `analyst-desk-v1` document the owner server would return from published call rows
        /// plus the `meta` row in `kea_desk`. Budget figures are left null; `can_run` defaults to true.
        func desk() async throws -> AnalystDesk? {
            let rows: [[String: JSONValue]] = try await rest("kea_calls", query: [
                .init(name: "select", value: "call"), .init(name: "order", value: "position.asc")])
            let meta: [[String: JSONValue]] = (try? await rest("kea_desk", query: [
                .init(name: "select", value: "value"), .init(name: "key", value: "eq.meta")])) ?? []
            let canRun: Bool = { if case .bool(let value)? = meta.first?["value"]?["budget_can_run"] { return value }; return true }()
            var generatedAt: JSONValue = .null
            if let value = meta.first?["value"]?["generated_at"] { generatedAt = value }
            let desk: JSONValue = .object([
                "schema_version": .string("analyst-desk-v1"),
                "generated_at": generatedAt,
                "budget": .object(["remaining_usd": .null, "per_analysis_usd_estimate": .null, "can_run": .bool(canRun)]),
                "companies": .array(rows.compactMap { $0["call"] }),
                "runs": .array([]),
            ])
            return try ResearchJSON.decoder.decode(AnalystDesk.self, from: JSONEncoder().encode(desk))
        }

        func memo(ticker: String) async throws -> AnalystMemo? {
            guard validTicker(ticker) else { throw CloudError.unavailable }
            guard await accessToken() != nil else { throw CloudError.signInRequired }
            let rows: [[String: JSONValue]] = try await rest("kea_memos", query: [
                .init(name: "select", value: "memo"), .init(name: "ticker", value: "eq." + ticker)])
            guard let memo = rows.first?["memo"] else { return nil }
            return try ResearchJSON.decoder.decode(AnalystMemo.self, from: JSONEncoder().encode(memo))
        }

        func news(ticker: String) async throws -> AnalystNewsScan? {
            guard validTicker(ticker), await accessToken() != nil else { return nil }
            let rows: [[String: JSONValue]] = try await rest("kea_news", query: [
                .init(name: "select", value: "scan"), .init(name: "ticker", value: "eq." + ticker)])
            guard let scan = rows.first?["scan"] else { return nil }
            return try ResearchJSON.decoder.decode(AnalystNewsScan.self, from: JSONEncoder().encode(scan))
        }

        func lenses() async throws -> AnalystLenses? {
            guard await accessToken() != nil else { return nil }
            let rows: [[String: JSONValue]] = try await rest("kea_desk", query: [
                .init(name: "select", value: "value"), .init(name: "key", value: "eq.lenses")])
            guard let value = rows.first?["value"] else { return nil }
            return try ResearchJSON.decoder.decode(AnalystLenses.self, from: JSONEncoder().encode(value))
        }

        /// Puts the company in the queue the Mac drains. The database enforces one per user per day.
        func requestAnalysis(ticker: String, cik: String?) async throws -> AnalystRun? {
            guard validTicker(ticker) else { throw CloudError.unavailable }
            guard await accessToken() != nil else { throw CloudError.signInRequired }
            struct Body: Encodable { let ticker: String; let cik: String? }
            let body = try JSONEncoder().encode(Body(ticker: ticker, cik: cik))
            _ = try await send(path: "rest/v1/analysis_requests", method: "POST", body: body,
                               headers: ["Prefer": "return=minimal"], accepted: [201, 204])
            return AnalystRun(ticker: ticker, cik: cik, status: "queued", step: "In line for Kea's reader",
                              startedAt: nil, finishedAt: nil, costUsd: nil, error: nil)
        }

        func analysisStatus(ticker: String) async throws -> AnalystRun? {
            guard validTicker(ticker), await accessToken() != nil else { return nil }
            struct Body: Encodable { let p_ticker: String }
            let data = try await send(path: "rest/v1/rpc/analysis_status", method: "POST",
                                      body: try JSONEncoder().encode(Body(p_ticker: ticker)), accepted: [200])
            struct Row: Decodable { let ticker: String; let status: String; let step: String?; let startedAt: String?; let finishedAt: String? }
            guard let row = try ResearchJSON.decoder.decode([Row].self, from: data).first else { return nil }
            // A declined request reads as failed to the desk, which offers to try again later.
            let status = row.status == "declined" ? "failed" : (row.status == "running" ? "reading" : row.status)
            return AnalystRun(ticker: row.ticker, cik: nil, status: status, step: row.step, startedAt: row.startedAt,
                              finishedAt: row.finishedAt, costUsd: nil, error: row.status == "declined" ? row.step : nil)
        }

        /// Sends the last 12 turns (assistant turns trimmed to 1,200 characters) to the `kea-chat`
        /// Edge Function. A 429 is accepted so the function's own envelope can explain the limit.
        func chat(messages: [AnalystChatTurn], focus: String?) async throws -> AnalystChatReply? {
            guard await accessToken() != nil else { throw CloudError.signInRequired }
            struct Body: Encodable { let messages: [AnalystChatTurn]; let ticker: String? }
            let turns = messages.suffix(12).map { turn in
                turn.role == "assistant" && turn.text.count > 1200 ? AnalystChatTurn(role: turn.role, text: String(turn.text.prefix(1200))) : turn
            }
            let data = try await send(path: "functions/v1/kea-chat", method: "POST",
                                      body: try JSONEncoder().encode(Body(messages: Array(turns), ticker: focus)),
                                      accepted: [200, 429], timeout: 60)
            let envelope = try ResearchJSON.decoder.decode(AnalystChatEnvelope.self, from: data)
            let reply = envelope.reply
            return envelope.status == "offline" && reply.status == nil
                ? AnalystChatReply(text: reply.text, actions: reply.actions, suggestions: reply.suggestions, status: "offline") : reply
        }

        // MARK: HTTP

        private func rest<T: Decodable>(_ table: String, query: [URLQueryItem]) async throws -> T {
            let data = try await send(path: "rest/v1/" + table, method: "GET", query: query, accepted: [200])
            return try JSONDecoder().decode(T.self, from: data)
        }

        private func send(path: String, method: String, query: [URLQueryItem] = [], body: Data? = nil,
                          headers: [String: String] = [:], accepted: Set<Int>, timeout: TimeInterval = 15) async throws -> Data {
            guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
                throw CloudError.unavailable
            }
            if !query.isEmpty { components.queryItems = query }
            guard let url = components.url else { throw CloudError.unavailable }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            request.httpMethod = method
            request.setValue(anonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer " + (await accessToken() ?? anonKey), forHTTPHeaderField: "Authorization")
            if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            request.httpBody = body
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard accepted.contains(status) else {
                // Database limits raise "kea_limit: <reason>"; show the reason in Kea's words.
                if let text = String(data: data, encoding: .utf8), let range = text.range(of: "kea_limit: ") {
                    let reason = text[range.upperBound...].prefix { $0 != "\"" }
                    throw CloudError.limit(Self.friendly(String(reason)))
                }
                if status == 401 || status == 403 { throw CloudError.signInRequired }
                throw CloudError.unavailable
            }
            return data
        }

        /// Maps a database `kea_limit` reason to user-facing copy; unknown reasons get a generic retry line.
        static func friendly(_ reason: String) -> String {
            switch reason {
            case "one new analysis per day": "You've asked for today's new analysis already. You can ask for another tomorrow."
            case "the analysis queue is full": "Kea's reading list is full right now. Try again in a few hours."
            case "already being analyzed": "Kea is already reading this one. It'll show up here when it's done."
            default: "Kea needs a moment. Try again shortly."
            }
        }
    }
}

/// A JSON value that round-trips anything PostgREST returns, so rows decode without a schema per table.
enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }
}

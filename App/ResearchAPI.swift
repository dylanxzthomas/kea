import Foundation

enum ResearchAPIError: LocalizedError, Equatable {
    case invalidServer, insecureServer, serverStatus(Int), invalidResponse, mismatchedMode, offline, timedOut

    var errorDescription: String? {
        switch self {
        case .invalidServer: "Enter a server address such as https://research.example.com."
        case .insecureServer: "Use an HTTPS server. Plain HTTP is supported only on localhost or 127.0.0.1 for local development."
        case .serverStatus(let status): "The research server returned an error (\(status)). Try again after checking your connection."
        case .invalidResponse: "The server returned research that could not be verified against the app's data format. No replacement content was loaded."
        case .mismatchedMode: "The server returned sample content for a connected-feed request. It has not been displayed as live research."
        case .offline: "You appear to be offline. Nothing was refreshed."
        case .timedOut: "The research server took too long to respond. Nothing was refreshed."
        }
    }
}

struct ResearchAPI {
    let baseURL: URL

    init(address: String) throws {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw ResearchAPIError.invalidServer
        }
        let isLoopback = ["localhost", "127.0.0.1"].contains(host)
        guard url.scheme?.lowercased() == "https" || (url.scheme?.lowercased() == "http" && isLoopback) else {
            throw ResearchAPIError.insecureServer
        }
        baseURL = url
    }

    func companies() async throws -> [ResearchCompany] {
        let response: ResearchCompaniesResponse = try await get(path: "v1/companies")
        return response.companies
    }

    func feed(symbols: [String], mode: FeedMode) async throws -> ResearchFeedResponse {
        let response: ResearchFeedResponse = try await get(path: "v1/feed", query: [
            URLQueryItem(name: "symbols", value: symbols.sorted().joined(separator: ",")),
            URLQueryItem(name: "mode", value: mode.rawValue)
        ])
        try ResearchFeedValidator.validate(response, requestedMode: mode)
        return response
    }

    private func get<T: Decodable>(path: String, query: [URLQueryItem] = []) async throws -> T {
        let url = baseURL.appendingPathComponent(path)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw ResearchAPIError.invalidServer }
        if !query.isEmpty { components.queryItems = query }
        guard let requestURL = components.url else { throw ResearchAPIError.invalidServer }
        var request = URLRequest(url: requestURL, timeoutInterval: 25)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: throw ResearchAPIError.offline
            case .timedOut: throw ResearchAPIError.timedOut
            default: throw error
            }
        }
        guard let http = response as? HTTPURLResponse else { throw ResearchAPIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw ResearchAPIError.serverStatus(http.statusCode) }
        guard data.count <= 5_000_000 else { throw ResearchAPIError.invalidResponse }
        do { return try ResearchJSON.decoder.decode(T.self, from: data) }
        catch { throw ResearchAPIError.invalidResponse }
    }
}

/// v1 semantic checks shared by the network client and the native fixture check.
enum ResearchFeedValidator {
    static func validate(_ response: ResearchFeedResponse, requestedMode mode: FeedMode) throws {
        guard response.mode == mode else { throw ResearchAPIError.mismatchedMode }
        guard response.items.allSatisfy({ $0.isDemo == (mode == .demo) }),
              Set(response.items.map(\.id)).count == response.items.count,
              response.items.allSatisfy(validBrief) else { throw ResearchAPIError.invalidResponse }
    }

    static func validBrief(_ brief: ResearchBrief) -> Bool {
        guard !brief.id.isEmpty, !brief.symbol.isEmpty, !brief.title.isEmpty,
              ["metadata_only", "source_excerpt", "illustrative"].contains(brief.coverage),
              ["filing", "earnings", "company_update"].contains(brief.kind),
              brief.coverage != "illustrative" || brief.isDemo,
              brief.isDemo || brief.coverage != "metadata_only" || (brief.bullCase.isEmpty && brief.bearCase.isEmpty) else { return false }
        if brief.filingUrl != nil && brief.filingURL == nil { return false }
        let ids = Set(brief.sources.map(\.id))
        guard ids.count == brief.sources.count else { return false }
        let factsValid = brief.facts.allSatisfy { $0.type == "fact" }
        let interpretationsValid = (brief.bullCase + brief.bearCase).allSatisfy { $0.type == "interpretation" }
        let claimsValid = (brief.facts + brief.bullCase + brief.bearCase).allSatisfy {
            !$0.text.isEmpty && !$0.evidenceIds.isEmpty && $0.evidenceIds.allSatisfy(ids.contains)
        }
        let linksValid = brief.sources.allSatisfy {
            guard let url = URL(string: $0.url) else { return false }
            return url.scheme == "https" && url.host != nil
        }
        return factsValid && interpretationsValid && claimsValid && linksValid
    }
}

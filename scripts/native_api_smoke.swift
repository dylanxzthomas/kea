import Foundation

/// Run against a local prototype server with SEC_USER_AGENT unset. This check
/// intentionally makes no third-party requests or actual generation calls.
@main
struct NativeAPISmoke {
    static func main() async throws {
        do {
            _ = try ResearchAPI(address: "http://example.com")
            fatalError("Non-local plaintext server was accepted")
        } catch ResearchAPIError.insecureServer { }
        let demo: ResearchFeedResponse
        let live: ResearchFeedResponse
        if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--fixtures" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2])
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            demo = try decoder.decode(ResearchFeedResponse.self, from: Data(contentsOf: directory.appendingPathComponent("demo.json")))
            live = try decoder.decode(ResearchFeedResponse.self, from: Data(contentsOf: directory.appendingPathComponent("live.json")))
        } else {
            let api = try ResearchAPI(address: CommandLine.arguments.dropFirst().first ?? "http://127.0.0.1:18787")
            let companies = try await api.companies()
            precondition(companies.contains { $0.symbol == "NVDA" })
            demo = try await api.feed(symbols: ["NVDA", "MSFT"], mode: .demo)
            live = try await api.feed(symbols: ["NVDA"], mode: .live)
        }
        precondition(demo.mode == .demo && demo.items.count == 2)
        precondition(demo.items.allSatisfy { $0.isDemo && $0.coverage == "illustrative" })
        precondition(live.mode == .live && live.items.isEmpty && !live.warnings.isEmpty)
        print("PASS: native Codable compatibility, explicit demo labels, missing-configuration live warning, remote HTTP rejection.")
    }
}

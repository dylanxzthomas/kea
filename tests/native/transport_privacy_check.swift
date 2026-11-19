import Foundation

/// NSURLProtocol handles all requests in memory; no network, actual app store,
/// shared cookie jar, keychain or provider is read or written by this check.
private final class OfflineHTTP: URLProtocol {
    private static let lock = NSLock()
    private static var payload = Data()
    private static var captured: [URLRequest] = []

    static func prepare(_ data: Data) { lock.lock(); defer { lock.unlock() }; payload = data; captured = [] }
    static func requests() -> [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let data = Self.payload
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "application/json",
            "Set-Cookie": "unnecessary_reader_id=discard-me; Path=/; Secure; Max-Age=3600",
            "Cache-Control": "public, max-age=3600"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct TransportPrivacyCheck {
    static func main() async throws {
        struct Fixture: Decodable { let payload: ResearchFeedResponse }
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let fixture = try ResearchJSON.decoder.decode(Fixture.self, from: Data(contentsOf: root.appendingPathComponent("contracts/fixtures/source_excerpt.json")))
        // API responses use snake_case, independently of local persistence JSON.
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        OfflineHTTP.prepare(try encoder.encode(fixture.payload))
        let session = ResearchTransport.makeSession(protocolClasses: [OfflineHTTP.self])
        defer { session.invalidateAndCancel() }
        let api = try ResearchAPI(address: "https://reader.invalid/api", session: session)
        let symbols = Array(Set(fixture.payload.items.map(\.symbol)))
        let first = try await api.feed(symbols: symbols, mode: .live)
        let second = try await api.feed(symbols: symbols, mode: .live)
        precondition(first.items == fixture.payload.items && second.items == fixture.payload.items, "Actual API still decodes and validates both responses")
        let requests = OfflineHTTP.requests()
        precondition(requests.count == 2, "Even a cacheable response must not suppress the second explicit refresh")
        precondition(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil }, "Server-set cookie is not returned on subsequent research requests")
        precondition(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil }, "No shared credential is added to these account-free requests")
        precondition(requests.allSatisfy { $0.url?.path == "/api/v1/feed" && $0.url?.query?.contains("symbols=") == true }, "Existing endpoint and explicit symbol scope survive the transport change")
        print("PASS: 5 offline HTTP transport/privacy checks; no actual network, cookies or credentials accessed.")
    }
}

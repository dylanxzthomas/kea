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
        var policyChecks = 0
        func checkPolicy(_ condition: Bool, _ message: String) {
            guard condition else {
                print("FAIL: " + message)
                exit(1)
            }
            policyChecks += 1
        }
        // Check the actual shipping session, not merely requests intercepted by
        // URLProtocol. The stub does not exercise normal HTTP cookie/cache code.
        let shipping = ResearchTransport.session.configuration
        checkPolicy(shipping.httpCookieStorage == nil, "Shipping research session must have no cookie storage")
        checkPolicy(!shipping.httpShouldSetCookies, "Shipping research session must disable automatic cookie acceptance")
        checkPolicy(shipping.urlCredentialStorage == nil, "Shipping research session must have no credential storage")
        checkPolicy(shipping.urlCache == nil, "Shipping research session must have no HTTP URLCache")
        checkPolicy(shipping.requestCachePolicy == .reloadIgnoringLocalCacheData, "Shipping research session must bypass local HTTP cache reads")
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
        precondition(requests.count == 2, "Both explicit API calls reach this in-memory URLProtocol")
        precondition(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil }, "No Cookie header appears on the stubbed requests")
        precondition(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil }, "No Authorization header appears on the stubbed requests")
        precondition(requests.allSatisfy { $0.url?.path == "/api/v1/feed" && $0.url?.query?.contains("symbols=") == true }, "Existing endpoint and explicit symbol scope survive the transport change")
        print("PASS: \(policyChecks) shipping transport-policy checks and 5 in-memory API checks; normal HTTP cookie/cache processing and device traffic were not tested.")
    }
}

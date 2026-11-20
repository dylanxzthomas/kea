import Foundation

// Authored session token/endpoints and intercepted URLProtocol only. No actual
// credentials, app container, TLS server, network/source/model or device access.
private final class ImportHTTP: URLProtocol {
    static var requests: [URLRequest] = []
    static var body = Data()
    static var hold = false
    static var pending: ImportHTTP?
    static var status = 200
    static var responseURL: URL?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        if Self.hold { Self.pending = self } else { finish() }
    }
    func finish() {
        let response = HTTPURLResponse(url: Self.responseURL ?? request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
        Self.pending = nil
    }
    override func stopLoading() {}
}

@main struct OwnerConnectionImportCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        ImportHTTP.body = try Data(contentsOf: input.appendingPathComponent("companies.json"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-connect-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func rejects(_ label: String, _ action: () throws -> Void) {
            do { try action(); preconditionFailure(label) } catch {
                check(!String(describing: error).contains(String(repeating: "c", count: 64)), label + ": error is credential-free")
            }
        }
        func wait(_ predicate: () -> Bool) async throws {
            for _ in 0..<1_000 { if predicate() { return }; try await Task.sleep(for: .milliseconds(1)) }
            preconditionFailure("Authored connection transition did not complete")
        }
        let token = String(repeating: "c", count: 64)
        let local = "http://127.0.0.1:8788"
        let remote = "https://owner.invalid:8443"
        func data(_ address: String = remote, token: String = token) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["schema": "private-owner-session-v1", "address": address, "session_token": token])
        }
        func client(_ address: String, _ credential: String, allowed: [String] = []) throws -> OwnerResearchAPIClient {
            try OwnerResearchAPIClient(address: address, sessionToken: credential,
                                       session: OwnerResearchTransport.makeSession(protocolClasses: [ImportHTTP.self]), allowedHTTPSOrigins: allowed)
        }
        let localChoice = try OwnerConnectionImport(data: data(local + "/"))
        check(!localChoice.requiresReview && localChoice.displayOrigin == local, "Local import keeps quick flow and canonical display origin")
        let remoteChoice = try OwnerConnectionImport(data: data(remote + "/"))
        check(remoteChoice.requiresReview && remoteChoice.displayOrigin == remote && remoteChoice.address == remote, "Remote import stages exact canonical HTTPS origin")
        check(!String(describing: remoteChoice).contains(token) && !String(reflecting: remoteChoice).contains(token), "Default descriptions do not expose staged credential")
        check(ImportHTTP.requests.isEmpty, "Parsing/displaying either import performs no request")
        for address in ["http://owner.invalid", "https://owner.invalid/path", "https://owner.invalid?x=1", "https://owner.invalid#x",
                        "https://u:p@owner.invalid", "https://owner.invalid:443", "https://OWNER.invalid", "https://owner.invalid.",
                        "https://ownér.invalid", "https://%6fwner.invalid", "http://%6cocalhost:8788", "http://localhоst:8788",
                        "https://127.1", "https://0177.0.0.1", "https://0x7f000001", "https://[::1]", "https://owner.invalid:08443",
                        "https://owner.invalid:65536", "https://owner.invalid/../", " https://owner.invalid", "https://owner.invalid\n"] {
            rejects("Unsafe/ambiguous import endpoint refused") { _ = try OwnerConnectionImport(data: data(address)) }
        }
        for invalid in ["", String(repeating: "c", count: 63), String(repeating: "z", count: 64), "sk-authored-provider-key", token + "\n"] {
            rejects("Wrong session-token shape refused") { _ = try OwnerConnectionImport(data: data(token: invalid)) }
        }
        for bytes in [Data(), Data("[]".utf8), Data(repeating: 32, count: 4_097),
                      Data(#"{"schema":"private-owner-session-v1","address":"https://owner.invalid","session_token":true}"#.utf8),
                      Data((#"{"schema":"private-owner-session-v1","address":"https://owner.invalid","address":"https://other.invalid","session_token":""# + token + #""}"#).utf8),
                      Data((#"{"schema":"private-owner-session-v1","address":"https://owner.invalid","add\u0072ess":"https://other.invalid","session_token":""# + token + #""}"#).utf8)] {
            rejects("Malformed/oversized/duplicate import refuses before any request") { _ = try OwnerConnectionImport(data: bytes) }
        }
        var unknown = try JSONSerialization.jsonObject(with: data()) as! [String: Any]; unknown["allowed_origins"] = [remote]
        rejects("Import cannot supply an implicit origin grant list") { _ = try OwnerConnectionImport(data: JSONSerialization.data(withJSONObject: unknown)) }
        rejects("Default client is still loopback only") { _ = try client(remote, token) }
        rejects("One approved origin cannot authorize a different destination") { _ = try client("https://other.invalid", token, allowed: [remote]) }
        check(ImportHTTP.requests.isEmpty, "Refused imports/client construction send nothing")

        var localFactories = 0, remoteFactories = 0, granted: [String] = []
        let owner = OwnerResearchStore(files: .init(directory: root), factory: { address, credential in
            localFactories += 1; return OwnerResearchLoaders(client: try client(address, credential))
        }, remoteFactory: { address, credential, origin in
            remoteFactories += 1; granted.append(origin)
            return OwnerResearchLoaders(client: try client(address, credential, allowed: [origin]))
        })
        try owner.connect(imported: localChoice)
        try await wait { owner.isConnected }
        check(ImportHTTP.requests.count == 1 && owner.returnOrigin == local && localFactories == 1, "Local selected import connects once and verifies its directory/origin")
        let originalSession = owner.sessionID
        let originalRequests = ImportHTTP.requests.count
        rejects("Raw bootstrap cannot auto-approve a remote endpoint") { try owner.connect(bootstrapData: data()) }
        rejects("Local typed path cannot auto-approve a staged remote endpoint") { try owner.connect(imported: remoteChoice) }
        check(owner.sessionID == originalSession && owner.isConnected && owner.returnOrigin == local && remoteFactories == 0,
              "Unapproved remote import preserves existing verified connection and origin")
        remoteChoice.discard()
        rejects("Cancelled import no longer has a usable credential") { try owner.connectRemote(approved: remoteChoice) }
        check(ImportHTTP.requests.count == originalRequests && owner.sessionID == originalSession && remoteFactories == 0,
              "Cancel neither forwards token nor disconnects existing session")
        rejects("Rejected imported data preserves old connection") { try owner.connect(bootstrapData: Data("invalid".utf8)) }
        check(owner.sessionID == originalSession && ImportHTTP.requests.count == originalRequests, "Bad data sends nothing and leaves old connection intact")

        let approved = try OwnerConnectionImport(data: data())
        ImportHTTP.hold = true
        try owner.connectRemote(approved: approved)
        try await wait { ImportHTTP.pending != nil }
        check(remoteFactories == 1 && granted == [remote] && ImportHTTP.requests.count == originalRequests + 1,
              "Only explicit approval constructs the singleton-allowlisted remote client and starts one directory read")
        check(owner.connection == .connecting && owner.returnOrigin == nil, "No verified metadata origin is published before directory validation")
        let request = ImportHTTP.requests.last!
        check(request.url?.absoluteString == remote + "/owner/v1/companies" && request.httpMethod == "GET", "Approved request stays at exact reviewed authority and fixed directory path")
        check(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token && request.url?.query == nil && request.httpBody == nil,
              "Private bearer stays in header, never URL/query/body")
        ImportHTTP.hold = false; ImportHTTP.pending?.finish()
        try await wait { owner.isConnected }
        check(owner.returnOrigin == remote && owner.server == remote && owner.sessionID != originalSession, "Validated directory adopts exact approved origin for return markers")
        let afterApproval = ImportHTTP.requests.count
        rejects("A consumed review capability cannot replay approval") { try owner.connectRemote(approved: approved) }
        check(ImportHTTP.requests.count == afterApproval && remoteFactories == 1, "Repeated approval cannot resend consumed staged credential")
        owner.disconnect()
        check(owner.returnOrigin == nil && !owner.isConnected, "Disconnect clears current endpoint binding")

        // All redirects are refused, including same-authority path changes.
        let transport = OwnerResearchTransport()
        let session = OwnerResearchTransport.makeSession(protocolClasses: [ImportHTTP.self])
        defer { session.invalidateAndCancel() }
        for destination in [remote + "/other", "https://other.invalid/owner/v1/companies"] {
            var followed = true
            let task = session.dataTask(with: URL(string: remote + "/owner/v1/companies")!)
            let redirect = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": destination])!
            transport.urlSession(session, task: task, willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: URL(string: destination)!)) { followed = $0 != nil }
            check(!followed, "Redirect cannot forward bearer to another path or authority")
            task.cancel()
        }
        let remoteClient = try client(remote, token, allowed: [remote])
        ImportHTTP.status = 302
        let beforeRedirect = ImportHTTP.requests.count
        do { _ = try await remoteClient.companies(); preconditionFailure("Redirect status must reject") }
        catch { check(error as? OwnerResearchError == .serverStatus(302), "Redirect response is a failure, never an implicit destination grant") }
        check(ImportHTTP.requests.count == beforeRedirect + 1, "A redirect response creates no second request")
        ImportHTTP.status = 200; ImportHTTP.responseURL = URL(string: "https://other.invalid/owner/v1/companies")
        do { _ = try await remoteClient.companies(); preconditionFailure("Wrong final URL must reject") }
        catch { check(error as? OwnerResearchError == .invalidResponse, "Response from different authority fails exact URL check") }
        ImportHTTP.responseURL = nil
        check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("owner-saved.json").path) &&
              !FileManager.default.fileExists(atPath: root.appendingPathComponent("owner-return.json").path), "Connection import persists no token/session/state file")
        print("PASS: \(checks) owner connection-import/client/store checks; authored credentials, intercepted HTTP, no real network/TLS/device.")
    }
}

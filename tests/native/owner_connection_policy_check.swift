import Foundation

// Pure endpoint construction: no URLSession, listener, token, source or account access.
@main struct OwnerConnectionPolicyCheck {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func accepts(_ address: String, _ origins: [String] = []) -> Bool {
            (try? OwnerConnectionPolicy.baseURL(address: address, allowedHTTPSOrigins: origins)) != nil
        }
        func oldLoopback(_ address: String) -> Bool {
            guard !address.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
                  let url = URL(string: address), ["http", "https"].contains(url.scheme ?? ""),
                  ["127.0.0.1", "localhost"].contains(url.host ?? ""), url.user == nil, url.password == nil,
                  url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
                  url.port.map({ (1...65535).contains($0) }) ?? true else { return false }
            return true
        }
        for address in ["http://127.0.0.1:8788", "http://localhost", "https://localhost/", "https://127.0.0.1:443/",
                        "http://localhost:80", "https://localhost:000443", "http://127.0.0.1:", "http://%6cocalhost",
                        "http://LOCALHOST", "HTTP://localhost", "http://127.1", "http://2130706433", "http://0x7f000001",
                        "http://localhost:0", "http://localhost:65536", "http://user:secret@localhost", "http://localhost/path",
                        "http://localhost?", "http://localhost#", "http://localhost\n", "https://[::1]", "https://owner.example"] {
            check(accepts(address) == oldLoopback(address), "Existing loopback acceptance unchanged")
        }
        let origins = ["https://owner.example", "https://mac.local:8443", "https://192.168.1.7"]
        for origin in origins {
            let base = try OwnerConnectionPolicy.baseURL(address: origin, allowedHTTPSOrigins: origins)
            check(base.absoluteString == origin, "Exact configured origin accepted")
            let slash = try OwnerConnectionPolicy.baseURL(address: origin + "/", allowedHTTPSOrigins: origins)
            check(slash == base, "Sole address root slash resolves to the configured canonical origin")
            let request = base.appendingPathComponent("owner/v1/drafts")
            check(request.scheme == "https" && request.host == base.host && request.port == base.port,
                  "Appending an explicit API path keeps the connection authority fixed")
            check(!accepts(origin), "Remote HTTPS needs an explicit configured allowlist")
        }
        for address in ["http://owner.example", "https://attacker.example", "https://owner.example.attacker.invalid", "https://owner.example:8443",
                        "https://Owner.example", "HTTPS://owner.example", "https://owner.example.", "https://owner.example:443",
                        "https://owner.example:0443", "https://owner.example:0", "https://owner.example:65536", "https://owner.example:",
                        "https://user:secret@owner.example", "https://owner.example/path", "https://owner.example//", "https://owner.example?",
                        "https://owner.example#", "https://%6fwner.example", "https://caf\u{00e9}.example", "https://owner.example\\evil",
                        "https://[2001:db8::1]", "https://127.1", "https://2130706433", "https://0177.0.0.1", "https://0x7f000001",
                        "https://127.0x0.0.1", "https://999.1.1.1", "https://1.2.3", " https://owner.example", "https://owner.example\n"] {
            check(!accepts(address, origins), "Wrong/ambiguous authority or remote URL form refused")
        }
        for bad in ["http://owner.example", "https://owner.example/", "https://owner.example:443", "https://Owner.example", "https://*.example",
                    "https://a..example", "https://-owner.example", "https://owner_.example", "https://127.1", "https://[::1]",
                    "https://" + String(repeating: "a", count: 64) + ".example"] {
            check(!accepts("https://owner.example", ["https://owner.example", bad]), "Malformed allowlist entry fails the configuration")
        }
        check(!accepts("https://owner.example", ["https://owner.example", "https://owner.example"]), "Duplicate origins refused")
        check(!accepts("https://owner.example", Array(repeating: "https://owner.example", count: 9)), "Origin count bounded")
        // A redirect is never a new connection choice; the real transport continues to reject
        // every redirect. This helper likewise cannot approve an unconfigured remote authority.
        check(!accepts("https://redirect.attacker.invalid", origins), "Redirect destination cannot borrow an origin grant")
        check(OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: "http://localhost:80/") == "http://localhost", "Default HTTP port and root share one metadata namespace")
        check(OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: "https://localhost:443/") == "https://localhost", "Default HTTPS port shares one metadata namespace")
        check(OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: "http://127.0.0.1:8788/") == "http://127.0.0.1:8788", "Explicit local port retained for metadata scope")
        check(OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: "https://owner.example/") == "https://owner.example", "Canonical HTTPS namespace can be derived without a connection grant")
        check(!accepts("https://owner.example"), "Metadata canonicalization does not authorize a remote connection")
        check(OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: "https://user:secret@owner.example") == nil, "Credential-bearing metadata origin rejected")
        print("PASS: \(checks) private owner connection-policy checks; construction only, no network or credentials.")
    }
}

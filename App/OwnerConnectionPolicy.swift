//
//  OwnerConnectionPolicy.swift
//  Kea
//
//  Validates the owner-server base URL: loopback (127.0.0.1/localhost, http or https) is accepted as-is;
//  anything else must be a canonical HTTPS origin on a caller-supplied allowlist of at most 8 entries.
//  Used when building owner connections (OwnerConnectionImport, OwnerResearchStore).
//  Design: docs/design/ios-app.md
//

import Foundation

/// The one failure the policy reports: the address is neither loopback nor an allowed HTTPS origin.
enum OwnerConnectionPolicyError: LocalizedError {
    case invalidEndpoint
    var errorDescription: String? { "Choose a loopback owner server or an explicitly configured canonical HTTPS origin." }
}

/// Connection construction only: never reads a source URL, token, account or environment.
/// The caller supplies operator-approved origins from the explicit connection choice. The
/// resulting URL must remain immutable for that connection; redirects remain forbidden by
/// OwnerResearchTransport. This does not replace normal system TLS certificate validation.
enum OwnerConnectionPolicy {
    static func baseURL(address: String, allowedHTTPSOrigins: [String] = []) throws -> URL {
        guard allowedHTTPSOrigins.count <= 8, Set(allowedHTTPSOrigins).count == allowedHTTPSOrigins.count,
              allowedHTTPSOrigins.allSatisfy({ canonicalOrigin($0) }) else { throw OwnerConnectionPolicyError.invalidEndpoint }
        // Preserve the existing local-only client's acceptance exactly, including its root
        // slash/default port behavior. Remote construction below uses the stricter syntax.
        if !address.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
           let url = URL(string: address), ["http", "https"].contains(url.scheme ?? ""),
           ["127.0.0.1", "localhost"].contains(url.host ?? ""),
           url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
           url.path.isEmpty || url.path == "/", url.port.map({ (1...65535).contains($0) }) ?? true { return url }
        let origin = address.hasSuffix("/") ? String(address.dropLast()) : address
        guard canonicalOrigin(origin), allowedHTTPSOrigins.contains(origin), let url = URL(string: origin) else {
            throw OwnerConnectionPolicyError.invalidEndpoint
        }
        return url
    }

    /// Metadata namespace only. Call after this connection's endpoint and directory were
    /// verified. This canonicalizes an origin; it does not authorize a connection or token.
    static func canonicalOrigin(forValidatedAddress address: String) -> String? {
        guard !address.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: address), let scheme = url.scheme, let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", url.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        if ["127.0.0.1", "localhost"].contains(host), ["http", "https"].contains(scheme),
           (try? baseURL(address: address)) != nil {
            let port = url.port
            let defaultPort = scheme == "https" ? 443 : 80
            return scheme + "://" + host + (port.map { $0 == defaultPort ? "" : ":\($0)" } ?? "")
        }
        let origin = address.hasSuffix("/") ? String(address.dropLast()) : address
        return canonicalOrigin(origin) ? origin : nil
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
    private static func canonicalOrigin(_ value: String) -> Bool {
        guard value.utf8.count <= 272, value.utf8.allSatisfy({ $0 < 128 }), value.hasPrefix("https://") else { return false }
        let authority = String(value.dropFirst(8)), parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return false }
        let host = String(parts[0]), labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard host.utf8.count <= 253, !labels.isEmpty,
              labels.allSatisfy({ matches($0, #"\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z"#) }) else { return false }
        if matches(host, #"\A[0-9.]+\z"#) {
            guard labels.count == 4, labels.allSatisfy({ label in
                label.count <= 3 && (label == "0" || !label.hasPrefix("0")) && UInt16(label).map({ $0 <= 255 }) == true
            }) else { return false }
        } else if labels.allSatisfy({ matches($0, #"\A(?:0x[0-9a-f]+|[0-9]+)\z"#) }) { return false }
        if parts.count == 2 {
            let port = String(parts[1])
            guard matches(port, #"\A[1-9][0-9]{0,4}\z"#), let number = UInt32(port), number <= 65535, number != 443 else { return false }
        }
        return true
    }
}

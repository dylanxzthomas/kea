//
//  OwnerConnectionImport.swift
//  Kea
//
//  Parses a user-chosen owner session file (`private-owner-session-v1`: address + session token, at most
//  4 KB) into an `OwnerConnectionImport`, and adds `OwnerResearchStore.connect(imported:)` /
//  `connectRemote(approved:)`. Loopback addresses connect directly; a remote HTTPS origin needs the
//  user's explicit review first. The token never leaves this file except into the connection loaders.
//  Design: docs/design/ios-app.md
//

import Foundation

/// Ephemeral user-selected session capability. UI can inspect only its endpoint
/// and review requirement; its token is accessible only to connection code here.
/// This object is not Codable, hashed, logged or exported. An explicit opted-in
/// connection can create an opaque canonical envelope for the device Keychain.
@MainActor final class OwnerConnectionImport: CustomStringConvertible, CustomDebugStringConvertible {
    let address: String
    let displayOrigin: String
    let requiresReview: Bool
    fileprivate var sessionToken: String?
    nonisolated var description: String { "OwnerConnectionImport(private session; credential redacted)" }
    nonisolated var debugDescription: String { description }

    init(data: Data) throws {
        guard !data.isEmpty, data.count <= 4_096,
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(value.keys) == ["schema", "address", "session_token"],
              value["schema"] as? String == "private-owner-session-v1",
              let address = value["address"] as? String,
              let token = value["session_token"] as? String,
              token.range(of: #"\A[0-9a-fA-F]{64}\z"#, options: .regularExpression) != nil,
              address.utf8.allSatisfy({ $0 < 128 }), !address.contains("%"),
              let json = String(data: data, encoding: .utf8) else { throw OwnerResearchError.invalidConnection }
        // A valid closed object has exactly three string keys and three string
        // values. Counting JSON string tokens also refuses hidden duplicate keys
        // (including escaped spellings) that JSONSerialization would overwrite.
        let strings = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
        guard strings.numberOfMatches(in: json, range: NSRange(json.startIndex..., in: json)) == 6 else { throw OwnerResearchError.invalidConnection }
        if (try? OwnerConnectionPolicy.baseURL(address: address)) != nil,
           let origin = OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: address) {
            self.address = address
            displayOrigin = origin
            requiresReview = false
        } else {
            guard let origin = OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: address), origin.hasPrefix("https://"),
                  let url = try? OwnerConnectionPolicy.baseURL(address: address, allowedHTTPSOrigins: [origin]) else { throw OwnerResearchError.invalidConnection }
            self.address = url.absoluteString
            displayOrigin = origin
            requiresReview = true
        }
        sessionToken = token
    }

    /// Drop the staged capability on Cancel/replacement/disappearance. Swift's
    /// memory model does not promise erasure of previously allocated String bytes.
    func discard() { sessionToken = nil }

    /// Connection construction stays here so no UI-facing accessor returns the token.
    func loaders(in store: OwnerResearchStore, remoteApproved: Bool) throws -> OwnerResearchLoaders {
        guard let token = sessionToken, requiresReview == remoteApproved else { throw OwnerResearchError.invalidConnection }
        return try store.importedConnectionLoaders(address: address, sessionToken: token,
                                                  approvedHTTPSOrigin: remoteApproved ? displayOrigin : nil)
    }

    func rememberingIntent() throws -> OwnerConnectionRememberingIntent {
        guard let token = sessionToken else { throw OwnerResearchError.invalidConnection }
        let bytes = try JSONSerialization.data(withJSONObject: ["schema": "private-owner-session-v1", "address": displayOrigin, "session_token": token])
        return OwnerConnectionRememberingIntent(origin: displayOrigin, bytes: bytes)
    }
}

extension OwnerResearchStore {
    /// Local imports keep their existing immediate flow. Merely parsing an
    /// imported remote endpoint is never a grant to send its credential.
    func connect(imported choice: OwnerConnectionImport, remember: Bool = false) throws {
        guard !choice.requiresReview else { throw OwnerResearchError.invalidConnection }
        try establishImportedConnection(choice, remoteApproved: false, remember: remember)
    }

    /// Called only by the explicit Connect action after showing this exact
    /// staged HTTPS origin. The allowlist contains this one origin only.
    func connectRemote(approved choice: OwnerConnectionImport, remember: Bool = false) throws {
        guard choice.requiresReview else { throw OwnerResearchError.invalidConnection }
        try establishImportedConnection(choice, remoteApproved: true, remember: remember)
    }

    private func establishImportedConnection(_ choice: OwnerConnectionImport, remoteApproved: Bool, remember: Bool) throws {
        defer { choice.discard() }
        if remember && !canRememberConnection { throw OwnerConnectionVaultError.unavailable }
        let proposed = try choice.loaders(in: self, remoteApproved: remoteApproved)
        let intent = remember ? try choice.rememberingIntent() : nil
        beginConnect(proposed, address: choice.address, remembering: intent, forgetRememberedOnSuccess: !remember)
    }
}

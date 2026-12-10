//
//  OwnerConnectionVault.swift
//  Kea
//
//  Optional "remember this connection" storage for the owner server. `OwnerConnectionVault.device` is
//  a single app-private Keychain item (this device only, requires a passcode, not synced, at most 4 KB)
//  on physical iOS devices; the simulator and other targets get `.unavailable` unless a fake is injected.
//  Used by OwnerResearchStore to restore a remembered connection at launch.
//  Design: docs/design/ios-app.md
//

import Foundation
#if os(iOS) && !targetEnvironment(simulator)
import Security
#endif

/// User-facing vault failures; `.locked` means the Keychain item is unreadable until the device is unlocked.
enum OwnerConnectionVaultError: LocalizedError {
    case unavailable, locked, invalidItem, operationFailed
    var errorDescription: String? {
        switch self {
        case .unavailable: "Remembering a connection is unavailable here. Use a session file or connect for this session."
        case .locked: "Unlock this iPhone to access its remembered connection."
        case .invalidItem: "The remembered connection could not be verified. Forget it or choose a current session file."
        case .operationFailed: "The remembered connection could not be updated. Unlock this iPhone and check that a device passcode is set."
        }
    }
}

/// One app-private item, never a file, defaults value, URL credential or shared keychain.
/// Construction performs no I/O. Simulator/non-iOS targets require an injected fake.
@MainActor
struct OwnerConnectionVault {
    let isAvailable: Bool
    let read: () throws -> Data?
    let write: (Data) throws -> Void
    let remove: () throws -> Void
    var deferredRead: (() async throws -> Data?)? = nil

    func readDeferred() async throws -> Data? {
        if let deferredRead { return try await deferredRead() }
        return try read()
    }

    static var unavailable: OwnerConnectionVault {
        OwnerConnectionVault(isAvailable: false, read: { throw OwnerConnectionVaultError.unavailable },
                             write: { _ in throw OwnerConnectionVaultError.unavailable },
                             remove: { throw OwnerConnectionVaultError.unavailable })
    }

    static var device: OwnerConnectionVault {
        #if os(iOS) && !targetEnvironment(simulator)
        return OwnerConnectionVault(isAvailable: true, read: { try OwnerDeviceConnectionVault.read() },
                                    write: { try OwnerDeviceConnectionVault.write($0) },
                                    remove: { try OwnerDeviceConnectionVault.remove() }, deferredRead: {
            try await Task.detached(priority: .userInitiated) { try OwnerDeviceConnectionVault.read() }.value
        })
        #else
        return .unavailable
        #endif
    }
}

/// The pending explicit opt-in stays opaque to UI/debug output until authentication.
@MainActor
final class OwnerConnectionRememberingIntent: CustomStringConvertible, CustomDebugStringConvertible {
    let origin: String
    private var bytes: Data?
    nonisolated var description: String { "OwnerConnectionRememberingIntent(credential redacted)" }
    nonisolated var debugDescription: String { description }

    init(origin: String, bytes: Data) {
        self.origin = origin
        self.bytes = bytes
    }

    func store(in vault: OwnerConnectionVault) throws {
        guard let bytes else { throw OwnerConnectionVaultError.invalidItem }
        try vault.write(bytes)
    }

    func discard() {
        if let count = bytes?.count { bytes?.resetBytes(in: 0..<count) }
        bytes = nil
        // Swift value copies and the networking client are not guaranteed zeroized.
    }
}

#if os(iOS) && !targetEnvironment(simulator)
/// The Keychain-backed implementation behind `OwnerConnectionVault.device`. Reads reject items whose
/// accessibility class is not `WhenPasscodeSetThisDeviceOnly`, so a downgraded item is treated as invalid.
private enum OwnerDeviceConnectionVault {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.dylanszeto.research") + ".private-owner-connection",
         kSecAttrAccount as String: "primary-v1",
         kSecAttrSynchronizable as String: false]
    }

    private static func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        if status == errSecInteractionNotAllowed { throw OwnerConnectionVaultError.locked }
        throw OwnerConnectionVaultError.operationFailed
    }

    static func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let item = result as? [String: Any],
              item[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String,
              let bytes = item[kSecValueData as String] as? Data, !bytes.isEmpty, bytes.count <= 4_096 else {
            throw OwnerConnectionVaultError.invalidItem
        }
        return bytes
    }

    static func write(_ bytes: Data) throws {
        guard !bytes.isEmpty, bytes.count <= 4_096 else { throw OwnerConnectionVaultError.invalidItem }
        let attributes: [String: Any] = [kSecValueData as String: bytes,
                                       kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
#endif

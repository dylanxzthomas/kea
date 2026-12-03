import Foundation
import Security

/// Keeps the signed-in session in this device's Keychain (not synced, readable after first unlock,
/// so background refresh works). Debug's fake funnel uses an in-memory vault.
struct AccountSessionVault: Sendable {
    let read: @Sendable () -> AccountSession?
    let write: @Sendable (AccountSession) -> Void
    let remove: @Sendable () -> Void

    static let device = AccountSessionVault(read: { Keychain.read() }, write: { Keychain.write($0) }, remove: { Keychain.remove() })

    static func memory() -> AccountSessionVault {
        let box = Box()
        return AccountSessionVault(read: { box.value }, write: { box.value = $0 }, remove: { box.value = nil })
    }

    private final class Box: @unchecked Sendable { var value: AccountSession? }

    private enum Keychain {
        static var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.dylanszeto.research") + ".account-session",
             kSecAttrAccount as String: "supabase-v1",
             kSecAttrSynchronizable as String: false]
        }

        static func read() -> AccountSession? {
            var request = query
            request[kSecReturnData as String] = true
            request[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, data.count <= 16_384 else { return nil }
            return try? JSONDecoder().decode(AccountSession.self, from: data)
        }

        static func write(_ session: AccountSession) {
            guard let data = try? JSONEncoder().encode(session) else { return }
            let attributes: [String: Any] = [kSecValueData as String: data,
                                             kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            }
        }

        static func remove() { SecItemDelete(query as CFDictionary) }
    }
}

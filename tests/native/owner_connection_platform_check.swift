import Foundation

// Construction is the only operation on physical-iPhone builds. Unsupported
// targets exercise only the unavailable closures, never SecItem or user data.
@main struct OwnerConnectionPlatformCheck {
    @MainActor static func main() throws {
        let vault = OwnerConnectionVault.device
        #if os(iOS) && !targetEnvironment(simulator)
        precondition(vault.isAvailable, "Physical iPhone retains its explicit device adapter")
        print("PASS: physical-iOS vault construction; no Keychain operation.")
        #else
        precondition(!vault.isAvailable, "Simulator/non-iOS construction must be memory-only")
        var rejected = 0
        let operations: [() throws -> Void] = [
            { _ = try vault.read() },
            { try vault.write(Data()) },
            { try vault.remove() }
        ]
        for operation in operations {
            do { try operation(); preconditionFailure("Unavailable adapter accepted an operation") }
            catch OwnerConnectionVaultError.unavailable { rejected += 1 }
        }
        precondition(rejected == 3)
        print("PASS: 4 unsupported-platform capability/operation checks; unavailable adapter only, no SecItem.")
        #endif
    }
}

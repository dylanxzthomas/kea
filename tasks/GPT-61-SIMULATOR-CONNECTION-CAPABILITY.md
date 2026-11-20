# Simulator connection-vault capability

Implemented from Root603a58f after Claude21's installed unsigned-simulator observations. Those warnings established that vault operations failed; they did not establish that an old credential exists or that an item could safely be deleted. No actual Keychain lookup, mutation, user data, simulator operation, device install, network or model request was performed here.

## Change

`OwnerConnectionVault.device` now selects its real adapter only for `os(iOS) && !targetEnvironment(simulator)`. Simulator and non-iOS targets receive the unavailable adapter; the simulator binary also excludes the Security implementation. Existing Store guards skip remembered lookup and post-connect deletion when this capability is unavailable, and the UI hides Remember controls. Simulator connections remain memory-only. This does not inspect, erase or claim absence of any previously stored item.

The physical-iPhone adapter, accessibility class, exact-origin policy and real read/write/delete failure reporting are unchanged. Injected authored fake vaults remain available for lifecycle regression coverage.

## Verification

- New `tests/native/owner_connection_platform_check.swift`:4 unsupported-platform construction/operation checks passed on macOS; only unavailable closures executed.
- That same small probe plus Vault typechecked successfully against `arm64-apple-ios18.0-simulator` and `arm64-apple-ios18.0` with their installed official SDKs. Neither binary was executed; no real Security call occurred. The physical probe deliberately performs construction only even if executed later.
- Existing41 remembered-connection fake-vault lifecycle checks passed using canonical Foundation sources and freshly authored temporary fixtures.
- `git diff --check` passed. No whole-app build or installed-app gesture pass was repeated. Root owns final combined build/UI verification and native runner integration; the standalone platform probe has no fixture dependency.

Minimal probe invocation: `xcrun swiftc -swift-version 5 -parse-as-library App/OwnerConnectionVault.swift tests/native/owner_connection_platform_check.swift -o /tmp/owner-platform-check`, then execute that temporary binary on macOS. Platform SDK checks add `-typecheck -sdk <xcrun SDK path> -target <target>` and omit execution.

# Optional remembered owner connection

Implemented from Root429c83f in isolated `gpt/remembered-connection-20`; prior Ask recovery is preserved. Root approved the narrow addition, production one-line injection and Connection UI overlap. No real Keychain, operator cache, token, key, ledger, user save, source/model request, simulator install or physical device was accessed. All runtime storage tests inject an authored fake.

## Result

- Memory-only remains default. **Remember new connection on this iPhone** applies only to a new file/manual connection, after successful directory validation for the same connection session.
- One app-private generic-password item uses `WhenPasscodeSetThisDeviceOnly` and non-synchronizing storage. It has no fallback, shared group, UserDefaults entry, reading-data field or automatic reconnect. Payload is the existing closed bounded canonical origin/session-token envelope; descriptions redact the opaque pending data.
- Returning users explicitly **Reconnect to** the exact displayed origin. The item is reread and revalidated before forwarding its token; an origin change requires fresh review, never sends to the changed origin under an old button, and preserves the current connection. Existing system TLS, loopback policy and no-redirect client are unchanged. Reconnect performs directory GET only.
- Successful new Remember-off connections remove an older remembered entry; failed/cancelled candidates preserve it. Explicit remembered reconnect preserves the existing choice independently of the new-connection toggle.
- **Forget** removes only the remembered item and revokes pending opt-in, preserving live memory session, immutable saves, reading position and return markers. **Disconnect** also cancels/transiently clears the live session. Deletion failure is honest; memory disconnect still happens and the item may remain. No automatic retry occurs.
- Done revokes pending opt-in synchronously; back/swipe disappearance is a fallback. It does not cancel an originally Remember-off replacement's delete-on-verified-success intent. Internal connection replacement uses transient clear rather than user Disconnect, avoiding premature deletion. Late/invalid/cancelled directory results never store a credential.
- Default Store constructors—including synthetic galleries and authored checks—have an unavailable vault. Only production `ResearchApp` explicitly injects `.device`; its macOS implementation is also unavailable. Construction does no storage I/O. The explicitly opened Connection screen may read the one local item; rendering never starts network work.

## Independent review corrections

Core independently reviewed the WIP and ran35 fake-vault checks. Three concrete lifecycle findings were corrected: successful rereads clear stale read warnings; form dismissal preserves Remember-off deletion intent; Done revokes a Remember-on intent before SwiftUI's later disappearance callback. Additional authored cases cover late replaced connections, invalid catalog proof and public export/reset/private-read isolation. Final test count follows below.

## Changed paths and integration

Production: new `App/OwnerConnectionVault.swift`; `OwnerResearchStore.swift`, `OwnerConnectionImport.swift`, `OwnerWorkspaceViews.swift` Connection section, and one production injection in `ResearchApp.swift`. The Connection diff overlaps Root's separate value-first/Today separation copy by a few lines; retain Root's newer introduction and public-feed wording when integrating.

Tests: new `tests/native/owner_connection_vault_check.swift`; canonical native runner adds the vault and focused check. `tests/native/check_owner_http.py` now snapshots the canonical complete Foundation source set rather than its stale two-file Store dependency list, so it includes Vault/filings/questions/return dependencies without duplication. No actual HTTP server was run for this task.

Docs: [storage/lifecycle contract](../docs/REMEMBERED-OWNER-CONNECTION.md), scoped OwnerStore/pilot/privacy-map updates. Root owns newer privacy/manifest/backend text; these changes are additive to retention semantics, not a rewrite of current AI/data-flow disclosures. Project-source generation remains Root-owned; the author built a temporary project snapshot that discovers the new Swift source automatically, without changing repository project/Info/manifest files.

## Verification and limits

- `python3 scripts/check_owner_native.py`: all13 authored Foundation runners passed, **965 checks** total, including41 focused remembered-connection checks. Core independently reproduced the initial35 focused cases; the final6 add read-marker/export/reset isolation, late replacement and invalid directory coverage. All use authored fixtures/fake storage; no real Keychain, network, model, user data or device calls. Frozen final log: `/tmp/remembered-owner-native-final20.log`.
- `python3 -m py_compile scripts/check_owner_native.py tests/native/check_owner_http.py` passed. The HTTP compiler helper now includes the canonical source set; its actual-server acceptance path was not run for this task.
- Generic unsigned Debug iOS build **succeeded**, including the iOS-only Security adapter, from an owned temporary source/project snapshot. Log `/tmp/remembered-connection-ios20-build.log`. No signing, provisioning, device install or real `SecItem` call occurred.
- Swift parse and diff whitespace checks passed. No live Remember control was enabled. Physical passcode/locked-device/system-Keychain status behavior, actual taps/VoiceOver and persistence across a signed iPhone relaunch remain unverified.

The specific passcode class's no-backup/sync semantics are supported by the official Apple references in the contract. They apply to the remembered item, not user-held original session files, other application backups, perfectly erased memory or server-side bearer revocation. Remember does not persist conversations or unresolved job identities and never auto-submits work.

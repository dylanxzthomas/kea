# Optional remembered private connection

Memory-only is the default. The iPhone Connection screen offers an explicit **Remember new connection on this iPhone** choice for a new session-file/manual connection. A remembered connection removes repeat file-picker work; it does not create an app account, publish research, persist chat history or make a backend reachable.

## Exact lifecycle

| Action | Credential behavior | Network behavior |
|---|---|---|
| App/Store construction | No credential lookup/write; default Store adapter unavailable | None |
| Explicit Connection screen | Reads one local item to display its origin, if available | None |
| New Connect, Remember off | Memory client; after verified directory, removes any previous remembered item | Existing directory GET |
| New Connect, Remember on | Stages opaque bytes; stores only after directory validation and same-session proof | Existing directory GET |
| Failed/cancelled/replaced candidate | No new remembered write or automatic retry | Existing cancellation/session guards |
| Done/back before opt-in authentication finishes | Revokes pending opt-in; an originally Remember-off successful replacement still forgets the old item | Does not start another request |
| Explicit Reconnect to displayed origin | Rereads the item, checks exact origin, preserves it | Directory GET only |
| Forget | Removes only this remembered item; keeps live memory session, saved drafts and read markers | None |
| Disconnect | Cancels memory session and attempts Forget; deletion failure remains visible | No new request |

Reconnect requires explicit action even when an item exists. A changed/malformed/newer payload cannot silently authorize another origin, repair stored state or trigger networking. Remember does not expand HTTPS origins from source URLs or server responses; remote clients retain exact approved origins, ordinary system TLS and no redirects. Local loopback behavior remains unchanged. Closed imported session files still reject additional fields; a file cannot switch retention on.

Internal `beginConnect` uses a separate transient clear, because calling user-facing Disconnect during every connection replacement would erase the item before verification. Pending opt-in is discarded on failure, replacement, Disconnect and form exit. A stale directory reply cannot store into another session. If a write cannot be confirmed, the live connection stays usable with an honest warning; if deletion fails, the app says the remembered credential may remain. No fallback to weaker storage or automatic retry is made. The Connection form stays open on retention failure so the warning is not hidden by successful authentication.

## Storage and platform boundaries

Only production `ResearchApp` injects `.device`. That adapter is available only on physical iOS targets; Simulator and non-iOS builds use `.unavailable` and remain memory-only, without any Keychain query or deletion. This is a platform capability boundary, not a claim that an unreadable item is absent. Real physical-device read/write/deletion failures remain visible. The one app-private generic-password item uses a fixed service/account, `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`, `kSecAttrSynchronizable=false`, no shared access group and at most4096 bytes of closed canonical origin/token data. Default Store and macOS test/gallery adapters are unavailable/non-writing. Tests inject a fake; no real Keychain item is accessed by this implementation task.

The class requires a device passcode, is available while unlocked, and is invalidated when that passcode is removed. Apple describes its exclusion from backup/sync/escrow in [Apple Platform Security](https://help.apple.com/pdf/security/en_US/apple-platform-security-guide.pdf), and the access/passcode behavior in [the API reference](https://developer.apple.com/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly). This is why it is used instead of `WhenUnlockedThisDeviceOnly`: Apple's [accessibility guide](https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility) permits same-device restoration for ordinary device-only classes and treats a passcode-less device as unlocked. There is no silent downgrade if the stronger class is unavailable. [Synchronization rules](https://developer.apple.com/documentation/security/ksecattrsynchronizable) remain disabled.

The protection governs retrieval of the stored item; it does not erase an already authenticated memory client when the phone locks. Swift copies of String/Data are not guaranteed perfectly zeroized. The original imported file and its user-managed copies/backups remain outside this feature. Private saved research and read markers keep their existing backup/access behavior. A new device, changed app signing identity, removed passcode or unavailable item can require a new import; the app does not promise that uninstall revokes the server bearer. Explicit targeted deletion follows Apple's [Keychain deletion guidance](https://developer.apple.com/documentation/security/updating-and-deleting-keychain-items); deleting a local item does not revoke its value server-side.

## Data controls and remaining verification

No remembered-connection fields are added to public reading-data export or UserDefaults. Existing public server preferences and private origin-scoped read markers keep their separate contracts; neither receives the bearer token. Public reading reset does not access the Keychain item; use Forget in Connection. Forget does not remove saved research, source permissions, reading anchors or return markers. Existing memory-only question/job identities remain memory-only: remembering a connection does not resume or resubmit unresolved work after relaunch.

Authored fake-vault tests cover opt-in and post-validation timing, exact-origin restore, default isolation, cancellation/replacement/late replies, write/read/delete failures, no automatic retry, malformed-item preservation, and saved/read/export/reset separation. Generic compilation is separate from actual iPhone behavior. Real signed-device tests still need explicit authorization: passcode/unlocked/locked errors, save→kill→relaunch→explicit reconnect, Forget after relaunch, and confirmation that current TLS/redirect behavior and server-side spend gates remain unchanged. No live Remember action was enabled by this task.

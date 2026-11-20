# Private assistant: local host to iPhone readiness

November 20,2026. This is an **offline review artifact**, not a deployment. No proxy, certificate, account, public listener, signing asset or phone installation was created. Start with the existing local pilot; change its network reachability only after the operator reviews the concrete private-interface/DNS/TLS configuration. The app remains private AI research, unreviewed and unpublished.

## What is ready and what blocks the phone

| Boundary | Current evidence / next requirement |
|---|---|
| Native connection | The default client/manual/raw-bootstrap flow stays local. A selected remote session file now stages its exact canonical HTTPS origin for explicit Connect/Cancel before forwarding its token. Normal TLS and redirect refusal remain. |
| Backend | `scripts/run_private_assistant.py` provides explicit `--serve`, canonical origin policy, bearer authentication, one durable job worker and the existing capped research/question paths. It binds only `127.0.0.1`. |
| Private TLS route | No reachable HTTPS origin, trusted certificate chain, private DNS/interface or installed proxy is established by this phase. `nginx` was not found on this process's PATH. The example is loopback-only and intentionally cannot serve a real phone. |
| Device | November20 morning: the user confirmed the paired target. Read-only details show iOS26.6.1 and Developer Mode enabled, but its current connection is unavailable and Xcode cannot select it. Connect/unlock the confirmed phone before installation. |
| Direct LAN permission | Root `9427fa6` adds `NSLocalNetworkUsageDescription` to the plist and project generator for the explicitly chosen private server. Allow/Deny/reconnect still needs a physical-device test. The ATS local-network key serves a different purpose. |
| Signing | Public team identifier **LTXW9NBF3F** is supplied. The project does not declare a development team. Read-only morning verification found existing Apple Development identities but no matching local provisioning profile. Automatic approval review rejected the signing build because automatic signing may contact Apple or change provisioning assets. Explicit authorization is pending; no profile, registration or signed installation was created. |

A simulator's `127.0.0.1` reaches this Mac. A physical iPhone's `127.0.0.1` reaches the phone itself. A signed build alone does not make the backend reachable.

For a direct LAN route, include Root's reviewed purpose message and test Allow/Deny/reconnect on the actual phone. [Apple's Local Network privacy note](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) covers outgoing TCP and URLSession; [the purpose-string key](https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription) explains direct local-host use. No Bonjour discovery or multicast entitlement is needed for this unicast-only client. HTTPS trust and user approval of the imported origin do not replace the OS permission. A first permission interaction can fail before the user responds; use the explicit connection recovery, never an automatic question/research retry.

```mermaid
flowchart LR
    Phone[iPhone: approved HTTPS origin] -->|future private TLS route| Proxy[Operator-controlled TLS front end]
    Proxy -->|HTTP on same host only| API[127.0.0.1:8788: bearer + exact origin]
    API --> Jobs[One locked durable job worker]
    Jobs --> Stores[Separate local research / cost / job SQLite]
```

## 1. Prepare one private operator configuration

Copy [runtime.template.json](examples/private-host/runtime.template.json) outside the repository into an operator-owned `0700` directory; keep manifest/plan/key files `0600`. The template contains placeholders, no live contact/model/pricing/grant/hash/key, and intentionally fails validation until filled. Use existing research/canonical-cost files, a separate durable job DB, and an explicit metadata cache path on **local persistent storage**, not a network/synced shared volume. One operator service owns these paths; do not create a second job DB to evade a prior request/attempt.

Set the exact **already-initialized** canonical cost period/cap. `authorized_remaining_usd` is the initial grant ceiling after all earlier committed/reserved/unknown spending, not current mutable remaining. Require `cap_usd <= authorized_remaining_usd <=20`; attempts remain at most $0.20 and fit that cap. Restart uses the same ledger; it never refreshes a 20-dollar allowance, refunds a timeout or deletes old periods/holds. The user extended development through noon November20. The separate same-grant handoff already established a frozen manual-use period from07:00November20 through07:00November21 with only18.92931100USD of the original20USD grant. Use that existing frozen manifest/cap for any restart; neither this runbook nor a later development deadline initializes or extends a grant. See [handoff rules](MANUAL-ALLOWANCE-HANDOFF.md).

`questions` needs explicit verified model/rates/limits; setting it to `null` disables that capability. Template execution uses existing default sizes/time, not a new capacity grant. Set explicit reasoning/input/output changes only when separately authorized. A provider preflight failure is not permission to truncate sources or expand a budget.

`plans: []` leaves filing research disabled. To enable it, Root supplies frozen existing `operator-generation-v1` config paths and actual raw/normalized snapshot hashes; every plan must match the same period/cap and retain its explicit source permissions. The server reacquires and checks those hashes; changed/unprepared sources block rather than guess. Do not insert invented hashes, new public-display grants or a model/provider key into the app.

Choose exactly one provider credential source: `api_key_file` or an explicit `api_key_env`. The dedicated 64-hex owner token is supplied as `OWNER_RESEARCH_TOKEN` only on serve. Provider and owner credentials must differ. Inject them privately through the operator's existing process environment/configuration; never put their values in shell command arguments, git, screenshots or this document. The app receives only the owner session token.

From the repository root, **configuration/path-only dry-run**:

```sh
python3 scripts/run_private_assistant.py --config /ABSOLUTE_PRIVATE_DIRECTORY/runtime.json
```

It reads explicit manifest/plan JSON and path metadata, not credential environments/key files or DB contents; creates no jobs/cache, starts no worker and accesses no source/provider. Serve later performs a read-only active-period/schema/cap check before credential use. A missing period is an operator preflight problem; this launcher does not initialize it.

## 2. Review the TLS front end without starting it

[nginx.conf.in](examples/private-host/nginx.conf.in) is an isolated **loopback-only** review template. Its reserved origin `https://research.example.invalid:9443`, missing certificate paths and `127.0.0.1` bind are deliberate. No certificate request/creation/installation or proxy startup command is part of this phase.

For a later authorized private-host candidate, the operator must supply an actual hostname resolving to the chosen private interface, an already available certificate/chain accepted by normal iOS trust, matching key paths, network reachability and explicit private access restrictions. Review the literal replacement configuration first. Change only the proxy's bind to that specifically approved private interface; keep Python on127.0.0.1. No `0.0.0.0` / `[::]`, public DNS/port forwarding/tunnel or broad firewall opening is implied. If those prerequisites are absent, stop at the artifact.

The same exact origin must appear in runtime `https_origins`, proxy Host/optional-Origin gates and the privately transferred app session file. The certificate covers that origin's hostname; scheme/port are not certificate DNS names. A nondefault port appears in Host and origin. Default `443` is omitted. The typed Python policy checks authority; **it does not prove the request arrived over TLS**. Only the separately configured trusted front end/network provides that boundary.

Template behavior and review points:

- Case-sensitive anchored Host/Origin maps; original Host is passed with `$http_host`, never rewritten to a trusted constant. Original Authorization/Origin pass through. Backend authentication/duplicate-header checks remain authoritative. No CORS wildcard, injected bearer, TLS exception or client-derived policy selection.
- Transfer-Encoding/Expect rejection and 4096-byte input bound complement backend framing/JSON/path checks. The proxy may buffer a bounded request before backend authentication; this is not a claim of authentication before front-end body buffering.
- `proxy_pass` has no URI component and no rewrite. Backend still admits positive bodies only on its exact two assistant POST targets. No redirect following, upstream retry, HTTP cache, stored response or response temp file; no source/body/authorization access log. Do not enable debug logging with private traffic.
- Forwarded identity headers are removed. Python still rate-limits the socket peer; behind this same-host proxy, callers share its loopback peer allowance. Forwarded headers neither identify a user nor prove TLS.

These choices use [NGINX's documented proxy/header/buffering controls](https://nginx.org/en/docs/http/ngx_http_proxy_module.html), [case-sensitive map regexes](https://nginx.org/en/docs/http/ngx_http_map_module.html), [address-specific listeners/body bounds](https://nginx.org/en/docs/http/ngx_http_core_module.html) and [explicit TLS certificate configuration](https://nginx.org/en/docs/http/ngx_http_ssl_module.html). No installed NGINX engine/TLS test was available here. A later operator must run its own configuration test and real header/framing/redirect/authentication tests before enabling a private bind; authored Python tests do not prove proxy behavior.

## 3. Explicit local service lifecycle

Once Root has verified the existing ledger/source plans and injected credentials privately, the operator can intentionally start **one** process:

```sh
python3 scripts/run_private_assistant.py --config /ABSOLUTE_PRIVATE_DIRECTORY/runtime.json --serve
```

It stays bound to127.0.0.1. With a nonempty private-origin policy, ordinary localhost Host requests are refused; callers/proxy must preserve the configured external authority. An unauthenticated correct-origin request returns `401`; that is not a failed company load or TLS proof.

Startup acquires the job DB's `.worker.lock` before recovering interrupted work. Never remove/replace that lock file while a process may hold it: a new inode could bypass the existing lock. Previously queued authenticated requests can execute on explicit restart; interrupted running requests become failed without automatic model retry/refund. Audit the durable queue and ledger before restarting. Keep this one process/durable set; do not start multiple model replicas or reset SQLite paths to retry.

At period end new question/research admission is disabled; reads/receipt replays remain distinct. This is not automatic process shutdown. At the user's stop time, stop proxy admission and send SIGTERM or foreground Ctrl-C to the assistant. The signal only requests shutdown: HTTP stops and an active bounded attempt finishes/records its state before ownership is released. If the initial 35-second worker-close wait expires, the runtime retains ownership and keeps waiting; it does not grant a lock deletion, refund or retry. Wait for actual process exit. External hard-kill/crash leaves conservative durable interruption/spending state.

## 4. Back up the stopped set, not one SQLite file

Stop **all** research/cost/job writers first, not only the proxy. The worker lock cannot detect an unrelated standalone generator. Use a new `0700` backup-parent directory already prepared by the operator. The example is default dry-run:

```sh
python3 docs/examples/private-host/backup_stopped.example.py \
  --config /ABSOLUTE_PRIVATE_DIRECTORY/runtime.json \
  --destination /ABSOLUTE_PRIVATE_BACKUP_PARENT/new-backup
```

Only after the operator confirms every writer stopped:

```sh
python3 docs/examples/private-host/backup_stopped.example.py \
  --config /ABSOLUTE_PRIVATE_DIRECTORY/runtime.json \
  --destination /ABSOLUTE_PRIVATE_BACKUP_PARENT/new-backup \
  --copy --writers-stopped
```

The example refuses an active assistant flock and an existing destination. It copies research/cost/job databases as one stopped set using [SQLite's backup API through Python](https://docs.python.org/3/library/sqlite3.html#sqlite3.Connection.backup), including committed WAL state, checks destination integrity and publishes only a completed set. File permissions remain private; failure removes only its own temporary staging directory. It copies no provider key/token/config. Backups contain private questions/source research and are not public exports.

Restore only through a separately reviewed stopped-service operation. Keep all three stores together and preserve original manifest/plan provenance privately. **Do not restore an older cost ledger to erase spending**, combine new job records with an old research/cost DB, remove unknown holds or treat restored jobs as permission for another attempt. Reconcile any external provider uncertainty first. This example does not implement restore, cloud replication, forensic recovery or an atomic multi-process snapshot; coherent copying depends on all writers being stopped.

## 5. Existing-asset physical iPhone build, no provisioning changes

Apple requires device signing/provisioning and [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device). These are independent of backend HTTPS. Inventory destinations without installing or opening account/keychain content:

```sh
xcrun devicectl list devices
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -showdestinations
```

Select the **available paired physical iPhone**, not a simulator/unavailable remembered device. The operator supplies its actual identifier and an **already existing** development profile name/UUID. Missing eligible signing assets remain a blocker; the public team ID is insufficient by itself. The following is a future build recipe, **not executed in this phase**:

```sh
: "${OWNER_DEVICE_ID:?Set the available paired physical iPhone identifier}"
: "${OWNER_EXISTING_PROFILE:?Set an existing eligible development profile name or UUID}"
OWNER_DEVICE_BUILD=/private/tmp/research-existing-assets-iphone
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Debug -destination "platform=iOS,id=$OWNER_DEVICE_ID" \
  -derivedDataPath "$OWNER_DEVICE_BUILD" \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=LTXW9NBF3F \
  CODE_SIGN_IDENTITY='Apple Development' \
  PROVISIONING_PROFILE_SPECIFIER="$OWNER_EXISTING_PROFILE" \
  CODE_SIGNING_ALLOWED=YES build
```

There is no `-allowProvisioningUpdates`, device-registration/authentication-key flag, account access or certificate/profile creation/download step. Manual signing intentionally fails if existing assets are ineligible; stop on that exact failure rather than changing signing policy. [Apple's build-setting reference](https://developer.apple.com/documentation/Xcode/build-settings-reference) distinguishes these modes. Xcode's installed help confirms that provisioning-update flags authorize changes; none are used here.

After a separately confirmed successful signed build and authorized install:

```sh
xcrun devicectl device install app --device "$OWNER_DEVICE_ID" \
  "$OWNER_DEVICE_BUILD/Build/Products/Debug-iphoneos/Research.app"
xcrun devicectl device process launch --device "$OWNER_DEVICE_ID" com.dylanszeto.research
```

Installed CLI help verified those command shapes only. No device was installed/launched or signing assets read here. The owner then transfers the small private session JSON securely themselves, selects it in Connection, verifies its exact HTTPS origin and explicitly taps Connect. The provider key never leaves the server. A local session address cannot reach the Mac from the phone.

## Acceptance before calling the phone usable

Root/operator must observe: real trusted TLS/private route; wrong Host/Origin/duplicate framing/redirect/auth failures rejected; correct directory/draft/explicit filing read; no automatic inference on connect/reload; one explicitly budgeted question/research job with retained request ID; exact result/source-return/save/relaunch/older-save behavior; period-end no new admission; graceful shutdown and coherent backup. Physical touches, model quality, private-network isolation and certificate validity are separate from compilation/offline checks. No monitoring, public research, AppStore distribution or paid demand is established by this runbook.

## Offline verification for this artifact

Six authored tests in `tests/test_private_host_examples.py` passed: an unfilled runtime template fails closed; backup default dry-run opens no database/key/lock and creates no artifact; copy requires explicit stopped-writer acknowledgement; a live flock refuses before database reads; the complete set retains unknown/measured reservations, queued jobs and committed WAL content with private output modes; existing destinations and failed-copy staging are preserved/cleaned correctly. The complete Python suite passed **657 tests** before the final template token-ceiling placeholder refinement; the final six focused tests passed again afterward. No source/provider was called, private operator configuration was read, or actual database was backed up. The initial CoreDevice inventory needed a read-only unsandboxed retry after service initialization failed in the sandbox; that successful inventory supports only the device-availability row above. Official public technical documentation was consulted; no hosted service or signing operation was executed.

# Privacy and data map

> **Stale (December 10, 2026).** Does not yet list Supabase, PostHog, Anthropic, OpenAI or chat data. See [Supabase](design/supabase-and-launch-serving.md) and [accounts, analytics and growth](design/accounts-analytics-growth.md). Status of every doc: [docs index](README.md).

November 18, 2026; updated after the GPT backend and Claude native branches merged. The original table below started at main `5973bb8`; current changes are recorded here. Re-run this inventory against the signed release archive and selected hosting configuration. This document is an engineering inventory, not the public privacy policy or completed App Store privacy label.

## November20 private assistant update

The optional private assistant is implemented and has performed real source/model evaluations. An explicit Ask sends the question, company and exact research-version identifier to the authenticated private server. That server retains durable request/job/result records and sends the question plus this version's permitted selected source excerpts to OpenAI. Previous chat, native follows/saves/reading state and the owner bearer token are not part of that model packet. `store:false` is requested; no zero-retention promise is made. Closing the app clears its current in-memory question history, not the server records. No server-side deletion/retention schedule is established.

Explicit Create sends a selected filing identity and optional prior-version identity to the private server; supported source acquisition and bounded OpenAI synthesis follow only after admission. Connect/reload read retained research without inference. The SEC receives server-side source requests with the configured operator contact. Source excerpts, immutable versions, provenance, questions and costs have separate private server stores. No public research corpus or cloud reading-state sync is enabled.

The native `OwnerQuestionStore` and `OwnerResearchJobStore` use `ProcessInfo.systemUptime` only to bound elapsed polling time. These readings stay in process memory; they are not stored or included in API/model payloads. The manifest now declares **SystemBootTime /35F9.1** alongside **UserDefaults /CA92.1**. Apple's [required-reason API list](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) permits35F9.1 for elapsed in-app timers. This corrects the older no-uptime finding below; a signed archive/release inventory remains outstanding.

## Earlier refinement additions

- Optional private connection retention is default-off. A verified, explicitly opted-in owner origin/token can be stored as one app-private `WhenPasscodeSetThisDeviceOnly`, non-synchronizing Keychain item; no UserDefaults, reading file/export, chat/source data or shared credential store is used. The production app explicitly enables that adapter; default/synthetic constructors cannot access it. Connection-screen metadata loading does not network, and reconnect remains an explicit exact-origin directory read, never automatic Create/Ask. Forget deletes only this item; Disconnect also clears the memory session. Failures are visible and do not trigger storage/network retries. Public reading-data reset/export exclude private connection storage. Apple documents that this particular passcode class is not backed up; this says nothing about user-controlled original session files or backups of other app data. Real signed-iPhone Keychain behavior is not yet tested; [contract and official references](REMEMBERED-OWNER-CONNECTION.md).

- Account-free API reading now uses an ephemeral URLSession with cookie storage/acceptance, shared credential storage and HTTP URLCache disabled. Explicit JSON feed retention remains separate and user-controlled. The offline check asserts the actual shipping session configuration and separately exercises client routing through an in-memory URLProtocol. That stub does not establish normal HTTP cookie/cache behavior; a real HTTP integration check remains pending. This controls new reader API requests; it does not erase earlier prototype/system caches, browser data, hosting logs or OS diagnostics.
- Restored saved snapshots and connected JSON caches now receive semantic validation; rejected originals are preserved for recovery. Unsupported newer state formats are preserved rather than downgraded. Controlled late-response tests verify that source switching and confirmed reset do not let old feed/directory tasks repopulate state.

- The local reader's admission limiter holds actual socket-peer IP addresses and token/timing counters in process memory for abuse prevention, up to 256 peer entries. Entries become eligible for pruning after 300 idle seconds and are removed on a later request or process shutdown; this is not a promise of timer-driven deletion at exactly five minutes. No IP log or persistent analytics store was added. Production proxy/hosting/diagnostic collection still requires review.
- Your reading data in Settings now supports explicit JSON export and confirmed reset. Export contains local follows, saved snapshots, reading history and source settings, including the configured server address. Reset removes app-owned reading records/cache/recovery copies, cancels pending operations and handles failures visibly. Theme, prior exports, server-side research and OS backups are outside that reset's stated scope.
- Company notes, evidence links and questions are stored in separate personal and sample notebook files on the device. Users can remove individual notes inside the notebook. Position CSV is imported and exported through the user's chosen Files document. The import and export paths have no broker, model or server call.
- Confirmed reporting date reminders are stored by iOS after the user chooses a time and grants notification permission. The local notification carries the event symbol and identifier for navigation. Users can remove reminders from the calendar.
- The support site is a private static preview with no analytics/cookie SDK or transmission form. Its privacy, cookie and terms pages are deliberately incomplete and publication-gated. Clipboard copying occurs only when a user invokes the issue-report action.
- Recheck OS/App Store diagnostic settings, chosen hosting and any later SDKs before final disclosures. Absence of an app-defined crash SDK is not a statement about all platform diagnostics.

## Integrated changes

- Native state v2 also stores saved timestamps, reading anchors, viewed evidence and onboarding locally. A server-keyed connected-feed cache supports dated retained reading. No sync endpoint was added.
- `@AppStorage("appearance")` uses app-private UserDefaults; SceneStorage restores tab/navigation state. The bundled manifest declares UserDefaults reason CA92.1 for the appearance preference. The unsigned Release app's manifest was inspected; a signed archive/privacy report is still outstanding.
- Original-source visits now use SFSafariViewController. No private reading note is appended to source URLs.
- The pilot research SQLite database stores primary-source excerpts, immutable research output, provenance and operator reviewer receipts. This is distinct from device reading preferences. A separate cost database stores call reservations/usage accounting. Both need explicit operator retention/access/backup policies before hosting.
- The initial server-side generation packet excluded native follow/save/read state and private questions. The November20 optional private question flow above now sends an explicitly submitted question with its selected evidence to OpenAI and retains private server job/result records. Actual provider settings, terms and retention still need release review.
- No analytics, advertising, accounts, payments, brokerage or push SDK was introduced. Hosting request-log collection and retention remain unresolved; no final Data Not Collected label is asserted.

- The connected Robinhood pilot uses Kea’s private service and SnapTrade Commercial. Linked holdings and recent transactions are read on demand. The private service keeps a short in-memory snapshot. Updates keeps only the company scope while reading linked filings. On-device balance history has a separate per-account opt-in. It records the reported date, currency and total only, in a protected iPhone folder excluded from backup. Kea prunes the recorded dates on the next account read and offers per-account and global deletion. [Brokerage data path](BROKERAGE-CONNECTION.md)

## Original baseline flows (read with changes above)

| Data | Current code / destination | Storage and behavior observed | Release decision still needed |
|---|---|---|---|
| Followed symbols | App/ResearchStore.swift; connected feed query sent by App/ResearchAPI.swift to configured research server | Local JSON saves symbols. Server receives selected symbols as URL query values; no account ID is sent by this code. | Production host/reverse-proxy query logging and retention; disclose actual use. Symbols may reveal interests even without a name. |
| Saved briefs | ResearchStore.swift → Application Support/Research/reading-state.json | JSON snapshot remains on device in baseline; no save/sync endpoint. Writes use atomic file operation and file-protection option. | Test deletion/reset and backup/restore behavior. Do not promise “never leaves device” without considering OS backup and user sharing. |
| Mode/server preference | Same JSON file | Stores sample/connected choice and configured address. Server URL parser rejects embedded username/password/query/fragment. | Production default and whether consumer configuration remains visible. |
| Feed and company requests | Ephemeral research URLSession → configured host | Host sees normal connection/request information as well as symbols/mode. Cookie/credential/HTTP-cache storage is disabled for new API requests. Client shape/mode/citation/date/company checks reject invalid responses. | Hosting/CDN/error tooling and retention not selected; inspect actual requests and infrastructure, including any legacy prototype cache. |
| App source visits | Native Link opens supplied HTTPS source | User explicitly leaves/opens original source. Destination's request/session processing is outside this local JSON store. | Explain external links; verify no private note is appended. Audit final source-opening implementation. |
| SEC source retrieval | backend/research_api.py + documents.py → SEC | Server uses explicitly configured SEC operator User-Agent/contact. Metadata cache is keyed by issuer CIK and retains original retrieval time. Document extraction is a separate bounded module. | Operator chooses real contact and retention. Never put provider/operator credentials or contact into app payloads/logs accidentally. |
| Server logs | research_api.py handler log_message | Baseline suppresses raw URL, query, headers and operator contact in its custom handler logs. | Suppression does not govern a future proxy, platform access log, tracing service or crash reporter. Verify all deployed layers. |
| Public-source evidence | backend cache and ingestion modules | SEC metadata cache is server-local. Main's feed does not publish full extracted research. | New research/storage branches need their own retention, access and source-permission inventory after merge. |
| Analytics / advertising / crash SDK | None found in baseline native dependency setup | No app-defined telemetry upload, ad identifier use or third-party analytics SDK observed. | Do not equate no SDK with no server collection. Re-audit dependencies and platform services. |
| Manual portfolios and linked holdings | Local portfolio file and optional authenticated brokerage reader | Manual positions stay in the app's local file. If explicitly configured, Linked accounts reads authorized holdings, balances and account display names via SnapTrade. The private server keeps a short in-memory snapshot and returns no-store responses. Kea keeps requested portfolio data in the open screen, and exact covered tickers can be read by the existing market and research services. | The private Robinhood pilot is live. Verify coverage and retention before broader deployment. [Data path](BROKERAGE-CONNECTION.md) |
| Payments and device tokens | No StoreKit or push registration in baseline | Current filing notifications are local. | Reopen the map before introducing payments or remote push. |
| User questions / AI processing | Not implemented in baseline | No native question upload or model request. | Do not silently add private notes to a shared company-research model packet. Future personal-data-to-AI processing needs its own disclosure and consent design. |

## Label, manifest and public policy are different deliverables

Apple's [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/) defines collection in terms of off-device transmission and access beyond servicing a request in real time; declarations cover relevant third-party practices too. Local-only data is treated differently from retained server data. Therefore this project cannot yet choose a final “Data Not Collected” answer: the production service, request logs and retention are unresolved. Record actual purpose, linkage and retention for each collected type; do not infer tracking merely from a routine network request, or infer no collection merely from account-free design.

A [privacy manifest](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) and Xcode privacy report help inventory data use; they do not replace the public policy or App Store Connect answers. [Required-reason API declarations](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) must match actual APIs and approved purposes. The merged native code uses AppStorage for appearance, so a justified UserDefaults declaration is now present and verified in the unsigned Release bundle. The original audit found no explicit timestamp, disk-space or uptime API; the November20 uptime use and manifest correction are recorded above. Audit covered APIs, linked frameworks/SDKs and packaging again with the final signed archive.

Apple requires a readily accessible [privacy policy link](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage) in the app and listing. The operator must supply real identity/contact, purposes, retention/deletion rules and third-party handling. Current source links and a local-storage explanation are not a complete public policy. No invented legal name, email, policy URL or vendor arrangement should be inserted to make a checklist appear complete.

## Minimal pilot design decisions

These are recommended decisions for integration, not changes already applied:

- Keep follow/save/read state local and avoid accounts for the first useful reader. Let users reset local research state without collecting a support email.
- Do not upload free-text notes for telemetry. Measure small-pilot tasks through consented observation or a participant diary before adding analytics infrastructure.
- Configure short, explicit operational log retention and redact query values where practical. Record the actual hosting/CDN settings and who can access them. Choose a specific duration only when the operator can enforce it; no duration is claimed here.
- Preserve source-version, review and correction records required for research integrity while keeping user data out of those shared records. Source documents and reviewer IDs are a separate dataset from private reading preferences.

## Acceptance record to complete before release

| Check | Owner | Evidence to attach |
|---|---|---|
| Final code/dependency inventory | Integration | Commit hash, dependency list, outbound domains and permission/API scan |
| Traffic and log review | GPT backend + integration | Device capture plus backend/proxy/platform log sample with sensitive values redacted; actual retention settings |
| Local lifecycle | Claude | Save/reopen; corrupt-file behavior; reset/delete; background/relaunch and backup expectations |
| Privacy archive | Integration | Archive privacy report and manifest/API purpose review |
| Public disclosures | Dylan | Working support/privacy URLs and matching App Store Connect answers |
| Future feature change control | Feature owner | Updated map before analytics, accounts, uploads, AI note processing, purchases or push tokens ship |

Do not mark these checks passed merely because this inventory exists.

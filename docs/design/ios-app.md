# iOS app architecture

**Status:** current as of December 10, 2026. Source: `App/` (104 Swift files, about 84,000 lines).
**Related:** [system overview](system-overview.md) · [UI specifications](../ui/README.md) · [testing](testing-and-ci.md)

## Build facts

| | |
|---|---|
| Project | `Kea.xcodeproj`, **generated** by `scripts/generate_project.py`. Don't edit `project.pbxproj` by hand; re-run the script after adding a Swift file |
| Scheme / target | `Kea` |
| Deployment target | iOS 17.0, Swift 5 mode |
| Bundle ID | `com.dylanszeto.research` (a pre-Kea name, kept so the Keychain and the provisioning profile carry over) |
| Version | 0.1.0 (build 22 at last generation) |
| Dependencies | None. No Swift packages, no third-party SDKs. Supabase, PostHog and the owner server are called over plain `URLSession` |
| Bundled resources | `App/IncludedFinancials/` (30 JSON files), `App/Fonts/` (Geist), `App/KeaConfig.plist`, `PrivacyInfo.xcprivacy`, the asset catalog |
| URL scheme | `kea://` (sign-in links `kea://auth`, invites `kea://invite/CODE`) |
| Background task | `com.dylanszeto.kea.filing-refresh` (BGAppRefresh); background modes `fetch` and `audio` |

`ResearchApp.xcodeproj/` may still exist in a checkout as an untracked leftover from before the rename (git commit f9ba8a2b). It is not used.

## Layering

```
Views (SwiftUI)                 TodayViews, CompanyViews, AnalystTabViews, PortfolioPositions, ...
   │ @EnvironmentObject
Stores (@MainActor ObservableObject)   ResearchStore, OwnerResearchStore, AnalystDeskStore, AccountStore, ...
   │ closures / transports
Clients                          ResearchAPI, OwnerResearchAPIClient, SupabaseAuthClient/DataClient,
                                 KeaCloudAnalyst.Client, PostHogProvider, FeedbackClient
   │
Persistence                      ResearchFileStore (JSON in Application Support), Keychain vaults, UserDefaults
```

Views never call the network directly. Stores take their I/O as **injected closures or transports**, which is what lets the Foundation-only native checks in `tests/native/` run without a simulator.

## App entry and gating

`App/KeaApp.swift` is the root.

1. `@main struct KeaApp` creates the stores and injects them as environment objects: `ResearchStore`, `OwnerResearchStore`, `AppRouter`, `AnalystDeskStore`, `AccountStore`, `PriceAlertChecks`, `LinkedHoldingsFilingStore` and `FilingAlertStore.shared`.
2. Launch tasks: configure analytics (`KeaAnalyticsSetup.configure()`), connect account hooks, install the referral-activation hook, then `store.bootstrap()`.
3. **Gate 1, account:** `KeaAccountRoot` shows `AccountGateView` (the onboarding funnel) while `AccountStore.state` is `.signedOut` or `.needsOnboarding`. When it becomes `.ready`, the app marks onboarding complete and opens the Kea tab.
4. **Gate 2, legacy:** `ResearchRootView` shows the old sample-brief `OnboardingView` until `store.onboardingComplete`. With Supabase configured this is normally skipped. It is still reachable when accounts are disabled (no Supabase config).
5. The tab interface.

## Navigation

- **Tabs** (`AppTab`, `KeaApp.swift`): Portfolio, Today, **Kea** (centre), Companies, Settings. The system tab bar is hidden; `KeaTabBar` in `App/KeaBird.swift` draws a floating glass bar ([navigation spec](../ui/navigation.md)).
- **Today and Updates** are two pages of the Today tab, switched by `TodayPageSwitch`. `AppTab.updates` and `AppTab.saved` remain only so old saved navigation state decodes; no tab shows Saved.
- **Routes:** `enum Route` (31 cases, `Codable`). `AppRouter` keeps one `[Route]` path per tab. The snapshot persists in `@SceneStorage("research.navigation")`, so the app reopens where the user left it.
- **One place maps routes to views:** `withRouteDestinations` in `KeaApp.swift`. Unknown or unavailable routes render `RouteUnavailableView` with ways back.
- **Deep links:** `.onOpenURL` → `AccountStore.handle(url:)` for sign-in and invites. Notification taps → `ReportingNotificationDelegate` → a `Route`.

## Stores

All are `@MainActor`.

| Store | File | Owns | Data from | Persisted in |
|---|---|---|---|---|
| `ResearchStore` | `ResearchStore.swift` | Followed symbols, feed items, read state, saved briefs, sample/live mode | Reader API `GET v1/feed`, `v1/companies`; `ResearchSamples` in sample mode | `Application Support/Research/reading-state.json`, `feed-cache.json` (600 ms debounced, flushed on background) |
| `OwnerResearchStore` | `OwnerResearchStore.swift` | The private owner connection and everything behind it: drafts, financial history, listings, filing watch, brokerage, market quotes. Child stores for filing checks, questions, jobs and the return ledger | Owner API via `OwnerResearchLoaders` (about 45 closures over `OwnerResearchAPIClient`) | `Application Support/PrivateResearch/`; token in the Keychain (`OwnerConnectionVault`) |
| `AnalystDeskStore` | `AnalystDesk.swift` | Desk of calls, memos, chat conversation, runs in progress | Whichever transport `adoptAnalyst()` picked (below) | Last 40 chat messages in UserDefaults `kea.analyst.conversation` |
| `AccountStore` | `AccountStore.swift` | Account state, onboarding funnel steps and answers, referral | Supabase Auth and PostgREST | Session in the Keychain (`AccountSessionVault`); profile and flags in UserDefaults |
| `FilingAlertStore` | `FilingAlertDelivery.swift` | Filing notification settings and baseline | Owner filing watch and listing watch | UserDefaults plus `filing-alert-baseline.json` |
| `PriceAlertChecks` | `PriceAlertsViews.swift` | Price alert rules and results | Owner quotes | UserDefaults `kea.price-alerts.live.v1` |
| `ReportingReminderStore` | `ReportingReminderViews.swift` | Local earnings-date reminders | Issuer calendar | Pending `UNNotificationRequest`s |
| `CompanyNotebookStore` | `CompanyNotebookViews.swift` | User notes per company | Local only | `company-notebook.json` |
| `LinkedHoldingsFilingStore` | `PortfolioPositions.swift` | SEC identities of linked holdings | Owner brokerage | Memory |

**Stale-response rule.** Every async read carries a token: a request ID, the owner `sessionID` (which rotates on each connect or disconnect), or `brokerageAccessEpoch`. A result whose token no longer matches is dropped. This stops a slow reply from an old connection or mode from overwriting current state. Switching between sample and live mode clears data so the two never mix.

## Choosing the analyst backend

`adoptAnalyst()` in `KeaApp.swift` runs on appear and whenever the session, connection or mode changes. First match wins:

1. Debug launch argument `-kea.analystFixture`.
2. The **owner server** (`OwnerAnalystTransport`) when the private connection is live.
3. **Sample desk** (`AnalystSampleDesk`) in sample mode. In Release builds it has no memos, so the sample desk is empty.
4. **Supabase** (`KeaCloudAnalyst`) when `KeaConfig.plist` has Supabase settings. This is the normal path for members.
5. None: the Kea tab shows "Kea is offline".

## Networking clients

| Client | Talks to | Auth | Limits |
|---|---|---|---|
| `ResearchAPI` | Reader API (`backend/research_api.py` or `pilot_api.py`), address entered in Settings | None; HTTPS required except loopback | 25 s timeout, 5 MB cap, symbols batched by 8, strict `ResearchFeedValidator` |
| `OwnerResearchAPIClient` | Owner API on the Mac (`/owner/v1/*`, `/assistant/v1/*`) | `Bearer` 64-hex owner token | Loopback or an approved HTTPS origin only; redirects refused; 15 s request / 20 s resource (60 s for chat); 2 MB JSON cap. 404/405/501 on optional routes means "feature absent" |
| `SupabaseAuthClient`, `SupabaseDataClient` | Supabase Auth and PostgREST | `apikey` anon plus the user JWT | 20 s |
| `KeaCloudAnalyst.Client` | `kea_calls`, `kea_memos`, `kea_news`, `kea_desk`, `analysis_requests`, `rpc/analysis_status`, Edge Function `kea-chat` | User JWT (anon for `kea_calls`) | 60 s for chat. Turns `kea_limit:` errors into friendly text |
| `PostHogProvider` | PostHog `batch/`, `decide/` | Public project key | Disk queue, 30 s flush, backoff |
| `FeedbackClient` | Supabase Storage and `feedback` | User JWT | Outbox when offline |

No client retries automatically; recovery is a user action or the next poll. The app holds no secrets beyond the Supabase anon key and the PostHog project key, both designed to be public.

**Configuration** comes from `App/KeaConfig.plist`, read by `KeaConfig.swift`:

| Key | Purpose |
|---|---|
| `SupabaseURL`, `SupabaseAnonKey` | Accounts and reader data |
| `PostHogKey`, `PostHogHost` | Analytics |
| `AppleSignInEnabled` | `false` until the paid Apple Developer team is set up |
| `InviteBaseURL` | Empty until a domain exists; invites use `kea://invite/CODE` |
| `AnalystURL` | Empty. If set, members would connect to the Mac with their JWT (dormant path, see [known issues](#known-issues)) |

## Models and schema versions

- **Reader models** (`ResearchModels.swift`) mirror [API-CONTRACT.md](../API-CONTRACT.md) and `contracts/research-v1.schema.json`. They decode snake_case.
- **Owner models** (`OwnerResearchModels.swift`, `OwnerQuestionModels.swift`). Every receipt carries a `schemaVersion` string, and decoding refuses unknown versions: `owner-drafts-v1`, `sec-reported-screen-v7`, `brokerage-portfolio-v1`, `issuer-news-v1` and so on.
- **Analyst models** (`AnalystDesk.swift`, `AnalystMemo.swift`, `AnalystModels.swift`) match the published memo JSON ([analyst design](analyst.md#published-memo)). `KeaCloudAnalyst` rebuilds an `analyst-desk-v1` document from Supabase rows, so the views don't care which backend served it.

## Bundled data

`App/IncludedFinancials/` ships reported SEC figures for a set of companies (AAPL, AMD, AMZN, AVGO, COST, GOOG/GOOGL, META, MSFT, NVDA, TSLA, TSM), the SEC listing directory, stock-screen results, industries, valuation references, earnings archives and QQQ fund data. Loaders in `IncludedFinancialHistory.swift` verify each file's hash. This is why Companies, financials and the screener work for members with no server. The files are produced by export scripts in `backend/` and `scripts/` ([company research](company-research.md)).

Debug-only fixtures: `ContractFixtures.swift` (generated from `contracts/fixtures` by `tests/native/embed_contract_fixtures.py`) and `AnalystMemoFixtures.swift` (from `analyst-lab/memo_export.py`).

## Modes

| Mode | How it is decided | What changes |
|---|---|---|
| **Sample (fictional)** | `ResearchStore.mode == .demo`, entered from Settings or the legacy welcome | Every surface shows labelled fictional data; nothing live is mixed in |
| **Linked portfolio vs analyst only** | No enum. Implicit in whether `OwnerResearchStore` is connected and has brokerage receipts | Portfolio tab shows holdings, or the `PortfolioModeChooser` with "Link your brokerage" / "Just use Kea, the analyst" |
| **Owner vs member** | `OwnerResearchStore.isConnected` (owner token) vs a Supabase session | Owner gets brokerage, filing watch, drafts and private desk; members get Supabase data and bundled data |

Filing alerts, background refresh and balance reads all require `ownerStore.isConnected && store.onboardingComplete && store.mode != .demo`.

## Background and periodic work

| Work | Cadence | Where |
|---|---|---|
| BGAppRefresh filing check | Earliest 30 min after backgrounding; reads filing watch and listing watch, posts notifications, reschedules | `checkFilingsInBackground` |
| Foreground filing check | Every 120 s | `refreshForegroundFilingAlerts` |
| Brokerage portfolio | At most every 120 s; recorded balances every 30 min | `OwnerResearchStore` |
| Market chart | 25 s (1D), 120 s otherwise | `CompanyMarketViews.swift` |
| Analyst run status | Every 6 s while a run is active | `AnalystDeskStore` |
| Assistant jobs | 1, 1, 2, 2, 3, 3, 5 … 10 s within 90 s | `OwnerQuestionStore`, `OwnerResearchJobStore` |
| Analytics flush | 30 s and on background | `PostHogProvider` |

Notifications are local (`UNUserNotificationCenter`). There are no remote push notifications yet ([future: push](../future/README.md)). Permission is asked only when the user turns a notification feature on, or on the onboarding notifications step.

## Persistence summary

| What | Where | Protection |
|---|---|---|
| Owner token | Keychain, `<bundle>.private-owner-connection` / `primary-v1` | `WhenPasscodeSetThisDeviceOnly`, not synced; by default held in memory only unless "remember" is chosen |
| Supabase session | Keychain, `<bundle>.account-session` / `supabase-v1` | `AfterFirstUnlockThisDeviceOnly`, not synced |
| Reading state, saved briefs, notebook | JSON in `Application Support/Research/` and `PrivateResearch/` | File protection default; unreadable files quarantined, never crash |
| Preferences, alert rules, analytics opt-out, chat history | UserDefaults | |
| Analytics queue | `Application Support/Analytics/posthog-queue.json` | Capped at 1,000 events |

Settings › Reading data offers review, export and reset. Settings › Delete my account calls `rpc/delete_my_account`.

## Large files and the FOUNDATION markers

`PortfolioPositions.swift` (about 9,600 lines) and `CompanyViews.swift` (about 7,600) hold many features. Blocks marked `// BEGIN FOUNDATION <name>` … `// END FOUNDATION <name>` are cut out by the `tests/native/check_*.py` scripts and compiled on their own. **These markers are load-bearing:** renaming or moving one breaks a check. Splitting these files into one file per feature is a good cleanup, but each split must keep its check working.

## Known issues

| Issue | Where | Effect today |
|---|---|---|
| Member connection to the Mac passes a Supabase JWT to a client that only accepts a 64-hex token, so it always fails silently | `keepMemberConnected`, `OwnerResearchAPIClient.init` | None while `AnalystURL` is empty. Fix or delete before setting it |
| Onboarding sync failure is flagged (`pendingSync`) but never retried, so the referral and the activation credit can be lost | `AccountStore.swift` | Rare; affects referral counts |
| Onboarding watchlist is written to Supabase but never read back; local follows live in UserDefaults | `AccountStore`, `ResearchStore` | Watchlist doesn't follow a user to a new phone |
| `SavedView` and `SettingsToolbarButton` are unused | `SavedViews.swift`, `KeaApp.swift` | Dead code |
| No XCUITest target; native checks compile view logic only | `tests/native/` | Real gestures are checked by hand on device |

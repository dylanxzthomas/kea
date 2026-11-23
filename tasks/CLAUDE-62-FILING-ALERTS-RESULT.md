# CLAUDE-62 result · Filing notifications on this iPhone

This was an actual Claude Opus 5.5 run in the Claude Code desktop app on November 23 2026, using included allowance only.

- **Branch:** new branch `claude/kea-filing-alert-delivery-62`, created at integrated commit `bb2a48a` in the worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`. `claude/kea-portfolio-from-company-61` (`e15254e`) is untouched.
- **Read for semantics, not edited:**
  - `App/OwnerFilingWatch.swift`: the receipt, `validate` and `Item.noticeKind`.
  - `App/OwnerResearchStore.swift`: `readFilingWatch`, `returnOrigin` and `sessionID`.
  - `App/PrivateWatchlistViews.swift`
  - `App/KeaApp.swift`: `.filingUpdate(symbol:eventID:)`.
  - `App/ReportingReminderViews.swift`: the permission flow.
- **Not touched:** credentials and the private service.
- **Not used:** APNs, background modes, network, market data, paid calls, simulator and `xcodebuild`. The run was interrupted once when the disk briefly reached 0 bytes free. Nothing was written during that time.

## Files

- `App/FilingAlertDelivery.swift` (new). Its Foundation part has the `FilingAlert` rules, the planner and the bounded baseline, plus `FilingAlertStore` and the `FilingAlertCenter` protocol. Its iOS part has `SystemFilingAlertCenter`, `FilingAlertStore.shared` and the `FilingAlertSetting` view.
- `tests/native/filing_alert_delivery_check.swift` (new): offline, with a fake center.
- `tasks/CLAUDE-62-FILING-ALERTS-RESULT.md`: this report.

## Rules implemented

- **Opt-in:** the setting is off by default and stored as `kea.filingAlerts.enabled.v1`.
  - Permission is requested only when the reader turns the setting on, and only if it is `notDetermined`.
  - If the reader denies permission, the setting stays off and Kea never asks again. A link opens the notification settings.
  - A monitor read never prompts.
  - Turning the setting on or off clears the record, so the next read starts quietly.
- **Scope:** `FilingAlert.Scope.make(...)` returns `nil` in each of these cases, and then nothing is read into the record:
  - during setup
  - in sample mode
  - while disconnected
  - when there is no authenticated origin

  Otherwise the scope is the exact `returnOrigin` plus the CIKs of the followed issuers.
- **Quiet baseline:** these reads record the current filings without notifying:
  - the first read for an origin
  - a read under a different origin, including a return to an earlier one
  - each issuer's first read after the monitor has actually checked it (`checkedAt != nil`)

  Unfollowing an issuer drops it from the baseline, so following it again starts quietly.
- **Eligible filings:** only these notify:
  - 8-K filings the monitor labels `earnings_release`
  - original 10-Q, 10-K and 20-F filings
  - the TSMC 6-K only when its monthly revenue verifies

  Amendments, other 8-Ks, S-1, 424B4, FWP and 8-A12B never notify.
- **Freshness:** a newly seen filing published more than seven days earlier, or dated in the future, is recorded quietly instead of notifying.
- **Identity and deduplication:**
  - The key is the `eventId` (`sec:<CIK>:<accession>`), so the same filing under another share class (GOOG or GOOGL) counts once.
  - The record survives refreshes and relaunches.
  - The notification identifier is `kea.filing.v1:<eventId>`.
  - Before adding a notification, Kea checks the delivered and pending notifications for that identifier, so a crash between delivery and the second save can't repeat it.
- **Failures:**
  - A failed or invalid monitor read should not call `observe`, so the record is kept.
  - A read with status `starting` or `check_failed` leaves the record unchanged.
  - The record is saved with each filing marked queued **before** any delivery. If that save fails, nothing is delivered and the status says so.
  - A failed add stays queued and retries with the same identifier on the next check while the filing is still fresh.
  - An unreadable record is moved aside and Kea restarts quietly. If it can't be moved aside, it is never overwritten.
- **Notifications off in Settings or undetermined:** filings are still recorded as seen, so they are never announced later as a backlog.
- **Bounds:** the record keeps at most 400 entries. When it trims, it drops the oldest seen or sent entries that aren't in the current read; queued entries are never dropped. The record is stored in `ResearchFileStore.privateOwner` as `filing-alert-baseline.json`.
- **Notification:** delivery is immediate (trigger `nil`), on thread `kea.filing`.
  - The title is `"<SYMBOL> · <type> (<form>)"`, for example "AAPL · Quarterly report (10-Q)".
  - The body reads "Filed with the SEC <date>. Kea found it when it checked your filing monitor."
  - The `userInfo` is exactly `{"kea.route": "filing-update.v1", "symbol": <item symbol>, "eventId": <eventId>}`.
- **Status line:** short, and explicit that delivery happens only when Kea next checks the monitor on this iPhone, never in the background. It covers these states:
  - off
  - denied
  - sample
  - recorded
  - sent N
  - retry pending
  - recorded without notifying
  - save failure

## Integration seams (Codex)

1. **Alerts setting:**

   ```swift
   FilingAlertSetting(sampleMode: store.mode == .demo, connected: owner.isConnected)
   ```

2. **After each successful Today/Alerts monitor read.** Capture the session and origin before the read, and skip the call if either changed:

   ```swift
   let session = owner.sessionID, origin = owner.returnOrigin
   if let receipt = try? await owner.readFilingWatch(), owner.sessionID == session, owner.returnOrigin == origin {
       let followed = PrivateWatchlistSelection.load(watchlistData, defaults: owner.priorityCompanies).resolved(in: owner.companies)
       await FilingAlertStore.shared.observe(receipt, scope: .make(origin: origin, connected: owner.isConnected,
           sampleMode: store.mode == .demo, setupComplete: store.onboardingComplete, followed: followed))
   }
   ```

   Call it from one place, so filings that other screens read for their own purposes don't drive delivery. Calls are serialized either way.

3. **Root `UNUserNotificationCenterDelegate.didReceive`:**

   ```swift
   if let route = FilingAlert.route(from: userInfo) {
       router.updates = [.filingUpdate(symbol: route.symbol, eventID: route.eventID)]
   }
   ```

   No delegate exists yet, so foreground banners also need `willPresent`. The project generator picks up `App/*.swift`, and no Info.plist key or entitlement is needed for local notifications.

## Checks run

### Commands

From the worktree root, with `SRC` set to the `SOURCES` from `scripts/check_owner_native.py` plus `App/FilingAlertDelivery.swift`:

```sh
xcrun swiftc -swift-version 5 -parse-as-library $SRC tests/native/filing_alert_delivery_check.swift -o "$SCRATCH/check" && "$SCRATCH/check"
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

### Results

- **Foundation check:** passed, 58 assertions.
  - Receipts are decoded from snake-case JSON and checked with the real `OwnerFilingWatch.validate` against `ResearchCompany.initial`.
  - It covers every rule above, including the case where the reader cleared a delivered notification and the share-class repeat is caught by the record alone.
- **iOS 17 simulator typecheck:** all `App/*.swift` at `bb2a48a` plus the new file passed, with 0 errors and no warnings in the new file.
- **Mutations:** 18 deliberate mutations were all caught:
  - announcing the first read
  - any 8-K qualifying
  - amendments qualifying
  - no freshness bound
  - keeping the old origin's record
  - ignoring the issuer scope
  - baselining unchecked issuers
  - processing failed checks
  - keying by symbol
  - skipping the delivered check
  - delivering before saving
  - prompting on observe
  - announcing while denied
  - keeping the record on toggle
  - sample scope
  - extra route keys
  - unbounded record
  - dropping a queued retry

  The first pass missed two of these: keying by symbol and prompting on observe. I strengthened the test, and both are now caught.

## Needs device acceptance

- The real permission prompt, and the Settings link (`openNotificationSettingsURLString`).
- Immediate delivery with a `nil` trigger, and how banners behave while Kea is in the foreground (that needs the owner's `willPresent`).
- `deliveredNotifications()` reflecting what the reader cleared.
- Routing a tap to the Filing update, which isn't wired yet.
- Toggle layout, VoiceOver and large text.

## Known limits

- **Not in the background:** delivery happens only when Kea reads the monitor while open on this iPhone. The status line says this.
- **Origin switches:** filings that arrive while the reader is connected to another origin are recorded quietly when they return. Each origin switch starts over.
- **Integration point:** the scope uses `store.onboardingComplete` and `store.mode` as setup and sample signals, so the integration owner must pass them.
- **CI:** the check isn't in CI or `scripts/check_owner_native.py`. The entry would be `"filing_alert_delivery": ("App/FilingAlertDelivery.swift",)` in `FEATURE_SOURCES`.

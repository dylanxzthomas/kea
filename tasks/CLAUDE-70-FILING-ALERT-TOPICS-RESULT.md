# CLAUDE-70 result: choose which filings can notify

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-filing-alert-topics-70` from `12c9367`; CLAUDE-69 is preserved on `claude/kea-calendar-results-69`.

Not changed or used: core filing-watch schema, Earnings Calendar, app target, backend, connection, deployment, paid usage, real notification actions, network or credentials.

## Files

- **`App/FilingAlertDelivery.swift`:**
  - `FilingAlert.Kind` is now `CaseIterable` and `Identifiable`, with topic and form labels;
  - new `FilingAlert.Topics` (storage and decoding);
  - `plan(…, topics:)`;
  - `FilingAlertStore.topics` and `setTopic(_:on:)`;
  - a delivery-time topic guard;
  - the all-off status;
  - the topic toggles in `FilingAlertSetting`.
- **`tests/native/filing_alert_delivery_check.swift`:** a new `topicChecks()` section, 24 assertions. All 59 earlier assertions are unchanged.

## Behavior (Alerts → Filing notifications)

### Topic toggles

- When **Filing notifications** is on (and not in sample mode), a **Notify about** group lists four toggles:
  - Earnings releases (8-K earnings release)
  - Quarterly reports (10-Q)
  - Annual reports (10-K, 20-F)
  - Monthly revenue reports (TSMC 6-K)
- They're inline, with no new screen or account step. Topics never prompt for permission.

### Storage and existing readers

- **Key:** topics are stored as a list of type names under `kea.filingAlerts.topics.v1`, apart from `kea.filingAlerts.enabled.v1` and the filing record.
- **Defaults:**
  - **Existing readers:** no saved value means all four, so readers from before this change keep every type. Nothing is written until they change a topic.
  - **Unreadable value:** treated as all four, so alerts are never silenced by accident. Unknown names are ignored, and an explicit empty list (all off) is kept.

### Unchanged

- **Settings and record:**
  - The overall toggle, permission prompt and denied handling.
  - Turning notifications off and on still clears the record and starts quietly; it keeps the topic choice.
  - The record (`filing-alert-baseline.json`, version 1) decodes exactly as before.
- **Eligibility and scope:**
  - Eligible types via `FilingAlert.kind(of:now:)`: amendments and other 8-Ks never notify.
  - Followed-issuer scope, exact origin, foreground monitor reads only, freshness, quiet first reads, sample and setup boundaries, identifiers and routes.

### Observation without replay

- **Recording:** a filing whose topic is off is still recorded in the ledger as seen.
- **Re-enabling:** turning its topic back on, even after a relaunch, never announces it. Only filings first seen while their topic is on can notify.
- **Queued retries:** a queued retry whose topic has since been turned off isn't sent and becomes seen.
- **Delivery-time guard:** the store also re-checks the topic just before scheduling each notification, in case a topic is switched off while a read is processing.

### Status

- With every topic off, the status says: "On, but every filing type is off, so nothing will notify. Kea still records new filings, so turning a type back on won't announce ones it has already seen."
- Other statuses are unchanged.

## Checks

- **Filing alert delivery check: 83 assertions passed**, run through `scripts/check_owner_native.py` and on its own. The 24 new assertions cover:
  - **Prior settings:**
    - absent or unreadable topics give all four, unknown names are ignored, an explicit all-off choice is kept, and topics round-trip;
    - a separate key from the on/off setting;
    - an existing enabled reader with no topic key keeps all four without a write.
  - **All disabled:**
    - nothing notifies, but filings are still recorded as seen;
    - the "nothing new" outcome, the all-off status, and the unchanged sample status.
  - **Re-enable without replay:** after turning topics back on and relaunching, already-seen filings don't notify, and the topic choice survives relaunch.
  - **Mixed-topic receipts:**
    - with only Quarterly on, a receipt with an earnings 8-K, a 10-Q and a 10-K sends only the 10-Q, and the others are recorded as seen;
    - turning Earnings back on doesn't announce the earlier 8-K.
  - **Exact event route:** the delivered notification's route is the exact ticker and `sec:<CIK>:<accession>`.
  - **On/off:** behaves as before and keeps topics.
  - **Planning:** a queued retry for a disabled topic isn't sent; default topics keep earlier retry behavior; a new filing of a disabled topic is planned as seen, and of an enabled topic is planned for delivery; amendments never notify.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - defaulting to no topics;
  - dropping the queued-retry topic check;
  - dropping the planning topic gate. This one first survived, because the store's delivery-time guard still blocked delivery, so I added the direct planning assertions above.
- **Full suite:** `python3 scripts/check_owner_native.py` passed, including reporting reminders, cash generation, dividends, the CLAUDE-64 earnings scorecard and saved search.
- **iPhone typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.

## Limits

- **Monthly revenue topic in the store:** not exercised end to end, because it needs a verified TSMC 6-K fixture. Its type mapping is unchanged and covered by the existing designated-type assertions, and the planning gate applies to every type equally.
- **Delivery-time guard:** not isolated. The fake notification center has no hook to switch a topic mid-delivery; the planning gate is tested directly.
- **Not run:** simulator, device, real notification permission, and the actual banner and tap-through.
- **Suggested walk:**
  1. Alerts → turn on Filing notifications. Four topics appear, all on.
  2. Turn all off and read the status.
  3. Refresh Updates.
  4. Turn Quarterly back on: no old 10-Q announces.
  5. A later new 10-Q notifies, and tapping it opens its exact filing.
  6. Sample mode shows no topics.
  7. Large text: the toggles wrap.

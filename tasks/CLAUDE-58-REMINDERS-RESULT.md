# CLAUDE-58 result · Reporting reminders

An actual Claude Opus 5.5 run, in the Claude Code desktop app on November 23 2026, using included allowance only.

- **Branch:** worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`, branch `claude/kea-price-alerts-56`, after `ed44128`.
- **Root read for semantics, not edited:** `/Users/dylanszeto/Projects/kea-development` at `69e3498`, specifically `App/EarningsCalendarViews.swift`, `docs/ARCHITECTURE.md` and `docs/BUILD-STATUS.md`.
- **Not done:** no system notification was requested or delivered, and the simulator, `xcodebuild`, providers, network and paid API were not used.

## Files

- `App/ReportingReminderViews.swift` (new): the Foundation model, the store and its center protocol, a `UNUserNotificationCenter` adapter, and SwiftUI views.
- `tests/native/reporting_reminder_check.swift` (new): a Foundation check that uses a fake notification store.
- `tasks/CLAUDE-58-REMINDERS-RESULT.md`: this report.

No changes to the project file, calendar, other alerts, notification delegate, Info.plist or backend.

## Rules implemented

- **Eligible events.** An event is eligible only if all of these hold:
  - It is not sample mode, and its id does not start with `sample-`.
  - `kind.isUpcoming` is true.
  - It has an `https` issuer source with a dotted host and no credentials.
  - The symbol is canonical and the event id is safe.
  - At least one reminder time is still more than 60 s away.

  Today the only events that qualify are TSMC's two published monthly sales releases. Reported releases, filings, fictional dates and anything without a source never schedule.
- **Reminder times.** The choices are at the listed time, 1 hour before, or 1 day before. Each is `event.date − lead`, taken from the event's fixed instant (for example `2026-12-10T13:30:00+08:00`). Choices that are already past are hidden.
- **Time zones.** The trigger is a `UNCalendarNotificationTrigger`. Its components carry a UTC calendar and time zone, so a later device time-zone change fires at the same moment, not the same wall-clock time. The UI shows the precise date and time with the current zone name, and redraws when `NSSystemTimeZoneDidChange` fires.
- **Identity.** The identifier is `kea.reporting.v1:<SYMBOL>:<event.id>`, so there is one reminder per event. Scheduling again with another lead replaces it. The store reads and removes only identifiers with that prefix.
- **Routing payload.** `userInfo` holds exactly `{"kea.route": "reporting-event.v1", "symbol": "<SYMBOL>", "eventId": "<event.id>"}`. `ReportingReminder.route(from:)` returns `(symbol, eventID)` and rejects any extra or foreign keys.
- **Content.** The title is `"<SYMBOL> · <event kind>"`, for example "TSM · Monthly sales release". The body reads "Listed for <local date/time zone>. The issuer can move this date; check <source host>."
- **Permission.** `refresh()` never prompts. `schedule` asks for authorization only when the status is `notDetermined`, and only from the user's tap. If permission is denied, nothing is added, a link to the system notification settings is shown, and the user is not asked again. Eligibility is checked again after the prompt, because time can pass while the user decides.
- **Persistence.** Status comes from `pendingNotificationRequests()` on appear and whenever the scene becomes active, so it survives a relaunch. Kea keeps no copy of its own.
- **States the control shows:**
  - none
  - scheduled (lead and exact time)
  - moved: the pending time no longer matches the listed time, with Update and Remove actions
  - expired: the time has passed or there is no future trigger
  - failed: an add error, with Try again
  - denied
  - ineligible
- **Cancel.** Removes the pending and delivered notifications for that identifier.
- **Moved events.** `ReportingReminderCleanup` finds Kea reminders whose event id is no longer listed, for example when the issuer re-lists a date under a new id, and offers to remove them.
- **Issuer source.** The control links the source as "Check the issuer schedule" (`SafariLinkButton`) unless `showsSource: false` is passed. With `false`, it shows a note telling the user to check the source.

## Interface for the integration owner

The calendar embedding is `EarningsCalendarView.eventRow`, after the existing source link. The row already shows the TSMC link, so pass `showsSource: false`:

```swift
ReportingReminderControl(event: event, sample: sample, showsSource: false)
```

The control shows nothing for sample, reported or unverified events. Optionally, add this once above the list:

```swift
ReportingReminderCleanup(events: events, sample: sample)
```

Both views default to `ReportingReminderStore.shared`, which wraps `SystemReportingReminderCenter`. To route notification responses, in the app's `UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:)`:

```swift
if let route = ReportingReminder.route(from: response.notification.request.content.userInfo) {
    // route.symbol, route.eventID: e.g. router.push(.earningsCalendar) or .companySection(symbol:section: .research)
}
```

No delegate is installed today. While the app is in the foreground, iOS will not show a banner unless the owner's delegate implements `willPresent`. Local notifications need no Info.plist key or entitlement. `scripts/generate_project.py` picks up `App/*.swift`.

## Checks run

### Setup

I copied the root `App/` into a scratch directory, minus `Assets.xcassets`, and added `ReportingReminderViews.swift`. `SRC` is `scripts/check_owner_native.py`'s `SOURCES` plus `App/EarningsCalendarViews.swift` and `App/ReportingReminderViews.swift`. The commands:

```sh
xcrun swiftc -swift-version 5 -parse-as-library $SRC tests/native/reporting_reminder_check.swift -o /tmp/reporting_reminder_check && /tmp/reporting_reminder_check
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

### Results

- **Foundation check:** passed, 79 assertions. It covers:
  - eligibility against the actual `issuerSchedule` and `examples` output, plus the rejection cases
  - lead filtering and fire times
  - trigger components across four device time zones
  - identifier, routing payload and its round trip
  - the request's title, body and time
  - the store through the fake: refresh never prompts, sample never schedules, denied gets one prompt and no add, the allowed path, relaunch via a new store, replacing the lead, moved and orphaned reminders, ignoring foreign requests, cancel removing pending and delivered, failure and retry, time passing during the prompt, and expiry
- **Typecheck:** the iOS 17 simulator typecheck over all root `App/*.swift` plus this file passed with 0 errors. It reported no warnings in this file.
- **Mutations:** I applied seven deliberate mutations, and the check caught each one:
  - ignore the `sample-` id
  - accept non-https sources
  - prompt again when denied
  - skip the re-check after the prompt
  - drop the UTC time zone from the trigger
  - accept extra routing keys
  - read non-Kea requests

## Not verified

- **On a device or simulator:** no notification permission, scheduling or delivery was exercised. That includes whether `UNCalendarNotificationTrigger` with UTC components fires at the expected instant after a device time-zone change. This is the documented behavior, not observed behavior.
- **UI checks:** no simulator UI, VoiceOver or large-text check.
- **Response routing:** not wired, because that belongs to the integration owner.
- **CI:** the check is not yet in CI or `scripts/check_owner_native.py`.

# Design: remote push notifications

**Status:** proposed, not built. December 10, 2026.
**Why:** Every return trigger in the launch plan needs to reach a user whose app is closed: a requested analysis is ready, a new filing for a holding, a price level, a call changing. Today Kea only posts local notifications, and only while the app runs or iOS grants a background refresh. Members get none of these triggers. See [monitoring and alerts](../design/monitoring-and-alerts.md).

## Goals

- Deliver four kinds of alert to members within minutes:
  - analysis ready;
  - a call changed (label or conviction) for a followed company;
  - a new 10-K, 10-Q or results release for a followed company;
  - a change condition breached ([Analyst v2 §7.6](analyst-v2.md#76-event-driven-refresh)).
- Opt-in per kind. A notification always says why the user got it, and opening it lands on the exact memo or filing.
- Never more than a daily cap per user (default 3), with collapsing (one notification for several filings on one day).

## Design

```
Mac sync job / hosted worker ──► Supabase: notification_outbox (insert)
                                         │ trigger / cron
                                         ▼
                              Edge Function push-dispatch ──► APNs (token-based auth, .p8 key)
                                         ▲
App registers device token ──► Supabase: push_devices (RLS: own rows)
```

- **`push_devices`**: `user_id`, `apns_token`, `environment` (sandbox or production), `app_version`, `enabled_kinds[]`, `updated_at`. Upserted by the app after `registerForRemoteNotifications`; deleted on sign-out and account deletion.
- **`notification_outbox`**: `id`, `user_id`, `kind`, `ticker`, `payload` (title, body, route), `dedupe_key`, `created_at`, `sent_at`, `error`. A unique `(user_id, dedupe_key)` prevents duplicates.
- **Producers**:
  - The sync job writes outbox rows when an `analysis_requests` row completes, and when a `kea_calls` row's label or conviction changes for users who follow or hold the ticker.
  - A filing-watch producer (Supabase cron, or the hosted worker) writes rows for followed companies.
- **`push-dispatch` Edge Function**: runs every minute. Claims unsent rows, applies the per-user daily cap and collapse rules, sends through APNs with a JWT signed by the `.p8` key (stored in Supabase secrets), and records the result. When APNs answers 410 (token gone), the device row is deleted.
- **App**: extend `ReportingNotificationDelegate` to route a `route` payload through `AppRouter` (memo, company, filing). Settings › Notifications has one toggle per kind.
- **Analytics**: `notification_sent` (server, via the mirror), and `notification_opened` (exists).

## Requirements and blockers

- The paid Apple Developer team (the APNs key and the push entitlement). This is the same blocker as TestFlight.
- A production APNs environment needs a distribution build.

## Test plan

- Unit tests for the producer and the collapse and cap rules (Python and TypeScript).
- A sandbox push to the owner's device for each kind.
- An end-to-end check: request an analysis, close the app, and receive "Kea finished Amazon" with a working deep link.

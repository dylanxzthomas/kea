# Accounts, onboarding, analytics and growth

**Status:** current as of December 10, 2026.
**Source:** `App/AccountStore.swift`, `AccountModels.swift`, `AccountAuthClient.swift`, `AccountSessionVault.swift`, `OnboardingFlowViews.swift`, `KeaAnalytics.swift`, `AnalyticsCore.swift`, `AnalyticsProviders.swift`, `AnalyticsScreenTracking.swift`, `AnalyticsTaps.swift`, `KeaActivation.swift`, `KeaLaunchAnalytics.swift`, `FeedbackModels.swift`, `FeedbackViews.swift`.
**Plans:** [ACCOUNTS-AND-GROWTH-PLAN.md](../ACCOUNTS-AND-GROWTH-PLAN.md) (Dec 3) · [LAUNCH-FTUE-AND-FUNNEL.md](../LAUNCH-FTUE-AND-FUNNEL.md) (Dec 9; current funnel targets) · `docs/launch/kea-launch-plan.html`
**UI:** [onboarding spec](../ui/onboarding.md)

## Accounts

`AccountStore` is a state machine:

```
.disabled         Supabase not configured (KeaConfig.plist) → legacy local onboarding
.signedOut        → AccountGateView (onboarding funnel)
.needsOnboarding  signed in, funnel not finished → AccountGateView resumes
.ready            → the app
```

- **Sign-in methods:** a six-digit email code (the primary method); the magic link in the same email; Sign in with Apple, which is coded but hidden until `AppleSignInEnabled` is true. That needs the paid Apple Developer team.
- **Session:** Keychain (`AccountSessionVault`, this device only, after first unlock), refreshed before expiry. Sign out clears it.
- **Delete account:** Settings › Delete my account → confirmation alert → `rpc/delete_my_account`. That removes every row and the auth user.

## Onboarding funnel

The step order depends on the variant (`AccountStore.planSteps`):

| Variant | Steps |
|---|---|
| **valueFirst** (default) | welcome → goals → make_it_yours → first_win → email → code → first_name → notifications |
| **referral** (opened an invite) | referral_welcome → make_it_yours → first_win → email → code → first_name → notifications |
| questionsFirst, accountFirst | Older orders, reachable only through the PostHog flag `onboarding-order` for A/B tests |

The variant comes from the install ID plus the flag. A referral always wins and can't be overridden by the flag.

**Value first:** the welcome screen shows a real Kea call from `kea_calls`, which can be read signed out. The account is asked for only after the "first win", where the user sees Kea's calls on the companies they picked.

On finish, the app writes `profiles`, `onboarding_responses`, `investor_profiles`, the default watchlist (including the inviter's tickers for referrals), then `accept_referral`. The first name is blanked in `onboarding_responses`.

Debug launch arguments: `-kea.forceOnboarding`, `-kea.onboardingStep <step>`, `-kea.forceReferral <CODE>`.

## Referrals

- Every profile gets a 7-character code on creation.
- Invite links are `kea://invite/CODE`; `<InviteBaseURL>/CODE` will also work once a domain exists. A typed code ("Have an invite code?") is validated with `referral_preview`.
- Sharing: the Settings invite card and `KeaInviteCard` use `ShareLink` and log `share_invite`.
- **Activation** is the first core action: open a memo, ask Kea, or request an analysis (`KeaActivation`). It calls `record_activation` once.

## Analytics

Three providers sit behind `KeaAnalytics`. None uses an SDK.

| Provider | Receives | Transport |
|---|---|---|
| PostHog (US cloud) | Every event, screens (`$screen`), identify | `POST {host}/batch/`, batches of 100, every 30 s and on background, disk queue (≤ 1,000), backoff. Batches rejected with a 4xx (except 429) are dropped |
| Supabase `events_mirror` | Only events matching `AnalyticsMirrorPolicy`: prefixes `onboarding_`, `signup_`, `referral_`, plus `activation`, `activated`, `feedback_submitted`, `account_deleted` | After sign-in, batches of 50, `client_event_id` dedup |
| Debug log | All | Console |

**Privacy:**
- `AnalyticsSanitizer` drops property keys that look like free text, email, price, token or name, and replaces long strings with their length.
- Every event carries `build_type` and `is_simulator`; the PostHog launch dashboard filters out debug and simulator events.
- Settings › Privacy has an opt-out (`kea.analytics.enabled`).

**Identity:** events before sign-in use an anonymous install ID. `$identify` links it to the Supabase user ID, so the funnel survives sign-up.

**Feature flags:** `POST decide/?v=3`, cached in UserDefaults.

### Event catalog

| Event | When | Key properties |
|---|---|---|
| `app_opened` | Every foreground | `is_first_open`, `open_count`, `days_since_install`, `source`, `launch_ms`, `hours_since_last_open` |
| `app_backgrounded` | Background | `session_seconds` |
| `onboarding_started`, `onboarding_step_viewed`, `onboarding_step_completed`, `onboarding_step_skipped`, `onboarding_completed`, `onboarding_sync_failed` | Funnel | `step`, `variant` |
| `signup_method_selected`, `signup_code_sent`, `signup_link_opened`, `signup_completed`, `signup_error`, `signed_out`, `account_deleted` | Account | `method` |
| `referral_opened` | Invite opened | `via` |
| `first_win_viewed` | First-win step | number of calls |
| `notifications_prompt_answered`, `notification_opened` | Notifications | `granted` |
| `core_action`, `activated` | First and later core actions | `trigger` ∈ opened_memo, asked_kea, requested_analysis |
| `feedback_submitted` | Report sent | `kind` |
| `screen_viewed` | Screen disappears | `screen`, `seconds` |
| Taps (`KeaTap`) | `analyze`, `ask_kea`, `open_memo`, `open_sources`, `scan_news`, `follow`, `unfollow`, `share_invite`, `open_trace`, `open_lens`, `open_all_calls`, `report_problem` | `button_name`, `screen` |

Tracked screens: kea, memo, trace, lens, all_calls, today, updates, companies, company, listing, portfolio, settings, report_problem, `onboarding_<step>`.

PostHog project and dashboard: project 788170, "Kea launch" dashboard 2482477 (eight insights). Funnel targets and the retention model are in [LAUNCH-FTUE-AND-FUNNEL.md](../LAUNCH-FTUE-AND-FUNNEL.md).

## Feedback and bug reports

- **Entry:** shake the device anywhere, or Settings › Report a problem / Suggest an idea.
- **Capture:** a screenshot is taken before the sheet opens, plus metadata (version, build, device, OS, screen).
- **Send:** the JPEG goes to `feedback-screenshots/<uid>/<id>.jpg`, then a `feedback` row is written. Reports made while signed out or offline wait in an outbox (`Feedback/outbox.json`, last 10).

## Intended versus actual

| Planned | Actual |
|---|---|
| Friends reach the Mac over Tailscale Funnel with their JWT | Replaced Dec 9 by Supabase serving |
| Mirror "the same events" to Supabase | Mirror is funnel-only; `app_opened`, `core_action`, `screen_viewed` and taps stay PostHog-only |
| `check_in_frequency` collected in onboarding | Column exists, never asked |
| Retry onboarding sync on next launch | `pendingSync` is written but never read; a failed sync can lose the referral and activation |
| Session replay, admin dashboard, inviter notification | Not built |
| `account_deleted` once | Logged twice (store and Settings view) |
| Privacy page says no account and no analytics | `web/privacy.html` (Nov 20) is out of date and must be rewritten before launch ([operations](operations.md#support-site)) |

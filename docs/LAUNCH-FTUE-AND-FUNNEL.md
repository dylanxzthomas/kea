# Kea launch: first-time experience, funnel, return loop and retention targets

December 9, 2026. Launch architecture (Dylan's decision): the private Mac only researches. It pushes finished calls, memos and news scans out to Supabase and picks up analysis requests from a Supabase queue. The iPhone app (and a later web version) reads everything from Supabase, and chat with Kea runs in the `kea-chat` Edge Function. No user ever connects to the Mac. Analytics: PostHog for funnels and retention, plus Kea's own copy of key events in Supabase (`events_mirror`).

The design rules for onboarding:
- **Speed to value.** A real Kea call is on the first screen, before any question or form.
- **Never a zero moment.** Every screen has something real on it, or a clear next step.
- **Familiar patterns (Jakob's law).** Email code sign-in, one question per screen, a progress bar, and Skip on every question.

## 1. FTUE: every action and screen in the first five minutes

Event names are what PostHog and `events_mirror` receive. Every step also fires `onboarding_step_viewed` and then `onboarding_step_completed` or `onboarding_step_skipped`, with `step`, `step_index`, `seconds_on_step`, `variant` and `flow`.

### A. Organic install (word of mouth without a code, App Store or TestFlight link)

| # | Screen | What the user does | Events |
|---|---|---|---|
| 0 | Launch screen (Kea bird) | Opens the app | `app_opened` (`is_first_open: true`), `onboarding_started` |
| 1 | **Welcome**: "Your own analyst." plus **one of Kea's real calls today** (the strongest buy on the desk: company, call, one-line reason, return at today's price, buy-below price) | Reads the call, taps **See today's calls** (or "Have an invite code?" → switches to flow B, or "I have an account" → step 5) | step `welcome` |
| 2 | **What do you want from Kea?** (pick any: find good stocks / understand what I own / know when to buy or sell / learn how to analyze) | Taps one or more answers, then Continue (or Skip) | step `goals` |
| 3 | **Pick a few companies**: chips that show Kea's call on each (calls first, then popular names) | Taps 1–5 companies, then **See Kea's calls on these** (or **Show me Kea's calls** with none picked) | step `make_it_yours` (answer = tickers) |
| 4 | **First win**: "Here's where I stand." Kea's calls on their picks, as full cards, led by a line that matches their goal | Reads the calls, taps **Save my watchlist** | `first_win_viewed` (`calls_shown`) |
| 5 | **Save your watchlist**: email field ("Free. Opens every memo and lets you ask Kea anything.") | Types an email, taps **Email me a code** | `signup_method_selected`, `signup_code_sent` |
| 6 | **Check your email**: six code boxes (autofill from Mail works) | Types or pastes the code; it submits by itself | `signup_completed` (identify links the anonymous funnel to the account) or `signup_error` |
| 7 | **What should Kea call you?** | Types a first name | step `first_name` |
| 8 | **Heads-up when a call changes?** with an example Kea alert about one of their companies | **Turn on notifications** (iOS prompt) or **Not now** | `notifications_prompt_answered` (`granted`) |
| 9 | **Kea tab**: Kea greets them by name with today's calls, their companies first | Taps a call → memo, or types a question to Kea | `onboarding_completed` (`seconds_total`), `screen_viewed` `kea` |
| 10 | **Memo** (the full analysis) or **Kea's reply** | Reads the reasons, risks and price levels. Taps "How this call was built" or Sources | `open_memo` / `ask_kea` → **`activated`** (first time) and `core_action` |
| 11 | **Company page** or **Analyze** | Asks Kea to analyze a company it hasn't covered (goes in the queue; one a day) | `analyze` → `core_action` (`requested_analysis`) |

Time budget: about 60–90 seconds to step 4 (the first win), and 2–3 minutes to activation. Email delivery is the only wait.

### B. Invited by a friend (invite link `kea://invite/CODE` or a typed code)

| # | Screen | What the user does | Events |
|---|---|---|---|
| 0 | Opens the invite link (or types the code on Welcome) | | `referral_opened` (`via: link/code`), `app_opened`, `onboarding_started` (`flow: referral`) |
| 1 | **"Dylan invited you to Kea"**: the inviter's initial, the companies they follow, and one of Kea's real calls on them | **Join Dylan on Kea** | step `referral_welcome` |
| 2 | **Start your watchlist**: "Start with Dylan's watchlist" is preselected, and they can add their own picks | **See Kea's calls on these** | step `make_it_yours` |
| 3 | **First win** on the shared watchlist | **Save my watchlist** | `first_win_viewed` |
| 4–7 | Email → code → name → notifications (as in flow A) | | same as A; `accept_referral` records the invite |
| 8–10 | Kea tab → memo or question | | `activated` → Supabase `record_activation()` marks the referral activated for the inviter |

The referral flow skips the goals question entirely. The inviter's watchlist is the context.

### C. Returning user (any later open)

| Trigger | Screen | Events |
|---|---|---|
| Notification: "NVDA filed its quarter: my call holds" | Opens straight to that filing or the reporting moment | `notification_opened`, `app_opened` (`source: notification`, `hours_since_last_open`) |
| Taps the icon | Kea tab: greeting, what changed since last visit, their companies first | `app_opened` (`source: direct`) |
| Requested analysis finished | Kea tab → the new memo | `app_opened`, `open_memo` → `core_action` |

### Every screen in the app has an event

Screen time: `screen_viewed` on every tab and route (kea, memo, company, companies, portfolio, settings, all_calls, lens, trace, listing, today, updates, report_problem). Named taps: analyze, ask_kea, open_memo, open_sources, scan_news, follow, unfollow, share_invite, open_trace, open_lens, open_all_calls, report_problem. Errors are events too: `signup_error` and `onboarding_sync_failed`. Every app open and close: `app_opened` and `app_backgrounded` (`session_seconds`).

## 2. The funnel (major milestones only)

```mermaid
flowchart TD
    A["1. Opened app<br/><i>app_opened, is_first_open</i><br/>target 100%"] --> B["2. Saw a real Kea call<br/><i>onboarding_step_viewed: welcome / referral_welcome</i><br/>target 95%"]
    B --> C["3. Picked companies<br/><i>onboarding_step_completed: make_it_yours</i><br/>target 70%"]
    C --> D["4. Saw calls on their companies (first win)<br/><i>first_win_viewed</i><br/>target 65%"]
    D --> E["5. Created account: can now email them<br/><i>signup_completed</i><br/>target 45%"]
    E --> F["6. Turned on notifications: can now notify them<br/><i>notifications_prompt_answered granted</i><br/>target 30%"]
    E --> G["7. Activated: opened a memo or asked Kea<br/><i>activated</i><br/>target 35%"]
    G --> H["8. Came back and did something (day 1–7)<br/><i>app_opened + core_action</i><br/>target D1 14%, D7 8% of installs"]
    H --> I["9. Invited a friend<br/><i>share_invite → referral signed up</i><br/>target 10% of activated"]
    I -.->|referral flow B| A
```

All percentages are shares of first opens. Step 6 is a side branch: notifications come after the account but don't gate activation.

## 3. Why people come back, and how long it takes

Kea is a research tool, not a feed. People check it when something about their money changes. The return loop is built on those moments:

1. **A company they follow reports or files.** Kea reads the filing and sends one notification: what changed, and whether its call moved. With 3–5 followed companies that's 12–20 natural returns a year. They cluster in earnings seasons (late January to February, late April to May, late July to August, late October to November). Launching on December 9 is just before the January season starts.
2. **An analysis they requested is ready.** A request goes into the queue, and Kea's reader finishes it within hours. This is the strongest day-1 return trigger. Expect most requesters back within 24 hours.
3. **A price crosses one of Kea's levels.** The stock drops below Kea's buy-below price, or rises past its avoid-above price. These are rare and high-intent.
4. **New calls on the desk and Kea's greeting.** Kea adds companies as people request them (10 published calls on December 9: AAPL, AMZN, GOOGL, JPM, LRCX, META, MSFT, NVDA, RIVN, WING; TSLA, COST, LLY and NFLX retry once Alpha Vantage's daily price limit resets). The greeting always leads with what changed since the last visit, so an idle open still has something new.
5. **A friend invites them, or they invite a friend.** The inviter sees when the friend joins.

**How long it takes:** the first return should come within 1 day for anyone who requested an analysis or turned on notifications, and within 3–7 days for everyone else. The steady habit is weekly (2–3 opens a week), with daily use during earnings season. We expect daily actives to be about 25–30% of monthly actives, which is typical for investing research rather than trading.

## 4. Target retention at each step, and installs needed for 100 daily users

Assumptions (targets, to be checked against real data in PostHog once users arrive):

| Step | Target (share of installs) |
|---|---|
| Opened app | 100% |
| Saw a real call | 95% |
| Picked companies | 70% |
| First win | 65% |
| Created account | 45% |
| Activated (memo or question) | 35% |
| Among activated, active on day 1 / 7 / 30 / 90 | 40% / 25% / 15% / 11% |
| So, of all installs, active on day 1 / 7 / 30 / 90 | **14% / 8% / 5.3% / 3.9%** |

The day-1 to day-30 curve is a power law fitted through the day-1 and day-30 targets, levelling off at the day-90 value.

**Daily active users from a steady stream of installs** is the installs per day times one plus the sum of that day-by-day active share:

| If installs arrive at a steady rate for… | DAU per daily install | Installs per day for 100 DAU | Total installs |
|---|---|---|---|
| 30 days | 3.1 | 32 | **~960** |
| 60 days | 4.5 | 22 | **~1,330** |
| 90 days | 5.7 | 17 | **~1,570** |
| 180 days | 9.2 | 11 | ~1,960 |

So reaching **100 daily users one month after launch takes about 1,000 downloads in that month (about 32 a day)**. Spreading it over three months takes about 1,600 downloads (17 a day). Every point of activation matters. Raising activation from 35% to 45% cuts the downloads needed by about a fifth, which is why onboarding gets this much attention.

## 5. Where the numbers live

- **PostHog** (us.posthog.com, project key in `App/KeaConfig.plist`): the "Kea launch" dashboard has the FTUE funnel (steps 1–7 above, split by `flow` and `onboarding_variant`), activation, retention (`app_opened` → `core_action`, by week), time to first win, step drop-off, and signup errors.
- **Supabase** `events_mirror`: Kea's own copy of the same events, keyed to the user, for joins with answers, watchlists and referrals.
- **A/B tests**: PostHog feature flag `onboarding-order` can move an install to `default-account-first` or `default-questions-first` to compare against the value-first default. At early volume (under a few hundred installs a week) tests won't reach significance, so we'll watch the funnel and fix the biggest drop first.

## 6. Security at launch

- **No inbound access to the Mac.** It makes outbound calls only (the Supabase sync and the queue).
- **Every user write is rate limited in the database**, whichever client calls it:
  - analysis requests: 1 per user per day, 25 waiting in all, one per company at a time;
  - events: 120 a minute and 5,000 a day per user;
  - feedback: 5 a minute and 30 a day.
- **Chat** (`kea-chat`): 6 messages a minute and 30 a day per user, plus a $5 daily spend cap across all members, all checked atomically in `take_chat_slot` before any model call.
- **Sign-in** uses Supabase Auth's built-in OTP and email rate limits.
- **Row-level security on every table**: calls are public, memos, news and chat need an account, and each user's own rows are theirs alone. The service-role key exists only on the Mac's sync job and in the Edge Function.
- **Queries are parameterized everywhere.** PostgREST builds the SQL. The Mac backend's SQLite queries all bind `?` parameters (audited December 9). The one trigger that formats SQL uses `%I` on trigger-supplied table names, never input. The sync script validates and URL-encodes every value it puts in a filter.
- **No new packages** were added for launch. The Edge Function imports only `@supabase/supabase-js` from the official registry.

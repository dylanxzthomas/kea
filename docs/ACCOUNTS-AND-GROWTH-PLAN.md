# Accounts, onboarding and growth

> **Partly stale (December 10, 2026).** The plan to serve members from the Mac was replaced by Supabase serving. See [Supabase and launch serving](design/supabase-and-launch-serving.md) and [accounts, analytics and growth](design/accounts-analytics-growth.md). Status of every doc: [docs index](README.md).

December 3, 2026. Kea goes from one owner on a private server to real users: you first, then friends. Decisions (Dylan, Dec 3): Supabase for accounts and user data, PostHog for product analytics, Sign in with Apple and email codes, referral links with a typed code as fallback, a separate onboarding for word-of-mouth sign-ups, in-app bug reports, and Kea tailored to each user. Goal: optimize onboarding for conversion.

## How the pieces fit

```
iPhone app ──sign in──────────► Supabase Auth (Apple, email code) ──JWT──┐
    │  profile, answers, watchlists, feedback (row-level security)       │
    ├────────────────────────► Supabase Postgres ◄── mirror of key events│
    ├──events, screens, flags─► PostHog (funnels, retention, A/B tests)  │
    └──Kea analyst, chat──────► Kea server (your Mac today) ◄────────────┘
                                 verifies the Supabase JWT per request
```

- **Only public keys ship in the app**: the Supabase URL and anon key, and the PostHog project key. The Supabase service key stays on the server.
- **Row-level security** means a user can read and write only their own rows; the server reads across users with the service key.
- **Kea's server** stays where it is for the friends beta. Friends reach it through a public HTTPS route (Tailscale Funnel on your Mac), and every request must carry a valid Supabase JWT. Per-user daily limits cap chat and new analyses, so a friend can't spend your budget. Moving the server to a host is a later step.

## Data model (Supabase)

| Table | What it holds | Who can see it |
|---|---|---|
| `profiles` | display name, first name, created_at, onboarding variant, onboarding completed_at, referral code, referred_by | the user; server |
| `onboarding_responses` | one row per question answered: question key, answer value(s), step index, seconds on step, variant | the user (insert/read own); server |
| `watchlists` / `watchlist_items` | named lists; ticker, CIK, added_at, source (onboarding, company page, Kea suggestion, inviter) | the user; server |
| `investor_profiles` | derived from answers: experience, goals, horizon, risk comfort, check-in frequency, linked brokerage yes/no | the user; server (Kea reads it to tailor) |
| `referrals` | code, inviter, invitee, link vs code, opened_at, signed_up_at, activated_at | inviter sees own; server |
| `feedback` | kind (bug, idea, praise), text, screen, app version, build, device, OS, screenshot path, status | the user (insert); server |
| `events_mirror` | funnel and key product events with properties (PostHog stays the analytics tool; this is Kea's own copy) | insert only; server |

Screenshots go in a private Storage bucket, readable only by the server.

## The funnels

**Default first-time experience (FTUE)**
1. **Welcome**: the Kea bird and one line of value ("Your own analyst. Real calls, real reasons."). One button.
2. **Create account**: Sign in with Apple (after enrollment) or email with a 6-digit code. No passwords.
3. **About you** (one question per screen, big tappable answers, a progress bar, Skip on every question):
   - How much investing have you done? (Just starting / A few years / Seasoned)
   - What do you want from Kea? (pick any: Find good stocks / Understand what I own / Know when to buy or sell / Learn how to analyze)
   - How long do you usually hold? (Months / A few years / 5+ years)
   - A 20% drop in a stock you own. What do you do? (Sell / Wait / Buy more): risk comfort without the word "risk"
   - Your first name (so Kea can greet you)
4. **Make it yours**: link a brokerage, or pick 3+ companies to follow (pre-filled suggestions from your answers).
5. **First win**: Kea greets you by name with calls tailored to your answers and holdings, and offers one analysis.
6. **Notifications** opt-in, asked after the first win, not before.

**Referral FTUE** (opened from an invite link or with a code)
1. **"Dylan invited you to Kea"** with the inviter's first name and one of Kea's current calls as proof.
2. Create account (same methods).
3. Two questions only (what you want, how long you hold). The rest is asked later, in context.
4. **Start with Dylan's watchlist** (one tap) or pick your own.
5. First win, mentioning the invite. Inviter gets a notification when the friend activates.

**Activation** (the number to optimize): signed up, answered, and either opened a memo or asked Kea a question within the first session.

## What gets measured

Every step fires `onboarding_step_viewed` and `onboarding_step_completed` (or `skipped`) with `variant`, `step`, `seconds_on_step` and the answer; sign-up fires `signup_method_selected` and `signup_completed`. After onboarding: `screen_viewed` with time on screen for every tab and route, plus named taps on every call to action (analyze, ask, open memo, open sources, scan news, follow, share invite). Errors and empty states are events too, because they're where people drop.

- **Funnels in PostHog:** welcome → account → each question → make-it-yours → first win → activation, split by variant and by referral vs default.
- **A/B tests via PostHog feature flags:** welcome copy, questions before vs after the account, number of questions, brokerage-first vs companies-first. Each variant is assigned before the first screen and stored on the profile.
- **Session replay** (PostHog iOS SDK) comes in phase 2, with all text fields and money figures masked.

## Bug reports and feedback

Shake the phone or use Settings › Report a problem. A Kea-styled sheet offers Bug / Idea / Something else, a text box, and an optional screenshot of the screen you were on. App version, build, device, OS and current screen attach automatically. Stored in Supabase with a PostHog event; you get a list in the admin dashboard.

## Kea, tailored

Kea reads the user's investor profile, holdings (if linked) and watchlist on every chat request. The greeting leads with their goal ("You wanted to know when to buy or sell, so here's where your companies stand"). Calls stay the same for everyone, because the analysis is the analysis; what changes is which calls Kea shows first, how it explains them (more teaching for beginners), and which companies it suggests analyzing.

## What you need to do

1. **Create a Supabase project** (free tier is fine). Put the project URL and anon key in the app config file this work adds; put the service role key in the server's env file, never in chat.
2. **Create a PostHog project** (US or EU cloud). Its project API key goes in the same app config.
3. **Enroll in the Apple Developer Program.** Then Sign in with Apple and TestFlight switch on.
4. **For invite links:** a domain (for example kea.app or a subdomain you own) for the link page and Apple's universal-link file. Until then, links use a `kea://invite/CODE` fallback, and codes always work.
5. **Disclosure** before going live: what's collected, why, where it goes (Supabase, PostHog, the AI provider), and how to delete it. The app ships a delete-my-account action from day one.

## Order of work

1. Supabase schema, row-level security and SQL tests; app config; native auth client (email code now, Apple ready behind a flag).
2. Onboarding flows (default and referral) with every step instrumented; PostHog client; screen time.
3. Bug and feedback reporter; account and delete-account in Settings.
4. Server: verify Supabase JWTs, per-user limits, Kea tailoring from the investor profile; public route for friends.
5. Admin dashboard: users, funnel, answers, feedback.
6. After enrollment: Sign in with Apple on, TestFlight build to friends.

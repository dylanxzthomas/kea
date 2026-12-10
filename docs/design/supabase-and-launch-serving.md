# Supabase and the launch serving layer

**Status:** current as of December 10, 2026. Deployed December 9–10.
**Source:** `supabase/migrations/`, `supabase/functions/kea-chat/`, `scripts/kea_supabase_sync.py`, `App/KeaCloudAnalyst.swift`, `App/AccountAuthClient.swift`.
**Runbook:** [supabase/README.md](../../supabase/README.md) (setup, deploy, launchd job).
**Related:** [accounts, analytics and growth](accounts-analytics-growth.md) · [launch first-time experience and funnel](../LAUNCH-FTUE-AND-FUNNEL.md)

## Why this layer exists

Until December 9 the app read everything from the owner's Mac over a private Tailscale route. To let other people use Kea, the launch design made one rule: **the Mac only pushes out**. It researches, then writes finished calls, memos, news and lens results to Supabase with the service-role key. It also pulls queued analysis requests. The app reads Supabase directly, chat runs in an Edge Function, and per-user limits live in Postgres. Friends can use Kea while the Mac sleeps; they just get no new analyses until it wakes.

## Tables

Three migrations, applied in order:

### `20261203000000_kea_accounts.sql`: accounts

| Table | Who can do what (RLS) | Notes |
|---|---|---|
| `profiles` | Own row; may update only `first_name`, `onboarding_variant`, `onboarding_completed_at` | `referral_code` (7 characters from `A-HJ-NP-Z2-9`), `referred_by` |
| `onboarding_responses` | Insert and read own | Answers per step |
| `investor_profiles` | Own | Experience, goals, horizon, risk comfort, holdings (≤ 200) |
| `watchlists`, `watchlist_items` | Own; inserts check watchlist ownership | One default list; item `source` ∈ manual, onboarding, company_page, kea_suggestion, inviter, brokerage |
| `referrals` | Inviter or invitee can read; nobody writes directly | `via` link or code; opened, signed-up and activated times |
| `feedback` | Insert own; read own | Kind bug, idea, praise, other |
| `events_mirror` | Insert own; read own | Funnel events; `client_event_id` unique for dedup; 4 KB property cap |
| Storage `feedback-screenshots` | Insert into own folder only | Private, 2 MB, JPEG/PNG |

Functions (all `SECURITY DEFINER`, `search_path = ''`):

| Function | What it does |
|---|---|
| `handle_new_user` trigger | Creates the profile, the referral code and "My watchlist" |
| `referral_preview(code)` | Callable signed out; returns the inviter's first name and five tickers |
| `accept_referral(code, via)` | Idempotent; refuses self-referral; never overwrites an earlier inviter |
| `record_activation()` | Stamps the referral activated |
| `delete_my_account()` | Deletes every user row, nulls `inviter_id`, deletes the auth user |

`20261203010000_kea_insert_ignore_duplicates.sql` adds the select grants and read-own policies that PostgREST's `resolution=ignore-duplicates` needs.

### `20261209000000_kea_launch_serving.sql`: serving

| Table | Read | Write | Purpose |
|---|---|---|---|
| `kea_calls` | **Anyone, including signed out** | Service role | One row per call: the desk row as JSON, label, dates, position. Shown before sign-up |
| `kea_memos` | Signed in | Service role | Full memo (≤ 250 KB) |
| `kea_news` | Signed in | Service role | Finished news scans, cost removed |
| `kea_desk` | Signed in | Service role | `lenses` row and `meta` row (`generated_at`, `synced_at`, `budget_can_run`; never dollar amounts) |
| `analysis_requests` | Own | Insert own; service role updates | The queue |
| `chat_usage`, `kea_limits` | Service role | Service role | Chat accounting; limits seeded at 30/day, 6/min per user and $5/day across all members |

Triggers and functions:

| Name | What it does |
|---|---|
| `analysis_requests_limit` | 1 request per user per day; 25 queued in total; one active request per ticker |
| `analysis_status(ticker)` | Status for the app's progress display |
| `take_chat_slot`, `record_chat_cost` | Service role only; rate-limit and cost accounting for chat |
| `per_user_write_limit` | Events 120/min and 5,000/day; feedback 5/min and 30/day |

## The sync job

`scripts/kea_supabase_sync.py` uses only the standard library. launchd runs it every 120 s as `com.dylanszeto.kea.supabase-sync`. The live copy is `~/Library/Application Support/Kea/kea_supabase_sync.py`, with env in `~/.kea/supabase-sync.env` (mode 600). **Re-copy the script there after editing it.**

Each pass:

1. `GET /owner/v1/analyst-desk` → upsert `kea_calls`. Delete calls no longer on the desk, but never all of them if the desk comes back empty.
2. For each call whose fingerprint changed or whose memo is missing: `GET analyst-memo` → upsert `kea_memos`.
3. Finished news scans → `kea_news`. Lens results → `kea_desk` `lenses`. A `meta` row every pass.
4. **Drain the queue.** Poll running requests via `GET analyst-runs`. A request for a company called within 7 days is closed as already current. Otherwise start one run with `POST analyst-runs`. If the budget can't cover it or the server refuses, the request is declined with a reason.

Fingerprints live in a local `state.json`. Flags: `--dry-run`, `--force`. Exit codes: 0 done, 1 failed, 2 configuration error.

## The kea-chat Edge Function

`supabase/functions/kea-chat/index.ts` (handler) and `chat.ts` (prompt, validation, costing). Deploy with `npx supabase functions deploy kea-chat`, with JWT verification on. Request flow:

1. Check the bearer JWT shape, then `auth.getUser`.
2. Body ≤ 64 KB; ≤ 12 messages of ≤ 4,000 characters.
3. `take_chat_slot` (service client); refusal → 429 `{"status":"limited"}`.
4. Read the desk, the focused memo and the user's profile and watchlist **server-side**. A profile in the request body is ignored.
5. One OpenAI Responses call, 45 s timeout, refused if its bound exceeds $0.20.
6. `record_chat_cost` (rounded up).
7. Any failure → offline templated reply.

Settings: secret `OPENAI_API_KEY`; optional `KEA_CHAT_MODEL`, `KEA_CHAT_REASONING_EFFORT`, `KEA_CHAT_*_PER_MILLION`, `KEA_CHAT_MAX_INPUT_TOKENS` and `KEA_CHAT_ALLOWED_ORIGINS`. A non-default model with no verified rates never calls the model.

**State on December 10:** the function is deployed but `OPENAI_API_KEY` is not set yet, so chat answers in offline mode.

## How the app uses it

- `SupabaseAuthClient` handles email one-time codes (`auth/v1/otp` → `verify`), magic links (`kea://auth#access_token=…`) and Sign in with Apple (`token?grant_type=id_token`, behind `AppleSignInEnabled`). Sessions go to the Keychain and refresh before expiry.
- `SupabaseDataClient` writes onboarding data and calls the referral RPCs.
- `KeaCloudAnalyst.Client` reads `kea_calls` (signed out too), `kea_memos`, `kea_news` and `kea_desk`; inserts `analysis_requests`; calls `analysis_status` and `kea-chat`. It rebuilds the same `analyst-desk-v1` shape the owner server returns.
- Analytics mirror and feedback: see [accounts, analytics and growth](accounts-analytics-growth.md).

## Security

- The app ships only the anon key and the PostHog project key.
- The service-role key lives only on the Mac (sync env) and in Edge Function secrets.
- Every user table has RLS. Readers can't write research tables. Limits are enforced in triggers, not in the app.
- No inbound connection reaches the Mac.

## Known issues and next steps

| Item | Status |
|---|---|
| `supabase/README.md` tells you to allow-list `kea://auth-callback`; the app uses `kea://auth` | Doc bug; allow-list `kea://auth` |
| No `supabase/config.toml` in the repo; the project is configured by hand in the dashboard | Accepted for now |
| Admin dashboard, cleanup of orphaned feedback screenshots, inviter notification on activation | Not built |
| Universal links and a domain for invites | Not built (`InviteBaseURL` empty) |
| Netflix analysis fails "three years of filed results and a current price" | Backend data issue, open |
| The Mac is still the only research worker | [Analyst v2 §12](../future/analyst-v2.md#12-infrastructure) moves it to a hosted worker |

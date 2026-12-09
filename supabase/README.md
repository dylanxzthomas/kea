# Kea on Supabase

Accounts (Sign in with Apple, email one-time codes), onboarding answers, investor profiles, watchlists, referrals, in-app feedback and Kea's own copy of funnel events. The design is in [docs/ACCOUNTS-AND-GROWTH-PLAN.md](../docs/ACCOUNTS-AND-GROWTH-PLAN.md).

## 1. Create the project

1. At supabase.com, create a project (the free tier is fine). Pick the region nearest your users.
2. **Authentication › Providers**:
   - **Email**: on. Turn on **Email OTP** (6-digit code) and turn off "Confirm email" link sign-ups, since the code is the confirmation. Set the code length to 6.
   - **Apple**: leave off until the Apple Developer Program enrollment is approved. Then add your bundle ID `com.dylanszeto.research` under "Client IDs" (native sign-in only needs the bundle ID).
3. **Authentication › URL configuration**: add `kea://auth-callback` to the redirect URLs.

## 2. Apply the schema

Either:

- **Dashboard**: open **SQL Editor**, paste the whole of `migrations/20261203000000_kea_accounts.sql`, and run it once. It creates the tables, row-level security, the new-user trigger, the referral and delete-account functions, and the private `feedback-screenshots` bucket.
- **CLI** (from the repository root, Node installed): `npx supabase login`, then `npx supabase link --project-ref <your-project-ref>`, then `npx supabase db push`.

Run it once. Later changes go in new, dated migration files.

## 3. Where the keys go

| Key | Where | Never |
|---|---|---|
| Project URL | App: `App/KeaConfig.plist` → `SupabaseURL`. Server: `SUPABASE_URL` | |
| `anon` public key | App: `KeaConfig.plist` → `SupabaseAnonKey`. Server: `SUPABASE_ANON_KEY` | |
| `service_role` key | Server only: `SUPABASE_SERVICE_ROLE_KEY` in the server's private env file | In the app, in git, in chat |

The anon key is safe in the app because row-level security limits each signed-in user to their own rows. The service role key bypasses row-level security; the Kea server uses it only to read a signed-in user's investor profile and watchlist so Kea can tailor its replies.

Server settings (optional, with defaults): `KEA_USER_CHAT_PER_DAY=40`, `KEA_USER_ANALYSES_PER_DAY=1`, `KEA_USER_NEWS_SCANS_PER_DAY=3`, `KEA_USER_LIMITS_PATH`.

## 4. Check it

In the SQL editor:

```sql
select tablename, rowsecurity from pg_tables where schemaname = 'public' order by 1;  -- every row true
select public.referral_preview('AAAAAAA');  -- {"valid": false}
```

Then sign up once from the app (email code), and check that `profiles` has your row with a 7-character `referral_code` and `watchlists` has "My watchlist".

## What each function does

| Function | Who can call it | What it does |
|---|---|---|
| `referral_preview(code)` | anyone, before sign-up | The inviter's first name and up to 5 tickers from their default watchlist, or `{"valid": false}` |
| `accept_referral(code, via)` | signed-in users | Records the caller as invited (`via` is `link` or `code`). Idempotent, refuses self-referral, never overwrites an earlier inviter |
| `record_activation()` | signed-in users | Marks the caller's referral activated (first memo opened or first question asked) |
| `delete_my_account()` | signed-in users | Deletes all of the caller's rows and their sign-in. Their feedback screenshots in Storage are removed by the server's cleanup job, because Storage files can't be deleted from SQL |

## Still to do

- Server cleanup job for orphaned feedback screenshots (list `feedback-screenshots/<user-id>/` for deleted users and remove them with the service role key).
- An admin view (users, funnel, answers, feedback). Until then, the Table Editor shows everything.

## 5. Launch serving (Dec 9)

At launch nobody connects to the Mac. The Mac researches and pushes finished calls, memos, news scans and strategy lenses out to Supabase; the app and the web version read them there. Chat with Kea runs in the `kea-chat` Edge Function, and requests for new analyses wait in `analysis_requests` until the Mac picks them up.

### Apply the migration

Run `migrations/20261209000000_kea_launch_serving.sql` once, the same way as in section 2 (SQL Editor, or `npx supabase db push`). It adds `kea_calls`, `kea_memos`, `kea_news`, `kea_desk`, `analysis_requests`, `chat_usage`, `kea_limits` and the functions `take_chat_slot`, `record_chat_cost` and `analysis_status`. Chat limits live in `kea_limits` (30 messages per user per day, 6 per minute, $5 a day across all members) and can be changed there without a deploy.

### Deploy the chat function

From the repository root:

```sh
npx supabase functions deploy kea-chat
```

Keep JWT verification on (the default). The function also checks the token itself and refuses anyone who isn't signed in.

Then set its secret. Dylan does this himself; the key never goes in git, chat or the app:

```sh
npx supabase secrets set OPENAI_API_KEY=...
```

Optional settings (`npx supabase secrets set NAME=value`):

| Setting | Default | What it does |
|---|---|---|
| `KEA_CHAT_MODEL` | `gpt-5.4-2026-03-05` | The model, the same one the private server's chat uses |
| `KEA_CHAT_REASONING_EFFORT` | `low` | `none`, `low` or `medium` |
| `KEA_CHAT_INPUT_PER_MILLION`, `KEA_CHAT_CACHED_INPUT_PER_MILLION`, `KEA_CHAT_OUTPUT_PER_MILLION`, `KEA_CHAT_MAX_INPUT_TOKENS` | the default model's verified rates (2.50, 0.25, 15.00, 100,000) | Required for any other model. Without verified rates the function answers offline instead of calling the model |
| `KEA_CHAT_ALLOWED_ORIGINS` | any origin | Comma-separated web origins allowed to call the function from a browser |

`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided to the function by Supabase.

What it does on each message: checks the signed-in user, validates the body (at most 12 messages of 4,000 characters, 64 KB in all), takes a slot with `take_chat_slot` (a refusal comes back as HTTP 429 with a reply in Kea's words), reads the published calls, the focused memo and the user's investor profile and watchlist, calls the model with a 45-second limit, and records the cost with `record_chat_cost`. If the model can't answer, it returns the same offline reply the private server gives. The logic is tested offline with `node --test supabase/functions/kea-chat/chat_test.ts` (or `deno test`).

### Run the sync on the Mac

`scripts/kea_supabase_sync.py` (Python standard library only) runs every two minutes. Each run reads the private server's desk, upserts `kea_calls` and removes companies no longer on the desk, uploads memos whose call changed, finished news scans, the lenses and a `meta` row (`generated_at`, `synced_at`, `budget_can_run`; never dollar amounts), then works the analysis queue: one run at a time, declined when the budget can't cover it, and closed at no cost when Kea's call on that company is less than seven days old.

Make an env file **outside git**, readable only by you (`chmod 600`), for example `/Users/dylanszeto/Library/Application Support/Kea/supabase-sync.env`:

```sh
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_SERVICE_ROLE_KEY=<service_role key>
KEA_SERVER_URL=https://<the private server's owner origin>
KEA_OWNER_TOKEN_FILE=/path/to/private-phone-session.json
```

`KEA_OWNER_TOKEN_FILE` is a JSON file with `session_token` (the owner session the phone uses). `KEA_SERVER_URL` must be https, or http only for this Mac (`http://127.0.0.1:<port>`). The script never prints the token or the service key. A small state file (`kea-supabase-sync-state.json`) is kept beside the env file so unchanged memos, scans and lenses aren't sent again; `--state PATH` puts it elsewhere and `--force` sends everything again.

Try it first without writing anything:

```sh
python3 scripts/kea_supabase_sync.py --env "/Users/dylanszeto/Library/Application Support/Kea/supabase-sync.env" --dry-run
```

`--dry-run` reads both sides and prints what it would write (counts and tickers only). It starts no analysis. Exit status: 0 done, 1 failed (one line on stderr saying why), 2 configuration error.

Then schedule it with launchd. Copy the script to a place a branch switch won't change, and save this as `~/Library/LaunchAgents/com.dylanszeto.kea.supabase-sync.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.dylanszeto.kea.supabase-sync</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>/Users/dylanszeto/Library/Application Support/Kea/kea_supabase_sync.py</string>
        <string>--env</string>
        <string>/Users/dylanszeto/Library/Application Support/Kea/supabase-sync.env</string>
    </array>
    <key>StartInterval</key>
    <integer>120</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>/Users/dylanszeto/Library/Logs/kea-supabase-sync.log</string>
</dict>
</plist>
```

Load it with `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.dylanszeto.kea.supabase-sync.plist` and run it at once with `launchctl kickstart -k gui/$(id -u)/com.dylanszeto.kea.supabase-sync`. The log holds only one-line failure reasons.

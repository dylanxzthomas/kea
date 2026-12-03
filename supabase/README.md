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

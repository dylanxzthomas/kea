# Operations and deployment

**Status:** current as of December 10, 2026.
**Runbooks:**
- [supabase/README.md](../../supabase/README.md): Supabase, `kea-chat`, sync job
- [PHONE-QUICKSTART.md](../PHONE-QUICKSTART.md): owner phone setup; partly stale, see the note at its top
- [PRIVATE-TAILSCALE-PILOT.md](../PRIVATE-TAILSCALE-PILOT.md)
- [PRIVATE-HOST-RUNBOOK.md](../PRIVATE-HOST-RUNBOOK.md): Nov 20 host review
- [backend/README.md](../../backend/README.md)

## What runs where

| Component | Host | How it runs |
|---|---|---|
| Private research server (assistant runtime + analyst) | Owner's Mac | launchd `com.dylanszeto.kea.private`, executing a run script that loads a **frozen release** of `backend/` and `contracts/` from a `runtime-code/<label>/` directory. Binds 127.0.0.1:8788 |
| Supabase sync | Owner's Mac | launchd `com.dylanszeto.kea.supabase-sync`, every 120 s; script copy in `~/Library/Application Support/Kea/`, env `~/.kea/supabase-sync.env` |
| Supabase (Auth, Postgres, Storage, `kea-chat`) | Supabase cloud | Migrations applied by hand; function deployed with the Supabase CLI |
| Analytics | PostHog US cloud | Project 788170 |
| Owner phone route | Tailscale Serve on the Mac | `tailscale serve --https=443 http://127.0.0.1:8788`, private to the owner's tailnet |
| iOS app | Owner's iPhone, personal team | Built and signed from Xcode; free-team profiles last 7 days |

## Deploying the backend

The server never runs from a working tree. Deploys are explicit:

1. Export the commit: `git archive <sha> backend contracts | tar -x -C <runtime-code>/<sha>-<label>`.
2. Point the run script's `release = …` line at it.
3. **Check no analyst run or news scan is active** (`GET /owner/v1/analyst-runs`). A restart kills it, and the run is marked failed rather than retried.
4. `launchctl kickstart -k gui/$(id -u)/com.dylanszeto.kea.private`.
5. Verify a route with the owner token. Never print the token.

## Deploying Supabase changes

- New migration: add `supabase/migrations/<timestamp>_<name>.sql` and apply it (`npx supabase db push` or the SQL editor). `tests/test_supabase_schema.py` checks the SQL statically.
- Edge Function: `npx supabase functions deploy kea-chat`. Secrets with `npx supabase secrets set NAME=value`.
- Sync script: edit `scripts/kea_supabase_sync.py`, run its tests, then **copy it to `~/Library/Application Support/Kea/`**. launchd runs that copy, not the repo's.

## Shipping the app

1. `python3 scripts/generate_project.py` if files were added.
2. Build `Kea` in Xcode for the device, or `xcodebuild … -allowProvisioningUpdates`.
3. Signing on a locked Mac hangs on a keychain prompt, so builds need the owner present.
4. TestFlight and Sign in with Apple need the paid Apple Developer team added in Xcode. Today only a free personal team is available. Then set `AppleSignInEnabled` to true in `KeaConfig.plist`.

Release gates: [APP-STORE-READINESS.md](../APP-STORE-READINESS.md) and [LAUNCH-COMPLIANCE.md](../LAUNCH-COMPLIANCE.md). Both were written for an account-free reader and need updating for accounts, analytics and AI calls.

## Secrets

| Secret | Lives in | Never in |
|---|---|---|
| Owner token | Mac (`operator-pilot/private-phone-session.json`), the owner's phone Keychain | Git, logs |
| Supabase service-role key | `~/.kea/supabase-sync.env`, Edge Function secrets | App, git |
| OpenAI key | Runtime config env, Supabase secrets | App, git |
| Anthropic, Alpha Vantage, Exa/Parallel keys, `LAB_BUDGET_USD` | `analyst-lab/.env` (git-ignored), read via `KEA_ANALYST_ENV` | Git |
| SnapTrade, Alpaca, FMP keys | Env variables named in `runtime.json` | Git |

Ship-safe public values: the Supabase anon key and the PostHog project key (`App/KeaConfig.plist`).

## Spend controls

| Spend | Control |
|---|---|
| Analyst runs | `LAB_BUDGET_USD` ($185) against `analyst-lab/ledger.jsonl`; per-run estimate gate; one run at a time; member requests 1/day |
| Briefs and questions | `budget.py` ledger; runtime cap ≤ $20 total, ≤ $0.20 per attempt |
| Chat | $0.20 per reply bound; 30/day and 6/min per user; $5/day across all members (`kea_limits`) |

## Support site

`web/` is a dependency-free static site: support, privacy, terms and cookies pages. Preview it with `python3 web/tools/preview.py --port 8866`. It is **not hosted**, and `check_site.py --public` blocks publication until the policy approvals in `web/config.json` are set. The privacy page (Nov 20) predates accounts and analytics and must be rewritten before launch.

## Failure modes to know

| Symptom | Likely cause |
|---|---|
| Members see calls but no new analyses happen | Mac asleep, server down, sync job stopped, or budget exhausted (`kea_desk.meta.budget_can_run`) |
| Chat always answers in offline mode | `OPENAI_API_KEY` not set in Supabase secrets (the case on Dec 10), or no rates for a non-default model |
| Owner phone can't connect | Tailscale down, Mac asleep, free-team profile expired (7 days) |
| An analysis request is declined "already current" | The company was called within 7 days |

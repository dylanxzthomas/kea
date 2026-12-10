# Design: Kea on the web

**Status:** proposed, not built. December 10, 2026.
**Why:** Kea exists only on iPhone. People find investing ideas at a desk, share links in chats and read long memos on bigger screens. An invite link opened on a laptop or an Android phone leads nowhere today. A web app that uses the same accounts and data gives every invite somewhere to land, and makes Kea usable wherever someone reads about a stock.
**Related:** [Supabase serving layer](../design/supabase-and-launch-serving.md) · [accounts and growth](../design/accounts-analytics-growth.md) · [member data and hosted worker](member-data-and-hosted-worker.md) · [UI specifications](../ui/README.md)

## Goals

1. **The same Kea in a browser.** Calls, memos, news, chat, analysis requests, the onboarding funnel, invites and Settings work with the same account as the iPhone app. Signing in on either one shows the same watchlist, profile and requests.
2. **No new server.** Like the iPhone app, the web app reads and writes only through Supabase, as the signed-in user, under the existing row-level security. It never gets the service-role key and never talks to the research worker.
3. **Looks like Kea.** It uses the same design tokens, type, rating colours and analysis-first layout as the app ([design system](../ui/design-system.md)). It uses the extra width on desktop rather than stretching a phone layout.
4. **Shareable.** Every call and memo has a stable URL. Invite links open the app if it's installed and the web app if not.

**Not goals:** push alerts (see below), the owner's private features, offline use, and anything the iPhone app can't do yet. Prices, charts and portfolio linking for members come with the [member data](member-data-and-hosted-worker.md) work, on both clients at once.

## Design

```
Browser ── HTTPS ──► Static host / CDN (kea domain)   HTML, JS, CSS, fonts only
   │
   └──── HTTPS, anon key + user JWT ──► Supabase
                                          Auth (email code, magic link, Apple)
                                          PostgREST: kea_calls, kea_memos, kea_news, kea_desk,
                                                     profiles, watchlists, analysis_requests, ...
                                          Edge Functions: kea-chat (CORS allow-list)
```

### Stack

| Choice | Proposal | Why |
|---|---|---|
| App shape | A static single-page app with client-side routing. No server-side rendering at first | Everything is behind Supabase already; a static build is cheap to host and has nothing to patch |
| Language and framework | TypeScript, React, Vite | The team already writes TypeScript in `kea-chat`; widely known, so new engineers can start fast. **Decision needed** (see below) |
| Supabase client | `@supabase/supabase-js` | Handles the email code, magic link and token refresh in a browser. The iPhone app's no-SDK rule exists to keep the binary small and the privacy manifest simple; neither applies here |
| Styling | CSS custom properties generated from the `Palette`, `KeaSignal` and brand tokens; Geist web fonts self-hosted | One source for colour values on both clients |
| Hosting | A static host with a CDN (for example Cloudflare Pages, Netlify or Vercel) on the Kea domain | Free or near free at launch scale |
| Code | A new top-level `webapp/` folder. `web/` stays the support and policy site | Keeps the publication gate in `web/tools/check_site.py` separate |

### Data and shared shapes

The iPhone app rebuilds the `analyst-desk-v1` shape from Supabase rows in `KeaCloudAnalyst.Client`. The web app does the same in TypeScript:

- A `webapp/src/desk.ts` module maps `kea_calls`, `kea_memos`, `kea_news` and `kea_desk` rows to typed objects that match the Swift models field for field.
- Both clients are tested against the **same fixture rows** in `contracts/fixtures/`. A check compares their output, so a schema change that one client misses fails CI.
- The `kea-chat` request and response types move into a small shared TypeScript file that both the Edge Function and the web app import.

### Accounts and onboarding

- **Email code:** the same six-digit flow (`auth/v1/otp` → `verify`). This is the main sign-in method on web too.
- **Magic link:** redirects to `https://<domain>/auth`. Add that URL to the Supabase redirect allow-list beside `kea://auth`.
- **Sign in with Apple:** Apple JS with a Services ID, behind the same `AppleSignInEnabled` switch. Needs the paid Apple Developer team, as on iPhone.
- **Session storage:** supabase-js keeps the session in `localStorage`. That makes cross-site scripting the main risk, so the content security policy (below) is strict.
- **Funnel:** the same value-first order (welcome → goals → make it yours → first win → email → code → first name). The welcome screen shows a live call from `kea_calls`, which is readable signed out. Notifications are skipped on web. The variant comes from a stored install ID plus the PostHog flag, as on iPhone.
- **Delete account:** Settings calls `rpc/delete_my_account`, as on iPhone.

### Screens

The web app follows the [UI specs](../ui/README.md) for content and behaviour. Layout changes with width:

| Width | Layout |
|---|---|
| Below 768 px | The phone layout: a bottom bar with Portfolio, Today, **Kea** (centre), Companies, Settings |
| 768–1199 px | A left rail with the same five destinations; content in one column up to 720 px wide |
| 1200 px and wider | Three panes on the Kea tab: the call list, the open memo, and chat about that memo. Other tabs use the rail plus one or two columns |

Web-specific behaviour:

- **URLs:** `/kea`, `/kea/<TICKER>` (memo), `/companies/<TICKER>`, `/today`, `/settings`, `/invite/<CODE>`. Back and forward work; a memo URL can be shared, and shows the call and summary signed out, then asks the reader to sign in for the full memo (matching the RLS on `kea_memos`).
- **Keyboard:** `/` focuses search, `j`/`k` move through the call list, `Enter` opens a memo, `Esc` closes a sheet. Every control is reachable by Tab with a visible `focus` ring.
- **Hover:** cards lift with a hairline stroke instead of the iPhone press-squeeze. Haptics have no equivalent and are dropped.
- **Motion:** the same durations and springs as CSS transitions; all of them stop under `prefers-reduced-motion`.
- **Appearance:** dark by default, with Light and Match system in Settings, stored per account.
- **Bird:** the Kea bird is an SVG with the same moods (idle, thinking, working, sleeping).

### Analytics

PostHog's browser library with the same event names, `$pageview` in place of `$screen`, and `platform: "web"` on every event. `AnalyticsMirrorPolicy` is ported unchanged, so funnel events still land in `events_mirror`. The sanitizer rules (no free text, emails, prices, tokens or names) are ported too. Autocapture and session replay stay off.

### Invites and links

The Kea domain serves `/.well-known/apple-app-site-association`, so `https://<domain>/invite/<CODE>` opens the iPhone app where installed and the web funnel everywhere else. This sets `InviteBaseURL`, which is empty today. The same domain is needed for the custom email sender that the email-code flow is waiting on.

### Security

- Ships only the Supabase anon key and the PostHog project key, like the app.
- Content security policy: scripts and styles from the Kea origin only; `connect-src` limited to the Supabase project, its Functions host and PostHog; no inline scripts; `frame-ancestors 'none'`.
- `KEA_CHAT_ALLOWED_ORIGINS` is set to the Kea domain (unset, `kea-chat` allows any origin).
- Rendered memo text is treated as untrusted: it is rendered as text or sanitized Markdown, never raw HTML.
- Per-user limits stay in Postgres triggers, so a script in the browser can't get round them.

### What stays iPhone-only

| Feature | Why | Later |
|---|---|---|
| Push alerts | APNs is iOS only | Web Push through the same `notification_outbox` ([push design](push-notifications.md)) |
| Background filing refresh | No background tasks in a browser | Covered once the hosted worker sends alerts |
| Briefing audio while locked | Browser audio stops with the tab | Plays while the tab is open |
| Owner features | Private, loopback only | Never on web |

## Rollout

| Phase | Ships | Gate |
|---|---|---|
| 0. Foundations | Domain, static hosting, CSP, `webapp/` scaffold, design tokens, the shared desk mapping with fixture tests | Fixture check passes on both clients |
| 1. Read | Signed-out calls and the welcome screen; memo pages after sign-in; Today and Companies lists | Memos match the iPhone app for every live call |
| 2. Account | Email code sign-in, onboarding funnel, Settings, delete account, PostHog | Funnel events match the iPhone app's in PostHog for a test account |
| 3. Analyst | Chat through `kea-chat`, analysis requests with progress, desktop three-pane layout | Chat limits and request limits hold from the browser |
| 4. Links | Invite URLs with universal links, shareable memo URLs | An invite opens the app on iPhone and the web funnel on a laptop |
| 5. Member data | Prices, charts, portfolio linking, as the member-data design ships them | Same as that design |

## Test plan

- Unit tests for the row-to-desk mapping and the funnel step order, run in CI with the Python and Swift checks.
- The shared fixture check: iOS and web map the same rows to the same desk.
- Browser smoke tests (Playwright) for sign-in with a test account, opening a memo, sending a chat message and filing a request, at phone, tablet and desktop widths.
- Accessibility: axe checks in CI, plus a manual keyboard and screen-reader pass before each phase ships.
- Security: a CSP report-only period before enforcing; a check that the built bundle contains no service-role key.

## Costs and decisions needed

- **Framework:** React with Vite is proposed. The alternative is SvelteKit with static output (smaller bundle, fewer engineers know it).
- **Domain:** also unblocks invite links and the custom email sender. About $15 a year.
- **Hosting:** free tier or about $20 a month.
- **Supabase:** no new plan needed for phases 0–4; chat cost is already capped per user and across members.
- **Legal:** the website needs the reviewed privacy policy, terms and research disclaimers that `web/` is gated on, before public launch.

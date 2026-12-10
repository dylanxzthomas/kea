# Kea

**Kea is a personal AI investment analyst for US stocks, on iPhone.** It publishes a call (Strong Buy to Strong Avoid) with a written memo for each company it covers. You can ask it about any call, have it analyze a new company, link a brokerage read-only to see your portfolio through its eyes, and follow companies for filings, earnings dates and news. The analysis leads; every quote, figure and source sits one tap behind it.

Kea is named after the kea parrot. It is a private project in a launch pilot with friends (December 2026). It is not on the App Store, and nothing in it is investment advice.

---

## What's in the product

| Area | What it does | State |
|---|---|---|
| **Kea, the analyst** (centre tab) | Today's calls, memos with drivers, cases, risks and dated "the call changes if" conditions, strategy lenses, a developer trace of how each call was built, and chat | Live for members via Supabase. 13 calls on Dec 10. Chat is deployed but answers offline until its OpenAI key is set |
| **Onboarding and accounts** | Value-first funnel: a real call on screen one, the account after the first win. Email code sign-in, referrals, feedback by shaking the phone | Live |
| **Companies** | Search, charts, financial history, valuation (DCF), earnings, filings, screener, comparisons, notes | Members: bundled companies and Kea's calls. Owner: any SEC filer |
| **Today and Updates** | Kea's take, the watchlist, market moves, filings, earnings calendar, news, price alerts, a spoken watchlist briefing | Mostly owner-only until member data moves off the Mac |
| **Portfolio** | Read-only brokerage link through SnapTrade; holdings, value history, activity | Owner only today |

How it fits together:
- [System overview](docs/design/system-overview.md)
- [What's planned](docs/future/README.md), above all **[Analyst v2](docs/future/analyst-v2.md)**

## Architecture at a glance

```
 iPhone app (SwiftUI, App/) ───────────► Supabase: auth, Postgres (RLS), kea-chat Edge Function
        │                                         ▲
        │ owner only, private Tailscale route     │ outbound only, every 2 min
        ▼                                         │
 Owner's Mac: backend/ research server ── scripts/kea_supabase_sync.py
   SEC EDGAR · Anthropic (analyst) · OpenAI (briefs) · SnapTrade · Alpaca / Alpha Vantage
```

- The **app** reads Supabase directly. It holds no secrets beyond the public Supabase anon key and PostHog key.
- The **Mac** does the research and pushes finished calls, memos and news *out* to Supabase. Nobody but the owner connects to it.
- The **analyst** follows one rule: the models argue about the business, and code does every calculation and check.

## Getting started

### Prerequisites

- macOS with Xcode 26 or later (iOS 17+ deployment target)
- Python 3.10+ (CI uses 3.13). The backend needs only the standard library
- Node 22+ (only for the `kea-chat` tests)

### 1. Clone and run the checks

```sh
git clone https://github.com/dylanxzthomas/kea.git && cd kea
```

```sh
python3 scripts/check_contracts.py
```

```sh
python3 -m unittest discover -s tests -p 'test_*.py'
```

```sh
python3 scripts/check_owner_native.py
```

On Dec 10 the Python suite had 6 known failures in `test_owner_listings.py`.

### 2. Run the app

```sh
python3 scripts/generate_project.py
```

```sh
open Kea.xcodeproj
```

Choose the **Kea** scheme and an iPhone simulator, then run. `App/KeaConfig.plist` already points at the Kea Supabase project, so you'll see the onboarding funnel with real calls. Useful debug launch arguments:
- `-kea.forceOnboarding`, `-kea.onboardingStep <step>`
- `-kea.startTab kea`, `-kea.startMemo NVDA`
- `-kea.analystFixture` (offline sample desk)

Re-run `generate_project.py` whenever you add a Swift file. The project file is generated.

### 3. Run a backend locally (optional)

The simplest server is the fictional/metadata reader:

```sh
python3 backend/research_api.py
```

It listens on `http://127.0.0.1:8787`. The full private server (owner API, filing watch, analyst) needs a runtime manifest, credentials and an SEC contact address. See [backend services](docs/design/backend-services.md) and [operations](docs/design/operations.md).

### 4. Where to make a change

| You want to… | Start at |
|---|---|
| Change a screen | [UI specs](docs/ui/README.md), then the view file named there |
| Add an owner API route | [Backend services](docs/design/backend-services.md#routes). Classify it for members, or `test_every_route_is_classified` fails |
| Change the analyst | [Analyst design](docs/design/analyst.md) and [the lab rules](docs/design/analyst.md#the-lab). Paid runs need a written justification |
| Add a Supabase table or function | [Supabase design](docs/design/supabase-and-launch-serving.md) and a new migration |
| Add an analytics event | [Event catalog](docs/design/accounts-analytics-growth.md#event-catalog) |

## Documentation

All docs are in [`docs/`](docs/README.md), which also indexes the older documents and marks which are current, stale or historical.

**Design docs: how each subsystem works**
- [System overview](docs/design/system-overview.md)
- [iOS app architecture](docs/design/ios-app.md)
- [Backend services](docs/design/backend-services.md)
- [Data sources and ingestion](docs/design/data-sources.md)
- [The analyst (v1)](docs/design/analyst.md)
- [Supabase and the launch serving layer](docs/design/supabase-and-launch-serving.md)
- [Accounts, onboarding, analytics and growth](docs/design/accounts-analytics-growth.md)
- [Portfolio and brokerage](docs/design/portfolio-and-brokerage.md)
- [Monitoring and alerts](docs/design/monitoring-and-alerts.md)
- [Company research](docs/design/company-research.md)
- [Testing and CI](docs/design/testing-and-ci.md)
- [Operations and deployment](docs/design/operations.md)

**UI/UX specifications: how each screen looks and responds**
- [Design system](docs/ui/design-system.md)
- [Navigation](docs/ui/navigation.md)
- [Onboarding](docs/ui/onboarding.md)
- [Kea tab](docs/ui/kea-analyst.md)
- [Today and Updates](docs/ui/today-and-updates.md)
- [Company](docs/ui/company.md)
- [Portfolio](docs/ui/portfolio.md)
- [Settings](docs/ui/settings.md)
- [Tools](docs/ui/tools.md)

**Designs for features not yet built**
- **[Analyst v2: a deeper, broader, more personal analyst](docs/future/analyst-v2.md)**
- [Data for members and a hosted worker](docs/future/member-data-and-hosted-worker.md)
- [Push notifications](docs/future/push-notifications.md)
- [Kea on the web](docs/future/web-app.md)

**Product and process**
- [Product definition](docs/PRODUCT.md)
- [Launch funnel and retention targets](docs/LAUNCH-FTUE-AND-FUNNEL.md)
- [Brand](brand/README.md)
- [Collaboration rules](AGENTS.md)
- [Team history](docs/TEAM.md)
- [Task archive](tasks/INDEX.md)

## Repository layout

| Path | What |
|---|---|
| `App/` | The iOS app: SwiftUI views, stores, clients, bundled data (`IncludedFinancials/`), fonts, config |
| `backend/` | Python research server: SEC ingestion, financial history, market and brokerage adapters, research jobs |
| `backend/analyst/` | The analyst: pipeline, value model, checks, publishing, lenses, chat, routes |
| `supabase/` | Migrations and the `kea-chat` Edge Function |
| `scripts/` | Project generation, the Supabase sync job, exporters, native check runners, brand rendering |
| `tests/` | Python tests; `tests/native/` Swift check programs |
| `contracts/` | Reader API v1 JSON schema and synthetic fixtures |
| `analyst-lab/` | Offline harness for testing analyst designs (pre-registered, budgeted runs) |
| `web/` | Static support, privacy and terms site (not hosted yet) |
| `brand/` | Logo, wordmark, icon and character assets |
| `docs/` | Documentation (see above) |
| `research/` | Product research: coded app-store reviews and demand notes |
| `tasks/` | Archive of task briefs and result reports from each work lane |

## Working rules

- **Lanes and branches.** GPT and Claude lanes work in separate worktrees and branches; the integration owner reviews and merges. Don't work directly on `main`. ([AGENTS.md](AGENTS.md))
- **Secrets stay server-side.** Never commit `.env` files, tokens or private portfolio data.
- **Report evidence honestly.** A fixture test isn't a live-provider test, a simulator build isn't a device test, and agreement between models isn't proof of correctness.
- **Sources.** No proprietary third-party research, ratings or brand assets are used. New data sources need a documented permitted basis.

## Status

The December 9–10 launch work (Supabase serving, value-first onboarding, analytics) was built on branch `claude/kea-launch-funnel`; check `git log main` for what has merged. CI runs on pull requests and on pushes to `main`.

Run evidence by date is in the [build log](docs/BUILD-STATUS.md) (historical, through Nov 28), the [launch reports](docs/launch/), and `tasks/*-RESULT.md`.

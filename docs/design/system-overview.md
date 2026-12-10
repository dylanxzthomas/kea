# System overview

**Status:** current as of December 10, 2026 (branch `claude/kea-launch-funnel` and later).
**Audience:** an engineer new to Kea who needs the whole picture before reading any one subsystem.

## What Kea is

Kea is an iPhone app that acts as a personal AI investment analyst for US stocks. It publishes **calls** (Strong Buy to Strong Avoid) with a written **memo** for each covered company. You can **chat** with the analyst, ask it to **analyze** a new company, **link a brokerage** read-only to see your portfolio, and **follow** companies for SEC filing alerts, earnings dates and news. The analysis comes first; sources (filing quotes, news links) stay one tap away.

There are two ways to use it ([product shape, Dec 3](../PRODUCT.md)):

1. **Linked portfolio:** connect a brokerage through SnapTrade and Kea centres on what you own.
2. **Analyst only:** skip the brokerage and use Kea as an analyst you talk to.

## The pieces

```mermaid
flowchart LR
  subgraph Phone["iPhone app (SwiftUI, App/)"]
    UI[Tabs: Portfolio, Today, Kea, Companies, Settings]
  end
  subgraph Cloud["Supabase (supabase/)"]
    AUTH[Auth: email code, Apple]
    PG[(Postgres with RLS:<br/>profiles, watchlists, kea_calls,<br/>kea_memos, kea_news, kea_desk,<br/>analysis_requests, chat_usage)]
    CHAT[Edge Function kea-chat]
    ST[Storage: feedback screenshots]
  end
  subgraph Mac["Private Mac research host (backend/)"]
    SRV[assistant_runtime: owner API on 127.0.0.1:8788]
    AN[Analyst pipeline: backend/analyst/]
    SYNC[launchd: kea_supabase_sync.py every 120 s]
  end
  subgraph Ext["External providers"]
    SEC[SEC EDGAR]
    ANTH[Anthropic: Sonnet, Haiku]
    OAI[OpenAI: chat, briefs]
    PX[Alpaca IEX / Alpha Vantage]
    SNAP[SnapTrade]
    SRCH[Web search / Exa / Parallel]
    PH[PostHog]
  end
  UI -- HTTPS --> AUTH
  UI -- PostgREST --> PG
  UI -- HTTPS --> CHAT
  UI -- events --> PH
  CHAT --> OAI
  CHAT --> PG
  SYNC -- outbound only, service role --> PG
  SYNC -- loopback, owner token --> SRV
  SRV --> AN
  AN --> ANTH
  AN --> SRCH
  SRV --> SEC
  SRV --> PX
  SRV --> SNAP
  SRV --> OAI
  OwnerPhone["Owner's iPhone"] -. private Tailscale Serve .-> SRV
```

| Piece | Where | Role | Design doc |
|---|---|---|---|
| iOS app | `App/`, generated `Kea.xcodeproj` | Everything the user sees | [ios-app.md](ios-app.md) |
| Supabase | `supabase/` | Accounts, the data readers see, chat, per-user limits | [supabase-and-launch-serving.md](supabase-and-launch-serving.md) |
| Private research server | `backend/`, launched by `scripts/run_private_assistant.py` | SEC ingestion, financial history, market data, brokerage, research jobs, the analyst | [backend-services.md](backend-services.md) |
| Analyst | `backend/analyst/` | Writes and publishes calls and memos | [analyst.md](analyst.md) |
| Sync job | `scripts/kea_supabase_sync.py` | Copies finished research from the Mac to Supabase; drains the analysis queue | [supabase-and-launch-serving.md](supabase-and-launch-serving.md#the-sync-job) |
| Analytics | `App/Analytics*.swift`, PostHog, `events_mirror` | Funnels, screens, taps | [accounts-analytics-growth.md](accounts-analytics-growth.md) |
| Analyst lab | `analyst-lab/` | Offline harness where analyst designs are tested before they ship | [analyst.md](analyst.md#the-lab) |
| Support site | `web/` | Static support, privacy and terms pages; not hosted yet | [operations.md](operations.md#support-site) |

## The rule that shapes the topology

On December 9, 2026 the launch design settled one rule: **nobody but the owner connects to the Mac.** The Mac researches and pushes finished results *out* to Supabase. It also pulls queued analysis requests. The app reads Supabase directly and chat runs in a Supabase Edge Function, so friends can use Kea whether or not the Mac is awake. The owner's own phone can still reach the full private server over a private Tailscale route, and some owner-only features (brokerage, filing watch, private drafts) still depend on that route. See [operations.md](operations.md).

## Two connection paths in the app

The app picks its data source at runtime (`adoptAnalyst()` in `App/KeaApp.swift`):

| Who | Analyst data | Brokerage, filings, market, drafts |
|---|---|---|
| **Signed-in member** (default) | Supabase tables via `KeaCloudAnalyst` | Not available, except the bundled data in `App/IncludedFinancials/` |
| **Owner** with a remembered private connection | The Mac's owner API via `OwnerAnalystTransport` | The Mac's owner API |
| **Sample mode** | Bundled sample desk | Fictional samples, labelled |

## A request, end to end

**"Analyze AMZN" from a member's phone:**

1. The app inserts a row into `analysis_requests`. A Postgres trigger limits each user to one request a day, 25 queued in all, and one active request per ticker.
2. Within two minutes the Mac's sync job sees the row and calls `POST /owner/v1/analyst-runs` on the local server. It declines if the budget can't cover a run, or closes the request at no cost if the call is under 7 days old.
3. The analyst pipeline builds evidence from SEC data, reads documents, gathers news and runs the driver-first roles twice. Code calculates and checks everything, then publishes the memo. A run takes about 6–10 minutes and costs about $3–4.
4. The next sync pass upserts `kea_calls` and `kea_memos` and marks the request done.
5. The app's analyst desk store sees the new call (it polls `analysis_status` while a run is active) and the chat posts "Done with Amazon".

**A chat message:** the app posts the last 12 turns to the `kea-chat` Edge Function. The function checks the JWT and takes a rate-limit slot in Postgres. It reads the desk, the focused memo and the user's profile, then calls OpenAI once. It records the cost and returns `{text, actions, suggestions}`.

## Where to go next

- Getting a build running: [the README](../../README.md#getting-started).
- How each screen should look and behave: [UI specifications](../ui/README.md).
- What is planned but not built: [future designs](../future/README.md), above all [Analyst v2](../future/analyst-v2.md).

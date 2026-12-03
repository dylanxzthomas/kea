# Data platform proposal: every U.S. listed company, on iOS and web

Status: **proposal from the Claude lane, November 25, 2026.** Nothing here is built, hosted or purchased. It needs the integration owner's review and the user's go-ahead on the decisions in the last section. It does not change `backend/` or the v1 contract.

Current-state facts were read from `gpt/product-focus-08` at `52d0143`. Reference-app behaviour was observed with REA on public, signed-out pages only. Nothing was copied, and no login or bot check was bypassed.

## Start here: the low-cost launch path (added after cost review with the user)

The user's constraint: no meaningful monthly spend at the beginning. The full design below stays as the destination. The first version reaches the same coverage with no rented server, no rented database and no paid data.

**Idea:** public SEC data changes about once a night, so the server does not need to be running when a user asks. Build every company's documents once a night and publish them as plain files behind a CDN.

| Piece | Low-cost launch | Full design later |
|---|---|---|
| Nightly build | The existing Python code on the owner's Mac (or a scheduled CI job): bulk SEC load into the existing SQLite archive, then export one JSON document per company and section | Hosted worker |
| Database | SQLite, as today. Not exposed to users. | Managed Postgres |
| Serving | Static files on object storage behind a CDN, content-hashed, with the cache lifetimes in section 4 | Stateless API behind the same CDN |
| Search | Listing index file, searched on the device and in the browser | Adds server search |
| Screens | Precomputed tables as files (as `export_reported_screens.py` does) | Adds custom live screens |
| Prices | None. Company pages show reported figures only. | Licensed delayed quotes |
| Accounts, sync | None; state stays on the device | Managed identity, Postgres |
| Assistant, brokerage | Stay on the private desk, owner only | Private plane, multi-user |

Why this is not a throwaway: the URLs and document shapes are the v2 read contract. When a real API replaces the files, the apps do not change. The nightly builder becomes the hosted worker. Only the storage behind it moves.

What it cannot do: anything per user on the server, custom screens beyond the precomputed set, filings newer than the last build, and prices. A filing that lands at 4 p.m. appears after the next build unless the build also runs during the day.

Expected cost: a domain name plus static hosting. Static hosting for roughly 350 MB of files is typically free or a few dollars a month; I have not verified any provider's current limits. The SEC bulk archives are large, so confirm their size before choosing a CI runner over the Mac.

Handoff order for this path: (1) v2 document shapes and fixtures, (2) full bulk load into SQLite, (3) exporter for all issuers plus the listing index, (4) upload step, (5) iOS cache reading the published files. The user still has to choose the static host and open that account.

## The problem in one paragraph

Kea shows full data for about 79 companies without a connection (13 in `ResearchCompany.initial` plus 66 in `Listed-histories.json`, which is at 3.80 MB of a 4 MB cap and 66 of 72 entries). Everything else needs the private desk, which is a single-process stdlib server with SQLite stores on the owner's Mac behind Tailscale, with one shared token and no user identity. The SEC catalog it reads had 7,611 listings for 6,022 issuers on November 23. The target is all of them, fast, for many users, on iOS and a web app.

## What the reference apps do (observed)

One signed-out load of each NVDA page, 6 to 8 seconds, headers captured. Evidence IDs are REA records from this session.

| App | Edge | What was observed | Evidence |
|---|---|---|---|
| Yahoo Finance | Own edge (ATS) | A different cache lifetime per kind of data: quote `max-age=1, stale-while-revalidate=9`; intraday chart `10 / 20`; fundamentals time series `60 / 30`; instrument type `1800 / 1800`; hashed scripts `1 year, immutable`. Several symbols fetched in one quote request. | `ev_7446b447…` |
| Robinhood | CloudFront, Envoy, S3 | Page HTML `s-maxage=60, stale-while-revalidate=300, stale-if-error=3600`. About 25 small JSON calls per page, each keyed by one instrument ID; fundamentals, quotes, earnings and ratings are separate resources. Page section layout is a JSON file on the CDN (`max-age=300`). | `ev_339b8315…` |
| StockAnalysis | Cloudflare | Company page is server-rendered. Quote JSON `s-maxage=3`, chart `s-maxage=10`, served from edge cache. Search is a server call per query, cached at the edge for 600 s; trending list cached 1200 s. | `ev_1f8e96fd…`, `ev_77ee0b50…` |
| Seeking Alpha | Fastly | Returned 403 with a bot check. Observation stopped there. | `ev_d700d800…` |

What this establishes, and what it doesn't:

- **Observed:** all three put a CDN in front and let it answer most reads. Freshness is set per data class, not per app. Stale-while-revalidate is used so a user never waits on a refresh. Clients fetch small per-screen resources by stable ID. No WebSocket opened in any signed-out capture; live figures were polled against a short-lived cached endpoint.
- **Inferred:** the heavy work (collection, normalisation, ranking) happens before the request. The captures show only fast cached answers, not how they were produced.
- **Unknown:** signed-in behaviour, native-app traffic, their databases and vendors. One short capture per site does not prove a site never streams.

## Recommended architecture

One sentence: **collect once in bulk, store in Postgres, publish small versioned documents per company, serve them through a CDN, and keep everything personal on a separate authenticated path.**

```mermaid
flowchart LR
    subgraph Collect["Collect (one writer)"]
        A1["SEC bulk files, nightly"] --> R["Raw originals + receipts<br/>object storage"]
        A2["New-filing poll, minutes"] --> R
        A3["Licensed quote vendor<br/>(later)"] --> Q["Quote cache"]
    end
    R --> N["Normalise into Postgres<br/>facts, filings, listings"]
    N --> M["Materialise per-company documents,<br/>screens, peers, search index"]
    M --> P[("Postgres<br/>published projections")]
    P --> API["Read API (stateless)"]
    Q --> API
    API --> CDN["CDN: public plane<br/>per-class cache lifetimes"]
    CDN --> IOS["iOS app<br/>disk cache + bundled seed"]
    CDN --> WEB["Web app<br/>server-rendered"]
    IOS -. "signed in" .-> PRIV["Private plane<br/>auth, no shared cache"]
    WEB -. "signed in" .-> PRIV
    PRIV --> U[("Postgres<br/>user state")]
    PRIV --> J["Job queue + workers<br/>AI research, brokerage, alerts"]
```

### 1. Collect: bulk first, never per user

- **Nightly:** download the SEC's two bulk archives, `companyfacts.zip` (all XBRL facts) and `submissions.zip` (all filing histories). The SEC rebuilds them nightly at about 3 a.m. ET. That is two requests for the whole market instead of one or two per company per user. `market_history_bulk.py` already reads this ZIP by range for up to 200 issuers; the change is removing the cap and running it on a schedule.
- **Between bulk runs:** poll for new filings every few minutes and fetch only those issuers. The SEC states its JSON APIs update within about a minute.
- **One identity, one limiter:** every SEC request comes from the server, carries the operator contact in `SEC_USER_AGENT`, and passes one shared limiter stored in Postgres. Kea's rule is 1 request per second; the SEC's is 10. Phones and browsers never call the SEC. Rejected alternative: letting the app read SEC data directly. It would send no operator contact, break in browsers, lose the stored receipts, and multiply request volume by the number of users.
- Keep every original with its hash and retrieval receipt, as the SQLite archive does today.

### 2. Store: one Postgres, plus object storage for originals

- Postgres is already the documented target in ARCHITECTURE.md; today's code is SQLite. The existing tables (`sec_company_snapshot`, `sec_reported_fact`, receipts, refresh state) port directly.
- **Size, extrapolated:** the current archive holds 587,055 fact rows for 261 issuers. At the same density, 6,022 issuers is about 13.5 million rows. That fits comfortably on one ordinary managed Postgres instance. Treat this as an estimate until the first full load.
- Raw originals go to object storage; Postgres keeps hash, rights record and pointer.
- **Not needed yet:** Redis, Kafka, Elasticsearch, a vector database, read replicas, sharding. Postgres full-text search over about 7,600 listing names is enough. Add each only when a measurement says so. This matches the existing "no Redis, Kafka, vector database" decision.

### 3. Materialise: do the expensive work before anyone asks

After each load, a worker writes one finished document per company and section: profile, filings list, annual and quarterly statements, trailing figures, calendar. `export_listed_history.py` already produces exactly this for 66 companies at about 57.6 KB each; the same projection for 6,022 issuers is roughly 350 MB on the server, where that is trivial. Screens and industry peers are precomputed the same way (`export_reported_screens.py` does it for 245 issuers today).

Each document carries a content hash, a version, source accessions and `retrieved_at`. A request never triggers an SEC fetch or a calculation. A company with no XBRL facts gets an explicit per-section coverage state, not an empty success.

### 4. Serve: two planes that never mix

**Public plane** (anonymous, cacheable, SEC-derived and Kea-computed data only):

| Resource | Purpose | Suggested cache |
|---|---|---|
| `GET /v2/listings/index` | Compact ticker, name, exchange, CIK list for on-device and in-browser search. Content-hashed file. | 1 year, immutable (new hash daily) |
| `GET /v2/search?q=` | Server search for anything richer than name matching | 10 min at edge |
| `GET /v2/companies/{id}/overview`, `/financials`, `/filings` | Per-section company documents | 5 min, stale-while-revalidate 1 h, stale-if-error 1 day |
| `GET /v2/screens/{id}`, `/v2/industries/{id}/peers` | Precomputed tables | 5 min, same stale rules |
| `GET /v2/quotes?symbols=` | Batched quotes, once licensed | 1 to 15 s depending on licence |

These lifetimes follow the tiering observed above, loosened because SEC fundamentals change far less often than prices. Every response has an ETag so an unchanged document costs a 304. With stale-if-error, the app keeps working through an API outage.

**Private plane** (signed-in, `Cache-Control: private, no-store`): watchlist and saved-reading sync, assistant questions, generated research, brokerage holdings, alert rules. Per-user rows in Postgres. Never routed through the shared cache.

Service shape: a stateless FastAPI read API (the documented target) with at least two instances, and separate worker processes consuming the Postgres job queue ARCHITECTURE.md already specifies. `BoundedHTTPServer` with 8 workers is right for a loopback pilot and wrong for the public internet.

### 5. Clients

- **iOS:** replace "connected or not" with one read path: memory, then a disk cache keyed by URL and ETag, then network, showing cached data immediately and refreshing behind it. The bundled 66 histories become a pre-warmed cache, not a separate code path, and can shrink over time. Bundle the listing index so search finds every company offline. Prefetch watchlist companies.
- **Web:** a new server-rendered web app on the same v2 API and CDN. Both Robinhood and StockAnalysis server-render the company page, which is also what makes those pages findable by search engines. This supersedes "no web wrapper" in ARCHITECTURE.md, on the user's instruction; `web/` today is a static support site, not a client.
- **One contract:** generate the OpenAPI document from the API and generate the Swift and TypeScript models from it, keeping `contracts/` fixtures as the acceptance tests. Today only reader v1 has a schema; the `/owner/v1` routes have none.

### 6. Accounts

Enterprise-grade means real identity, not a shared 64-hex token. Use a managed identity provider issuing standard OIDC tokens, with Sign in with Apple and passkeys, verified by the API on every private request. Do not build password storage. Reading public company data stays account-free.

### 7. Prices are a licensing problem, not an engineering one

Today's quotes are Alpaca's IEX feed, held in memory, and the repo's own docs say its terms restrict redistribution. Showing prices to the public needs a vendor contract that grants app and web display. Delayed consolidated quotes are usually the cheapest tier; that is a vendor claim I have not verified against an agreement. The architecture only reserves the slot: one batched, briefly cached endpoint, so a thousand viewers cost one upstream call per cache window. Streaming is added only if a real-time licence is bought.

### 8. What makes it enterprise-grade

- Staging and production environments defined in code; secrets in a secrets manager.
- Automated Postgres backups with point-in-time recovery, and a rehearsed restore.
- Structured logs, metrics, traces and error tracking; alerts on ingest age, queue depth, error rate and latency.
- Rate limiting at the edge and in the API; the current limiter is in-process and resets on restart.
- Freshness shown to users from real receipts: last bulk load, last filing check.
- Proposed targets, to be confirmed by measurement: public reads under 200 ms at the 95th percentile on a cache hit; bulk data under 24 hours old; a new filing visible within 15 minutes.

## Order of work

| Phase | Delivers | Needs hosting? | Lane |
|---|---|---|---|
| 0 | Listing index bundled in the app; signed-out search finds every listed company, with an honest coverage line | No | Codex index, Claude UI |
| 1 | Hosted public plane: Postgres, nightly bulk load, materialised documents, CDN, v2 read endpoints; iOS reads it through the new cache | Yes | Codex backend, Claude client |
| 2 | Web app on the same API | Yes | To be assigned |
| 3 | Accounts, sync, multi-user private plane (assistant, brokerage) | Yes | Both |
| 4 | Licensed quotes, push alerts, scale-out where measured | Yes, plus contracts | Both |

Phase 1 is what closes the gap. Phase 0 is worth doing first because it needs no spending and fixes search this week.

## Decisions that are the user's

1. **Hosting provider and budget.** My recommendation is AWS (container service, managed Postgres, S3, CloudFront), because it has the clearest compliance story for an enterprise claim and matches the shape observed at Robinhood. A smaller platform (Fly.io or Render with managed Postgres and Cloudflare) is cheaper to start and enough for Phase 1. I have not priced either. This means opening an account and paying, so nothing starts without a go-ahead.
2. **Identity provider** for Phase 3.
3. **Quote vendor and licence** for Phase 4; see NEWS-DATA-OPTIONS.md for the same procurement discipline.
4. **Web app scope:** full parity with iOS, or company research pages first.
5. **Coverage scope:** NYSE, Nasdaq and NYSE American operating companies (today's filter), or also ETFs and funds, which need different data than XBRL company facts.

## Sources

- [SEC EDGAR APIs and bulk data](https://www.sec.gov/edgar/sec-api-documentation)
- [SEC: Accessing EDGAR Data (fair access, 10 requests per second)](https://www.sec.gov/os/accessing-edgar-data)
- [SEC Developer Resources](https://www.sec.gov/developer)
- [Intrinio: market data licensing guide (vendor claim on delayed data)](https://intrinio.com/blog/market-data-licensing-guide-for-fintechs)

## Not verified

- The download size of the two SEC bulk archives (I did not request them; that needs the operator's SEC contact header).
- Any hosting, identity or market-data price.
- Whether all 6,022 issuers have usable XBRL facts; many foreign and newly listed issuers will have partial coverage.
- Overlap between the 13 built-in and 66 bundled companies, so "about 79" is an upper bound.

# Backend services

**Status:** current as of December 10, 2026. Source: `backend/` (Python 3.13, standard library only: `http.server`, `sqlite3`, `urllib`).
**Related:** [data sources](data-sources.md) · [analyst](analyst.md) · [operations](operations.md) · [API contract](../API-CONTRACT.md) · [assistant API](../PRIVATE-ASSISTANT-API.md)

## The processes

The backend is a set of small HTTP servers and CLIs, not one framework app. **Every server binds to loopback only.** `BoundedHTTPServer` in `http_limits.py` refuses any other address. Remote access goes through a reverse proxy or Tailscale Serve, and the server never trusts forwarded headers.

| Process | Launch | Port | Auth | Purpose |
|---|---|---|---|---|
| **Private assistant runtime** (the production server) | `python3 scripts/run_private_assistant.py --config runtime.json --serve` → `assistant_runtime.build_runtime` | 8788 (config) | Owner bearer token; optionally Supabase member JWTs | Everything: owner reads, filing watch, research jobs, questions, market, brokerage, the analyst |
| Owner reader (standalone) | `python3 -m backend.owner_api --database X --owner-inspection …` | 8788 | Owner bearer token | Read-only drafts, filings and financial history. Optional features off by default |
| Reader / metadata API | `python3 backend/research_api.py` | 8787 | None (loopback Host/Origin check) | Original v1 reader: `/health`, `/v1/companies`, `/v1/feed` (fictional demo or SEC metadata) |
| Pilot reader | `python3 -m backend.pilot_api --database X` | 8787 | None | v1 reader over reviewed, published research in SQLite |
| Operator CLI | `python3 -m backend.operator_cli init/show/publish` | — | Filesystem | Reviews and publishes generated research |
| Research generator | `python3 -m backend.generate_research --config … [--execute]` | — | — | Operator-run filing-to-brief generation (dry run by default) |

Class layering: `research_api.ReaderHandler` → `owner_api.OwnerHandler` (adds owner auth and GET routes) → `assistant_api` handler (adds POST routes, analyst routes, member auth). Each layer runs the checks of the one below first.

## Request admission

Every request passes these checks, in order, before a handler runs (`research_api.py`, `http_limits.py`):

1. **Rate limits** keyed on the socket peer: per peer, a burst of 12 at 1 request/s (32 for the owner API). Globally, a burst of 48 at 8 requests/s. At most 256 tracked peers.
2. **Host and Origin**: Host must be loopback on the server's port, or one of 1–8 exact approved HTTPS origins (`PrivateHTTPSOriginPolicy`). Cross-site `Sec-Fetch-Site` is refused.
3. **Framing**: no `Transfer-Encoding`; one numeric `Content-Length`; bodies only on allow-listed POST paths, at most 4,096 bytes of `application/json` with no duplicate keys. `Expect` gets 417.
4. **Auth** (owner and assistant layers): exactly one `Authorization: Bearer` header. Any `Cookie` header gets 401. The owner token is compared with `hmac.compare_digest`.
5. Responses: `Cache-Control: no-store`, `Connection: close`, no request logging. Payloads over 2 MB become 503. The server runs 8 worker threads with a backlog of 16; when full it answers 503 at once.

### Owners and members

When `SUPABASE_URL` and `SUPABASE_ANON_KEY` are set, the assistant runtime also accepts Supabase JWTs (`backend/accounts.py`):

- A token equal to the owner token means the **owner**: every route, no limits.
- A JWT-shaped token is checked with Supabase `GET /auth/v1/user`. Successes are cached 300 s and rejections 30 s; a Supabase outage is not cached and gives 401.
- A verified **member** may use only the routes in `USER_GET_ROUTES` / `USER_POST_ROUTES`: analyst routes, prices, companies, listings, financials, filings, reports, calendar, news, screens and references. Any other route answers **404** "This isn't available on your Kea account", so owner-only routes stay invisible. Owner-only routes are drafts, brokerage, filing watch, listing watch, FMP-licensed analyst data and all `/assistant/v1/*`.
- Member daily limits (`UsageLimits`, JSON file, reset at midnight UTC): chat 40, analyses 1, news scans 3. Overridable with `KEA_USER_*_PER_DAY`. Chat is charged before it runs; analyses and news only when accepted (202).
- `tests/test_kea_accounts.py::test_every_route_is_classified` fails if a new route is added without classifying it.

Since the December 9 launch design, members normally reach Supabase, not the Mac. This path exists for a future public route ([KEA-PUBLIC-ROUTE.md](../KEA-PUBLIC-ROUTE.md), not enabled).

## Routes

Reader (`research_api.py`): `GET /health`, `GET /v1/companies`, `GET /v1/feed?symbols=&mode=demo|live`. The contract is [API-CONTRACT.md](../API-CONTRACT.md), executable as `contracts/research-v1.schema.json` plus `scripts/check_contracts.py`.

Owner GET routes (`owner_api.py`, `assistant_api.py`), grouped:

| Group | Routes |
|---|---|
| Companies and drafts | `companies`, `drafts`, `draft` |
| SEC filings and figures | `filings`, `financials` (header-gated extras), `trailing-financials`, `quarter-report` (TSM), `annual-report` / `prospectus-financials` (ANT), `listing-report`, `listed-earnings`, `holdings-filings` |
| Listings and discovery | `listings` (search), `listing`, `industry-peers`, `stock-screen` (versioned by `Kea-Stock-Screen` header), `screen-industries`, `listing-insider` |
| Valuation references | `valuation-reference`, `treasury-reference` (FRED DGS10), `dividend-schedule` |
| Market | `market/<SYM>?range=`, `market-benchmark`, `quotes`, `listing-market`, `listing-quotes` |
| Brokerage (owner only) | `brokerage-options`, `brokerage`, `brokerage-history`, `brokerage-activity` |
| Monitoring | `filing-watch`, `listing-watch`, `reporting-calendar`, `issuer-news` |
| Licensed estimates (owner only) | `analyst`, `listing-analyst`; `listing-analyst-evidence` |
| Analyst | `analyst-desk`, `analyst-memo`, `analyst-runs`, `analyst-trace`, `analyst-news`, `analyst-lenses` ([analyst](analyst.md#http-routes)) |
| Assistant | `/assistant/v1/capabilities`, `/assistant/v1/jobs?job_id=` |

POST routes (assistant runtime only): `/assistant/v1/questions`, `/assistant/v1/research`, `/owner/v1/brokerage-connect`, `/owner/v1/listing-watch` (+ `/batch`), `/owner/v1/analyst-runs`, `/owner/v1/analyst-chat`, `/owner/v1/analyst-news`.

All `/owner/v1/` paths are prefixed; the table drops the prefix.

## Storage

There is **no default data directory**. The runtime manifest (`runtime.json`; template in `docs/examples/private-host/runtime.template.json`) names every path. The runtime refuses to start unless the three databases are distinct files, owned by the operator with no group or other permissions, in directories with mode 0700.

| Store | Path key | Contents |
|---|---|---|
| Research DB (`storage.py` `PilotStore`) | `research_db` | `evidence`, `research`, `reviews`, `publications`. Canonical JSON snapshots with SHA-256 digests, verified on load, capped at 2 MB |
| Cost ledger (`budget.py`) | `cost_db` | Budget `periods` and `reservations` (reserved → settled, or held as unknown) |
| Jobs (`owner_jobs.py`) | `job_db` | Research and question jobs; at most 8 queued and 2,000 total |
| SEC cache | `sec_cache_dir` | Submissions JSON, figure receipts, `market-history.sqlite3`, `sec-listings.json`, `insider-history.sqlite3`, business and report extracts |
| Derived from `job_db` | | `.worker.lock`, `.filing-watch.json`, `.listed-watch.sqlite3`, `kea-users/user-usage.json`, `analyst-desk/` (unless `KEA_ANALYST_STATE`) |

Hosted production was always meant to move to PostgreSQL; that has not happened. Supabase Postgres now holds what readers see ([serving design](supabase-and-launch-serving.md)).

## Background work in the runtime

One worker thread holds an `flock` on `job_db.worker.lock`, so only one process does background work even if two are started.

| Job | Cadence |
|---|---|
| Filing watch tick: NVDA, AAPL, GOOG, TSM, ANT plus peers AMD and AVGO | Checked every 60 s; each issuer due every 30 min, retry after 15 min |
| Listing watch tick (user-followed listings) | Every 60 s |
| Financial-history prewarm | Every 4 h |
| Research and question jobs | As submitted |
| Analyst runs | One at a time, on request ([analyst](analyst.md)) |

## Brief generation (the original research pipeline)

This predates the analyst and still powers private filing briefs and cited questions.

1. **Acquire** an exact SEC document (`documents.py`, `source_documents.py`, `planned_source_acquisition.py`). The SEC client is throttled to one request a second, with size and time caps.
2. **Select** passages by configured rules (`source_planner.py`, `source_selection.py`, `source_segments.py`).
3. **Generate**: `research.run_research` makes exactly one OpenAI Responses call (`model_provider.py`, strict JSON schema, `store: false`). The cost is reserved before the call and settled after. Every citation is validated against the packet. Limits: input ≤ 16,000 characters, output ≤ 4,000 tokens, deadline ≤ 30 s.
4. **Review and publish**: a version is `review_required` until a `ReviewReceipt` publishes it (`operator_cli`).
5. **Questions**: `evidence_questions.run_question` answers one question (≤ 500 characters) against one stored version, under the same budget.

Automatic generation (`owner_auto_generation.py`) runs this for curated filing layouts: at most 16 issuers, with one retry after an SEC download failure. Runtime caps: the total cap is at most $20 and each attempt at most $0.20.

Detail docs: [RESEARCH-PIPELINE.md](../RESEARCH-PIPELINE.md), [MODEL-PROVIDER.md](../MODEL-PROVIDER.md), [MODEL-BUDGET.md](../MODEL-BUDGET.md), [CURATED-AUTO-RUNTIME.md](../CURATED-AUTO-RUNTIME.md), [GENERATE-RESEARCH.md](../GENERATE-RESEARCH.md), [OPERATOR-WORKFLOW.md](../OPERATOR-WORKFLOW.md).

## Configuration

| Variable or key | Used by | Meaning |
|---|---|---|
| `SEC_USER_AGENT` | All SEC callers (the runtime uses config `sec.user_agent`) | Name and real email, as the SEC requires. `example.com` is refused |
| `OWNER_RESEARCH_TOKEN` | `owner_api`, runtime | 64-hex owner token |
| `OPENAI_API_KEY` | `generate_research` (runtime: `credentials.api_key_env` or `api_key_file`) | Model key |
| `market_data.key_id_env`, `secret_key_env` | Runtime | Alpaca IEX keys |
| `brokerage.*_env` | Runtime | SnapTrade client and consumer keys |
| `analyst_data.key_env` | Runtime | FMP key; needs `private_display_permitted: true` |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` | `accounts.py` | Member auth and profile reads |
| `KEA_USER_LIMITS_PATH`, `KEA_USER_CHAT_PER_DAY`, `KEA_USER_ANALYSES_PER_DAY`, `KEA_USER_NEWS_SCANS_PER_DAY` | `accounts.py` | Member limits |
| `KEA_ANALYST_*` | `backend/analyst/runtime.py` | See [analyst](analyst.md#configuration) |

Credential variables must all be different from each other and from the owner token; the runtime checks.

## Intended versus actual

| Intended | Actual |
|---|---|
| Hosted service on PostgreSQL | A single Mac under launchd with SQLite. Supabase is the reader-facing store |
| [BACKEND-SECURITY.md](../BACKEND-SECURITY.md) (Nov 18): no generation over HTTP, no accounts | Owner and member auth, paid generation and analyst runs over HTTP, all budgeted. That document is a historical review; this one is current |
| Owner routes return 401 to members ([KEA-PUBLIC-ROUTE.md](../KEA-PUBLIC-ROUTE.md)) | They return 404 by design, so their existence isn't revealed |

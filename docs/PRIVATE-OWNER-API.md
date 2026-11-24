# Private owner draft inspection

Local prototype interface, November 19, 2026. This is independent of reviewed reader API v1. By default it inspects retained unpublished `ResearchVersion` records. An optional explicit configuration adds manual SEC filing-metadata checks. Neither capability runs AI, acquires source bodies, approves research or publishes content. Human review is **not verified**. An owner-inspection grant is not a public content-display license.

## Start the opt-in local service

An operator first initializes/populates the local pilot database with the existing explicit operator/generation tools. Use an existing database, a separate **session** token in `OWNER_RESEARCH_TOKEN` (exactly 64 ASCII hexadecimal characters), and the explicit private-inspection assertion:

```sh
python3 -m backend.owner_api --database /absolute/path/to/existing-pilot.sqlite3 --owner-inspection --host 127.0.0.1 --port 8788
```

Provision the token securely outside this command. Never reuse an OpenAI/provider credential, commit the token, put it in a URL or copy it into a research snapshot. The server does not print it. The native development client must supply exactly one `Authorization: Bearer <session-token>` header; query/cookie authentication is unavailable. Each route requires authentication. Token expiry/rotation is process-scoped: stopping the service and changing its environment invalidates the prior session. This is privileged local operator access, not a hosted account system or multiuser tenant service. Other processes with access to the database/token remain within that local trust boundary.

Only `127.0.0.1` / `localhost` binds and matching Host/Origin are allowed. No CORS. The owner-only default permits a 32-request peer burst, replenishing at one request/second; the global burst48/rate8 per second, eight workers, bounded backlog and 10-second connection timeout remain unchanged. Public metadata/reviewed reader defaults retain a 12-request peer burst. The owner burst covers bounded catalog/list/desk/navigation/refresh traffic; it is not unlimited refresh or polling. JSON responses have no-store/nosniff/connection-close headers and a 2,000,000-byte cap; oversized responses fail safely. No request logging, bodies, proxy-header identity or redirects. Reads open a separate SQLite `mode=ro` connection and do not initialize/migrate it. The default server has no model/source/ledger/review writer capability; reconnecting never spends money. The optional metadata capability below is separate and never generates research. Existing generation single-attempt/cost/permission gates and all public publication/export gates are unchanged.

The CLI and local launchers share `backend.owner_api.make_server(server_address, service, *, token, limiter=None)`. It returns the same bounded loopback server, using owner-specific defaults unless an explicit limiter is supplied. `make_handler(service, *, token, limiter=None)` remains compatible and uses those same owner defaults; public handlers do not inherit them. An operator-supplied limiter remains authoritative. No rate setting grants model/source/write capabilities.

## Closed request and response shapes

The stored-research GET routes below share the owner guards with the optional filing check and [financial history](FINANCIAL-HISTORY-API.md) routes. Each query value is singular. Unknown or duplicate parameters, unsupported registry symbols, non-origin paths and URLs longer than 512 characters are rejected. Version IDs are literal `research:` plus 64 lowercase ASCII hexadecimal characters, percent-encoded in the query.

`GET /owner/v1/companies` (no query)

Exactly `{schema_version,companies}` with literal `schema_version: owner-companies-v1` and the existing bounded static company registry; each company has exactly `{symbol,name,cik}`. This enables company selection without another server and does **not** assert source acquisition, generated drafts, publication or research coverage for a listed company. It requires the same owner authentication and request guards. Adding a registry entry does not invent research for it.

`GET /owner/v1/drafts?symbol=NVDA`

Exactly `{schema_version, inspected_at, symbol, items, has_more, warnings}`:

- `schema_version`: `owner-drafts-v1`; `inspected_at`: actual UTC read timestamp; `symbol`: requested registry symbol.
- `items`: at most three objects, exactly `{version_id, event_id, title, generated_at, state}`. `state` is `review_required`; `generated_at` is stored generation completion. Ordered newest **stored** first, not a claim of latest company coverage. An expired source's derived title is replaced with the static `Private draft unavailable`; no excerpt or interpretation is returned by listing.
- `has_more`: boolean from a fourth bounded identity row; `warnings`: fixed private AI/limited-context/no-monitoring warnings. An empty list is missing stored coverage, never a fictional fallback.

`GET /owner/v1/draft?symbol=NVDA&version_id=research%3A<64-lowercase-hex>`

Exactly these top-level fields:

| Field | Shape |
|---|---|
| `schema_version` | Literal `owner-draft-v1` |
| `inspected_at` | Actual UTC read timestamp; not refreshed source/generation time |
| `access` | Literal `private_owner` |
| `state` | Literal immutable `review_required` |
| `review_status` | Literal `not_verified`; does not claim a person never examined it |
| `publication_status` | Literal `unpublished`; publication-table absence checked in the read transaction |
| `version_id`, `event_id`, `packet_hash` | Exact saved version/event identity and packet fingerprint |
| `company` | Exactly `{symbol,name,cik}` from the server registry, bound to the packet |
| `draft` | Exactly `{title,summary,facts,interpretations,questions}`. Title/summary are original stored strings. `facts`/`interpretations` contain exactly `{text,citations,qualifier}`. Facts have empty qualifier; interpretations retain the separate original qualifier. Each citation is exactly `{evidence_id,source_version,quote}`; do not replace exact quote with an invented source anchor. Questions are original strings. |
| `sources` | Exactly `{id,source_version,title,url,published_at,retrieved_at,excerpt,acquisition,permissions}` per acquired source. `acquisition` is `source_excerpt`. `permissions` is exactly `{basis,model_use,excerpt_display,derivative_display,expires_at}`, with original booleans and explicit nullable expiry; private inspection does not turn false display flags true. |
| `comparisons` | Existing closed typed YoY/relative-percent comparison projection, maximum three; figures/citations/formula/rounding and exact decimal strings follow `docs/BRIEF-COMPARISONS.md`. These figures are **not human-reviewed** merely because arithmetic validates. |
| `unknowns` | Every original packet unknown, unchanged |
| `provenance` | Exactly `{provider,model,policy_version,packet_hash,started_at,completed_at,input_tokens,output_tokens,measured_cost_usd}`. Cost is an exact decimal string; clocks/token counts are original, not fabricated estimates. |
| `warnings` | Fixed AI/unverified-review, excerpt/context and no-new-fetch/no-monitoring limitations. If any legacy calculation is outside the supported projection scope, a fixed omission warning is added. |

The detail refuses demo/test provenance, metadata-only evidence, wrong-company/noncanonical source URLs, invalid stored identity/output, inconsistent clocks and corrupt supported comparison arithmetic. Unsupported legacy comparison scope remains omitted with a warning. Source URLs bind to this issuer's canonical SEC archive path. Source retrieval must precede generation; generation completion must not follow read time. Every source expiry is checked at read time; expired full text is unavailable. Listing still has safe identity/clocks metadata, and detail's unavailable response supplies the company-sources action.

Neither response contains raw provider JSON, storage basis, review receipt/author, database paths or credentials. The historical immutable `state=review_required` alone does not prove unpublished status: even published versions retain that state, so actual publication storage is checked independently. A retained rejected/pending review receipt is not presented as an approved publication.

## Errors and native handling

- 400: `{error}` with static invalid-request text.
- 401: `{error}` with static private-authentication text; no echoed token/header.
- 404 unavailable: exactly `{error,action}`, where action is `open_company_sources`; same response for absent, wrong-company, published or expired exact IDs. Unknown routes return static `{error}`.
- 403/417/429/503: existing origin/body/rate/capacity guards or static read-verification failure, no raw exception. POST returns 405 after admission/authentication; no mutation occurs.

Native must decode into an independent owner-draft wrapper, preserve its private/unreviewed status and exact version through saves/restart, and never put it into the reviewed v1 cache. Reusing visual components does not confer reviewed status. Do not export/share it through an ordinary reviewed-brief path that drops its wrapper. Keep original read/source/model clocks; reopening is not a refresh. A newer version is distinct, and a failed refresh must not erase an existing saved version. Owner credentials never enter saved/exported snapshots. Native integration and lifecycle acceptance remain separate work from this backend service.

The bounded repository loads at most three full hash-verified snapshots plus one identity for `has_more`, filtered by company and actual publication absence. Corrupt selected records fail the list honestly; it does not silently replace them with older drafts or samples. No source/model/ledger read or paid request is needed for this interface.

## Optional manual filing check

`GET /owner/v1/filings?symbols=NVDA,ANT,AAPL,TSM,GOOG` uses the same dedicated owner-session authentication, loopback/origin/framing/rate/response guards. It accepts exactly one `symbols` field with one through five distinct exact registry symbols. Unknown fields, including a baseline, contact or URL, are rejected. It is disabled by default and returns503 when unconfigured. The operator may explicitly add `--enable-filing-checks` to the existing CLI after configuring the genuine server-side `SEC_USER_AGENT`. The contact and any provider key never travel from the native client or enter a URL.

`OwnerFilingChecker` receives only the SEC metadata client and an explicit metadata-use basis. There is one in-flight check across owner requests; another check receives503 with Retry-After1. The acquisition service shares one12-second aggregate deadline, throttle and bounded cache/transport across at most five issuers. Remaining issuers fail honestly when that deadline expires. It has no filing-body, model, cost-ledger, research writer or publication capability. Ordinary stored-draft reads remain available during the check. The metadata client may maintain its existing five-minute bounded cache; this does not write research.

The response is the exact closed `sec-disclosure-check-v1` receipt in [the disclosure-check contract](SEC-DISCLOSURE-CHECK-CONTRACT.md), with no request baseline. Successful issuers have `unseen` status and their bounded current descriptors/IDs; failed issuers have their explicit failure code. A native client may compare successful IDs against its own prior successful receipt. Initial unseen filings are recent metadata, not automatically today's events. A quiet comparison means no new IDs within the checked window, not no company news. Source-contact time, original metadata retrieval and cache reuse remain distinct. Neither a filing notice nor a refreshed metadata clock is a completed AI brief.

## Automatic filing watch

`GET /owner/v1/reporting-calendar?symbols=AMD,AVGO,TSM` reads confirmed monthly sales dates from TSMC and earnings calls from AMD and Broadcom. The `issuer-calendar-v1` response includes each original calendar URL, last successful check and `checked`, `stale` or `unavailable` state. A successful check can return zero dates. Dates use the issuer’s stated time zone and are returned in UTC. Reporting event IDs use the reporting period and stay the same when the issuer moves a date.

The calendar also accepts `symbols=NVDA`. An `investor_event` includes the published event name, an ID from the issuer’s feed and a link to its detail page. Kea confirms the name and date on both pages and uses the published time from the detail page. The app requests NVIDIA independently so earlier server versions can still serve the other calendars. These dates come directly from issuers and need no quote provider or model call.

`GET /owner/v1/filing-watch` reads the separate automatic watch checkpoint in an enabled assistant runtime. It uses the existing authenticated private connection. The read returns the latest attempted check, issuer coverage, filing links and exact private version IDs when readable. It starts no upstream check or generation. [Automatic watch](FILING-WATCH.md)

An AAPL, GOOG, NVDA, AMD or AVGO 8-K may carry `reported_revenue` from its verified earnings exhibit. Its `schema_version` is `sec-earnings-revenue-v1`. `exhibit_url` binds to the exact issuer and accession, `source_sha256` identifies the original exhibit bytes, and `retrieved_at` is the original acquisition clock. `current` and `prior` each contain the disclosed quarter `period_end` and a positive exact `amount_millions` string. `currency` is `USD` only with an explicit source unit and is otherwise null. The optional figure stops appearing at source expiry. The notice and exact accessible brief remain usable without it.

Eligible Apple and NVIDIA revenue receipts can also carry `gross_profit_millions` and `cost_of_revenue_millions` in both quarter objects. The original statement must reconcile gross profit and cost to total revenue for each period. Eligible Alphabet releases can carry `reported_operating_income` with schema `sec-earnings-operating-income-v1`. Its `current` and `prior` objects supply `period_end`, `operating_millions`, `other_millions` and `pretax_millions`. These signed integer strings must sum to pretax income in each period and share the exact revenue exhibit, source hash and units. [Apple release](https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm) · [Alphabet release](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000080/googexhibit991q32026.htm)

An NVDA earnings item may also carry `reported_outlook` with schema `sec-nvidia-quarterly-outlook-v1`. It identifies the same earnings exhibit and `reported_period_end`, with the outlook capture's own hash and retrieval time. The forward period uses `fiscal_year` and `fiscal_quarter`. Revenue uses a decimal-string `revenue_midpoint_millions` and `revenue_tolerance_percent` in the receipt's nullable `currency`. `gross_margin_low` and `gross_margin_high` are decimal strings when the two reported accounting presentations agree and null otherwise. Boolean fields identify the extra week and the stated China Data Center compute assumption. [NVIDIA release](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm)

When the original NVIDIA release names its own fiscal quarter, `reported_fiscal_year` and `reported_fiscal_quarter` can appear together. The next-quarter outlook must agree with the fiscal title. The reader uses both original titles, matching reported units and the date of the earlier release to compare actual revenue with the range issued for that quarter. Older receipts without the pair still support the forward outlook. [NVIDIA Q2 exhibit](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000073/q2fy27pr.htm) · [NVIDIA Q3 exhibit](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm)

An 8-K may carry a `notice_kind` derived from official SEC item codes. The four supported values are `earnings_release`, `financial_statement_notice`, `acquisition_or_disposition` and `director_or_officer_notice`. Older receipts and unclassified reports omit it. The original filing URL is unchanged.

A TSM 6-K may carry `reported_monthly_revenue` with `schema_version` `sec-tsm-monthly-revenue-v1`, `currency` `TWD`, the original source digest and retrieval clock, and two `period_end`/`amount_thousands` pairs from the same calendar month in consecutive years. The pair refers to the watch item's primary `source_url`. The optional `tsm_monthly_revenue` top-level item makes the latest verified comparison available to Company Overview independently of the recent filing list. An older comparison remains outside that list. The reader checks issuer, accession, filename, dates and values before display.

No check starts merely by connecting, rendering the desk, opening a source or reloading stored drafts. The native check must be an explicit separate action. Native presentation and actual-server acceptance are recorded separately from this backend contract.

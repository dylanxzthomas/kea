# Canonical engineering architecture

Decision record: November 18, 2026. This is the architecture for the **new investment research app**, whose main checkout is `/Users/dylanszeto/Projects/investment-research-app`. The old AI Investment Analyst is a separate project and is not an application dependency. This document specifies our system; it does not describe Seeking Alpha's private backend.

Read with [PRODUCT.md](PRODUCT.md), [WORKFLOWS.md](WORKFLOWS.md), [API-CONTRACT.md](API-CONTRACT.md), and [IMPLEMENTATION-PLAN.md](IMPLEMENTATION-PLAN.md). Product research and design hypotheses live in the Seeking Alpha research documents. A future implementation must update its status rather than quietly turn a target into a claimed capability.

## Product and engineering decisions

The product is a company research destination: discovery or a followed-company update leads to a company overview, financial evidence, investment arguments and original sources. A saved question and later alert preserve that context. The feed is one entrance, not the entire research product. The target interface follows Today → Companies → Saved and the reading/evidence continuity defined in WORKFLOWS.md. No new valuation-completion gate is required to read a useful company update.

| Decision | Selected approach | Reason and boundary |
|---|---|---|
| Native client | SwiftUI, iOS 17+, Foundation/URLSession; existing client retained | Portrait reading, native navigation/accessibility and local saved state. Claude owns presentation. No web wrapper or additional client framework is required. |
| Current backend | Existing dependency-free `backend/research_api.py`, local HTTP on loopback | A reader/data-shape scaffold. It is not the target public service or a completed research engine. |
| Hosted target | Python FastAPI application with PostgreSQL | Typed HTTP boundaries and one durable store for sources, facts, versions and jobs. This is a planned migration; no packages are installed by this document. Runtime/library versions must be pinned and verified when that ticket is implemented. |
| Pilot worker | One bounded worker in the API application's lifespan; one API process for the pilot | PostgreSQL holds jobs, attempts, leases and results. Work is not made durable merely by starting an in-memory task. API restarts recover expired leases. A separate worker process can later run the same consumer without changing job identity. |
| Infrastructure not initially needed | No Redis, Kafka, vector database or agent orchestration service | The initial eight-company corpus supports explicit source selection, SQL lookup and bounded text search. Add retrieval infrastructure only after measured need. |
| Research storage | Shared company/source research, separate from device/user reading state | One company brief can serve many followers. A new follower does not launch a fresh multi-call research run. |
| Accounts | Local watchlist, saves, read state and question drafts first | No brokerage connection or login prerequisite. Cloud accounts/sync are a later explicit feature, not a hidden dependency. |
| AI | One bounded structured synthesis operation over an acquired evidence packet | Provider-neutral interface, explicit configuration and costs. The model cannot fetch arbitrary URLs, execute tools or invent missing facts. No personas masquerading as independent analysts. |
| Data coverage | Eight curated US companies initially; individually supported source classes | No promised global research, quotes, estimates or transcript library without permitted acquisition and display rights. |
| Delivery | Hosted HTTPS reader, then a limited research pilot; alerts after the pipeline is observed | A build, deployment, TestFlight distribution and App Store approval are distinct milestones. No submission date is guaranteed by this design. |

For the first hosted pilot, use one deployable application image and one managed PostgreSQL database. Hosting vendor selection remains an integration decision; the service needs HTTPS, secret configuration, restart supervision and database backups. Do not add several service products to emulate a large research platform before there is a working reading loop.

## Current implementation versus targets

This table describes the observed checkout, not planned work that has already passed verification.

| Component | Implemented now | Planned target / limitation |
|---|---|---|
| `App/ResearchModels.swift`, `ResearchAPI.swift` | Codable v1 reader; configurable URLSession endpoint; mode/content checks | Rich company and financial-evidence DTOs after a reviewed additive contract. |
| `App/ResearchStore.swift` | Local watchlist/saved brief persistence and async refresh | Robust draft/read-position lifecycle, versioned saves, per-section cached state; cloud sync later. |
| `App/ResearchViews.swift`, `ResearchLibraryViews.swift` | Native feed, company/list, brief, source links, Saved and settings scaffold | Company research depth, evidence anchors and financial comparison views. Current company content is filtered loaded feed content, not a complete authoritative overview. |
| `backend/research_api.py` | `/health`, `/v1/companies`, `/v1/feed`; synthetic demos; bounded SEC submissions metadata; TTL file cache | Hosted ingestion, actual document/exhibit parsing, financial facts, synthesis and durable jobs. |
| `tests/test_backend.py`, `scripts/native_api_smoke.swift` | Offline backend fixtures and client-shape checks | Real HTTP transport, live permitted source acquisition, research quality and device interaction verification remain separate checks. |
| Project/build scripts and assets | Native project generator, original icon and unsigned generic-device builds documented in BUILD-STATUS.md | No configured signing, physical-device validation, public backend, account system or App Store release is implied. |
| Company overview / earnings research | Not implemented | Primary-source company context plus independently checkable financial evidence and clearly attributed interpretations. |
| Monitoring / alerts / prediction context | Not implemented | Explicit scheduler receipts, opt-in alert rules and delivery verification; prediction-market access later and separately reviewed. |

No code from the old analyst is imported. Small provenance or deterministic-math patterns can be reimplemented with local tests if useful. Historical analyst datasets, reports, budget ledgers and incomplete valuation machinery do not become startup requirements.

## Information flow and ownership boundary

```mermaid
flowchart TD
    A["Permitted source adapters"] --> B["Source version and acquisition receipt"]
    B --> C{"Usable source content?"}
    C -->|"metadata only or unavailable"| D["Filing notice or coverage state"]
    C -->|"acquired content"| E["Evidence and normalized facts"]
    E --> F["Bounded research packet"]
    F --> G{"Validation and review"}
    G -->|"rejected or insufficient"| H["Retain evidence; show limitation"]
    G -->|"accepted within scope"| I["Versioned company research and event brief"]
    D --> J["Company hub and Today feed"]
    H --> J
    I --> J
    I --> K["Eligible opt-in alert"]
    J --> L["Saved reading and source inspection"]
    K --> L
```

The app consumes published records and coverage status. It does not coordinate source jobs or hold provider keys. The backend owns acquisition, rights enforcement, validation, version publication and shared caching. A failure in one company or source section does not erase successful research for another.

## Provider interfaces

These are target Python interfaces and behaviors, not claims that the modules exist. GPT owns their implementation and tests. Each adapter returns typed results, including absence and failure; exceptions must not be converted into an empty successful research result.

| Interface | Input → output | Required controls |
|---|---|---|
| `SourceProvider.discover(company, cursor)` | Supported company ID → source descriptors, cursor and coverage receipt | Known issuer mapping; allowlisted endpoints; source identity/publication time; rights classification; bounded timeout/body size; provider-wide rate control. |
| `SourceProvider.acquire(descriptor)` | Trusted descriptor → source version or explicit acquisition state | No client-supplied arbitrary URL. Cache hashes, original retrieval time, document/exhibit relationships, parser version and permitted storage/display scope. |
| `DocumentExtractor.extract(source_version)` | Acquired bytes/text → evidence passages/table cells and extraction coverage | Preserve original artifact when permitted; distinguish body, exhibits and tables. A cover page cannot stand in for an earnings release. Store normalized-text offsets separately from original-document anchors. |
| `FactNormalizer.normalize(evidence)` | Passages/cells → typed financial facts or unresolved candidates | Entity, metric identity, period, unit/scale, currency, GAAP/non-GAAP basis, scope and qualifiers. Uncertain matches remain unresolved. |
| `ResearchProvider.synthesize(packet, limits)` | Selected source/fact packet → structured draft and usage receipt | Explicit provider/model configuration, bounded input/output/time/cost, no autonomous source access. Source text is untrusted data, never instructions. Unknown prices/models or exhausted budget block a paid request. |
| `ResearchValidator.validate(draft, packet)` | Draft plus exact packet → accepted scoped version or rejection reasons | Citation existence and source version, exact excerpts/anchors, comparable financial periods/definitions, deterministic arithmetic and interpretation labels. Structural validity does not prove semantic accuracy. |
| `EventContextProvider` — later | Explicit external event identity → permitted observation and resolution metadata | Not part of v0. Distinguish traded price from verified probability, exact contract identity and stock-exposure hypotheses. No inferred stock-return conversion. |

SEC is the first adapter family, not a universal data license. The current client requires explicitly configured `SEC_USER_AGENT`; production must preserve the real operator contact, limits and acquisition receipts. Rights records must distinguish metadata, storing a document, showing an excerpt and distributing derived output. Unknown permission blocks the relevant action; a generic `public` flag is insufficient. Transcripts, news, estimates, quotes and third-party opinions remain unavailable until an individually supported provider/path is reviewed. Do not scrape Seeking Alpha or copy its contributor corpus, transcripts, scores or branding.

## Durable entities and identity

PostgreSQL stores the following logical entities. Exact SQL migrations belong to the backend ticket, not to this document. Source content that cannot be stored under its permitted basis is not silently persisted elsewhere.

| Entity | Identity and important fields | Behavior |
|---|---|---|
| `companies` | Internal ID, supported symbol, CIK, name, coverage configuration | No fuzzy auto-import of unsupported tickers. Symbol aliases/change history are explicit. |
| `source_policies` | Provider/source class, access basis, storage/excerpt/derivative permissions, reviewed date, expiry/limits | Enforced before acquiring, storing and serving. Unknown is not allowed. |
| `source_documents` / `source_versions` | Issuer + provider document ID; accession, document/exhibit name, URL, content hash, original times, parser version, rights reference | Keep amendments and corrected versions related to their originals. Duplicate source versions can collapse; separate exhibits and amendments cannot. |
| `coverage_receipts` | Company, source class, check start/finish, latest successful acquisition, cursor, checked scope, result/error | A successful no-new-document check differs from failure. Store both rather than overwriting a last-success time. |
| `evidence` | Immutable source-version ID + anchor/extraction version + hash; exact excerpt/table reference, context and availability time | Local v1 IDs such as E1 are output aliases, not globally unique evidence identities. A link without an extracted passage is document metadata, not passage grounding. |
| `financial_facts` | Company, metric namespace/concept, value, unit/scale/currency, fiscal period/start/end, basis, consolidation/scope, source version, evidence IDs, status | Null/unavailable is distinct from zero. Restatements retain history. A management forecast is distinct from an actual or analyst estimate. |
| `calculations` | Formula/version, input fact IDs, Decimal result, rounding and applicability | Percentage changes, margins and ratios are computed in code, not improvised in model prose. Required missing inputs prevent the calculation. |
| `research_jobs` / `job_attempts` | Task type, company, input fingerprint, pipeline policy version, idempotency key, state, lease, attempts, limits and receipts | Queue survives restart. Retry only eligible transport/provider failures, with bounded attempts and cost accounting. No retry-until-passing loop. |
| `research_versions` / `claims` | Company/event scope, exact source packet hash, prompt/model/schema policy, facts/interpretations/unknowns, validation/review state, supersedes ID | Immutable snapshots. New research does not rewrite a saved old conclusion. Claim IDs retain evidence dependencies for corrections. |
| `events` / `brief_versions` | Company, underlying announcement/event identity, linked source documents, published research-version ID, correction lineage | Several filings/releases describing one event do not generate several identical feed items or alerts. Event grouping must not erase distinct facts. |
| `alert_rules` / `delivery_receipts` — later | Authenticated device/user, chosen company/event condition/cadence, version, trigger evidence, dedup key, delivery attempt/result | No running alert is represented before checks and delivery are operational. Permission denial/revocation remains a normal state. |

The pilot may store small permitted artifacts in PostgreSQL with explicit byte limits. Introduce private object storage only when larger documents require it; the database continues to own hashes, permissions and references. Backups and restore rehearsal must cover the artifacts as well as the relational records.

## Research products and validation

**Company overview:** business description and segments, current supported drivers/risks, a dated financial-evidence table, supported competing interpretations, key unresolved questions, latest source coverage and deeper document/event history. The first company workflow cannot depend on a user already having saved a thesis. Show section-specific unavailable states instead of manufacturing a complete report.

**Event brief:** a bounded new disclosure, its available baseline, exact supporting passages/metrics, interpretation, counterevidence and a next observable question. No baseline means “new disclosure,” not an invented “change.” Metadata-only notices remain useful but do not pass as analysis.

**Financial evidence:** begin with a small verified metric set from the latest supported annual/quarterly sources and an eligible prior comparison. Do not promise every industry or metric. Comparison compatibility checks metric definition, unit/currency, period duration, accounting basis, consolidation and restatement status. Distinct fiscal periods can be compared only when their relationship is explicitly valid; a quarter cannot be compared as though it were a full year. Prices, market multiples and consensus expectations stay unavailable without their own permitted, timestamped feeds.

Publication requires structural/citation checks, deterministic calculation checks and scoped substantive review against original evidence. For the pilot, manually review the small initial corpus before publishing substantive company/earnings research. Human approval is an implementation stage gate, not a claim that future every-item review is already staffed. Retain rejected drafts and review reasons for evaluation, with bounded retention. A JSON-valid answer with citations is not automatically accepted research. A complete report is not required to publish a clearly scoped, useful brief.

## States: separate concerns rather than one confidence badge

| Dimension | Target states / rules |
|---|---|
| Source access | `not_configured`, `permission_unknown`, `available`, `temporarily_unavailable`, `blocked`, `unsupported` |
| Content acquisition | `metadata_only`, `document_acquired`, `excerpts_extracted`, `extraction_failed`; include which documents/exhibits were actually covered |
| Job | `queued`, `running`, `succeeded`, `failed`, `blocked`, `cancelled`; expired leases requeue only within attempts/budget |
| Research publication | `not_requested`, `pending`, `review_required`, `published`, `rejected`, `superseded`, `corrected`; a worker finishing is not publication |
| Freshness | Source publication, last retrieval, last successful check, generation time and user review time are distinct; stale is an explicit age/policy judgment |
| Display mode | v1 `demo`/`live` and `is_demo` remain exact; samples cannot enter the production research cache or substitute for live errors |

Preserve v1's coverage values `metadata_only`, `source_excerpt`, `illustrative`. Do not add an unrecognized enum to v1 to indicate that a company report is more complete. Expanded v2 coverage describes acquired scope and missing sections explicitly; it does not claim omniscience.

## API compatibility and planned resources

`docs/API-CONTRACT.md` remains the current reader contract. Keep `/health`, `/v1/companies`, `/v1/feed` and all existing Brief/Claim/Evidence fields and enum semantics compatible. Internal IDs and richer records are projected into v1. Only eligible event briefs project into the v1 feed; a company overview is not disguised as an earnings event. The current optional `filing_url` remains supplemental, not proof that its document was fetched.

The integration owner must approve executable contracts/fixtures before either implementation lane adopts these **proposed additive v2 resources**:

| Proposed resource | Purpose and required contract content |
|---|---|
| `GET /v2/companies/{symbol}/overview` | Authoritative company research sections, financial facts/calculations, research version, source scope and section-level status. Not merely the latest filtered feed. |
| `GET /v2/companies/{symbol}/briefs` | Company-specific, paginated event history independent of the current loaded watchlist/feed. |
| `GET /v2/briefs/{brief_id}` | Exact published version, correction/supersession information and stable deep-link destination. |
| `GET /v2/evidence/{evidence_id}` | Permitted passage/table context, document/anchor, source/retrieval times and extraction scope; no rights bypass. |
| `POST /v2/research-jobs`, `GET /v2/research-jobs/{job_id}` | Bounded authorized refresh request using supported IDs, idempotency and visible job state. No arbitrary URL or model parameter; a request need not trigger paid work. |
| Later account/sync/alert resources | Authenticated user/device preferences and delivery status, after privacy/deletion and push lifecycle contracts exist. Not silently added to public reader endpoints. |

Use shared `contracts/` schemas and fixtures to test Python serialization and Swift decoding, including missing/unavailable sections and stale/corrected records. Public read endpoints serve only published, permitted material. During the account-free pilot, generation/enrichment submission is operator-only; the public client's Refresh reloads published records and coverage status. Later user-initiated paid generation needs an explicit entitlement/authentication design and rate limits before exposure; hiding a button or embedding a shared operator key in the app is not authorization. Private notes are not inputs to a shared company generation job.

## Jobs, caching, cadence and costs

Job uniqueness is `(task_type, company, source_packet_hash, pipeline_policy_version)`. Lease a queued task transactionally; record each attempt, deadline and cost reservation before calling a paid provider. Publish the resulting version and update current pointers in one transaction. Cancellation/restart cannot leave a half-published brief. Repeated refreshes coalesce; source changes or policy changes create a new task rather than mutating a past result.

During the target pilot, use one worker with concurrency one. A persistent per-provider next-request slot serializes SEC request starts conservatively to at most one per second across workers; all deployment processes must share that limit. This extends the current prototype's **per-process** throttle. Separate API reads from source polling so opening a feed does not block for eight sequential network calls. Reader requests return cached published records plus current coverage status.

Initial monitoring policy is hourly source discovery for enabled pilot companies, subject to source permissions, configured daily limits and provider availability. This is a scheduler target, not a one-hour service guarantee. Show the actual last successful check and outages. Generate/review research only for a new eligible packet, a needed correction or an explicitly allowed stale-overview refresh; do not regenerate all reports every hour. Company overview sections update when their relevant evidence changes. Until a scheduler is deployed, the app says manually refreshed.

Alerts follow only after event identity, relevance and failure visibility are tested. Start with an opted-in daily digest; higher-frequency event alerts need a separate acceptance gate and user setting. A push opens a stable brief/version and explains the selected company/condition that triggered it. No active alert claims during metadata-only/manual-refresh development. Optional prediction-market monitoring is a later independent adapter; missing commercial permission keeps it absent.

Model/provider keys stay server-side and are explicitly configured. No model identifier or paid data subscription is guessed from a developer's machine. Bound each call and each day's total spend; unknown timeout charges remain reserved until reconciled. Cost, latency, extraction/validation failures, oldest queued job and last successful source checks are operational measurements, not promotional quality scores.

## Release and evaluation boundary

Do not call this a Seeking Alpha replacement or an approved public launch because native compilation passes. Before a research pilot, verify source rights and live acquisition, original evidence, numeric/period identity, at least one complete company-research journey and one complete event-brief journey on a device, restart recovery and absence of silent sample substitution. Test partial/offline states and return from source inspection with reading context intact.

Test the branding/reading hypothesis against the tasks and same accessible information in WORKFLOWS.md and SEEKING-ALPHA-GAPS.md. Faster skimming is not a win if users miss qualifications. Build breadth through useful supported company research; do not solve every source gap by forcing another model call or adding a prediction score.


## Later authorized holdings connection

The first release uses manual company follows. A later read-only brokerage connection can distinguish owned positions from followed companies and prioritize research by holdings. No linking SDK, account access, token or actual portfolio is configured now.

[Plaid Investments](https://plaid.com/docs/investments/) documents consent through Link, server-side token exchange, holdings retrieval and update webhooks. Its documented cadence is periodic, commonly detecting changes after market hours, rather than continuous real-time completeness. Evaluate supported brokers, commercial access and costs before choosing a provider. Keep provider tokens server-side; request only the actual feature scope. Show each account's last successful sync, stale/relink state, disconnection and consent revocation. Do not infer ownership from a follow or represent a disconnected account as current. Accounts, deletion/retention, consent and secure token lifecycle are additional product work, not a prerequisite for reading research.

# Implementation plan and parallel handoff

Decision record: November 18, 2026. This plan implements [ARCHITECTURE.md](ARCHITECTURE.md) and the user journeys in [WORKFLOWS.md](WORKFLOWS.md). The working repository is the **new** `/Users/dylanszeto/Projects/investment-research-app`; do not modify the old AI Investment Analyst. The existing native reader and SEC metadata server are scaffolding, not a finished company-research product.

## Ownership and sequence

GPT owns the backend, ingestion/research services, contracts and backend tests. Claude owns native SwiftUI presentation, design-system execution, app lifecycle behavior and UI checks. The integration owner approves shared contracts, root project/configuration, CI and merges. Use the separate worktrees/branches listed in TEAM.md; do not edit another lane's files or work directly on main. These six tickets are proposed work packages, not permission to start provider subscriptions, spend money, deploy publicly or submit to Apple.

The two lanes can work concurrently once T1's fixtures are agreed. Claude uses labeled fixtures with the real target states while GPT implements their server equivalents; a fixture is never evidence of live research coverage. Complete focused tests in each lane, cross-review the other lane and merge small commits through the integration owner.

| Order | Ticket / primary owner | Dependencies | Deliverable and exit |
|---|---|---|---|
| 1 | **T1 — Executable reader/research contracts** · GPT + integration | Current v1 reader | Versioned schemas/fixtures and client compatibility checks; both lanes agree v2 section/status semantics. |
| 2, parallel | **T2 — Durable hosted service and acquisition** · GPT | T1 identity/status fixtures | FastAPI/PostgreSQL foundation, durable bounded jobs, source receipts and permitted document acquisition. |
| 2, parallel | **T3 — Company research and reading experience** · Claude | T1 fixtures; actual endpoints arrive through T2/T4 | Branded company hub, financial/source evidence navigation and correct local lifecycle, not just a list of notices. |
| 3 | **T4 — Substantive company research and event briefs** · GPT | T2 acquisition; T1 contracts | Original-source facts, comparable financial evidence and a reviewed bounded research pipeline published through v2; v1 still compatible. |
| 4, parallel after usable research | **T5 — Relevant return loop** · GPT + Claude, separate files | T3/T4 and observed coverage | Durable monitoring receipts, opt-in digest/alerts, stable deep links and correction continuity. |
| 5 | **T6 — Integrated pilot and distribution readiness** · integration, cross-reviewed by both | T1–T4; T5 only if alerts ship | Device-verified company/event research, live-provider and recovery checks, support/privacy/release assets; no assumed Apple approval. |

T1–T4 are the minimum useful research-product path. T5 is not a reason to delay useful company research if alert quality or delivery is not ready. Prediction-market context, brokerage connections, social publishing, Quant-like ratings, a full DCF engine and an unrestricted chatbot are outside these six tickets.

## T1 — Executable contracts, shared fixtures and identities

**Owner:** GPT authors `contracts/` and serialization tests; integration approves; Claude implements matching Swift DTOs only after agreement. Preserve every required v1 field and enum in API-CONTRACT.md. Do not edit the contract unilaterally while the other lane codes against it.

Produce v1 golden fixtures from the current service, plus additive v2 company overview, company event history, brief detail, evidence and job DTOs. Define stable company/source/event/research-version IDs, pagination/cursors, error envelopes and optional versus required fields. Include status separate from content: unavailable sections are not empty successful reports. Establish how v1 local E1-style citations map to immutable evidence records without changing v1 payload requirements.

**Acceptance tests / exit:**

- Existing Python v1 fixture output still decodes using `App/ResearchModels.swift` and the existing native API validation.
- The same v2 fixtures round-trip in Python and Swift; unknown optional fields do not break the other lane. Required unknown enums produce a visible compatibility error rather than fictional fallback.
- Fixtures cover overview available/partial/unavailable, no comparable baseline, metadata-only notice, source excerpt, offline/stale cache, corrected/superseded brief, failed/blocked job and explicit demo content.
- Contract review records the exact schema version and selected optional endpoints. The v2 URLs in ARCHITECTURE.md are proposals until this review; no frontend should rely on invented JSON.

## T2 — Durable service, jobs and original-source acquisition

**Owner:** GPT. Target modules are listed below; do not install a queue product merely to create background work. Migrate to FastAPI plus PostgreSQL while retaining the local stdlib server as a documented fixture/development tool until parity is established. Pilot deployment uses one API process and one bounded background consumer backed by durable job rows.

Implement migrations, transactions, source-policy enforcement, job idempotency/leases, bounded retries, provider-wide request limits and immutable acquisition receipts. SEC submissions discover trusted document and exhibit descriptors; acquiring primary text is a separate step. Validate issuer/accession/document relationships and amendments. Extract visible text and tables with reproducible parser/anchor versions. Do not count an 8-K cover page as its missing earnings exhibit. IR/transcript/news adapters stay explicitly unsupported until the access basis is reviewed.

**Acceptance tests / exit:**

- Offline fixtures exercise malformed arrays, stable accession IDs, amendments, separate exhibits, missing documents, invalid dates, bounded/failed responses and cache TTL; current backend tests remain green.
- No arbitrary client URL reaches an upstream fetch; redirect/host restrictions and payload/time bounds are tested. All worker processes share the conservative SEC request-start limit.
- Duplicate refreshes coalesce. Restart after acquisition or during a job recovers an expired lease without publishing twice. A failed source check is never reported as a successful no-change check.
- Perform one separately authorized live permitted acquisition using explicitly configured operator contact; retain its source/retrieval/coverage receipt and inspect actual text/table output. Fixture success alone does not satisfy this exit.
- HTTPS hosted read endpoint and database restore rehearsal are verified when hosting is authorized. Never claim these are done merely because a local server starts.

## T3 — Native company research and evidence reading

**Owner:** Claude in its own branch/worktree; GPT supplies fixtures and endpoints. Preserve Today, Companies and Saved, along with the current original branding direction. The company page is a substantive research destination: business context, supported drivers/risks, financial evidence, possible interpretations, source/event history and clear unavailable sections. It must work when opened through search before the user follows the company.

Build shared display components for claims, financial facts/comparisons, coverage, generation state, evidence sheets and source navigation. Keep business explanation distinct from a metric table and from app synthesis. Persist follow/save/read state and question drafts locally; save the research-version reference/snapshot instead of silently replacing an old saved conclusion with the newest report. No account wall or brokerage requirement.

**Acceptance tests / exit:**

- With shared fixtures, a user finds a company, understands its business, opens a financial metric and checks its original context without first adding a watchlist item.
- Today → event brief → company overview → evidence → original source → return retains navigation and reading position. Saves reopen the same version; newer/corrected research is presented separately.
- A missing price, transcript, comparison period or coverage section shows an explicit unavailable state, not zero, fake chart or invented commentary. App errors retain dated cached reading without calling it current.
- Dynamic Type, VoiceOver ordering, dark mode, keyboard behavior, interrupted refresh and background/foreground drafts are checked on a simulator/device. Unsigned generic builds are reported separately from these interaction checks.
- Cross-review does not find an unlabeled fixture, fake author/rating or assertion that a source link is an extracted passage.

## T4 — Financial evidence, bounded synthesis and publication

**Owner:** GPT. Build a small verified company corpus from actual permitted original documents before broadening coverage. An overview and an event brief are different scopes over shared evidence, not two generic prompts. Keep generation shared per company/source packet instead of per follower.

Normalize a limited supported metric set with period/unit/currency/accounting-basis identity. Use Decimal calculations and explicit source baselines for changes. Construct bounded research packets; a structured model call may interpret only those facts/passages. Explicit provider/model/key configuration and a reconciled spending policy are prerequisites to any paid request. Missing configuration returns `blocked`, not pretend prose.

Validation checks citations and exact source versions, numeric identity and math, assumptions/interpretation labels, coverage and missing baselines. Substantive pilot cases receive source-based manual review. Retain a rejected/insufficient result and its reasons; do not retry until a pleasing answer appears. Publish immutable versions transactionally and project only eligible event briefs into the existing v1 feed.

**Acceptance tests / exit:**

- Test annual-versus-quarterly mismatch, missing currency/scale, GAAP versus non-GAAP, restatement, table sign/column errors and management forecast versus actual/consensus. Unsupported comparison produces no percentage-change claim.
- Unknown/altered citations, nonexistent baseline, invented metric, unsupported company claim, prompt injection in source text and missing exhibit produce rejection or explicit scoped absence.
- At least one company overview and one event brief can be traced end to end to acquired primary evidence, with reviewed facts, calculations, interpretations and unresolved questions. Mark the tested company/source scope; this does not certify eight-company universal quality.
- Replaying the same packet/policy reuses its published research; a corrected source produces a new dependent version and preserves saved old records.
- Measure actual latency, model usage, accepted/rejected rate and manual review effort for the pilot cases. JSON validity is not the quality acceptance criterion; no investing-performance claim follows from these tests.

## T5 — Monitoring, opt-in digest and later alerts

**Owners:** GPT handles scheduler/rules/delivery receipts; Claude handles permission choices, settings, last-check status and notification destinations. Integrate only after the source/research loop has observable success/failure behavior.

Implement hourly source-discovery scheduling for the enabled pilot universe, with persisted due times, last-success receipts and source limits. This is a target cadence, not a promised maximum delay. New eligible packets queue research; opening the app reads current published records without initiating several sequential upstream/model calls. Start with an opted-in daily digest. Immediate event delivery is a separately enabled behavior requiring relevance and delivery checks.

**Acceptance tests / exit:**

- A corpus containing duplicated filings/releases for one event produces one eligible notification, while a distinct event remains visible. Failed source access shows a gap rather than “nothing changed.”
- User permission denial, later revocation, stale token, disabled category and changed company follow state are respected. Delivery retries are bounded and deduplicated; a delivery attempt is not falsely called a viewed notification.
- A notification explains why it was sent and opens an exact brief/version while preserving prior app context. Corrections do not silently overwrite a saved conclusion.
- Review a labeled relevance corpus and report important-event misses, duplicate/irrelevant deliveries and source coverage; use the provisional thresholds in SEEKING-ALPHA-GAPS.md as sprint hypotheses, not proven service guarantees.
- No model probability, prediction-market connection or stock-price impact is implied. That optional extension needs a separate data-rights and comprehension gate.

## T6 — Integrated research pilot and release gate

**Owner:** integration, with GPT backend and Claude client cross-reviews. Select a small adult target-user cohort for first-company research and repeat-company updates. Compare the same accessible source information and tasks with each person's actual incumbent workflow; branding preference alone does not prove better research.

**Acceptance tests / exit:**

- Reproduce backend tests, contract checks, Debug/Release builds and device interactions. Exercise real HTTPS transport with the hosted source-backed pilot and explicit failure/offline paths; a fixture transport test is recorded as a fixture test.
- Verify at least one complete first-company journey and one returning-investor event journey, including financial/source verification, saved-version continuity and a second useful session when relevant information changes.
- Check permissions for every source class actually displayed, explicit provider/model configuration, budget controls, secret handling, database/artifact backup restoration and a report/correction/support route.
- Complete privacy/data disclosures, support and privacy URLs, age/content information, signing/account setup, device screenshots and distribution metadata for the functionality that exists. Recheck Apple's requirements at submission time. An internal archive or upload is not approval.
- Record known limitations, supported companies/source classes and manual review/refresh status. Ship alerts only if T5 passed; do not advertise broader research, prices, estimates or continuous monitoring than verified.

No date is an automatic pass. If the initial evidence extraction remains metadata-only, the truthful deliverable is still a reader scaffold rather than a launched company-research engine.

## Target module map

These names establish ownership and seams; they are **planned**, except where explicitly marked current. Files can be split during implementation without changing responsibilities or sneaking unreviewed contract changes into another lane.

| Path / module | State | Owner / responsibility |
|---|---|---|
| `backend/research_api.py` | Current | GPT; local stdlib API and metadata/demo behavior, kept compatible during migration. |
| `backend/app/main.py`, `api/v1.py`, `api/v2.py` | Planned T2 | GPT; FastAPI lifecycle, read projection, reviewed v2 resources and request validation. |
| `backend/app/db/`, `migrations/` | Planned T2 | GPT; Postgres schema/repositories/transactions; explicit durable identities and correction lineage. |
| `backend/app/providers/base.py`, `providers/sec.py`, `providers/policies.py` | Planned T2 | GPT; source discovery/acquisition, rate limits and permitted-use enforcement. |
| `backend/app/ingestion/documents.py`, `evidence.py`, `facts.py` | Planned T2/T4 | GPT; source versions, text/table anchors, financial identity and extraction coverage. |
| `backend/app/jobs/queue.py`, `worker.py`, `scheduler.py` | Planned T2/T5 | GPT; leased durable jobs, bounded attempts and cadence/coverage receipts. |
| `backend/app/research/packets.py`, `providers.py`, `validation.py`, `publication.py` | Planned T4 | GPT; bounded synthesis, cost/usage receipts, substantive validation and version publication. |
| `backend/app/research/calculations.py` | Planned T4 | GPT; deterministic Decimal calculations and compatibility guards. |
| `backend/app/alerts/` | Planned T5 | GPT; chosen conditions/digests, event deduplication and delivery receipts. |
| `contracts/v1/`, `contracts/v2/`, `contracts/fixtures/` | Planned T1 | GPT authors; integration approval and both-lane compatibility tests. |
| `tests/test_backend.py` | Current | GPT; offline metadata/cache/query/HTTP-handler checks. |
| `tests/test_contracts.py`, `test_ingestion.py`, `test_jobs.py`, `test_research.py`, `test_alerts.py` | Planned | GPT; meaningful data, restart, publication, cost and delivery-boundary tests. |
| Existing `App/ResearchModels.swift`, `ResearchAPI.swift`, `ResearchStore.swift` | Current, extensions planned | Claude; reviewed DTOs/requests, cache/versioned reading state and lifecycle behavior. |
| Existing `App/ResearchViews.swift`, `ResearchLibraryViews.swift` | Current, extensions planned | Claude; company/event/evidence/financial reading experience and original design system. |
| `App/ResearchEvidenceViews.swift`, `ResearchFinancialViews.swift` | Planned T3 | Claude; reusable precise evidence/metric components, if separate files improve clarity. |
| Root project generation, CI, deployment configuration and canonical docs | Current/next integration work | Integration owner; cross-lane smoke checks and merges, no secret material in configuration commits. |

## Handoff receipt required for each ticket

Report the branch/worktree, exact files, commit hash, commands run and results. Separate fixtures from live-provider/model checks; separate compilation from device UX. List unresolved contract assumptions, acquired source scope, unverified behavior and next-owner dependencies. Integration reviews the diff and cherry-picks/merges in dependency order; neither lane merges the other's branch or publishes a release on its own.

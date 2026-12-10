# Kea documentation

Start with the [project README](../README.md), then the [system overview](design/system-overview.md).

Documentation comes in three layers, plus older records:

| Layer | Folder | Answers |
|---|---|---|
| **Design docs** | [`design/`](#design-docs-how-each-subsystem-works) | How each subsystem works today, and where that differs from what was intended |
| **UI/UX specifications** | [`ui/`](ui/README.md) | What each screen looks like and how every control responds |
| **Future designs** | [`future/`](future/README.md) | How features that aren't built yet should work |
| Reference and records | `docs/*.md` (this folder) | Detailed subsystem notes, runbooks, research and dated evaluation records, indexed below with their status |

Code comments link back here: each Swift file's header and each Python module's docstring names its design doc.

**Rule:** when you change behaviour, update the design doc or UI spec in the same change. If an older document below becomes wrong, mark it stale rather than leaving it to mislead.

## Design docs: how each subsystem works

| Doc | Covers |
|---|---|
| [System overview](design/system-overview.md) | The pieces, the topology, end-to-end request flows |
| [iOS app](design/ios-app.md) | Entry and gating, navigation, stores, clients, models, bundled data, modes, background work, persistence, known issues |
| [Backend services](design/backend-services.md) | Processes, admission and auth (owner and member), routes, storage, background work, brief generation, configuration |
| [Data sources](design/data-sources.md) | Every external source, its limits and licence; ingestion paths; extractors |
| [Analyst (v1)](design/analyst.md) | Pipeline, calculation, published memo, lenses, chat, routes, cost, the lab, limitations |
| [Supabase and launch serving](design/supabase-and-launch-serving.md) | Tables, RLS and functions; the sync job; the `kea-chat` function; security |
| [Accounts, analytics and growth](design/accounts-analytics-growth.md) | Account states, onboarding funnel, referrals, analytics and the event catalog, feedback |
| [Portfolio and brokerage](design/portfolio-and-brokerage.md) | SnapTrade link, caching, recovery, leftover manual code |
| [Monitoring and alerts](design/monitoring-and-alerts.md) | Filing watch and notifications, price alerts, calendar, news, digest |
| [Company research](design/company-research.md) | Where each company-page figure comes from; data rules |
| [Testing and CI](design/testing-and-ci.md) | Suites, native checks, coverage, CI |
| [Operations](design/operations.md) | What runs where, deploys, secrets, spend controls, failure modes |

## Reference documents and records

Status as of December 10, 2026:
- **Current:** matches the code.
- **Stale:** describes things that have since changed. Its banner says what to read instead.
- **Historical:** a dated record of a decision, run or study, kept for evidence.

### Product and planning

| Doc | Status | Notes |
|---|---|---|
| [PRODUCT.md](PRODUCT.md) | Stale | Pre-analyst product definition (five-company private desk). The Dec 3 direction (two modes, analyst centre tab, analysis first) is summarized in the [system overview](design/system-overview.md) |
| [LAUNCH-FTUE-AND-FUNNEL.md](LAUNCH-FTUE-AND-FUNNEL.md) | Current | Launch first-time experience, funnel, retention targets |
| [ACCOUNTS-AND-GROWTH-PLAN.md](ACCOUNTS-AND-GROWTH-PLAN.md) | Partly stale | Dec 3 plan. The Mac-route part is superseded by Supabase serving |
| [CORE-JOBS-AND-CONNECTORS.md](CORE-JOBS-AND-CONNECTORS.md) | Stale | Written before the analyst |
| [KEA-RESEARCH-NAVIGATION.md](KEA-RESEARCH-NAVIGATION.md) | Stale | Navigation; see [ui/navigation.md](ui/navigation.md) |
| [WORKFLOWS.md](WORKFLOWS.md) | Stale | Old tab set; see [ui/](ui/README.md) |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Stale | Pre-launch architecture and route map; see [design/](#design-docs-how-each-subsystem-works) |
| [IMPLEMENTATION-PLAN.md](IMPLEMENTATION-PLAN.md) | Historical | Nov 18 lanes and staging |
| [DATA-PLATFORM-PROPOSAL.md](DATA-PLATFORM-PROPOSAL.md) | Historical | Never built; see [Analyst v2 §11](future/analyst-v2.md#11-data-platform) |
| [MVP-EVALUATION.md](MVP-EVALUATION.md), [PILOT-VALIDATION.md](PILOT-VALIDATION.md) | Historical | Evaluation protocols, not run |
| [APP-STORE-READINESS.md](APP-STORE-READINESS.md), [LAUNCH-COMPLIANCE.md](LAUNCH-COMPLIANCE.md) | Stale | Written for an account-free reader; need updating for accounts, analytics and AI |
| [PUBLIC-POLICY-INPUTS.md](PUBLIC-POLICY-INPUTS.md), [PRIVACY-DATA-MAP.md](PRIVACY-DATA-MAP.md) | Stale | Missing Supabase, PostHog, Anthropic and chat |
| [DEPENDENCY-INVENTORY.md](DEPENDENCY-INVENTORY.md) | Stale | Missing the services added since Nov 28 |
| [TEAM.md](TEAM.md) | Historical | Lane handoffs, Nov 18–27 |
| [BUILD-STATUS.md](BUILD-STATUS.md) | Historical | Dated build and check log through Nov 28 |

### Analyst

| Doc | Status | Notes |
|---|---|---|
| [ANALYST-ARCHITECTURE-PROPOSAL.md](ANALYST-ARCHITECTURE-PROPOSAL.md) | Current design, stale header | Design and the lab's evidence. Its header says "nothing is wired"; it is now served |
| [ANALYST-BUILD-PLAN.md](ANALYST-BUILD-PLAN.md) | Historical | Pre-registered tests and results (driver-first, averaging, loss-maker spec) |
| [ANALYST-EXTENSIONS.md](ANALYST-EXTENSIONS.md) | Current | Valuation cross-checks, lenses, trace, any-company coverage |
| [ANALYST-DATA-SOURCES.md](ANALYST-DATA-SOURCES.md) | Current | Vendors, costs, licences; fan-out news result |

### Backend subsystems (detailed notes)

| Doc | Status |
|---|---|
| [API-CONTRACT.md](API-CONTRACT.md) | Partly stale: reader v1 is current; the owner route list is incomplete (see [backend services](design/backend-services.md#routes)) |
| [PRIVATE-ASSISTANT-API.md](PRIVATE-ASSISTANT-API.md), [PRIVATE-OWNER-API.md](PRIVATE-OWNER-API.md) | Current |
| [RESEARCH-PIPELINE.md](RESEARCH-PIPELINE.md), [MODEL-PROVIDER.md](MODEL-PROVIDER.md), [MODEL-BUDGET.md](MODEL-BUDGET.md), [REASONING-EFFORT.md](REASONING-EFFORT.md) | Current (brief pipeline) |
| [GENERATE-RESEARCH.md](GENERATE-RESEARCH.md), [OPERATOR-WORKFLOW.md](OPERATOR-WORKFLOW.md), [CURATED-AUTO-RUNTIME.md](CURATED-AUTO-RUNTIME.md) | Current |
| [FILE-INGESTION.md](FILE-INGESTION.md), [EVIDENCE-ADAPTER.md](EVIDENCE-ADAPTER.md), [EXPLICIT-SOURCE-DOCUMENTS.md](EXPLICIT-SOURCE-DOCUMENTS.md), [TWO-SOURCE-GENERATION.md](TWO-SOURCE-GENERATION.md) | Current |
| [RECENT-FILING-SELECTION.md](RECENT-FILING-SELECTION.md), [INDEXED-SOURCE-SELECTION.md](INDEXED-SOURCE-SELECTION.md), [SOURCE-DISCOVERY.md](SOURCE-DISCOVERY.md), [SOURCE-PREVIEW.md](SOURCE-PREVIEW.md) | Current |
| [SOURCE-UNIVERSE.md](SOURCE-UNIVERSE.md) | Stale: says 11 symbols; the catalog has 13 |
| [SEC-DISCLOSURE-CHECK-CONTRACT.md](SEC-DISCLOSURE-CHECK-CONTRACT.md), [SEC-FILING-LAYOUT-VERIFICATION.md](SEC-FILING-LAYOUT-VERIFICATION.md) | Current |
| [FINANCIAL-HISTORY-API.md](FINANCIAL-HISTORY-API.md), [MARKET-HISTORY.md](MARKET-HISTORY.md) | Current |
| [TSM-QUARTERLY-REPORT.md](TSM-QUARTERLY-REPORT.md), [OWNER-QUARTER-REPORT.md](OWNER-QUARTER-REPORT.md), [ANT-PROSPECTUS-REPORT.md](ANT-PROSPECTUS-REPORT.md), [OWNER-ANNUAL-REPORT.md](OWNER-ANNUAL-REPORT.md) | Current |
| [FILING-WATCH.md](FILING-WATCH.md), [ISSUER-NEWS.md](ISSUER-NEWS.md), [PRIVATE-MARKET-DATA.md](PRIVATE-MARKET-DATA.md) | Current |
| [BROKERAGE-CONNECTION.md](BROKERAGE-CONNECTION.md) | Current |
| [PILOT-STORAGE.md](PILOT-STORAGE.md), [READER-EXPORT.md](READER-EXPORT.md), [BRIEF-COMPARISONS.md](BRIEF-COMPARISONS.md), [LOCAL-PILOT.md](LOCAL-PILOT.md) | Current (original reader pilot) |
| [BACKEND-SECURITY.md](BACKEND-SECURITY.md) | Historical (Nov 18 review; see [backend services](design/backend-services.md#request-admission)) |
| [EXTRACTIVE-DRAFT-V2.md](EXTRACTIVE-DRAFT-V2.md), [EXPLICIT-SOURCE-DOCUMENTS-PROPOSAL.md](EXPLICIT-SOURCE-DOCUMENTS-PROPOSAL.md), [EVALUATION-08.md](EVALUATION-08.md) | Historical |

### Native app (detailed notes)

| Doc | Status |
|---|---|
| [PRIVATE-OWNER-NATIVE.md](PRIVATE-OWNER-NATIVE.md) | Current header, historical body |
| [OWNER-NATIVE-STORE.md](OWNER-NATIVE-STORE.md), [REMEMBERED-OWNER-CONNECTION.md](REMEMBERED-OWNER-CONNECTION.md) | Mostly current; refer to `ResearchApp`, now `KeaApp` |
| [BRAND-AND-UX.md](BRAND-AND-UX.md) | Partly stale: palette and type are current; first-use flow is not (see [ui/onboarding.md](ui/onboarding.md)) |
| [NUMBER-MOTION-REFERENCES.md](NUMBER-MOTION-REFERENCES.md), [NUMBER-MOTION-REFERENCES-ADDITIONS.md](NUMBER-MOTION-REFERENCES-ADDITIONS.md), [NUMBER-MOTION-REFERENCE-SECONDARY.md](NUMBER-MOTION-REFERENCE-SECONDARY.md) | Historical design references |

### Runbooks

| Doc | Status |
|---|---|
| [supabase/README.md](../supabase/README.md) | Current: Supabase, `kea-chat`, sync job (allow-list `kea://auth`, not `kea://auth-callback`) |
| [backend/README.md](../backend/README.md) | Partly stale: no analyst or sync sections |
| [PHONE-QUICKSTART.md](PHONE-QUICKSTART.md), [PERSONAL-PILOT.md](PERSONAL-PILOT.md) | Stale: the private desk moved under Settings › Help |
| [PRIVATE-TAILSCALE-PILOT.md](PRIVATE-TAILSCALE-PILOT.md), [PRIVATE-TAILSCALE-CANDIDATE.md](PRIVATE-TAILSCALE-CANDIDATE.md), [PRIVATE-HOST-RUNBOOK.md](PRIVATE-HOST-RUNBOOK.md) | Historical but still how the owner route works |
| [KEA-PUBLIC-ROUTE.md](KEA-PUBLIC-ROUTE.md) | Historical: replaced by Supabase serving |
| [MANUAL-ALLOWANCE-HANDOFF.md](MANUAL-ALLOWANCE-HANDOFF.md) | Historical |
| [web/README.md](../web/README.md) | Current |

### Product research (historical)

- [SEEKING-ALPHA-BLUEPRINT.md](SEEKING-ALPHA-BLUEPRINT.md)
- [SEEKING-ALPHA-DISCOVERY.md](SEEKING-ALPHA-DISCOVERY.md)
- [SEEKING-ALPHA-GAPS.md](SEEKING-ALPHA-GAPS.md)
- [SEEKING-ALPHA-RESEARCH-ENGINE.md](SEEKING-ALPHA-RESEARCH-ENGINE.md)
- [SEEKING-ALPHA-RETENTION.md](SEEKING-ALPHA-RETENTION.md)
- [SEEKING-ALPHA-VALUE-RESEARCH.md](SEEKING-ALPHA-VALUE-RESEARCH.md)
- [DEMAND-EVIDENCE-2026-11-19.md](DEMAND-EVIDENCE-2026-11-19.md)
- [NEWS-DATA-OPTIONS.md](NEWS-DATA-OPTIONS.md)
- [research/reviews](../research/reviews/README.md)

### Other files

- [`launch/`](launch/): the launch plan (`kea-launch-plan.html`, `kea-launch-funnel.pdf`), the test and coverage report (`kea-tests-coverage.pdf`), PostHog dashboard screenshots, coverage data.
- [`pages/`](pages/): HTML renderings of reports (analyst data sources, overnight build).
- [`examples/`](examples/): private-host templates and SEC layout cases.

## The task archive

[`tasks/`](../tasks/INDEX.md) holds about 360 task briefs and result reports from the GPT, Claude and Fable lanes (`<LANE>-<NN>-<SLUG>.md` and `…-RESULT.md`), with their screenshots. It is an append-only record of what each run did and found. Docs link into it as evidence. It is not where current behaviour is described.

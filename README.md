# Kea

Kea is a private investing research assistant with an original native iPhone reading experience. The user chose the project name on November20, 2026, after the intelligent bird. The current installed iPhone app still appears as Research; its prepared update is deferred at the user's request.

The product has three jobs: identify which followed company needs attention, understand a material disclosure with inspectable evidence, and preserve research for a useful return. Read [the current value research](docs/SEEKING-ALPHA-VALUE-RESEARCH.md), [product scope](docs/PRODUCT.md) and [architecture](docs/ARCHITECTURE.md).

## Implemented

- iOS 17+ Today, Companies and Saved; source-linked briefs, neutral AI-assisted analysis, selected deterministic year-over-year comparisons, resumable reading and exact local saved versions.
- Clearly fictional sample mode, semantic feed validation, cancellation/late-response isolation, local data export/reset and visible failure recovery.
- Bounded SEC primary-document acquisition, exact recent-filing/passage selection, explicit operator-normalized YoY figures, reviewed comparison projection, bounded model/provider execution, durable cost reservations, immutable research, explicit review and a read-only pilot reader.
- Explicit private filing-to-brief jobs, cited questions over one exact version, same-request recovery and newly available-versus-read version markers. Reload/connect never starts inference.
- Original monochrome design, app-themed right-side settings, exact-value financial number transitions, Dynamic Type and Reduce Motion handling. No third-party app SDK.

The pipeline has acquired real filings/exhibits and generated private, unpublished drafts for Microsoft and the five priority companies: NVDA, ANT, AAPL, TSM and GOOG. The authenticated [private desk](docs/PRIVATE-OWNER-NATIVE.md) reads these retained versions, opens their evidence and saves/resumes locally. The user has now confirmed the actual iPhone loop: current GOOG brief → cited answer → Save → Continue. [Phone evidence](tasks/GPT-59-PHONE-PRIVATE-LOOP.md) distinguishes those user reports from independent native HTTPS/source checks. Actual simulator taps additionally cover source return, relaunch and an outage retaining existing research. Reload reads stored versions; explicit SEC filing checks retrieve metadata separately from paid Create/Ask. No automatic monitoring runs. Independent source/model QA retains scope limits, and rejected outputs are not repaired into accepted drafts. A reviewed public corpus, general hosted backend, live prices, alerts, brokerage linking, paid entitlements and AppStore/TestFlight distribution remain unfinished.

## Run and verify

Open `ResearchApp.xcodeproj` and the shared ResearchApp scheme. For the current private flow, follow [the phone quickstart](docs/PHONE-QUICKSTART.md), [personal pilot guide](docs/PERSONAL-PILOT.md) and [private assistant interface](docs/PRIVATE-ASSISTANT-API.md). Source/model configuration and credentials remain server-side. The signed phone app reaches the Mac through an authenticated private [Tailscale HTTPS route](docs/PRIVATE-TAILSCALE-PILOT.md); the Mac must stay awake with its service running. Fictional samples run without a backend. The separate `backend/research_api.py` service supplies filing metadata, which is not a completed analysis. [Reviewed-public pilot](docs/LOCAL-PILOT.md) and [operator generation](docs/GENERATE-RESEARCH.md) remain separate workflows.

```sh
python3 scripts/check_contracts.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

[BUILD-STATUS](docs/BUILD-STATUS.md) records current backend/native checks, exact CI runs and build/runtime evidence. Offline checks, native HTTP validation and unsigned builds do not establish actual phone gestures, source/model quality or completed Apple release preparation.

## Research and collaboration

- [150-review coded index and method](research/reviews/README.md): public US App Store evidence, not 127,000 written reviews or a representative demand survey.
- [30 additional cross-platform observations and feature priorities](docs/DEMAND-EVIDENCE-2026-11-19.md); [four exact number/motion references](docs/NUMBER-MOTION-REFERENCES.md).
- [Seeking Alpha workflow blueprint](docs/SEEKING-ALPHA-BLUEPRINT.md), [brand/UX](docs/BRAND-AND-UX.md), [news licensing options](docs/NEWS-DATA-OPTIONS.md).
- [Team and branch ownership](docs/TEAM.md), [workflows](docs/WORKFLOWS.md), [App Store gates](docs/APP-STORE-READINESS.md).

GPT and actual Claude work in separate branches/worktrees; integration reviews completed commits. The old AI investment analyst repository remains untouched and is not a runtime dependency. No proprietary Seeking Alpha articles, ratings, brand assets or full customer-review corpus is incorporated.

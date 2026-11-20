# Investment Research App

A separate, private first-App-Store project: a specialized investing research assistant with an original native iOS reading experience. Working identifier, not a cleared consumer brand.

The product has three jobs: identify which followed company needs attention, understand a material disclosure with inspectable evidence, and preserve research for a useful return. Read [the current value research](docs/SEEKING-ALPHA-VALUE-RESEARCH.md), [product scope](docs/PRODUCT.md) and [architecture](docs/ARCHITECTURE.md).

## Implemented

- iOS 17+ Today, Companies and Saved; source-linked briefs, neutral AI-assisted analysis, selected deterministic year-over-year comparisons, resumable reading and exact local saved versions.
- Clearly fictional sample mode, semantic feed validation, cancellation/late-response isolation, local data export/reset and visible failure recovery.
- Bounded SEC primary-document acquisition, exact recent-filing/passage selection, explicit operator-normalized YoY figures, reviewed comparison projection, bounded model/provider execution, durable cost reservations, immutable research, explicit review and a read-only pilot reader.
- Original monochrome design with native press/follow/save/disclosure feedback, Dynamic Type improvements and Reduce Motion handling. No third-party app SDK.

The pipeline has acquired real filings/exhibits and generated private, unpublished drafts for Microsoft and the five priority companies: NVDA, ANT, AAPL, TSM and GOOG. The separate authenticated [private desk](docs/PRIVATE-OWNER-NATIVE.md) reads these retained versions, opens their evidence and saves/resumes locally. Actual simulator taps have exercised connection, reading, source return, save/relaunch and an outage that retained existing research. Reload reads stored versions. A separate explicit SEC filing check now finds dated notices for up to five selected companies, with source/cache clocks and a bounded in-memory comparison baseline. It does not generate new research or monitor companies in the background. Independent model-quality audits still find uneven usefulness and citation gaps; rejected outputs are not repaired into accepted drafts. A reviewed public corpus, hosted service, live prices, alerts, brokerage linking, paid entitlements and signed distribution remain unfinished.

## Run and verify

Open `ResearchApp.xcodeproj` and the shared ResearchApp scheme. Fictional samples run without a backend. For actual reviewed research, follow [the local pilot instructions](docs/LOCAL-PILOT.md) and [operator generation](docs/GENERATE-RESEARCH.md); an existing research database, explicit source/operator configuration and bounded model settings are required. The [exact Microsoft operator-readiness runbook](tasks/GPT-08-OPERATOR-READINESS.md) distinguishes verified source-only dry-run steps from the still-required genuine model/rates/budget/review configuration. The separate `backend/research_api.py` service supplies filing metadata, which is not a completed analysis.

```sh
python3 scripts/check_contracts.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

[BUILD-STATUS](docs/BUILD-STATUS.md) records the current backend/native checks and the exact build/runtime verification. **506 backend tests** pass on the current source-support integration; native checks and runtime evidence are detailed in BUILD-STATUS. Pushed integration `5d98182` passed both [backend and native CI](https://github.com/dylanxzthomas/investment-research-app/actions/runs/44648472952). That run does not verify later unpushed changes. Offline checks and simulator builds do not replace real source/model evaluation, physical-device QA or Apple release preparation.

## Research and collaboration

- [150-review coded index and method](research/reviews/README.md): public US App Store evidence, not 127,000 written reviews or a representative demand survey.
- [30 additional cross-platform observations and feature priorities](docs/DEMAND-EVIDENCE-2026-11-19.md); [four exact number/motion references](docs/NUMBER-MOTION-REFERENCES.md).
- [Seeking Alpha workflow blueprint](docs/SEEKING-ALPHA-BLUEPRINT.md), [brand/UX](docs/BRAND-AND-UX.md), [news licensing options](docs/NEWS-DATA-OPTIONS.md).
- [Team and branch ownership](docs/TEAM.md), [workflows](docs/WORKFLOWS.md), [App Store gates](docs/APP-STORE-READINESS.md).

GPT and actual Claude work in separate branches/worktrees; integration reviews completed commits. The old AI investment analyst repository remains untouched and is not a runtime dependency. No proprietary Seeking Alpha articles, ratings, brand assets or full customer-review corpus is incorporated.

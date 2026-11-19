# Investment Research App

A separate, private first-App-Store project: a specialized investing research assistant with an original native iOS reading experience. Working identifier, not a cleared consumer brand.

The product helps someone understand a company, identify what changed, inspect the evidence and keep up without repeating the work. Read [the current value research](docs/SEEKING-ALPHA-VALUE-RESEARCH.md), [product scope](docs/PRODUCT.md) and [architecture](docs/ARCHITECTURE.md).

## Implemented

- iOS 17+ Today, Companies and Saved; source-linked briefs, neutral AI-assisted analysis, selected deterministic year-over-year comparisons, resumable reading and exact local saved versions.
- Clearly fictional sample mode, semantic feed validation, cancellation/late-response isolation, local data export/reset and visible failure recovery.
- Bounded SEC primary-document acquisition, exact recent-filing/passage selection, explicit operator-normalized YoY figures, reviewed comparison projection, bounded model/provider execution, durable cost reservations, immutable research, explicit review and a read-only pilot reader.
- Original monochrome design with native press/follow/save/disclosure feedback, Dynamic Type improvements and Reduce Motion handling. No third-party app SDK.

The AI pipeline is implemented and tested offline; a useful real reviewed corpus and public hosted service are not yet established. A real Microsoft source acquisition and typed financial-input inspection are recorded in [source QA](research/drafts/MSFT-2026-11-19-source-QA.md). They are unpublished and involved no model call. Actual model-quality evaluation and broader useful passage/exhibit selection remain open. No live prices, active alerts, brokerage linking, paid entitlements, prediction feed, signed distribution or App Store submission is claimed.

## Run and verify

Open `ResearchApp.xcodeproj` and the shared ResearchApp scheme. Fictional samples run without a backend. For actual reviewed research, follow [the local pilot instructions](docs/LOCAL-PILOT.md) and [operator generation](docs/GENERATE-RESEARCH.md); an existing research database, explicit source/operator configuration and bounded model settings are required. The [exact Microsoft operator-readiness runbook](tasks/GPT-08-OPERATOR-READINESS.md) distinguishes verified source-only dry-run steps from the still-required genuine model/rates/budget/review configuration. The separate `backend/research_api.py` service supplies filing metadata, which is not a completed analysis.

```sh
python3 scripts/check_contracts.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

[BUILD-STATUS](docs/BUILD-STATUS.md) records the current 321-test backend suite, native checks and the exact state of build/runtime verification. [Earlier main passed GitHub checks](https://github.com/dylanxzthomas/investment-research-app/actions/runs/44475876310); that historical run does not verify the current working branch. Offline checks and simulator builds do not replace real source/model evaluation, physical-device QA or Apple release preparation.

## Research and collaboration

- [150-review coded index and method](research/reviews/README.md): public US App Store evidence, not 127,000 written reviews or a representative demand survey.
- [30 additional cross-platform observations and feature priorities](docs/DEMAND-EVIDENCE-2026-11-19.md); [four exact number/motion references](docs/NUMBER-MOTION-REFERENCES.md).
- [Seeking Alpha workflow blueprint](docs/SEEKING-ALPHA-BLUEPRINT.md), [brand/UX](docs/BRAND-AND-UX.md), [news licensing options](docs/NEWS-DATA-OPTIONS.md).
- [Team and branch ownership](docs/TEAM.md), [workflows](docs/WORKFLOWS.md), [App Store gates](docs/APP-STORE-READINESS.md).

GPT and actual Claude work in separate branches/worktrees; integration reviews completed commits. The old AI investment analyst repository remains untouched and is not a runtime dependency. No proprietary Seeking Alpha articles, ratings, brand assets or full customer-review corpus is incorporated.

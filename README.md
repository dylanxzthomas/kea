# Kea

Kea is a private investing research assistant for iPhone, named after the kea parrot. The paired iPhone has build 6. Build 7 adds automatic SEC filing Updates, verified revenue on company pages, and a faster route back into private research. [Build status](docs/BUILD-STATUS.md)

Kea helps an investor identify which followed company needs attention, understand a material disclosure with inspectable evidence, and come back to the research when it matters. [Value research](docs/SEEKING-ALPHA-VALUE-RESEARCH.md) · [Product scope](docs/PRODUCT.md) · [Research navigation and sources](docs/KEA-RESEARCH-NAVIGATION.md)

## Implemented

- iOS 17+ Today, Companies, Updates and Saved. App navigation includes in-place company switching, filing-to-brief links, and exact-version private saves.
- SEC financial history includes revenue, operating income, net income and operating cash flow where available. Each figure links to its original filing. TSM's consolidated interim report and Anthropic's audited prospectus figures provide additional revenue comparisons. [Financial history](docs/FINANCIAL-HISTORY-API.md) · [TSM filed quarter](docs/OWNER-QUARTER-REPORT.md) · [ANT audited annual figures](docs/OWNER-ANNUAL-REPORT.md)
- Clearly fictional sample mode, semantic feed validation, cancellation/late-response isolation, local data export/reset and visible failure recovery.
- Bounded SEC primary-document acquisition, exact recent-filing/passage selection, explicit operator-normalized YoY figures, reviewed comparison projection, bounded model/provider execution, durable cost reservations, immutable research, explicit review and a read-only pilot reader.
- Explicit private filing-to-brief jobs, cited questions over one exact version, same-request recovery and newly available-versus-read version markers. Reload/connect never starts inference.
- Original [Kea identity](brand/README.md), app-themed right-side settings, exact-value financial number transitions, Dynamic Type and Reduce Motion handling. No third-party app SDK.

The authenticated private desk reads source-backed briefs for NVDA, ANT, AAPL, TSM and GOOG, opens their evidence and saves the exact version locally. The user confirmed an earlier iPhone flow from a GOOG brief through cited Ask, Save and Continue. The current Updates tab retrieves SEC metadata on request. News and push alerts are labeled pending. [Private desk](docs/PRIVATE-OWNER-NATIVE.md) · [Earlier iPhone walkthrough](tasks/GPT-59-PHONE-PRIVATE-LOOP.md)

## Run and verify

Open `Kea.xcodeproj` and the shared Kea scheme. For the current private flow, follow [the phone quickstart](docs/PHONE-QUICKSTART.md), [personal pilot guide](docs/PERSONAL-PILOT.md) and [private assistant interface](docs/PRIVATE-ASSISTANT-API.md). Source/model configuration and credentials remain server-side. The signed phone app reaches the Mac through an authenticated private [Tailscale HTTPS route](docs/PRIVATE-TAILSCALE-PILOT.md); the Mac must stay awake with its service running. Fictional samples run without a backend. The separate `backend/research_api.py` service supplies filing metadata, which is not a completed analysis. [Reviewed-public pilot](docs/LOCAL-PILOT.md) and [operator generation](docs/GENERATE-RESEARCH.md) remain separate workflows.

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

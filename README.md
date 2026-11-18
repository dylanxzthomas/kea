# Investment Research App

Working project identifier, not a cleared consumer brand. A native iOS research app grounded in a detailed Seeking Alpha workflow teardown, with branding and UX as the primary differentiation strategy.

Start with [docs/SEEKING-ALPHA-BLUEPRINT.md](docs/SEEKING-ALPHA-BLUEPRINT.md) and [docs/BRAND-AND-UX.md](docs/BRAND-AND-UX.md). The product remains broad company research: overview, financial evidence, competing arguments and relevant updates. Change tracking supports that experience; it is not a replacement of company research with a niche journal.

## Current source scaffold

- Native iOS 17+ reader: feed, company following, research detail, source links and locally saved reading.
- Explicitly fictional example mode; live-source failures never silently become samples.
- Python standard-library API supporting eight curated US companies and SEC submissions metadata.
- No implemented AI research engine, completed filing-content analysis, live price feed, active notifications, brokerage connection, paid subscription or prediction-market integration.
- Existing AI investment analyst repository is unchanged; proposed module extraction is documented, not represented as completed integration.

## Run and verify

Open `ResearchApp.xcodeproj`, select the shared ResearchApp scheme and your own signing team. Local sample mode needs no backend. Connected mode needs the local prototype API or a future hosted HTTPS service.

```sh
python3 backend/research_api.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

For SEC metadata, configure SEC_USER_AGENT with a real operator contact as described in backend/README.md. No identity, account or secret has been supplied on your behalf. The server binds loopback; do not expose it directly as a production service.

Verified November 18, 2026: **18 offline backend tests pass; unsigned generic iOS Debug and Release builds pass**, plus a native JSON compatibility check. Simulator/device UI and live network transport were not verified in this host. See docs/BUILD-STATUS.md for commands and exact limitations. No Apple Developer enrollment, signing or App Store submission is complete.

## Research files

- `docs/SEEKING-ALPHA-BLUEPRINT.md`: strategy, component elevation, architecture, old-analyst reuse and staged implementation.
- `docs/BRAND-AND-UX.md`: three visual directions, five screen behaviors and measurable UX hypotheses.
- `docs/SEEKING-ALPHA-DISCOVERY.md`: onboarding, discovery, company, financial, author, reading and AI workflows.
- `docs/SEEKING-ALPHA-RETENTION.md`: following, portfolios, notifications, research memory, monetization and distribution.
- `docs/SEEKING-ALPHA-RESEARCH-ENGINE.md`: quantitative ratings, AI products, editorial mechanisms and provenance.
- `docs/SEEKING-ALPHA-GAPS.md`: competitor overlap, 23 qualitative observations, evidence boundaries and validation tests.
- `docs/PRODUCT.md`: audience, initial product scope and pilot.

Research uses public official documentation and a limited public-review sample, not a paid-account teardown. Proposed improvements are testable design decisions, not demonstrated superiority. No proprietary Seeking Alpha content, data, logos or UI assets are incorporated.

# CLAUDE-84 — Bring attributed analyst estimates and firm ratings to wider listed stocks

Work only in the prepared isolated branch using included Claude Opus allowance. Read AGENTS.md, the private analyst sections of docs/API-CONTRACT.md, and App/AnalystCoverageViews.swift. No provider calls, paid generation, deployment, signing or physical install. Commit the implementation, focused checks and result.

## Outcome

A listed company reached from Companies or Portfolio should offer the same well-attributed analyst figures as a supported Kea company. Show upcoming annual EPS/revenue estimates as ranges and contributor counts, and dated named-firm rating actions, each with its provider and last check. Keep reported SEC numbers and analyst projections clearly separate. Do not create house recommendations, fake authors, currency, EPS basis, or absent forecast periods. Keep the existing curated company estimates and sample workflows usable.

## Contract

GET /owner/v1/listing-analyst?symbol=PLTR&cik=0001321655&exchange=Nasdaq. Response { "schema_version":"sec-listing-analyst-v1", "listing": <existing SECListing>, "analyst": <existing AnalystWireSnapshot> }. Verify exact symbol, CIK and exchange with expected SECListing. The nested known provider/wire fields are independent, and 404 from an older server means optional unavailable. Status for resolved listings is available, not_configured or unavailable. The provider stays off in the real private build, so no fabricated fallback in Connected mode. Distinct retrieval times and original provider reference links. Forecast source has no guaranteed currency/EPS basis. Root owns every backend file.

## Native scope

App/AnalystCoverageViews.swift to reuse the existing estimates and analyst actions presentation where sensible. Add an entry from the expanded, exact SEC company page in App/CompanyViews.swift. App/OwnerResearchAPIClient.swift, App/OwnerResearchStore.swift and App/OwnerResearchModels.swift for optional loader if needed. Keep reads session-scoped/cancellable, refuse a receipt for a different listing even if similar ticker, reuse the existing AnalystWireSnapshot validator where possible, and preserve fixture initializer compatibility. Expand only the independent section. Company pages with missing estimates must still read Financials and filings immediately.

Add focused native checks, including one good attributed response, wrong ticker/CIK/exchange, old route, duplicate rows, disabled provider and scope changes. Run typecheck and focused tests. Root runs combined simulator. Report the exact commit and open items.

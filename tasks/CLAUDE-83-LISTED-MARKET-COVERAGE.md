# CLAUDE-83 — Show market charts and priced positions across listed stocks

Use the prepared worktree branch. Included Claude Opus allowance only. Read AGENTS.md, docs/API-CONTRACT.md's private market section, App/CompanyMarketViews.swift, and the existing linked accounts reader before editing. Root owns backend. No model/provider calls, signing, install or deploy.

## Outcome

On a wider SEC company page reached from Companies or a brokerage position, put Kea's existing interactive share price chart near the identity and reuse its feed clock, range, and compact unavailable state. On Portfolio, include eligible wider connected holdings in the selected account's priced sums and per-position marks when the new route provides quotes. Keep the existing exact known-company path, market session isolation, and scoped account navigation. We have no market credential in the private deployment, so show no invented prices. The authored fixture should verify the usable experience.

## Approved contracts

- GET /owner/v1/listing-market with exact symbol, cik, exchange and range. Optional old-server 404. Result sec-listing-market-v1 with listing: SECListing and market: existing MarketWire. Validate by the expected full listing identity, market range and exact canonical ticker. CompanyMarketSection must use existing chart and price UI, without adding a separate ticker state or reinterpreting changed timestamps.
- GET /owner/v1/listing-quotes with repeated listing=PLTR@Nasdaq etc, up to 10 exact held ticker/venue values. Optional old-server 404. Result sec-listing-quotes-v1 with results in identical original order. Every row has requested_symbol, exchange, status: confirmed, unconfirmed or unavailable, listing (nullable) and market (nullable). Confirmed requires exact exchange and a case-sensitive ticker comparison after changing periods to hyphens, with valid SEC listing and unique requested identities. MarketWire has range 1D, no points, canonical listing ticker, and preserves price, trade time, price change and feed. Other states have no listing or market. Reject a malformed row or crossed issuer without partially applying it. Request only eligible USD stock/ADR holdings using the existing venue helper, never include account information, holding quantity, basis or brokerage account ID.
- Optional capability across the private session. Scope market results to the exact source session, clear on account or session change, cancel stale changes, and preserve existing broker/quote behavior when new capability is absent. Group or dedupe same-symbol holdings by normalized held identity; avoid duplicate calls for same security across account scopes.

Ownership in this isolated branch: existing App/CompanyMarketViews.swift, App/CompanyMarket.swift if needed, App/CompanyViews.swift around listed page, App/PortfolioPositions.swift around linked account marks, Owner API/store/models if needed, focused tests. Avoid signup/permissions changes and rotating budget. Keep no-feed compact.

Test exact issuer/ticker/range and venue mismatch, matched stock and BRK.B alias if useful, old-server fallback, partial source failure and unpriced rows excluded from sums. Run focused native checks and full source typecheck. Root runs final simulator. Report the exact commit and remaining checks.

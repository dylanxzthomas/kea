# CLAUDE-83 result: market charts and priced positions for wider listed stocks

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-market-83`. I read `AGENTS.md`, the private market sections of `docs/API-CONTRACT.md`, `App/CompanyMarket.swift`, `App/CompanyMarketViews.swift`, and the linked accounts reader in `App/PortfolioPositions.swift` first.

Not changed or used: backend, signup or permissions, rotating budget, model or provider calls, signing, installation or deployment. No price is invented. There's no market credential in the private deployment, so a real desk today shows the compact no-feed state; the authored fixtures cover the priced experience.

## Edited files

- **`App/OwnerResearchModels.swift`:**
  - **Venue helper:** `HeldSECListing.secExchange(mic:)`, `Position.secExchange` and `Position.heldSECListing(outside:)`. This is the existing brokerage venue rule moved out of the view (USD, not an ETF, Nasdaq/NYSE/NYSE American MICs), plus a ticker validity check.
  - **Receipts:** `SECListingMarketReceipt` (`sec-listing-market-v1`) and `SECListingQuoteReceipt` (`sec-listing-quotes-v1`), each with validation.
  - **Pricing:** `LinkedPositionMark` and `LinkedAccountPricing` (eligible listings, batches of 10, quote selection and summary).
- **`App/CompanyMarket.swift`:** `MarketPathUnavailable`, used when the desk has no market route for a request.
- **`App/OwnerResearchAPIClient.swift`:**
  - `listingMarket(_:range:)`: GET `/owner/v1/listing-market` with exactly `symbol`, `cik`, `exchange` and `range`.
  - `listingQuotes(_:)`: GET `/owner/v1/listing-quotes` with repeated `listing=TICKER@Exchange`.
  - **Responses:** 404, 405 and 501 → nil; 503 → an error. Both validate the response before returning it.
- **`App/OwnerResearchStore.swift`:**
  - **Loaders:** `listingMarket` and `listingQuotes`, with optional `nil` defaults, so existing initialisers still compile.
  - **Reads:** `canReadListingMarket`, `readListingMarket(_:range:session:)` and `readListingQuotes(_:)`.
- **`App/CompanyMarketViews.swift`:** `CompanyMarketSection` gains `init(listing:source:)`. The existing `init(company:isSample:nextAction:)` and its call sites are unchanged. A new compact `noPath` state covers a desk with no route.
- **`App/CompanyViews.swift`:** `SECListingReader` shows the price section right under the name and "TICKER · Exchange · CIK", before the Follow control. It uses a session-bound `CompanyMarketSource` for that exact listing.
- **`App/PortfolioPositions.swift`** (`LinkedBrokerageAccounts` only): listed holdings are priced through a session-scoped listing-quote read. Marks and sums go through `LinkedAccountPricing`. `secExchange` and `expandedHoldings` now delegate to the shared helpers.
- **New:** `tests/native/sec_listing_market_check.swift` and `tests/native/check_sec_listing_market.py`.

## Behavior

### SEC listing page (from Companies search or a brokerage holding)

- **Reused UI:** the existing price-first chart, with the same range control (saved across companies), touch scrubbing, 15-second refresh while visible, feed and trade-time line, and change against the previous close.
- **Compact states:** "Checking for a price" while loading. Without a feed configured, "Market data unavailable · No quote feed is connected." Without the route (an older server, or a 404 for this identity), "Market data unavailable · This private desk has no price for TICKER."
- **Failures:** a 503 or a response that fails validation shows "Price couldn't load" with **Try again**. A range the feed has nothing for shows the existing unavailable state.
- **Session:** the source id includes the session and listing id, so a price from an earlier session is never drawn. Disconnected shows the compact no-feed state.
- **Unchanged:** directory company pages keep their exact known-company route and environment source.

### Portfolio → linked accounts

- **Eligible holdings:** USD stocks and ADRs outside Kea's directory, on Nasdaq, NYSE or NYSE American, with a valid ticker. ETFs, other venues and non-USD holdings are never requested.
- **What's sent:** only the held ticker and venue. No account ID, account name, quantity, cost or brokerage identifier.
- **One read across scopes:** the read covers every eligible holding in the response, deduplicated by normalized identity (`BRK.B` and `BRK-B` on NYSE are one), in batches of 10. It doesn't depend on the selected account, so switching scope doesn't ask again. It refreshes with **Refresh**.
- **Priced holdings:** a holding with a confirmed, available quote gets the same Last trade, Since previous close, Market value, Unrealized change and feed/time lines as directory holdings. It's included in the selected account's Net market value and "N of M reported positions priced".
- **Unpriced holdings:** unconfirmed or unavailable rows, confirmed rows without a price, ETFs and others have no mark and stay out of every sum.
- **Unrealized change:** shown only when every priced holding has a cost basis, as before.
- **Failures:**
  - **One failed batch:** only that batch's holdings stay unpriced.
  - **A malformed or crossed receipt:** rejected whole, so nothing from that batch is applied.
  - **An older server:** every listed holding stays unpriced, exactly as before. That session doesn't ask again.
- **Session:** results count only for the exact current request and session. They're cleared when the response, session or refresh changes.
- **Unchanged:** the directory quote path, `market-quote-batch-v1` and its per-ticker fallback.

## Validation

### `sec-listing-market-v1`

- Schema; the returned `listing` exactly equals the requested one (symbol, name, CIK and exchange).
- `market.ticker` exactly equals the listing's SEC ticker (no case-folding); `market.range` equals the requested range.
- Then the existing `MarketSnapshotValidator`: currency, status, ordered positive points, and a feed for any price. A latest trade more than 5 minutes in the future is rejected.

### `sec-listing-quotes-v1`

- **Shape:** schema; 1–10 unique valid requested identities; rows exactly in the requested order with the identical `requested_symbol` and `exchange`.
- **`confirmed` rows:**
  - a valid listing on the same exchange, whose ticker (with `.` written as `-`) equals the requested one case-sensitively;
  - a market whose ticker is that canonical listing ticker, with range `1D`, no points and currency USD, passing the existing validator;
  - when available, a price and a trade time no later than now + 5 minutes;
  - each listing used at most once.
- **Other rows:** no listing and no market.
- **All or nothing:** any bad row rejects the receipt.

## Verification

- **`python3 tests/native/check_sec_listing_market.py`: passed.** It covers:
  - **Chart receipts:** a good PLTR 1M receipt, not configured, and BRK-B. 10 rejections: wrong issuer, venue mismatch, renamed listing, another ticker, a lowercase ticker, range mismatch, schema, future trade, price without feed, unordered chart.
  - **Quote receipts:** confirmed PLTR, confirmed `BRK.B`→`BRK-B`, unconfirmed and unavailable rows, and a confirmed row without a price. 20 rejections:
    - row order, a rewritten requested symbol, venue mismatch;
    - crossed issuer, a market for another ticker, a case-changed ticker, an alias market ticker that isn't canonical;
    - range, chart points, currency;
    - confirmed without market or without listing;
    - unconfirmed with a listing, unavailable with a market;
    - available without a trade time, a future trade;
    - a missing row, a duplicate requested identity, eleven rows, schema.
  - **Linked accounts:**
    - eligibility excludes directory companies, ETFs, foreign venues and non-USD; PLTR held in two accounts is requested once; a request carries only ticker and venue;
    - batches of 10/10/3;
    - sums: 2 NVDA at 150, 15 PLTR at 25.5 and 1 BRK.B at 500 make USD 1,182.50, with 4 of 9 priced and no gain because BRK.B has no cost;
    - a gain with cost on every priced holding;
    - an older server prices only the directory holding;
    - a listing quote never prices a directory company;
    - a confirmed row without a price isn't a mark.
  - **Client, through a stub URL transport:** the exact `listing-market` path and query order; `listing-quotes` with only `listing=TICKER@Exchange` values, in order, with no body; 404 → nil for both routes; 503 is a failure; a crossed issuer is rejected.
  - **Store with fake loaders:**
    - a good chart;
    - another listing's or another range's receipt rejected;
    - an older server → `MarketPathUnavailable`;
    - a reply crossing a disconnect, and a stale session, are cancelled;
    - one failed quote batch while the other still prices; a crossed batch rejected;
    - an absent route asked once per session and again in a new session; nothing read while disconnected;
    - a store without the new loaders keeps existing behavior.
- **Mutation sanity:** each of these made the check fail, and the files were restored and compared with `cmp`:
  - skipping the listing identity, the quote market ticker or the row order check;
  - letting ETFs through;
  - dropping the session check after the chart read;
  - not remembering an absent route;
  - not excluding directory companies from listing requests.

  A seventh mutation, letting a directory company fall back to a listing quote, survived because it changes nothing: the eligibility helper already refuses those holdings, and mutating that guard is caught.
- **Other checks passed:**
  - `check_sec_listing_watch.py`, `check_portfolio_positions.py`, `check_investor_digest.py`;
  - `check_sec_listing_profile.py`, `check_sec_peer_comparison.py`;
  - `check_company_market.py` (68), `check_owner_market.py` (25);
  - `check_owner_http.py`, run with `PYTHONPATH=.` (without it, it fails to import `backend`).
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Remaining checks

- **Root's simulator run:** the listing chart under the identity line, the compact states, and priced listed holdings in Portfolio with the account picker. The authored fixture data needs a fake feed to show the priced state.
- **No live check:** I didn't run against a live desk or backend, since there's no market credential; that desk shows the compact no-feed state.
- **Gap message:** a 404 for one listing's market identity looks the same as an older server, so both show "This private desk has no price for TICKER." Only the quotes route remembers its absence for the session; the chart route asks again for each listing.

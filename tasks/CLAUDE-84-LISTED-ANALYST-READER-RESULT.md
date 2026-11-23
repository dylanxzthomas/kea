# CLAUDE-84 result: attributed analyst estimates and firm ratings for wider listed stocks

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-analyst-84`. I read `AGENTS.md`, the private analyst sections of `docs/API-CONTRACT.md` (curated and by listed stock), and `App/AnalystCoverageViews.swift` first.

Not changed or used: backend, provider calls, paid generation, deployment, signing or device installation. The provider is off in the real private build, so a connected desk today shows the "no analyst data source is connected" state. No sample or fabricated fallback appears in connected mode.

## Edited files

- **`App/OwnerResearchModels.swift`:**
  - `AnalystWireSnapshot.validate(symbol:cik:now:)`: the existing rules, now callable with an exact ticker and CIK. `validate(expected: ResearchCompany, now:)` calls it, so curated behavior is unchanged.
  - New `SECListingAnalystReceipt` (`sec-listing-analyst-v1`) with `snapshot(expected:now:)`.
  - New `AnalystAttributionText`: returned periods in order, the range line, the rating-change wording, and unavailable messages.
- **`App/OwnerResearchAPIClient.swift`:** `listingAnalyst(_:)`, a GET to `/owner/v1/listing-analyst` with exactly `symbol`, `cik` and `exchange`. 404, 405 and 501 → nil; 503 → an error. It validates before returning.
- **`App/OwnerResearchStore.swift`:**
  - **Loader:** `listingAnalyst`, with an optional `nil` default, so existing fixture initialisers compile unchanged.
  - **Read:** `readListingAnalyst(_:)`, which is session-bound and cancellable.
- **`App/AnalystCoverageViews.swift`:**
  - **Shared view:** the attributed estimates and rating-actions block moved verbatim into `AttributedAnalystSection`. The curated `AnalystCoverageView` now uses it. The only visible change is "1 estimate" instead of "1 estimates".
  - **New screen:** `SECListingAnalystView`.
- **`App/CompanyViews.swift`** (`SECListingReader`): an **Analyst estimates and firm ratings** entry between Compare and Filings, plus an **Analysts** jump link. The entry also shows when the SEC read fails.
- **New:** `tests/native/sec_listing_analyst_check.swift` and `tests/native/check_sec_listing_analyst.py`.

## Behavior

### SEC listing page (from Companies search or a Portfolio holding)

- **Entry:** shown when connected. It describes the screen as "Third-party annual projections and dated rating actions, kept apart from the SEC figures on this page."
- **Doesn't block the page:** opening the company never reads analyst data, so Financials, the comparison and filings load exactly as before, whether or not estimates exist.

### Analyst screen

- **Header and scope note:** name, "TICKER · Exchange · CIK", and "Projections and rating actions from a named third-party provider. They aren’t SEC-reported figures and aren’t a Kea recommendation."
- **Available:** the same presentation as curated companies:
  - **Estimates:** "Annual consensus · Financial Modeling Prep" and its own "Read <time> · Source reporting currency". A picker covers only the upcoming fiscal year ends the source returned. Revenue and EPS ranges show average, low, high and contributor count. "EPS accounting basis unavailable from this source." Then a link to the estimates source.
  - **Rating changes:** a separate section with its own "Read <time>". Each named firm shows "previous → new" (or just the new grade), plus the action date and the provider's action wording, then a link to the ratings source.
- **Nothing filled in:** a missing EPS or revenue estimate, or a missing section, stays absent or reads "unavailable". No currency, EPS basis or period is supplied.
- **No source connected** (`not_configured`): "No analyst data source is connected to this private desk."
- **Source failed** (`unavailable`): "The analyst source couldn’t be read at the latest check." It names the source and offers **Try again**.
- **Older server or 404:** "Analyst data isn’t available from this private desk."
- **Network or validation failure:** "Analyst data couldn’t be read." with **Try again**.
- **Session:** results are keyed to the session, connection state, exact listing and retry. A new session or disconnect drops what was shown. Pull to refresh re-reads.
- **Unchanged:** curated companies keep their `/owner/v1/analyst` read, the sample **Explore example estimates and ratings** preview and demo mode.

## Validation (`sec-listing-analyst-v1`)

- **Receipt:** schema; the returned `listing` exactly equals the requested one (symbol, name, CIK and exchange). A similar class ticker such as `BRK.B` for `BRK-B` is refused.
- **Nested snapshot:** must name this exact ticker (case-sensitive) and CIK, then pass the existing `analyst-snapshot-v1` rules:
  - independent UTC retrieval times, no later than now + 5 minutes;
  - figures only with a retrieval time;
  - at most 5 unique upcoming periods on or after the estimate check;
  - ordered ranges with 1–500 contributors, and non-negative revenue;
  - at most 12 unique rating actions, dated no later than the ratings check, with readable firm, grade and action;
  - the Financial Modeling Prep name and reference links;
  - `available` exactly when a section was read.
- **Status:** `unsupported` is rejected on this route, because a resolved listing is available, not configured or unavailable.

## Verification

- **`python3 tests/native/check_sec_listing_analyst.py`: passed.** It covers:
  - **One good attributed response:** separate retrieval times, periods earliest first, an absent EPS estimate kept absent, range and rating wording, and a `BRK-B` listing.
  - **9 identity rejections:** listing ticker, CIK, exchange and name; snapshot ticker, CIK and case; a `BRK.B`/`BRK-B` alias in the listing or the snapshot.
  - **15 rule rejections:** duplicate estimate period, duplicate rating action, both schemas, figures without a check, a future check, a past period, an unordered range, zero contributors, an empty estimate, six periods, a rating after its check, a blank firm, another provider.
  - **Disabled provider:** `not_configured` with no provider and no figures is accepted and worded honestly. `unavailable` is worded. A partial read with ratings missing stays independent.
  - **6 status rejections:** unsupported, a disabled provider with figures, a disabled provider that's named, available without a read, unavailable with a read, available without a provider.
  - **Curated rule unchanged:** a curated AAPL snapshot, including `unsupported`, still validates; a wrong CIK is refused.
  - **Client, through a stub URL transport:** the exact path and query; another issuer rejected; 404 → nil; 503 is a failure.
  - **Store with fake loaders:**
    - nothing read while disconnected;
    - a good read, and a receipt for another listing refused;
    - an older server returns nil;
    - reads crossing a disconnect or a session change are cancelled;
    - a cancelled task returns nothing;
    - a store without the new loader returns nil.
- **Mutation sanity:** each of these made the check fail, and both files were restored and compared with `cmp`:
  - skipping the listing identity check;
  - allowing `unsupported`;
  - skipping the snapshot ticker check;
  - returning an unvalidated snapshot from the store;
  - dropping the store's session check after the read.
- **Other checks passed:**
  - `check_sec_listing_market.py`, `check_sec_listing_watch.py`, `check_sec_listing_profile.py`;
  - `check_sec_peer_comparison.py`, `check_company_market.py`;
  - `check_owner_http.py` (with `PYTHONPATH=.`).
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Open items

- **Root's simulator run:** the listing page entry and Analysts jump link, the analyst screen's states, and the curated **Earnings & estimates** screen after the shared-section extraction. Seeing the available state needs an authored or licensed provider response.
- **Same message for two cases:** a 404 for one listing's identity can't be told apart from an older server, so both say analyst data isn't available from this private desk.
- **No reported comparison:** the listing screen shows projections only. It doesn't compare them with reported SEC EPS, because the source has no EPS basis or currency per record.

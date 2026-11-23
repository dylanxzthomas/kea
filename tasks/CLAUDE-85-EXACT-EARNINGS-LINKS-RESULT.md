# CLAUDE-85 result: read the original earnings exhibit from a followed update

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-earnings-exhibit-85`. I read `AGENTS.md` and the listing watch section of `docs/API-CONTRACT.md` (including `earnings_exhibit_url`) first.

Not changed or used: backend, deployment, simulator, API charges, external research, signing or device installation.

## Changes

- **`App/OwnerResearchModels.swift`** (filing and listing portions):
  - **New field:** optional `earningsExhibitUrl` on `SECListingDetailReceipt.Filing`, decoded leniently (`LossyText`). An absent, null or non-string value reads as absent and never fails the receipt.
  - **Equality:** `Filing ==` compares form, accession, filed date, document URL and notice kind only. The enrichment never changes whether two receipts name the same report, so exact report comparison (`SECListingStatementReceipt.validate`) behaves as before.
  - **New check:** `SECListing.earningsExhibitURL(for:)` returns a link only for an original `8-K` with `notice_kind: earnings_release`, whose exhibit is:
    - in this issuer's SEC archive folder for this accession, over HTTPS on `www.sec.gov` (the existing `originalURL` binding);
    - a single file name, with no path, query or fragment;
    - an HTML document (`.htm` or `.html`);
    - neither the primary document nor an index.

    Anything else returns nil, and the original filing stays the route.
- **`App/UpdatesViews.swift`** (Followed stock filings):
  - **Exhibit link:** when the link above exists, **Read earnings exhibit** appears ahead of **Original 8-K**, using the existing in-app SEC document link. The original filing link and **Read what changed** are unchanged. Statements, amendments, 6-K and other notices show no exhibit link.
  - **Issuer link:** the issuer name already opened the exact company (from CLAUDE-82), with `router.push(.secListing(entry.listing), in: .updates)` → `SECListingView(listing:)`, no second search. I added an accessibility hint ("Opens TICKER on Exchange") and the identifier `updates.followed.<listing id>`. Visuals are unchanged.
- **`tests/native/sec_listing_watch_check.swift`:** exhibit, equality and route-binding cases added to the existing check.

## Checks

- **`python3 tests/native/check_sec_listing_watch.py`: passed.** It covers:
  - **Success:** `.htm` and `.HTML` exhibits.
  - **20 rejections:**
    - absent (older server or pending check), null, malformed type, empty;
    - wrong CIK folder, wrong accession folder, foreign host, not HTTPS, query string, nested path;
    - non-HTML (PDF, `.txt` submission), the primary document, the filing index, a folder index;
    - 8-K/A, another notice, no notice, 6-K, 10-Q.

    Each still validates the receipt and keeps the original filing link.
  - **Equality:** a filing with and without the exhibit compares equal; a different accession doesn't; another issuer never binds the exhibit.
  - **Route binding:** the follow group's listing keeps its exact bytes, `0001321655:PLTR:Nasdaq` and `0001067983:BRK-B:NYSE` (not `BRK.B`).
  - **Existing cases:** all still pass.
- **Mutation sanity:** each of these made the check fail, and the file was restored and compared with `cmp`:
  - allowing amendments or any notice;
  - allowing indexes, non-HTML files or the primary document;
  - an unbound URL;
  - strict decoding;
  - equality that includes the exhibit.
- **Other checks passed:**
  - `check_sec_listing_statements.py`, `check_sec_listing_profile.py`, `check_sec_listing_market.py`, `check_sec_listing_analyst.py`;
  - `check_investor_digest.py`, `check_sec_peer_comparison.py`;
  - `check_owner_http.py` (with `PYTHONPATH=.`).
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **Source-only iOS typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.
- **A failure that predates this change:** `tests/native/check_sec_listing_series.py` fails with "invalid series dropped: unit". It fails the same way on the untouched base `da4b891`, which I checked in a temporary worktree and then removed. This task doesn't touch that check or its code; it's for the owner of the listed financial history (decade and forty-quarter) change.

## Intended simulator route (root)

1. Connect the private desk, then open **Updates → Followed stock filings**.
2. In a followed company's group, find an `8-K` row labelled **Earnings release** whose watch receipt carries a bound `earnings_exhibit_url`. Tap **Read earnings exhibit** (identifier `updates.exhibit.<accession>`): the SEC `EX-99.1` HTML opens in the in-app SEC viewer. **Original 8-K** below it opens the primary document.
3. A report without the field shows only **Original 8-K**.
4. Tap the company name (identifier `updates.followed.<cik>:<symbol>:<exchange>`): that exact SEC listing page opens in the Updates stack, with no search.

## Unverified

- **No on-screen check:** nothing was run in the simulator or on a device. The link order and the exhibit opening in the viewer haven't been seen.
- **No live data:** I haven't seen a real watch receipt with `earnings_exhibit_url`; the check uses authored fixtures shaped like the backend test's.
- **Conservative name rule:** an exhibit whose file name contains "index" is rejected, so such a rare name would fall back to the original filing.

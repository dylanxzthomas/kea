# CLAUDE-82 result: follow listed companies and see their filings in Updates

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-filing-follows-82`. I read `AGENTS.md` and the listing, store, Updates and digest code first.

Not changed or used: backend, deployment, signing, installation, paid providers, notifications, generated research, or simulator.

## Edited files

- **`App/OwnerResearchModels.swift`:** new `SECListingWatchReceipt` (with validation), `SECListingWatchError` and `SECListingWatchText` (labels, states and follow-day relation).
- **`App/OwnerResearchAPIClient.swift`:**
  - `listingWatch()`: GET `/owner/v1/listing-watch`; optional read, nil from an older server.
  - `setListingWatch(_:followed:)`: POST `{symbol, cik, exchange, followed}`.
  - **Responses:** 404, 405 and 501 → nil; 409 → `limitReached`; 503 → `unavailable`. Both validate the response; responses use the existing owner byte bound.
- **`App/OwnerResearchStore.swift`:**
  - **Loaders:** `listingWatch` and `setListingWatch`, with optional `nil` defaults, so existing fixture initialisers still compile.
  - **State:** `listingWatchState` (session-tagged, with a revision), `listingWatchSupported` and `currentListingWatch`.
  - **Actions:** `readListingWatch()` and `setListingFollowed(_:followed:)`.
- **`App/CompanyViews.swift`:** `SECListingFollowControl` on the SEC listing page, under the ticker, exchange and CIK line.
- **`App/UpdatesViews.swift`:** a **Followed stock filings** row in the connected Updates tools, and a new `FollowedListingFilingsView`.
- **New:** `tests/native/sec_listing_watch_check.swift` and `tests/native/check_sec_listing_watch.py`.

## Behavior

### SEC listing page (from Companies search or a Portfolio holding)

- **Before showing anything:** the control first reads the saved follow state for this session. It stays hidden until that state is known, and says so if the desk doesn't support following.
- **Follow filings:** opens a confirmation explaining that the private desk's server will check the company's SEC filings and list them under Updates. It also says no notifications or research are created. The follow happens only on that explicit tap.
- **Following filings:** tapping unfollows. The line below gives the real status, e.g. "Checked …" or "Following. The server's first filing check hasn't finished yet.", followed by "New filings appear in Updates."
- **Errors are stated:** the cap is reached (20), the desk is unavailable, or unsupported.
- **Not affected:** the curated watchlist, opening a page, sample mode and connecting an account never enrol anything.

### Updates → Followed stock filings (connected and not in sample mode only)

- **Privacy:** a short scope note says only you see this list.
- **One group per exact issuer:**
  - name, ticker and exchange, which open the SEC listing page within Updates (`router.push(.secListing…, in: .updates)`);
  - an honest status line;
  - the latest filings, newest first: 4 shown, then "Show all N".
- **Each filing row:**
  - a semantic label: Earnings release, Director or officer change, Annual report, Quarterly report, Foreign issuer report, Current report, and so on, with "Amended …" for amendments;
  - "Filed <date>", with whether it was filed before or after you followed;
  - **Original <form>**, which opens the exact issuer-bound document in a sheet.
- **Follow-day dates:** a date-only filing on the follow day says "Filed the day you followed", never "after".
- **Status lines:**
  - **starting:** pending;
  - **watching:** "Checked <time>";
  - **unavailable / unconfirmed:** says the latest check couldn't be verified or confirmed, and shows the prior check's time, or "No earlier result is available". Prior results are never called current.
- **Other states:** an empty state explains how to follow; pull to refresh; a failed refresh keeps the last list read in this session.
- **Held filings aren't repeated:** this is a separate list, and the portfolio digest's own held filings are unchanged.

## Validation and store rules

### Receipt

- **Shape:** schema `sec-listing-watch-v1`; at most 20 results with unique exact listing IDs, each a valid listing.
- **Times:** `followed_at` no later than now. A non-null retrieval is no earlier than the follow and no later than now.
- **No retrieval:** filings must be empty and the status can't be `watching`.
- **`starting`:** must have no retrieval.
- **Filings:**
  - at most 12, with unique accessions, from the supported forms;
  - a real date no later than the retrieval;
  - `notice_kind` only on 8-K and 8-K/A;
  - a document bound to this issuer and accession (`SECListing.originalURL`).

### Store

- **Old server:** a nil read or toggle marks the session as unsupported and never claims monitoring.
- **Toggles:** a toggle's response must contain (or no longer contain) exactly the requested listing; otherwise `mismatch`, and nothing changes.
- **Session:** results from a changed session are discarded, and `currentListingWatch` shows only this session's receipt.
- **Stale reads:** a read that started before a completed toggle never overwrites it (revision check).

## Verification

- **`python3 tests/native/check_sec_listing_watch.py`: passed.** It covers:
  - **Good receipt:** the contract example, its label, status and follow-day relations.
  - **Pending, failed and stale states:** starting; unavailable or unconfirmed with prior records, dated; and with no earlier result.
  - **17 invalid receipts:**
    - wrong issuer URL, accession folder mismatch, duplicate listing, schema;
    - watching without a check, starting with a result, filings without a check;
    - checked before following, future check, future follow, filed after the check;
    - unsupported form, notice on a 10-Q, duplicate accession;
    - too many filings or listings, an invalid listing.
  - **Store with fake loaders:**
    - an older server, then a supported read;
    - follow; a row identity mismatch on follow and on unfollow; unfollow;
    - an older server on toggle;
    - a slow read finishing after a completed follow;
    - a read crossing a disconnect, which isn't shown, and a new session not seeing the old receipt.
- **Mutation sanity:** each of these made the check fail, and the files were restored afterwards:
  - a stale read overwriting;
  - no identity check;
  - no issuer-URL check;
  - "watching" without a check;
  - ignoring the session.
- **Other checks passed:**
  - `check_sec_listing_statements.py`, `check_sec_listing_series.py`, `check_sec_listing_profile.py`;
  - `check_sec_peer_comparison.py`, `check_investor_digest.py`;
  - `python3 scripts/check_owner_native.py` (full suite).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Unresolved

- **Not checked:** HTTP status mapping and the POST body against a live server, since there's no URLProtocol stub for these routes. They're covered by reading the code, and the store tests use loaders.
- **No simulator or device run:** root runs the combined simulator. The confirmation dialog, the Updates row and navigation into a listing weren't seen.
- **Unknown follow state:** if the first status read fails, the Follow control stays hidden until it succeeds, rather than guessing the saved state.

# CLAUDE-89 result: recent and historical insider transactions

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-insider-transactions-89`, at its prepared base `764ae13`. I read `AGENTS.md`, the "SEC insider transactions by issuer" section of `docs/API-CONTRACT.md`, the company Research tab and SEC listing routes, and (read only) `backend/insider_history.py`, `backend/owner_insider_recent.py` and the route handler for exact field shapes.

Not changed or used: backend, live SEC requests, paid providers, brokerage connection, signing, installation, the physical phone, or the simulator (Codex owns simulator QA and Portfolio price impact).

## Changes

- **`App/OwnerResearchModels.swift`:**
  - **Model:** new `SECInsiderHistory` (`sec-insider-history-v1`): archives, transactions, owners, filing, optional direct `document`, and optional `recent_check`.
  - **`validate(expected:now:)` rejects the whole response unless all of these hold:**
    - **Identity:** the schema, and the returned listing equals the requested one exactly (ticker, name, CIK and venue).
    - **`unavailable`:** every array is empty, `has_more` is false and there's no recent check.
    - **Archives:** 1–12, with unique quarters in descending order (`20YYq[1-4]`). Each URL is one of the two official SEC quarterly ZIP URLs for exactly that quarter. Each SHA-256 is 64 lowercase hex, and each retrieval is after the quarter ends and not in the future.
    - **Recent check:** `since` equals the latest archive's quarter end, it was checked no earlier than that, and the examined count is 0–50,000.
    - **Transactions:** at most 40, with unique IDs, strictly sorted by filing date, then transaction date, then ID, all descending.
  - **Each transaction must have:**
    - **ID:** this filing's accession plus either a numeric bulk row key or `xml-<1–9999>`.
    - **Code and form:** `P` or `S` (anything else doesn't decode); form `4` or `4/A`.
    - **Dates:** filing date not in the future; transaction date no later than filing.
    - **Filing link:** exactly this issuer and accession's `<accession>-index.htm`, checked with `SECListing.originalURL`.
    - **Values:** an as-filed security title; positive decimal shares; optional decimal price and shares afterward; optional `D` or `I` ownership.
    - **Owners:** 1–20, each with a name, distinct SEC roles only (Director, Officer, TenPercentOwner, Other) and an optional title.
    - **Original filing date:** only on a `4/A`, and no later than its filing.
  - **Filings and documents:**
    - One accession has one filing and one source.
    - Direct `xml-` rows need a `document`: an `.xml` file in the same issuer and accession folder, a 64-hex hash not shared with another accession, and read no earlier than the filing date.
    - Archive rows must not carry a document.
  - **Text helpers:** new `SECInsiderText` covers the filter, purchase or sale, SEC roles, reporters, "<price> per share as reported" with no currency, direct or indirect ownership, the Form 4/A and Rule 10b5-1 labels, the source line and the coverage lines.
- **`App/OwnerResearchAPIClient.swift`:** `listingInsider(_:)` sends a GET to `/owner/v1/listing-insider` with exactly `symbol`, `cik` and `exchange`, and validates the response. 404, 405 and 501 → nil (no source, older server, or an unconfirmed identity); 503 → an error.
- **`App/OwnerResearchStore.swift`:**
  - **Loader:** optional `listingInsider`, with a `nil` default, so existing initialisers compile unchanged.
  - **`readListingInsider(_:)`:** session-bound; a reply crossing a disconnect or session switch is dropped, and the response is revalidated.
  - **`exactListing(for:)`:** resolves a curated company through the existing SEC listing search. It accepts only exactly one listing with the same ticker and CIK, so GOOG is never read as GOOGL, and two venues aren't guessed.
- **`App/CompanyViews.swift`:**
  - **Research tab entry:** **Insider transactions** ("SEC Form 4 purchases and sales", identifier `company.insider`), for a connected, non-demo company with a CIK. It opens `CompanyInsiderTransactionsView`, which confirms the exact listing first.
  - **SEC listing entry:** the same entry after Analysts (`sec.listing.insider`), shown even when the SEC read fails.
  - **New screen:** `SECInsiderTransactionsView` (described below).
- **New:** `tests/native/sec_insider_history_check.swift` and `tests/native/check_sec_insider_history.py`.

No new Swift file was added, because the Xcode project registers files explicitly and is root-owned.

## Reader

- **When it reads:** only when the screen opens, plus pull to refresh or **Try again**. The result is keyed to the session, connection, exact listing and retry.
- **Header and scope note:** name, "TICKER · Exchange · CIK", and "Purchases and sales reported on SEC Form 4, including private transactions. Grants, option exercises and swaps aren’t included. A research record, not a trading signal."
- **Coverage** (`insider.coverage`):
  - the quarterly data sets ("Q2 2026 to Q3 2026, latest retrieved …");
  - the recently checked originals ("Original Form 4 filings since 2026-10-01 checked …"), or "Filings since … haven’t been checked yet";
  - "Some newer filings haven’t been read yet…" when `has_unread_reports`;
  - "Showing the latest 40 qualifying transactions. Older ones in these data sets aren’t shown." when `has_more`.
- **Filter:** All, Purchases and Sales, with counts (`insider.filter`).
- **Each row** (`insider.row.<id>`):
  - **Up front:** Purchase or Sale, shares, reporter names and SEC roles, then "Transaction <date> · Reported <date>".
  - **As filed:** the security title, "<price> per share as reported", shares afterward, and direct or indirect ownership.
  - **Labels:** "Amended (Form 4/A) · original filed …" and "Rule 10b5-1 plan box checked".
  - **Footnotes:** a "Footnotes qualify this row · read the filing" link when present.
  - **Links and source:** **Original Form 4** or **Form 4/A** opens the exact SEC filing index in the in-app viewer, followed by the source line (original Form 4 or SEC quarterly data set).
- **Other states:**
  - **Empty:** "No Form 4 purchases or sales were reported for this issuer in this source window."
  - **No source or `unavailable`:** "This private desk doesn’t have SEC ownership data loaded yet. Its server reads the SEC’s quarterly insider transaction data sets." plus a link about the SEC data sets. Nothing implies data exists on the device.
  - **Failure:** **Try again**.
  - **Disconnected:** connection guidance.
- **Unchanged:** there are no mock identities in the connected reader, and demo mode doesn't show the entry.

## Checks

- **`python3 tests/native/check_sec_insider_history.py`: passed.** It covers:
  - **One good page:** two direct XML rows from one accession and one archived Form 4/A row. Filter counts are 3/2/1. All labels are checked, including no guessed currency and the as-filed security title. The filing link is bound to the index page.
  - **Coverage:** full, unread, archive-only (not yet checked) and has-more wording.
  - **Valid edge cases:** an empty `available` page, `unavailable`, a full page of 40 and 12 archives.
  - **51 rejections:**
    - **Listing and schema:** another ticker, CIK, venue or name; the schema.
    - **Status and archives:** `unavailable` with rows; `available` without archives; 13 archives; a duplicate or unordered archive; an unofficial archive URL or one for another quarter; a bad archive hash; an archive read before its quarter ended or in the future.
    - **Page and IDs:** 41 rows; a duplicate or unordered row; a row ID for another accession; a bad ID; `xml-0`.
    - **Codes and dates:** a grant code; Form 5; traded after filing; a future filing.
    - **Filing links:** another issuer's link; the primary document instead of the index.
    - **Values:** zero, negative or exponent shares; a "$" price; an unknown ownership value.
    - **Owners and titles:** none, 21, an unknown role, a blank owner name, a blank security title.
    - **Original dates:** on a Form 4, or after filing.
    - **Documents:** a direct row without one; an archived row with one; another accession's folder; not XML; a bad hash; read before filing; two filings sharing a hash; one accession with two documents or two filings.
    - **Recent check:** for another quarter; checked before its window; a negative examined count.
  - **Client, through a stub URL transport:** the exact GET query; another venue rejected; 404 → nil; 503 throws.
  - **Store:**
    - nothing read while disconnected;
    - a response for another listing refused;
    - an older server;
    - stale reads across a disconnect and a session switch discarded;
    - `exactListing`: picks GOOG over GOOGL, and refuses the other class only, another issuer, and two venues.
- **Mutation sanity:** all 16 mutations made the check fail at runtime, with no compile errors. Both files were restored and compared with `cmp`. The mutations:
  - listing identity by ID only (dropping the name);
  - 41 rows; 13 archives; an unofficial archive;
  - unordered rows; an unbound row ID; any filing document;
  - a direct row without a document; an archived row with one;
  - a shared hash; an inconsistent filing; an unbound check window;
  - traded after filing; a guessed "$" price;
  - a stale store read; guessing among ambiguous listings.
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **Also passed:** `check_sec_listing_analyst.py`, `check_sec_listing_watch.py`, `check_sec_listing_profile.py`, `check_company_display_name.py`, `check_sec_peer_comparison.py`, and `check_owner_http.py` (with `PYTHONPATH=.`).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Unverified

- **On screen:** nothing was run in the simulator or on a device. The Research row, listing entry, filter, row layout, footnote and original links, and coverage lines haven't been seen.
- **Live data:** I didn't use a live private SEC response; all bytes are authored to the backend's shapes.
- **Curated resolution:** this depends on the SEC listing search returning the curated ticker. If the search can't confirm exactly one listing, the screen says so rather than guessing.
- **Missing filing date:** `Filing.originalFilingDate` is validated only when present. A `4/A` without it shows "Amended (Form 4/A)".

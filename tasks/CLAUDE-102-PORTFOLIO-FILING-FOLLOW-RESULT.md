# CLAUDE-102 result: Follow portfolio filings

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-filing-follow-102`, from `21536dc`. Not pushed. No live provider, paid call or change to anyone's real watch.

Not changed: backend, transport, `OwnerResearchStore`, `OwnerResearchModels`, `UpdatesViews`, portfolio value, positions or routes.

## Changes (`App/PortfolioPositions.swift`)

- **`PortfolioFilingFollow`** (Foundation, the `PORTFOLIO FILING FOLLOW` block):
  - **Curated companies:** `searchSECListings(symbol)` must return exactly one valid listing with the exact symbol and the known CIK. A different CIK, two venues, or none means the row isn't identified. An unavailable search can be checked again; a desk without the route is labelled as an older service.
  - **Wider holdings:** `readHeldSECFilings` in the existing `LinkedAccountPricing.batches` sizes. An `available` listing on the same venue counts, matching the issuer CIK the holding carried when it's known. `unconfirmed` rows and mismatched issuers aren't identified; `unavailable` and missing rows can be checked again.
  - **Plan:** one row per exact ticker + CIK + venue, marked when the whole watch already follows it. Room is `SECListingWatchReceipt.listingLimit` minus the whole watch's current count.
  - **Submission:** only explicitly selected, not-yet-followed rows within the room; otherwise nothing is sent.
  - **Coverage text:** "Identified X of Y holdings as exact SEC listings.", then separate lines for unmatched, older-service and unchecked rows.
  - **Distinct failures:** older service (`unsupported`), capacity (`limitReached`), retry (`unavailable` or any other error) and `mismatch`.
- **`PortfolioFilingFollowEntry`, "Follow portfolio filings":**
  - **Manual book:** beside What changed and Portfolio updates, for the open book or All portfolios. Not shown for Sample or demo.
  - **Linked accounts:** beside What changed, for the selected accounts. Not shown for the fictional sample (`sample == nil`).
  - **Scope:** both reuse the same `PortfolioChangesScope` as What changed. No other copy of account or manual positions is stored.
- **The picker sheet:**
  - **Read order:** `readListingWatch()` first, then the lookups.
  - **Rows:** each shows the name, ticker, exchange and CIK. Already-followed rows show "Following" and can't be selected; other toggles stop at the remaining room.
  - **Follow:** one `followSECListings` call with the selection. The returned watch re-marks the rows.
  - **Success:** "See followed filings" (`FollowedListingFilingsView`) and "Open Updates".
  - **Capacity:** after a capacity answer, the watch is reread so the room is the desk's.
  - **Session switch:** closes the sheet and clears its state and selection.
- **Privacy:** the batch body is root's existing `followSECListings` encoder, with only symbol, CIK and exchange. Nothing from accounts is passed to it.
- **New:** `tests/native/portfolio_filing_follow_check.swift` and `tests/native/check_portfolio_filing_follow.py`.

## What ran

- **`python3 tests/native/check_portfolio_filing_follow.py`: passed**, using authored receipts only. It covers:
  - **Curated:** the exact symbol and CIK; GOOGL versus GOOG; an identical duplicate; a wrong CIK; two venues; empty, unavailable and older-service results.
  - **Wider:** with and without an expected issuer; an issuer mismatch; a dotted symbol; missing, unconfirmed, unavailable and older-service rows.
  - **Plan:** deduplication and order; separate venues; followed marking; counts; the room (18 of 20 followed, then full).
  - **Submission:** an empty selection, followed-only, a mix, beyond the room, and a full watch.
  - **Text and errors:** exact coverage and room text, and four distinct failure messages.
- **Mutation check:** dropping the CIK match failed the check ("a different CIK isn't the company"). The file was restored and confirmed with `cmp`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` found zero errors or warnings.
- **Not run:**
  - **Consolidated suites and simulator:** root's. To check:
    - Follow portfolio filings in a manual book and in selected linked accounts;
    - absent for Sample and for the linked sample;
    - followed rows marked, and toggles stopping at the room;
    - success leading to Followed stock filings;
    - capacity and retry text;
    - a session switch closing the sheet;
    - large text.

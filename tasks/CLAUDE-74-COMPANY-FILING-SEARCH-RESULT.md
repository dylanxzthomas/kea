# CLAUDE-74 result: find a filing quickly in Company Sources

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-company-filing-search-74` at `91edd1e`.

Not changed or used: external calls, backend, model requests, packaging, signing, installation, or any broad UI rewrite.

## Files

- **`App/CompanyFilingBrowser.swift`:**
  - Foundation: `CompanyFilingIndex.Query`, `parse(_:)`, `accession(in:)`, `words(_:)`, `matches(_:_:)` and `search(_:category:form:order:)`.
  - View: a `.searchable` field, a match count and a zero-result state.
- **`tests/native/company_filing_browser_check.swift`:** a new search section. Earlier assertions are unchanged, and the check runs in `scripts/check_owner_native.py`.
- **`tests/native/check_filing_search_static.py`** (new): static checks on the SwiftUI wiring.

## Behavior (Company → Sources → Browse all filings)

### Search field

- A standard search field with the prompt "Accession, form or filing date".
- It searches only the browser's retained, verified, issuer-bound entries. Withheld (conflicting) filings and other issuers' filings are never searchable, and typing triggers no reads.

### What can be searched

- **Accession:**
  - formatted (`0001046179-26-000041`), compact (`000104617926000041`), or pasted inside a filing ID (`sec:<CIK>:<accession>`) or an SEC archive URL;
  - matches exactly one canonical accession for this issuer;
  - 17 digits, or digits that don't form an accession, aren't treated as one.
- **Filing date:** `YYYY-MM-DD`, `YYYY-MM` or `YYYY`, matched as a prefix of the filing date. An invalid date such as `2026-02-30` is treated as words.
- **Words:**
  - Matched case-, accent- and width-insensitively against the form and its filing or notice kind. "6-K", "6k", "20-F", "424b4", "s1a", "S-1", "prospectus", "foreign issuer", "earnings release" and "annual" all work.
  - Every word must begin a word of the form or kind, or the compact form.
  - Category names aren't searched; the chips choose categories.

### Filters and order

- Search applies after the existing category chips, form chips and Newest/Oldest order. A count shows "N matches", plus " in <category>, Form X" when filtered.
- Each result row is the existing row: title, filing date and accession, plus the **original SEC document** and **All documents in this filing** links. The exact issuer identity and sheet-based source opening are unchanged.

### Zero results

- "No checked filings match accession … / filings dated … / “query”", including the active filters.
- **Search all types** appears when other filing types would match.
- **Clear search** is always offered.
- Otherwise it says search covers the checked filings, and points to the full SEC index link that stays at the bottom.

### Query persistence

- The query is the browser's own state. Opening a filing presents a full-screen sheet over the list, so dismissing it returns to the same query and results.
- Changing company or private session resets the list and filters, not the typed text. Only **Clear search** or editing changes it.

## Checks

- **`scripts/check_owner_native.py`: passed**, including `company_filing_browser`. The search cases cover:
  - **Parsing:**
    - formatted, compact, spaced, filing-ID and archive-URL accessions;
    - a 17-digit non-accession;
    - day, month and year filing-date queries;
    - invalid dates falling back to words;
    - empty and punctuation-only queries.
  - **Exact accession:**
    - opens one filing with its primary document and index;
    - a withheld conflicting filing isn't found;
    - another issuer's accession doesn't match.
  - **Dates:** a day, a month (including that "2026-10" doesn't match 2026-11-10), a year, and a year with no filings.
  - **Words:**
    - hyphenated and compact forms, "annual", "foreign issuer";
    - accent-insensitive matching;
    - 424B4 and "prospectus" (424B4 and FWP only);
    - S-1 versus s1a;
    - "earnings release", and no match for "quarterly".
  - **Filters:** combined with categories, form chips and oldest-first order; an empty query equals the unsearched list.
- **`python3 tests/native/check_filing_search_static.py`: passed.**
  - The query is `@State`, and only Clear search resets it.
  - The company/session task doesn't touch it.
  - Rows open originals via `CompactSECFilingLink` (a sheet), not navigation.
  - No `onChange` or task runs on the query.
  - Search runs over the index with the current filters.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - breaking compact-accession parsing;
  - loose date matching. This one first survived, so I added the month case above;
  - dropping compact-form matching;
  - ignoring filters.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.

## Limits

- **Search fields:** it covers only the browser's checked list (monitor receipt plus explicit checks). It doesn't search filing contents, older filings beyond those receipts, or period-of-report dates, which the metadata doesn't carry; dates are filing dates.
- **Not run:** simulator or device. The search bar placement, keyboard, and keeping the query across the full-screen source sheet weren't observed on screen; the last of these is reasoned from the state ownership and checked statically.
- **Suggested walk:**
  1. TSM → Sources → Browse all filings.
  2. Paste an accession, then open and dismiss the document. The query and the single result remain.
  3. Type `6k` with Material updates selected.
  4. Type `2026-10`.
  5. Type `424b4` with the Annual chip selected; tap **Search all types**.
  6. **Clear search**.

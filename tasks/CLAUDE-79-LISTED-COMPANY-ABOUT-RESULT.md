# CLAUDE-79 result: a consistent About section for wider SEC listings

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-company-about-79` from `257e2d7`. I read `AGENTS.md` first.

Not changed or used: backend, docs, deployment, unrelated routes, payments, provider access, device builds or installation.

## Files

- **`App/OwnerResearchModels.swift`** (`SECListingDetailReceipt` only):
  - **New field:** optional `companyProfile` (`company_profile`), held in `LossyCompanyProfile`.
  - **New types:** `CompanyProfile` (with `Industry` and `FormerName`).
  - **New method:** `validatedProfile(now:)`.
  - **Other:** `Filing` is now `Equatable`. Existing validation and memberwise construction are unchanged.
- **`App/CompanyViews.swift`:**
  - an About section and Financials / Compare / Filings jump links at the top of `SECListingReader`;
  - a new marked `FOUNDATION SEC LISTING ABOUT` block with display-text helpers.
- **New:** `tests/native/sec_listing_profile_check.swift` and `tests/native/check_sec_listing_profile.py`.

## Compatibility and validation

### Missing or malformed profiles

- `company_profile` may be absent, `null` or unreadable (wrong types). In each case the receipt still decodes and validates exactly as before, and financials and filings show; there is simply no profile.

### Validation rules

`validatedProfile(now:)` returns the profile only when every field passes. Otherwise it returns nil, again without affecting the receipt.

- **Industry:** `null`, or a four-digit `code` and a non-blank `name` of up to 160 characters with no control characters.
- **Former names:**
  - at most 8, with no duplicate name and date pair;
  - each name non-blank, up to 200 characters, with no control characters;
  - `from` and `to` are `null` or real `YYYY-MM-DD` dates no later than the retrieval time, and `from` ≤ `to`.
- **Business report:**
  - `null`, or an original `10-K`, `20-F` or `40-F` (amendments and other forms are rejected);
  - filed no later than the retrieval time;
  - its `document_url` must be in this exact issuer's archive folder for this exact accession (`SECListing.originalURL`).
- **Retrieval time:** the profile inherits `filings_retrieved_at`, so without one (or with one in the future) no profile is shown.

## Behavior (an SEC listing opened from Companies search or a brokerage holding)

### About section

A compact About section sits under the name and "TICKER · Exchange · CIK", in Kea's company structure:

- **Header:** "About · From SEC EDGAR company records", then "Checked <time>".
- **Business and revenue model:** this explains where the annual report describes the business:
  - 10-K: Item 1 (Business);
  - 20-F: Item 4 (Information on the Company);
  - 40-F: its annual information form.

  It's followed by a **Business and revenue model · 10-K filed <date>** link to the original document. With no report, it says none was found and points to the filings below.
- **SEC industry classification:** e.g. "Semiconductors & Related Devices · SIC 3674". It's labelled as the SEC's filing classification, explicitly *not* a description of how the company earns money. If missing, it says the SEC record has none.
- **Former registered names (N):** collapsed by default and scoped as "Names this issuer previously used with the SEC, with the dates EDGAR reports". Each shows "From … to …", "Until …", "From …", or "Dates not reported".
- **Gap note:** "Products, platforms and segments aren't summarized here. The original annual report describes them."
- **No profile:** "The SEC company profile isn't available from this private desk yet. Annual financials and filings below are unaffected."

### No generated content

There's no AI-written profile. The classification is never presented as a business description.

### Jump links

**Financials · Compare · Filings** scroll to the existing Annual financials, the CLAUDE-78 peer comparison, and Recent SEC filings. Those sections are unchanged.

## Checks

- **Compatibility check: `python3 tests/native/check_sec_listing_profile.py` passed.**
  - Every case also confirms that the receipt itself validates, with financials and filings intact.
  - **Absent, null and unreadable profiles:** a string, a numeric industry code, null former names.
  - **Valid profiles:** a full profile; a sparse one with null or empty parts; 20-F and 40-F reports.
  - **17 constraint violations, each dropping only the profile:**
    - industry code length and characters, and name length and blankness;
    - more than 8 former names, a long name, control characters, an invalid date, reversed dates, a future date, duplicates;
    - report forms 10-K/A and 8-K;
    - another issuer's folder, a mismatched accession, filed after retrieval, a non-HTTPS URL.
  - **Also covered:** a missing retrieval time; memberwise construction without a profile; the report-section and former-name date text.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - strict decoding, where a malformed profile fails the whole receipt;
  - accepting amended or other forms;
  - skipping the issuer-bound URL check;
  - skipping the from ≤ to check.
- **Other checks passed:**
  - `python3 scripts/check_owner_native.py` (full suite, including `owner_api` with its listing cases);
  - `check_sec_peer_comparison.py`, `check_company_comparison.py` and `check_company_display_name.py`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Limits

- **Live data:** depends on root's backend emitting `company_profile`. Until then, every listing shows the "isn't available yet" note, and nothing else changes.
- **Not run:** simulator or device, so the section's layout, the disclosure, and jump-link scrolling weren't seen.
- **No product or segment details:** these come only from the linked original report. The app doesn't summarize them.

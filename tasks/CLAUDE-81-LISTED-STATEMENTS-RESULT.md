# CLAUDE-81 result: statements, valuation route and business passages for wider listings

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-statements-81` at `ee53bab`. I read `AGENTS.md` and `docs/API-CONTRACT.md` (listing sections) first.

Not changed or used: payments, provider calls, signing, installation or backend.

## Files

- **`App/OwnerResearchModels.swift`** (`SECListingDetailReceipt`):
  - **Statements:** new optional `balanceSheets` and `cashFlowStatements`, behind `LossyStatements`, reusing the `OwnerFinancialHistory` statement shapes. New `validatedBalanceSheets(now:)`, `validatedCashFlows(now:)`, `cashFlowMonths(start:end:interim:)` and `dcfReference(now:)`.
  - **Passages:** on `CompanyProfile`, new optional `businessPassages` (`LossyPassages`), new `BusinessPassages` type, and new `validatedPassages(now:)`.
- **`App/CompanyViews.swift`:**
  - **Statements:** new `SECListingStatements`, under Financials after the revenue-first chart.
  - **Valuation:** a **Discounted cash flow** route.
  - **About:** quoted passages.
  - **Text helpers:** `SECListingStatementText` in the `FOUNDATION SEC LISTING SERIES` block.
- **`App/CompanyValuationViews.swift`:** `CompanyDiscountedCashFlowView` changed from `private` to internal so it can be reused. No other change.
- **New:** `tests/native/sec_listing_statements_check.swift` and `tests/native/check_sec_listing_statements.py`.

## Contract handling

### Missing or malformed sections

Each of `balance_sheets`, `cash_flow_statements` and `business_passages` may be absent, `null` or unreadable. The receipt and the profile still decode and validate as before, and each section is independent. The annual, quarterly and About paths are never affected.

### Statement validation

- **Caps:** at most 5 annual and 12 interim reports, and `financials_retrieved_at` is required. Otherwise the section is empty.
- **Each report must have:**
  - **Form:** an annual form (10-K, 20-F or 40-F, with amendments) or an interim one (10-Q or 10-Q/A).
  - **Currency and basis:** a three-letter uppercase currency, kept as reported; basis US GAAP or IFRS.
  - **Links:** issuer- and accession-bound SEC archive URLs, both the filing URL and any document URL.
  - **Dates:** observation or period end ≤ filed ≤ retrieval time.
  - **Values:** non-empty, known fields only, exact decimals, and non-negative outlays.
- **Cash-flow periods:** checked by their complete inclusive range. Annual is 350–380 days. Interim is 77–105 days (3 months), 168–196 (6) or 259–287 (9); other lengths are rejected.
- **Duplicates:** a period reported twice is dropped entirely. Other invalid reports are dropped individually. Reports are sorted newest first.

### Passages validation

Passages count only when all of these hold:

- schema `sec-business-passages-v1`;
- `cik` is the listing's, and `report` is exactly the validated `business_report`;
- `retrieved_at` is no earlier than the report's filing and not in the future;
- `source_sha256` is 64 lowercase hex characters;
- the business text (and any revenue text) is non-blank, at most 1,200 characters, and free of control characters other than newline.

Otherwise the passages are ignored and the rest of the profile stays readable.

## Behavior (SEC listing page)

### Financials → Statements

- **Pickers:** **Balance sheet / Cash flow**, then **Annual / Interim** where both exist.
- **Report chips:** dated chips such as "FY Jan 25, 2026", "3 mo · Apr 27, 2026", "6 mo · Jul 27, 2026".
- **Selected report:**
  - its exact heading: "As of …", "Fiscal year … – …", or "Six months … – … (year to date)";
  - each reported line in the report's own currency, with outlays labelled "(outflow)";
  - for annual cash flows, operating cash flow less capital expenditure from that same report;
  - currency, basis and accession, plus **Original 10-K / 10-Q · Filed …**.
- **Persistence:** the statement, period and report are kept per listing in scene storage across sources.
- **Missing sections:** stated independently. The other section and the figures above are unaffected.

### Discounted cash flow

- Opens the existing editable DCF, seeded only by `dcfReference`: the latest validated *annual* report with both operating cash flow and capital expenditure.
- The row says "Reference: filed cash flow for the year ended …, USD", or "No validated annual cash flow; enter your own inputs".
- The DCF takes its currency from that report. Net debt and shares stay blank; nothing is invented.
- Interim or cumulative cash flows are never used.

### About → Business and revenue model

- With valid passages, the business excerpt (and the revenue excerpt, if present) appear as quotes, e.g. "On how it earns revenue · quoted from the 10-K filed Feb 25, 2026".
- Clipped quotes end with "…" and are marked "excerpt clipped".
- They sit directly above the original report link. Without passages, the CLAUDE-79 guidance text and link remain.

## Checks

- **`python3 tests/native/check_sec_listing_statements.py`: passed.** Every case also validates the receipt, so annual stays intact. It covers:
  - **Missing sections:** absent, null and unreadable.
  - **Valid reports:** valid annual and interim balance sheets and cash flows, newest first.
  - **Decoding and labels:** snake_case field names surviving the production `ResearchJSON` decoder; 3-, 6-, 9- and 12-month labels and chips.
  - **DCF reference:** the latest annual with capital expenditure; fallback when the newest lacks it; never interim.
  - **Independence:** an unreadable cash-flow section leaves balance sheets intact.
  - **14 invalid reports, each dropped on its own:**
    - interim form in an annual list, lowercase unit, basis;
    - another issuer's folder, accession mismatch;
    - filed after retrieval, as-of after filing;
    - unknown field, bad number, empty values;
    - annual too short, negative outlay, unknown cash field, filed before period end.
  - **Rejected wholesale:** a four-month or annual-form interim; a duplicate period; more than 5 annual or 12 interim; no retrieval time.
  - **Passages:** valid, and with no revenue excerpt; 11 invalid cases (absent, unreadable, schema, issuer, other report, timestamps, hash, empty, long and control-character text), each leaving the profile readable.
  - **Memberwise construction:** still works without any of these sections.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - strict section decoding;
  - accepting 10-Q among annual forms;
  - accepting 4-month interims;
  - unbound passages;
  - an interim DCF reference.
- **Other checks passed:**
  - `check_sec_listing_series.py`, `check_sec_listing_profile.py`, `check_sec_peer_comparison.py`;
  - `check_company_comparison.py`, `check_company_display_name.py`;
  - `python3 scripts/check_owner_native.py` (full suite, including the existing valuation checks).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Limits

- **Live data:** depends on root's backend emitting these sections. Without them the page reads "As-filed statements aren't available…" and the DCF row says to enter your own inputs.
- **Not run:** simulator or device, so the pickers, chips, quote styling and DCF navigation from the listing page weren't seen.
- **DCF fallback read:** the DCF's own fallback history read only applies to companies registered with the private desk. For other listings it quietly finds nothing, so the listing's validated reference is the only seed.

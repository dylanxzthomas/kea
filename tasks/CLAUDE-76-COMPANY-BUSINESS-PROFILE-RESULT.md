# CLAUDE-76 result: one clear business profile for every covered company

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-business-model-76` at `8bb0cb5`.

Not changed or used: portfolio, Today, archive, external integrations or other agents' files; network or fetching; builds or simulator.

## Files

- **`App/CompanyAbout.swift`:**
  - `CompanyAboutProfile` is now a Foundation model with a fixed structure;
  - `CompanyAboutSection` (SwiftUI, behind `canImport(UIKit)`) renders it;
  - `CompanyRevenueMixReader` is unchanged.
- **New:** `tests/native/company_about_check.swift` and `tests/native/check_company_about.py` (source checks).

## Behavior (Company → Overview → About)

Every covered listing now shows the same sections, in this order:

### Sections

1. **What it does:** one plain sentence.
2. **How it makes money:** one or two lines on how the business earns revenue, as its filing describes it (segments, revenue model, main source).
   - **Revenue breakdown** (the existing sourced quantitative figures) stays here, for issuers that support it.
3. **Operations** (when present): operating facts such as manufacturing partners, Azure, Reality Labs, Powerwall/Megapack, Broadcom software, or Kirkland Signature.
4. **Listing:** "Ticker and SEC issuer: GOOG · CIK 0001652044", plus market and listing facts.
   - Examples: the TSMC ADS ratio, Anthropic's Nasdaq Class A, AMD on Nasdaq, Alphabet share-class voting.
   - These are kept apart from operating facts.
5. **Attribution:** a dated line, e.g. "From the NVIDIA FY2026 annual report, fiscal year ended Jan 25, 2026." or "…quarter ended Sep 26, 2026." (or "From the Anthropic final IPO prospectus."), followed by the existing original-filing link.

### Coverage and identity

- 13 listings: NVDA, AAPL, GOOG, GOOGL, TSM, ANT, MSFT, AMZN, META, TSLA, AMD, AVGO and COST.
- A profile is shown only when the listing's ticker *and* CIK match. GOOG and GOOGL share the issuer text, each with its own share-class fact.

### Content sources

- **No new claims:** every line is a restructuring of the existing vetted profile content tied to its cited filing.
- **New wording, all restating existing facts:**
  - "Reports revenue in N segments: …" restates the existing segment facts.
  - TSMC's "dedicated semiconductor foundry: it makes chips that customers design, rather than selling chips of its own design" defines the existing "Dedicated semiconductor foundry" fact.
  - Costco "reports membership fees separately from net sales" restates "Fees are reported separately".
- **Period dates** come from each cited filing's own document date (e.g. `nvda-20260125.htm`), which the check verifies.

### Background and history: intentionally not shown

- No company history or dated background claim was added. The cited filings aren't available offline here and couldn't be re-read to support one, and the existing vetted profiles contain none.
- Following the task's rule to skip unsupported claims, nothing is written instead of inventing an issuer history. The dated attribution line is the only date shown.
- **Follow-up:** adding a "Background" section needs someone to read each filing's Item 1 (or the prospectus business section) and supply dated, quoted facts. The structure accepts a new section without other changes.

## Checks

- **`python3 tests/native/check_company_about.py`: passed.** It compiles `App/ResearchModels.swift` with the Foundation part of `App/CompanyAbout.swift`. It covers:
  - **Coverage and identity:**
    - NVDA, AAPL, GOOG, TSM and ANT have profiles;
    - every profile belongs to a directory listing with its exact CIK, and a wrong CIK gets none.
  - **Sections:** consistent, non-empty sections.
  - **No figures or years in the profile text:** no currency symbols, amounts, percentages, decimals, grouped digits or four-digit years. Product names like "Microsoft 365" are allowed.
  - **Listing facts:** no listing or exchange wording inside operations.
  - **Sources:** each source is an SEC archive document under the issuer's own CIK. Its period end is a real date matching the filing document's date, and a prospectus has no period.
  - **Attribution text:** NVIDIA annual, AMD quarterly and the Anthropic prospectus.
  - **Share classes:** GOOG and GOOGL share an issuer with different share-class facts; TSMC's ADS fact sits only in Listing.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - ignoring the CIK in lookup;
  - moving a listing fact into operations;
  - a wrong period date;
  - adding a year to a revenue line.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.
- **No build or simulator run.** Disk is low (about 2.6 GB free after I removed my own earlier scratch builds).

## Limits

- No company history or "current focus" narrative beyond what the existing sourced facts state (see above).
- The profiles' accuracy rests on the existing vetted text. This task didn't re-verify it against the live filings, which weren't fetched.
- The About section's layout and large-text wrapping weren't seen on a device.

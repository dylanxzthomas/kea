# CLAUDE-78 result: compare listed stocks using reported financials

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-sec-peer-comparison-78` at `a168bdb`. I read `AGENTS.md` and the current `SECListing`, `SECListingSearchReceipt` and `SECListingDetailReceipt` classes first.

Not used: new providers, quotes, consensus, model spend, signing, installation or API activation. The backend is untouched.

## Files

- **`App/CompanyViews.swift`:**
  - **Model:** new marked Foundation block `FOUNDATION SEC PEER COMPARISON`, containing `SECPeerComparison` and `SECPeerSelection`.
  - **View:** new `SECPeerComparisonSection`, inserted in the expanded SEC reader between Annual financials and Recent SEC filings. The existing figures and filings routes are unchanged.
- **New:** `tests/native/sec_peer_comparison_check.swift` and `tests/native/check_sec_peer_comparison.py`.

## Behavior (Companies → search → an SEC listing)

### Choosing a peer

- **Compare with another stock:** a search field uses the authenticated listing search (`owner.searchSECListings`, the same 96-character rule and debounce as Companies). Results show ticker, exchange and name.
- **Rejected peers:** the same listing ("This is the stock you're reading.") and any listing of the same SEC issuer, such as another share class or exchange ("Same SEC issuer…, so it isn't a peer."). These appear disabled with the reason.
- **Loading the peer:** the chosen peer's verified annual figures are read with `owner.readSECListing`, using its exact ticker, exchange and CIK.

### Comparison

- **Header:** "NVDA vs AMD · Nasdaq", with **Change peer**.
- **Metrics:** only metrics both receipts report, in the order Revenue, Operating income, Net income, Operating cash flow, Diluted EPS. A menu appears when more than one is shared, and revenue is the default. Coverage notes list metrics only one company reports, and say when there are none in common or a receipt's financials are unavailable.
- **Chart:**
  - Each company is plotted on its own real fiscal-year-end dates, labelled month and year, in Kea's focus and caution colours.
  - Touch selection highlights the matching year rows.
  - The chart is hidden from VoiceOver because the rows carry everything.
- **Fiscal-year rows:** each company's years are paired by nearest close (within half a year), most recent first. Each side shows ticker, exact start–end dates, basis, value and its original filing link.
  - **Comparable**, only when the closes are within 7 days, the periods last about as long (±7 days), and unit and accounting basis match: "NVDA higher by USD 300", or "Equal".
  - **Otherwise, nothing is computed across the two.** The row shows the reason with the actual dates: different fiscal closes (e.g. Jan 26, 2025 vs Dec 28, 2024), different lengths, different accounting bases (US GAAP vs IFRS), or different units. A year only one company reports is marked "AMD has no fiscal year near this one…".
- **No market data:** no quotes, consensus or invented values. There's no ranking beyond a comparable pair's difference.

### Persistence

- The chosen peer is stored per first listing in scene storage (`kea.secPeerComparison.v1`). Opening and dismissing an original source keeps the first stock and peer, and so does returning to the reader.
- A stored peer that would now be rejected (same issuer) is ignored.

## Checks

- **Focused regression: `python3 tests/native/check_sec_peer_comparison.py` passed.** The cases are:
  - **Rejections:** same listing; same issuer as another class (GOOG/GOOGL) or on another exchange; an invalid listing.
  - **Shared metrics:** revenue first, others in order.
  - **Comparable pairs:**
    - same-close years compared, with difference and higher;
    - equal values give no "higher";
    - a 52/53-week close within a week counts as the same year.
  - **Not compared:**
    - different fiscal closes, with both actual dates in the explanation;
    - US GAAP vs IFRS;
    - USD vs per-share units;
    - a six-month transition period.
  - **Partial coverage:** rows that only one company reports, explained.
  - **Persistence:** stored peers round-trip, same-issuer peers are dropped, and corrupt storage gives an empty selection.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - allowing same-issuer aliases;
  - comparing different closes;
  - ignoring the basis;
  - using a stored same-issuer peer.
- **Other comparison-lane checks** (which also compile `CompanyViews.swift` blocks) passed:
  - `check_company_comparison.py`
  - `check_screener_scope.py`
  - `check_saved_comparisons.py`
  - `check_company_display_name.py`
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

### Full native source check: a problem outside this task

`python3 scripts/check_owner_native.py` fails at the `investor_digest` entry, with exactly the same files as the base `a168bdb`.

- **Cause:**
  - The suite's `FEATURE_SOURCES["investor_digest"]` (registered in `7dd929d`) compiles `InvestorDigestViews.swift` with `ResearchSamples.swift` only.
  - The CLAUDE-77 briefing script uses `ResearchCompany.displayName`, which lives in the `FOUNDATION COMPANY DISPLAY NAME` block of `CompanyViews.swift`.
- **This task touches neither file.** Every other suite check passes: I ran all 26 the same way, excluding `investor_digest`.
- **The digest check itself passes** through `tests/native/check_investor_digest.py`, which adds that block.
- **Suggested integration fix (root):** either compile the display-name block for `investor_digest` in `check_owner_native.py` (as `check_investor_digest.py` does), or move `displayName` into a Foundation file listed in `SOURCES`.

## Limits

- **Not run:** simulator or device, so the section's layout at phone size, chart touch selection and colours in light and dark weren't seen.
- **Live data:** depends on the listing detail receipts. They hold up to five annual years per metric, and only the metrics the backend validated (USD or USD/shares, US GAAP or IFRS).
- **Peers:** only SEC listings found by the authenticated search can be chosen; curated companies are reached through Companies as before.

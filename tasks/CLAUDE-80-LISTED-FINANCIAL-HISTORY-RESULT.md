# CLAUDE-80 result: interactive financial history for wider SEC listings

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-listed-financial-history-80` from `b2bdcf1`. I read `AGENTS.md` first.

Not changed or used: backend, live checks, paid providers, signing, installation or unrelated views.

## Files

- **`App/OwnerResearchModels.swift`** (`SECListingDetailReceipt`):
  - new optional `quarterlyMetrics` (`quarterly_metrics`) behind `LossyMetrics`;
  - new `validatedQuarterlyMetrics(now:)`.
  - Existing annual validation and memberwise construction are unchanged.
- **`App/CompanyViews.swift`:**
  - new marked Foundation block `FOUNDATION SEC LISTING SERIES` (`SECListingSeries`);
  - new `SECListingFinancials` view, replacing the reader's static annual list;
  - About, Filings, the peer comparison and the jump links are unchanged.
- **New:** `tests/native/sec_listing_series_check.swift` and `tests/native/check_sec_listing_series.py`.

## Contract handling

### Missing or malformed quarterly data

- `quarterly_metrics` may be absent, `null` or unreadable. The receipt still decodes and validates exactly as before, and Annual works.

### Validation rules

`validatedQuarterlyMetrics(now:)` checks each series separately; an invalid series is left out on its own. A series must meet all of these:

- **Identity:** a supported id with its exact label; unit `USD`, or `USD/shares` for diluted EPS; basis `US GAAP` or `IFRS`.
- **Size and uniqueness:** 1–12 points, with unique period starts and ends.
- **Each point:**
  - real dates, with an inclusive span of 77–105 days;
  - form `10-Q` or `10-Q/A`;
  - filed on or after the period end and no later than `financials_retrieved_at`;
  - an exact decimal value;
  - an issuer- and accession-bound SEC archive URL.

### Rejected as a whole

- A metric id that appears twice is ambiguous, so both copies are dropped.
- More than five series, or no `financials_retrieved_at`, means no quarterly data at all.
- Missing quarters remain gaps.

## Behavior (SEC listing page → Financials)

### Controls

- **Annual / Quarterly** segmented control, shown only when validated quarterly series exist. Otherwise a note says quarterly figures aren't available and Annual is shown.
- **Metric menu:** Revenue first, then Operating income, Net income, Operating cash flow and Diluted EPS, whichever that period reports.

### Chart

- Bars on real period-end dates (month and year), in Kea's colours and axes.
- Tapping or dragging selects the nearest reported period; the selected bar uses the focus colour.
- Gaps appear where quarters are missing.
- The chart is hidden from VoiceOver because the panel and rows carry everything.

### Selected figure

The latest period is shown by default. The panel shows:

- the compact value, e.g. "USD 57.01B" or "USD 2.31 per diluted share";
- "Quarter Jul 28, 2026 – Oct 26, 2026" or "Fiscal year …";
- the unit, the accounting basis and the exact reported digits;
- **Original 10-Q · Filed …**, the issuer-bound document.

### Quarterly note

"Only standalone quarters from 10-Q reports are shown. Fourth quarters usually appear only in annual reports, so they and any missing quarters are gaps."

### Full rows

**All N quarters / fiscal years** is collapsed by default (progressive disclosure). Each row shows exact dates and value, selects that period above, and has its own original filing link.

### Persistence

- The period and metric are saved per listing (scene storage `kea.secListingSeries.v1`). Opening and dismissing sources, and returning to the page, keeps them.
- If the saved choice no longer applies, it falls back: to Annual when quarterly is absent, and to revenue or the first metric when the saved metric isn't reported for that period.

### Unchanged

The peer comparison stays annual.

## Checks

- **Regression: `python3 tests/native/check_sec_listing_series.py` passed.** Every receipt also passes the existing receipt validation, with annual intact. It covers:
  - **Older servers:** absent, null, unreadable or partial quarterly data, with Annual chosen even when Quarterly was saved.
  - **Valid series:** revenue (10-Q and 10-Q/A) and EPS; revenue-first order; the saved period and metric; fallback to revenue; chronological order; nearest-touch selection; value and unit text.
  - **16 invalid series, each dropped on its own while revenue stays:**
    - annual or 8-K form;
    - too long or too short;
    - filed before the period end or after retrieval;
    - another issuer's folder or another accession;
    - a malformed value; a duplicate period;
    - wrong label, unit or basis; an unsupported id;
    - an empty series, or 13 points.
  - **Also covered:** a duplicate metric id dropping both copies; the more-than-five limit; a missing retrieval time; twelve quarters with gaps; selection persistence and corrupt storage; memberwise construction without quarterly data.
- **Mutation sanity:** each of these made the check fail, and both files were restored afterwards:
  - strict decoding;
  - accepting annual or 8-K forms;
  - a loose duration range;
  - allowing duplicate ids;
  - no fallback to Annual.
- **Other checks passed:**
  - `check_sec_listing_profile.py`, `check_sec_peer_comparison.py`, `check_company_comparison.py`, `check_company_display_name.py`;
  - `python3 scripts/check_owner_native.py` (full suite).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Limits

- **Live data:** quarterly appears only once root's backend emits `quarterly_metrics`. Until then the page shows Annual with the "quarterly isn't available" note.
- **Not run:** simulator or device, so chart touch selection, the segmented control and large-text layout weren't seen.
- **Annual values:** these come from the existing receipt, which carries up to five years.

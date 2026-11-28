# CLAUDE-124 result: company revenue breakdown

Run by Claude Opus 5.5 on included allowance, November 27, 2026, in `/Users/dylanszeto/Projects/kea-claude-revenue-breakdown-124` on `claude/kea-revenue-breakdown-124` from `f6014ac`. No paid model calls, deployment, merge or integration-branch edit.

## What changed

`App/CompanyAbout.swift` now builds the Revenue breakdown from `CompanyRevenueBreakdown`, a Foundation-only plan:

- Each filed report kind maps to one dimension: Products, Segments, Markets, Revenue sources or Regions. The mapping is an exhaustive switch, so any new report kind must be assigned a dimension.
- A dimension appears for a period only when that period's own report has it. A report whose cadence doesn't match its slot is dropped. The old `annual ?? quarterly` fallback is gone.
- The default is the quarter when Kea has one, with the first available dimension. A chosen dimension is kept across periods. When the other period lacks it, the reader shows that period's first dimension, names the report that has the chosen one (for example "Q1 FY2027 · quarter ended Sep 30, 2026") and offers a button to open it.
- With one cadence only, the reader says "Kea has this breakdown for the annual (or quarterly) report only."
- Each choice renders one report through the existing `RevenueMixSection`, so its dates, unit and original link come from the same filing. Bundled and connected reports keep their "Included SEC figures" marking.
- Controls use Kea's `TextTabs` for the period and `FilterChip`s for the dimension. Both readers, including TSMC, use a Kea header with a mono kicker, the company name and a round close control. The sheet has a canvas background, a 28-point corner radius and a visible grabber. The stock navigation bar and Done button are gone. TSMC's content and data are unchanged.

## Checks actually run

- `python3 tests/native/check_company_revenue_breakdown.py` (new) passed. It uses the bundled receipts:
  - Apple: products and regions in both periods, each from its own exhibit or 10-K.
  - Microsoft: products only in the Q1 FY2027 10-Q, segments in both periods. The FY2027 segment table is labeled Segments.
  - Meta: segments only.
  - Limited coverage: Spotify is quarterly-only and Micron is annual-only.
  - Cross-cadence reports are rejected, each issuer's evidence stays with that issuer, and TSMC support is unchanged.
- A mutation run that classed Microsoft's FY2027 segments as Products failed the new check as expected. The file was then restored.
- `python3 tests/native/check_company_about.py` passed. Its runner now compiles the shared sources, because CompanyAbout.swift uses the revenue-mix model.
- `python3 tests/native/check_company_revenue_mix.py` passed.
- `xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.0-simulator` over `App/*.swift` reported no errors.

## Not run

- No simulator or UI-tap check: the disk had about 0.2–0.7 GB free, below the ~1.5 GB a simulator build needs here. The new layout has not been seen on screen or on a device.

## Data limits

- Microsoft product categories are bundled for Q1 FY2027 only. Apple regions are bundled for Q4 FY2026 and FY2026 only.
- Spotify has no bundled annual breakdown. Micron and Autodesk have no bundled quarterly breakdown.
- The other covered issuers each have one dimension per period, so they show no dimension chips.

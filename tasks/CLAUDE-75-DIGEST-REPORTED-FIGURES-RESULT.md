# CLAUDE-75 result: reported figures in the watchlist and portfolio digest

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-digest-reported-figures-75` from `bb1d953`.

Not changed or used: Today, backend, new data calls or model calls, paid usage, builds or simulator.

## Files

- **`App/InvestorDigestViews.swift`:**
  - new Foundation `DigestReportedFigures`;
  - `InvestorDigest.Entry.figures`;
  - `InvestorDigest.from(…, locale:)` fills figures;
  - the digest row shows them.
  - The old one-line revenue change helper was removed, since the period line and figures replace it.
- **`tests/native/investor_digest_check.swift`:** a new `reportedFigureChecks()` section. All earlier assertions are unchanged.

## Behavior (Updates → Watchlist digest, and a portfolio's "Portfolio updates")

### Quarterly earnings release

For an item whose filing receipt passes `OwnerFilingWatch.Item.verifiedRevenue`, the row shows:

- **Title:** "Quarterly earnings release".
- **Detail:** "Quarter ended Oct 26, 2026 · compared with Oct 26, 2025". These are the exhibit's exact current and prior period ends, as civil dates independent of the device's time zone.
- **Revenue:** "USD 57.01B vs USD 35.08B", "+62.5% year over year".
- **Diluted EPS:** "USD 1.30 per diluted share vs USD 0.78 per diluted share", "+0.52 per share".
  - Shown only when `verifiedDilutedEPS` passes *and* the EPS has the same exhibit, currency and both quarter ends as the revenue. Otherwise the row is revenue-only.
- **Currency not proven:** when the original text didn't prove the currency, figures show "57,006 million (reported)" and "1.30 per diluted share (reported dollars)".
- **Link:** the existing **Original filing · 8-K** link still opens the exact exhibit the figures come from.

### TSMC monthly revenue

For the verified monthly item, including the retained monthly report, the row shows:

- **Detail:** "Month ended Oct 31, 2026 · compared with Oct 31, 2025".
- **Monthly revenue:** "TWD 330.98B vs TWD 314.24B", "+5.3% year over year". The change is omitted when the prior month gives no comparable percentage.
- **Link:** the existing monthly-revenue document.

### Everything else unchanged

- Rows without a verified exhibit (10-Qs, 10-Ks, notices, on-demand holding checks, issuer headlines) show no figures.
- An unverified release (e.g. a bad source hash) keeps its "Earnings release" notice, without figures.
- Watchlist and portfolio scope, date selection, monitor freshness and status notices, the holdings check, ranking, "Open Kea brief" and sample attribution are unchanged.
- Sample digests never show figures; they're gated in the projection and in the view.

## Checks

- **`tests/native/investor_digest_check.swift`: passed.** It's compiled with the Foundation-only app sources plus `App/InvestorDigestViews.swift`; it isn't registered in `check_owner_native.py`. The new cases cover:
  - **NVIDIA release:** the exact revenue and EPS pair, change texts, period line, and exhibit link, which is unchanged.
  - **Without figures:** an Apple 10-Q.
  - **TSMC:** the monthly pair, period line and document.
  - **Revenue-only:** EPS for other quarters, or missing EPS.
  - **Reported-millions and reported-dollars text** when no currency was proven.
  - **EPS from another exhibit** is never shown, checked directly.
  - **Bad-hash release:** stays an "Earnings release" without figures.
  - **Scope:** unwatched issuers produce no rows.
  - **Samples:** carry no figures.
- **Mutation sanity:** each of these made the check fail, and the file was restored afterwards:
  - dropping the EPS exhibit match;
  - showing the current month as the prior;
  - never passing EPS.
- **Native suite:** `python3 scripts/check_owner_native.py` passed.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with no warnings in this file.

## Remaining runtime gaps

- **Not run:** simulator or device, so the row layout, VoiceOver reading of the combined figure lines, and large text are unverified.
- **Which rows show figures:** this depends on the live monitor. Only issuers whose releases carry `reported_revenue` (currently AAPL, GOOG and NVDA) and TSMC's verified monthly report have them, and EPS appears only where the backend supplies a matching `reported_eps`.
- **Portfolio rows from the on-demand SEC check:** these come from metadata receipts, so they never carry figures.

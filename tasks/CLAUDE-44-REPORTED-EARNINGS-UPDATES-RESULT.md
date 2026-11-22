# CLAUDE-44 result: a verified earnings-release revenue figure in Updates

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-earnings-updates-44` from `07bdf1e`. No backend, new route, network read or model call. No operator caches, credential files or physical phone.

## Changes

**`App/OwnerFilingWatch.swift`**
- **Lenient decode.** `Item` decodes the optional `reported_revenue` leniently with `try?`. Malformed data yields `nil` for that figure only; the item, its filing notice and its exact brief route are kept.
- **Unchanged validation.** The receipt-level `validate` and every legacy required field are as before. An explicit memberwise initializer keeps the existing test construction compiling.
- **Strict accessor.** `Item.verifiedRevenue(now:)` returns a figure only when all of these hold:
  - `schema_version == "sec-earnings-revenue-v1"`;
  - the item is the exact `8-K` form for AAPL (CIK 0000320193) or GOOG (CIK 0001652044), matched against the item's event ID;
  - `exhibit_url` is an HTTPS `www.sec.gov/Archives/edgar/data/<issuer>/<this accession>/` file ending `.htm` or `.html`;
  - `source_sha256` is 64 lowercase hex characters;
  - `currency` is null or `"USD"`;
  - `retrieved_at` is a zone-qualified instant, no earlier than the filing's publication and no later than the receipt's read time plus 5 minutes;
  - both periods are ISO dates, and amounts are positive with 1–14 digits, no leading zero and up to 4 decimals;
  - the current period ends on or before the publication day (same day allowed), 350–380 days after the prior period.
- **Computation.** The change is computed from the exact `Decimal` amounts.

**`App/AutomatedFilingUpdates.swift`**
- **Featured brief.** When the brief has no comparison of its own, and the existing Financials-based figure isn't shown, the card shows:
  - "Reported revenue · year over year" with the percentage (`FinancialNumberText`, context: filing, source hash, both period ends, currency);
  - "Quarter ended … vs. quarter ended …", using only the provided period ends;
  - the two amounts ("1,000 million USD", or "… reported millions" when currency is null);
  - one "Earnings release exhibit on SEC" link.
  It also shows while the brief title hasn't loaded.
- **Recent rows** (queued, running, failed, or any status): side by side when it fits, otherwise stacked. They show a compact "+x.x% revenue year over year · quarter ended …" with one exhibit link. VoiceOver reads it as a single sentence with both quarter ends.
- **Unchanged:**
  - Open brief and Original filing.
  - The status line.
  - No inferred start dates, accounting basis or currency.
  - Older services without the field render exactly as before.

## Checks actually run

- `tests/native/check_reported_revenue_watch.py`: **29 passed**. It covers:
  - the legacy receipt;
  - the valid AAPL and GOOG cases, exact amounts and the Decimal percentage ("+7.9%");
  - null currency, 4 decimals, and same-day publication with a failed brief.
  Each of the following loses only the figure, while the receipt still validates and keeps its item:
  - a malformed type, missing nested fields or an unknown schema;
  - another accession or issuer, a non-HTML exhibit or HTTP;
  - an uppercase hash or EUR;
  - a date-only, early or future retrieval;
  - a current period after publication, or periods not a year apart;
  - a zero amount, leading zero, too many decimals or too many digits;
  - `8-K/A`, or NVDA.
- Also passed:
  - the private-owner suite (`scripts/check_owner_native.py`, including the existing checks that build watch items);
  - `check_updates_reconnect`, `check_company_brief_entry`, `check_owner_brief_presentation` and `check_owner_saved_open`.
- Debug simulator build and unsigned Release `generic/platform=iOS` build: both succeeded, including after the final layout edit.
- **Screenshots (headless).** Taken from a **temporary QA copy outside the project**: its connected store reads only an invented filing-watch receipt, and the copy was deleted afterwards.
  - GOOG ready with an invented 1,000 vs. 880: "+13.6%", both quarter ends, "1,000 million USD vs. 880 million USD", the exhibit link, and Open brief and Original filing.
  - AAPL queued with an invented 500 vs. 520 and no currency: the compact "−3.8% revenue year over year · quarter ended Sep 27, 2026", the exhibit and the original filing.
  - At AX5 the page wraps without clipping, but the figures fall below the first screen and couldn't be seen without scrolling. The compact row now stacks when it doesn't fit (via `ViewThatFits`); that change is verified by build only.

## Not verified

- Gestures; simulator tool access is still not granted.
- Real receipts from Codex's server capture.
- A brief with its own comparison, which keeps its existing figure first; covered by code only.

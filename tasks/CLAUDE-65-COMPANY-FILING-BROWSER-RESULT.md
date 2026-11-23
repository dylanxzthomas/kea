# CLAUDE-65 result: company filing browser

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-company-filing-browser-65` from `2412d1b`. CLAUDE-64 was committed first as `1271163`.

Not used: backend, endpoints, contracts, routing, sample content, credentials, live SEC reads, paid calls, a physical device, or generic and simulator compiles (disk is low).

## Files

- `App/CompanyFilingBrowser.swift` (new):
  - `CompanyFilingIndex` (Foundation model);
  - `CompanyFilingBrowserState` (session-bound state, Foundation);
  - `CompanyFilingBrowserView` (SwiftUI, iOS only).
- `App/CompanyViews.swift`: one "Browse all filings" row in Company → Sources → Original sources, above the existing SEC EDGAR and investor links. Nothing else changed.
- `tests/native/company_filing_browser_check.swift` (new): the focused offline check.

### Integration needed (Codex)

- `App/CompanyFilingBrowser.swift` is a new file, and `Kea.xcodeproj` was **not** regenerated. Run `python3 scripts/generate_project.py`; it picks up `App/*.swift`. Until then the iPhone target won't build, because `CompanyViews.swift` references the new view.
- The typecheck below compiled all `App/*.swift` directly, so it includes the file.

## Behavior

### Entry

- Company → Sources → Original sources → **Browse all filings** ("Annual, quarterly, material updates and prospectuses by date") opens **SEC filings**.
- The compact "Recent SEC filings" section (up to three) above it is unchanged.
- The row appears only outside sample mode and for companies with a CIK. The SEC EDGAR index link stays beside it and at the foot of the browser.

### Data

- **On opening:** one `OwnerResearchStore.readFilingWatch()` read of the monitor's retained receipt. No SEC check runs.
- **"Check SEC for new filings":** an explicit button that calls `checkFilings(symbols: [ticker])` and merges the result with the monitor list. A per-issuer "failed" result, or an error, keeps the current list and explains what happened.
- **Identity:** only when the registry has exactly one entry for the ticker, with this CIK.
  - Records must belong to that CIK: the monitor issuer must list the ticker, and the check result must be for that CIK and ticker. A second share class of the same issuer (e.g. GOOG/GOOGL) shares the issuer's filings.
  - Filing IDs must match `sec:<CIK>:<accession>`.
- **Accepted records:** the form must be supported (8-K, 8-K/A, 10-Q, 10-Q/A, 10-K, 10-K/A, 20-F, 6-K, S-1, S-1/A, 424B4, FWP, 8-A12B). The date must not be in the future (5-minute tolerance).
- **Documents:** only HTTPS `www.sec.gov` documents in this issuer's archive folder for this accession, with a plain file name and no query, credentials or port.
- **Deduplication:** by canonical filing identity.
  - When both sources list the same filing, the check's primary document is used.
  - If they disagree on form or filing date, the filing is left out and counted ("N filings are left out because their records disagree"). The app never guesses.
- **Session binding:** state is keyed to private session, ticker and CIK.
  - Changing company, private session or connection clears everything, and late results for the old key are ignored.
  - A transient failure keeps the last verified list visible with a short explanation.
- **Fictional data:** none on this route. Sample mode shows "Sample mode has no filing list".

### Layout

Existing Kea components only: `SectionStatusView`, `FilterChip`, `CompactSECFilingLink`, `SafariLinkButton`, `SecondaryButtonStyle`, `Hairline` and `ownerClock` dates. No icons, favicons or logos.

- **Header:** ticker, company name, "N checked filings · original SEC documents", "Monitor last checked …", "SEC check retrieved …". If the check hit its 100-filing limit, it adds a note that older filings are on the full SEC index.
- **Category chips with counts:** All; Annual (10-K, 10-K/A, 20-F); Quarterly (10-Q, 10-Q/A); Material updates (8-K, 8-K/A, 6-K); Prospectus & offering (S-1, S-1/A, 424B4, FWP, 8-A12B). Only categories with filings appear.
- **Form chips:** appear when a category has more than one form, e.g. Anthropic: 424B4, FWP, S-1/A, S-1, 8-A12B, ordered by frequency.
- **Order:** Newest first / Oldest first. Segmented control, or a menu at accessibility sizes.
- **Rows:**
  - title, e.g. "Foreign issuer report · Form 6-K", "Final prospectus · Form 424B4", or an 8-K notice kind such as "Earnings release";
  - "Filed <date> · <accession>", selectable;
  - links to the original SEC document and to "All documents in this filing" (the SEC `-index.htm` for that accession).
- **Missing-data states:**
  - disconnected ("Connect to browse checked filings");
  - unregistered company;
  - read failed with nothing verified, which offers the check button;
  - "No checked filings yet";
  - "No <category> in this list", pointing to the full SEC index.
- **Always last:** "Full SEC filing index" (EDGAR).

## Checks run

- **`tests/native/company_filing_browser_check.swift`: passed.**
  - **Build:** the Foundation-only `App/*.swift` sources, excluding `CompanyCashGeneration.swift`, plus `App/CompanyFilingBrowser.swift`, with `-swift-version 5 -parse-as-library -D DEBUG`.
  - **TSM:** 6-K and 20-F categories, same-day tie order, oldest-first, and form frequency.
  - **Anthropic:** all five prospectus forms filter and title correctly, and the 8-K earnings notice kind shows.
  - **Ambiguous identities:**
    - another issuer's accession under the TSM ticker;
    - an issuer that doesn't list the ticker;
    - a wrong CIK, a duplicated ticker in the registry, or an unregistered or CIK-less company;
    - GOOG sharing GOOGL's issuer filings.
  - **Canonical deduplication:** with a check receipt, including a primary-document preference and form or date conflicts withheld. Another issuer's check and a failed check add nothing.
  - **Source URLs:** HTTP, lookalike host, query, `..`, subfolder, empty name, another issuer's folder and another accession are all rejected.
  - **Stale connection:** a session switch, a company switch, disconnecting, a late old-key result, a key/company mismatch, failure retention, and re-keying the same key without loss.
- **Mutation sanity:** each of these made the check fail:
  - removing the form/date conflict rule;
  - removing the key check in `apply`;
  - loosening registry uniqueness.
- **iOS Swift typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`. The new and edited files have no warnings.

## Simulator walkthrough for integration (not run here)

Use a connected private desk after regenerating the project.

1. Companies → **TSM** → Sources. "Recent SEC filings" is unchanged. Tap **Browse all filings**.
2. Confirm the header counts, "Monitor last checked", and chips (All, Annual, Material updates). Tap **Material updates**: only Form 6-K rows, newest first. Switch to **Oldest first**.
3. Open a row's document and **All documents in this filing**. Each opens the exact SEC archive URL for that accession. Close it.
4. Tap **Check SEC for new filings**. It shows "Checking SEC…", then adds any newer filing, with no duplicate rows and "SEC check retrieved …" shown.
5. Go back → Companies → **ANT** → Sources → Browse all filings → **Prospectus & offering**. Form chips include 424B4, FWP, S-1/A, S-1 and 8-A12B as present. Tap **424B4**: "Final prospectus · Form 424B4".
6. While on ANT, disconnect (Settings → private desk) and return. It says "Connect to browse checked filings"; no ANT rows remain, and Full SEC filing index still works. Reconnect: the list reloads for the new session.
7. Turn on airplane mode, then tap **Check SEC for new filings**. The existing list stays, with the failure explained.
8. Switch to sample mode: Sources has no Browse row. Large text (AX3+): chips scroll, Order becomes a menu, and rows wrap.

## Not verified

- No simulator or device run.
- No real monitor or check receipts: the data was synthetic. The real ANT and TSM forms present depend on what the monitor has retained.
- VoiceOver speech, and the exact appearance at large text sizes.

# CLAUDE-45 result: the freshest verified change leads Updates

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-updates-lead-45` from `6fcdd7d`. No AI, network, news, paid usage or credential access added. No placeholders in shipping UI.

## Changes

**`App/OwnerFilingWatch.swift`.** New pure `OwnerFilingWatch.lead(now:)`, which chooses the What changed card from two candidates: the newest ready brief, and any filing whose existing validated `verifiedRevenue(now:)` passes (only the exact AAPL or GOOG 8-K). It picks by actual filing publication time.
- A filing without a verified figure never displaces a ready brief.
- An older verified release doesn't displace a newer ready brief.
- Equal publication times keep the ready brief.
- `newestReady` is unchanged.

**`App/AutomatedFilingUpdates.swift`**
- **Lead selection.** The card, the Financials-figure request, the recent-row exclusion and the title read all use `lead(now: receiptReadAt)`. The older ready brief therefore stays one tap away in Recent filings.
- **A verified release whose brief isn't ready** (queued, running or failed):
  - title "<Company> earnings release", using the short company name;
  - its status ("Brief queued", "Preparing brief", "Brief couldn't be created");
  - the existing reported-revenue projection, with the direct SEC exhibit;
  - **Original filing**. There's **no Open brief**, and **no title read** happens for that card.
- **A ready card** is unchanged. Open brief keeps its existing guard on event and version.
- **Unchanged:** the fallback, per-issuer coverage, budget notice, recent filings, older services without the field and private access.

## Checks actually run

- `tests/native/check_updates_lead.py`: **10 passed**, using authored receipts through the real decoder and validator.
  - A newer verified queued release leads, and the older ready brief is still listed.
  - The same holds for a failed brief.
  - An unqualified newer pending filing doesn't lead.
  - A newer ready brief keeps the card, and a tie keeps the ready brief.
  - An `8-K/A` figure that fails verification doesn't lead.
  - A verified release leads when there's no ready brief.
  - With nothing qualified, or an empty receipt, there's no card.
- Debug simulator build: succeeded.
- Also passed:
  - the private-owner suite (`scripts/check_owner_native.py`);
  - `check_reported_revenue_watch`, `check_updates_reconnect`, `check_company_brief_entry`, `check_owner_brief_presentation` and `check_owner_saved_open`.
- Unsigned Release `generic/platform=iOS` build: succeeded.
- **Screenshot (headless).** Taken from a temporary QA copy outside the project: its connected store reads only an invented receipt with a ready NVDA 10-Q from Oct 20 and a queued AAPL 8-K from Oct 30 carrying an invented verified figure (1,100 vs. 1,000). The copy was deleted afterwards.
  - The card shows "AAPL · Current report · Filed Oct 30…", "Apple earnings release", "Brief queued", "+10.0%", both quarter ends and amounts, the SEC exhibit and Original filing, with no Open brief.
  - Recent filings lists the NVDA 10-Q, "Brief ready", with Open brief and Original filing.

## Not verified

- Gestures; simulator tool access is still not granted. Codex is covering connected simulator gestures.
- Real receipts.

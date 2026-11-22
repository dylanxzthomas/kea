# CLAUDE-43 result: the exact latest Kea brief on Company Overview

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-overview-brief-43` from `e7c5b53`. No backend, AutomatedFilingUpdates or Financials edits. No paid calls, credential files or physical iPhone.

## Changes

**`App/OwnerWorkspace.swift`: `OwnerCompanyEntry` (reused, not replaced)**
- **Exact latest title.** When connected and the company's list has a latest brief, the entry reads that exact version through the existing permitted `owner.readDraftForDesk(symbol:versionID:)`. That read validates the draft and is session-checked. The title is shown only when:
  - the result belongs to the current session, symbol, CIK and version (the read key);
  - it still passes `availableDraft` at render;
  - its version, event and issuer match the listed summary.
  A saved copy of that exact version supplies the title without a read.
- **Immediate action while loading.** The entry reads "Open latest brief · generated …", and the tap already opens that exact version. Once verified it shows the title and "Latest brief · generated …".
- **No usable latest brief** (unreadable, access-redacted, empty list or failed list):
  - it shows this device's newest permitted saved version of the company ("Saved brief · saved …"), opening the saved copy;
  - otherwise it shows "… open company sources", which opens the company in the private workspace (original filings).
- **Disconnect.** The latest-brief data disappears, because the read key is gone. Only an already permitted saved version is still offered; otherwise the entry reads "Open private desk to connect".
- **Unchanged.** Nothing generates, publishes, changes review state or asks for credentials. Private labeling, exact-version deep links (`.draft(symbol:versionID:preferSaved:)`) and saves are unchanged. The tap re-resolves the target, and a saved target that is no longer permitted falls back to the company route.
- **Testability.** The choice logic is a pure Foundation block (`BEGIN/END FOUNDATION COMPANY BRIEF CHOICE`).

**`App/CompanyViews.swift`.** In "Kea research" on Overview, the entry now shows whenever the user is connected or has a saved private version of this company. It still shows when the Private desk is enabled on Today. The compact Research row and the surrounding public sections are unchanged.

## Checks actually run

- `tests/native/check_company_brief_entry.py`: **15 passed**. It compiles the production choice block with the owner sources and uses the backend's authored fictional draft fixture.
  - **Loading:** the exact version, with no invented title.
  - **Loaded:** the exact title.
  - **Latest saved here:** opens the saved copy.
  - **Unreadable latest:** the previous saved version.
  - **Redacted latest with nothing saved:** company sources.
  - **List states:** empty, checking and failed.
  - **Disconnected:** only the saved version; with nothing saved, connect.
  - **Store binding:** the exact version is read and validated; a slow reply is dropped after a reconnect and after a disconnect; no read happens while disconnected.
- Also passed:
  - the private-owner suite (`scripts/check_owner_native.py`);
  - `check_company_display_name`, `check_company_market` and `check_company_latest_report`;
  - `check_owner_saved_open`, `check_updates_reconnect` and `check_owner_brief_presentation`.
- Debug simulator and unsigned Release `generic/platform=iOS` builds: both succeeded.
- **Screenshots (headless, NVDA, not connected, desk entry enabled).** Taken on the Claude38 simulator from a temporary QA copy outside the project (a launch argument opens the company page; deleted afterwards).
  - Under "Kea research", the entry shows the private label and "Open private desk to connect", with no latest-brief data, above the compact Research row.
  - Smallest text and default text both lay out cleanly.
  - At default size the entry sits near the bottom of the first screen, under About.

## Not verified

- **Gestures:** simulator tool access is still not granted.
- **Connected rendering:** a connected Overview with a real latest brief needs the private connection, which this simulator doesn't have.
- **Fast switching on screen:** covered by the read key and the store checks only.

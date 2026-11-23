# CLAUDE-51 result: recent SEC filings in Company Sources

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-company-filings-51` from `4e3a3cf`. Implementation commit `59a9819`. No paid calls, credentials, model calls, private bridge, physical iPhone or backend change.

## What it does

Company > Sources gains a "Recent SEC filings" section ahead of "Original sources" when the connected desk's retained filing watch has recent filings for that company's issuer.

- **Up to three, newest first.** Each row is the validated in-app SEC link (`CompactSECFilingLink`, 44 points) titled with the filing kind and form, such as "Earnings release · Form 8-K", with "Filed <exact date and time as filed>" under it.
- **Honest scope.** The header says "Filings Kea's monitor has checked for <ticker>. Not the complete filing history." A line under the rows gives when the monitor last checked that issuer. Nothing is called new.
- **Recent means the last 180 days.** An older retained filing is left to the SEC index. This window is my choice; the task asked that an old event not be implied to be new.
- **Issuer match.** The company must be a registered symbol with the issuer's canonical CIK. A second share class of the same issuer gets the same official filing; another issuer never does. Private brief alias handling is untouched.
- **Read only.** One read of the retained watch receipt through the store's session-checked route when Sources opens. It starts no SEC check, no research and no model call, and returning to the view within two minutes reads nothing again.
- **Bound to the session and company.** A result is shown only for the session and company that read it.
- **Fallbacks unchanged.** Disconnected, a failed read, an empty receipt, an unwatched issuer or only old filings show no section. "Read original filings on SEC EDGAR" and "Company investor relations" are always there.

## Files

| File | Change |
|---|---|
| `App/OwnerFilingWatch.swift` | `recentFilings(for:companies:now:limit:)`, a pure selection helper, and the 180-day window. |
| `App/CompanyViews.swift` | `CompanyRecentFilings`, which wraps the existing Original sources block in Sources. |
| `tests/native/check_company_recent_filings.py`, `company_recent_filings_check.swift` | New off-device check. |

Market state, Overview, Research, Financials, the store and the reader are untouched.

## Checks

**Off-device (authored values only):** `python3 tests/native/check_company_recent_filings.py`: 19 passed. It covers the issuer match, newest-three order and the limit, form and exact time kept, old filings excluded, the second share class (GOOGL and GOOG), a watched issuer with none, an unwatched issuer, a symbol paired with another issuer's CIK, an unregistered symbol, a company missing from the registry, an empty receipt, ties and an unchecked issuer. Updates lead (15) and reported revenue watch (47) still pass.

**Builds from the committed code:** Debug simulator and unsigned Release `generic/platform=iOS` both succeeded. The Release binary contains no harness identifier.

**Real taps.** Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27), from a temporary copy outside the repository, with injected loaders, an authored watch receipt with invented accession numbers, and every loader call logged. Each run started from a fresh install.

| Flow, by taps | Dark, default text | Light, largest text (AX5), Reduce Motion |
|---|---|---|
| NVDA > Sources: the section sits ahead of Original sources with the newest three in order (10-Q Nov 20, earnings 8-K Nov 19, 8-K Sep 15); the fourth and the old March filing are absent; each link is at least 44 points; the SEC index and investor site are reachable | Passed | Passed |
| Opening Sources adds exactly one watch read; a tab round trip adds none; no SEC check is started | Passed | Passed |
| Tap the first filing: the original opens inside Kea; close it: the same company, the Sources section and the list are back | Passed | Passed |
| Switch to GOOGL: Sources is kept, the GOOG issuer's filing is listed, no NVIDIA filing | Passed | Passed |
| Switch to AAPL (watched, no filings): no section, fallbacks only | Passed | Passed |
| Empty receipt; failed read; never connected (nothing requested); connected then disconnected (the section leaves with the session) | Passed | Not run |

I looked at the screenshots. At AX5 the link titles, the filed dates and the header wrap in full.

## Things to know

1. **What "the original opens" means here.** The in-app browser opened at sec.gov and covered the company page. The fixture's accession numbers are invented, so no real document loaded and the page was blank in the screenshot. Each open made one ordinary web request to sec.gov for a path that does not exist.
2. **The in-app browser is a separate process.** The script could not read its contents, so the open step rests on the screenshot and on the company page being covered.
3. **Script-only failures.** At AX5 the first attempt tapped the pinned section tabs lying over the link; it passed once the script tapped the link clear of them. Other first attempts failed on my own baselines and control names, not the app.
4. **Sources reads the receipt again each time the section is reopened** after switching to another section, because the view is rebuilt. Overview makes its own existing read as before.

## Not verified

- The real retained watch through the private service. Root owns live validation.
- A real filing document loading and scrolling in the in-app browser.
- The two-minute re-read after a longer absence, by taps.
- VoiceOver speech, iPad and the physical iPhone.

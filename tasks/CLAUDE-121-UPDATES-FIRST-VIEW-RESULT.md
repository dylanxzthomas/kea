# CLAUDE-121 result: Followed-company changes first in Updates

Actual Claude Opus 5.5, November 25, 2026, included allowance only.
- **Branch:** `claude/kea-updates-first-view-121`, from `b52bf43`. Not pushed.
- **No** paid call, credential, production change or iPhone delivery.
- **Test data stayed out of the app.** Simulator fixtures lived only in a scratch copy.

## Files changed

- `App/UpdatesViews.swift`: the only app file, within the scope of the brief.
- `tests/native/check_updates_now_lead.py` and `updates_now_lead_check.swift`: one small new check, outside the stated scope. Delete it if you want the scope exact.

## Observed first (base code, own simulator "Fable13 iPhone 17", signed out)

**Workday and NVIDIA followed, dark mode:**
- The first screen showed What changed, NVIDIA's included 10-Q card, then the Connect prompt and Browse companies (`00-before-01-now-first`).
- Workday's original announcement ("Workday raises its full-year subscription outlook") sat under "Company news", below the connection prompt and both fallback buttons. Its header was at y=830 pt, off the first screen.
- **Unchanged and working:** the reader, original link and return position.

**Nothing followed:**
- What changed showed only the connect prompt, then "Browse companies" and "Open Private desk".
- Lower down, the Research feed repeated "Follow companies".

## What changed

These changes apply to signed-out Updates → Now (disconnected, connecting or failed). Robinhood B9 and B1 were the references: what happened to stocks you follow comes first, and one direct way to find a stock when there are none.

**With companies followed, What changed leads with real results, in one read:**
1. the header "What changed · Companies you follow";
2. any included transaction;
3. the existing featured included-filing card (one surface, unchanged);
4. the existing `RecentIssuerNews`, now labelled "From companies you follow" instead of "From issuers on your watchlist", which signed-out users don't have.

Company identity, publisher, exact publication date, the shared reader sheet and the original links are untouched.

**With nothing followed:** one fluid card reads "Follow a company to see what changed", with a single "Find a company" button. The button uses the existing router path (`router.companies = []; router.show(.companies)`).
- In this state the duplicate "Browse companies" and the empty Research feed's "Follow companies" are hidden.
- Connected Updates keeps its Research feed exactly as before.

**Followed, but nothing from the past 30 days:** one line says so plainly. There is a pure Foundation choice for this: `UpdatesNowLead`, with discover, quiet and results states.

**The private desk is a lower section.** After the tools (Watchlist digest, News & alerts, Price alerts, Filing notifications) comes a "Private desk" section containing the unchanged `UpdatesConnectionPrompt`, plus "Browse companies" (only when something is followed) and "Open Private desk".

**Connected Updates is unchanged**, including its scope picker, automated filings, news position, private briefs, manual check and Research feed.

## What ran

**Off-device checks:**
- iPhone source typecheck: zero errors;
- `check_updates_now_lead.py`: 8 passed;
- `check_updates_reconnect.py`: 9 passed;
- `check_updates_lead.py`: 15 passed;
- `check_updates_upcoming.py`: passed.

**Simulator: four UI tests passed on the final run, the same four as on the base code.**

1. **Followed (Workday plus NVIDIA, signed out):**
   - the "Company news" header moved from y=830 to y=639, and the first Workday story is on the first screen (`01-now-first`);
   - tapping it opened the same reader, "WDAY · Workday Newsroom · Published Nov 24, 2026 at 1:01 PM", with "Read original article" and "Open earnings call replay" (`04-reader`);
   - Done returned to the identical position, y=688 before and after (`05-after-close`).
2. **Nothing followed:** the first screen shows the "Find a company" card (`06-nofollow-first`). Tapping it selected the Companies tab with title "Companies" (`07-companies`).
3. **Tools:**
   - Upcoming opened with its reports (`08-upcoming`);
   - Price alerts, Filing notifications and Watchlist digest each opened their own screen and came back.
4. **Connected receipt:** the layout matches the base, with What changed, then filings, then Company news, and the Research feed present (`10-connected-first`).

**Simulated parts of these runs:**
- **Workday as a followed company.** The scratch fixture adds Workday (CIK 0001327811) to the directory and seeds the follows, because the bundled directory has no WDAY.
- **The connected state** is a scratch `OwnerResearchStore` on a loopback address with an all-zero token. It has the authored listing-watch receipt and no server.
- **The original Workday web page was not loaded.** The reader opened; I didn't tap through to the newsroom.

## Gaps and notes for root

- **Connected news position.** Signed in, Company news is still below the full automated filing list (y=1548). The brief targeted the signed-out case, so I left it. Moving it up is one line if you want parity.
- **Merge with N1–N5.** `git merge-tree` against `claude/kea-overnight-ui-n1-n5` gives one conflict hunk, in the signed-out `case .connecting, .disconnected, .failed:` branch of `UpdatesViews.swift`.
  - **To resolve:** keep this branch's side, and add N3's argument to its `IncludedFilingUpdates` call: `IncludedFilingUpdates(companies: store.followedCompanies, listings: exactWatchlist, companyScope: .followed)`.
  - **Not affected:** the connected branch and `IncludedFilingUpdates` itself merge automatically.
  - **Already fixed on N1–N5:** the base here still shows "115,844 million (reported)"; N1 changes it.
- **Not run:** VoiceOver itself, accessibility type sizes, a physical iPhone and a Release build.

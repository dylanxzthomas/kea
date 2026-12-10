# Today and Updates

**Status:** current as of December 10, 2026.
**Code:**
- `App/TodayViews.swift`
- `App/UpdatesViews.swift`
- `App/InvestorDigestViews.swift`
- `App/WatchlistHeatmap.swift`
- `App/PrivateWatchlistViews.swift`
- `App/MarketNewsViews.swift`
- `App/AutomatedFilingUpdates.swift`

**Data:** [monitoring and alerts](../design/monitoring-and-alerts.md)

Today and Updates are two pages of the Today tab, switched by a pinned segmented capsule. A sliding ink pill marks the current page.

## Today, top to bottom

1. **Header:** "Today" (display 34 Light) and the weekday and date.
2. **Kea's take:** a fluid card, "KEA'S TAKE · N CALLS", with the best-value call and the most cautious call in one line each. Tapping it opens the Kea tab.
3. **Summary sentence:** "8 items across NVDA, AAPL and TSM, 3 unread."
4. **Corporate transactions** entry, when there are any.
5. **What changed:** recent filings for followed companies.
6. **Glance rail:** horizontally scrolling cards.
   - **Top growth** (shown only when at least two comparable companies exist).
   - **Watchlist digest**.
   - **Upcoming reports**.
   - Each opens its screen: the company, the digest, or Updates › Upcoming.
7. **Market moves heatmap:** adaptive tiles of at least 104 pt, radius 14, tinted gain or loss with intensity scaled to the move. Tapping a tile opens the company.
8. **Watchlist.** Two forms:
   - the private "Today watchlist", with an **Edit** sheet for search and reorder and a sort picker;
   - "Followed companies", with a Rows/Table toggle and a Sort menu.
   - Each row has a "…" menu with **Unfollow X**.
9. **Owner desk** entry (owner only), status notices, and the **News & alerts** entry.
10. **Feed**, under a pinned filter of TextTabs: **All, Unread, Filings, Earnings, Updates**. Brief rows behave like this:
    - tapping the ticker opens the company; the rest of the row opens the brief;
    - unread rows are bold; read rows are dimmed with a "Read" badge; saved rows show "Saved".
11. **Footer:** "Pull down to refresh. Nothing runs in the background."

**Pull to refresh** re-reads the feed and filings. **Scroll position** is restored when you come back.

**States** (all use `TodayEmptyState`: an icon, a title3 heading, a message, and a primary plus a secondary action):

| State | Title | Actions |
|---|---|---|
| No follows | "Pick a few companies" | Browse companies |
| Loading | "Checking N companies…" with four static skeleton rows | — |
| Refresh failed | "Couldn't refresh Today" | Try again, Connection settings |
| Nothing yet | "Nothing to read yet" with source notes | — |
| Filter empty | "Nothing in Filings" | Show all |

## Updates

A pinned **Now / Upcoming** switch. The choice is remembered.

**Now:**
- **Filings** with a scope picker: My watchlist, Linked holdings, or All monitored.
- **Tool rows** (52 pt, headline, footnote, chevron, row press wash):
  - Watchlist digest
  - News & alerts
  - Price alerts, with a live summary ("2 of 5 targets met") refreshed each minute
  - Filing notifications
  - Followed stock filings
- **Private desk and private briefs** (owner).
- **Check SEC filings manually.**

**Upcoming:** earnings events by date. A confirmed date opens its source; otherwise the row opens the company.

## Watchlist digest and briefing

- Titled "Watchlist digest", or "Portfolio updates" for linked holdings.
- Controls: a company picker; an update-day picker with previous and most-recent buttons; an opt-in to include upcoming reports.
- **Listen:**
  - **Play briefing / Pause / Resume / Stop**, plus a **Transcript** disclosure. Speech is generated on the device.
  - While it plays, a **mini-player** sits above the tab bar, showing the title and play/pause.
  - Tapping the mini-player opens the **playing sheet**: a fluid header with the approximate length, chapter back and forward, the transcript, and Done.

## News & alerts sheet

- A segmented **Articles and disclosures / In-app alerts** control.
- **Articles:** a company menu (All companies, My watchlist, or a ticker). Tapping a story opens the article and marks it read; unread stories show a focus-coloured "Unread".
- **Alerts:** an **All / Unread** control, **Mark all read**, and **Manage alert rules (N)**, which opens the rule editor (company and topic pickers).
- **States:** "Loading articles"; "Couldn't load news. Try again"; empty copy; coverage notices about which sources are included.

## Intended versus actual

| Intended | Status |
|---|---|
| Today and Updates merged into one tab | Two pages of one tab |
| Kea's analysis leads; sources secondary | Kea's take sits near the top. The feed below is still source-forward, a holdover from the brief-reader era |
| The member experience centres on Kea's calls and news | Much of Today (filings, heatmap prices, private watchlist) needs the owner connection. Members see Kea's take, followed companies and bundled data |

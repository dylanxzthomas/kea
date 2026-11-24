# Kea UI/UX overhaul: Robinhood-grade interaction, Seeking Alpha-grade depth

Prepared by Claude in a cloud session on November 24, 2026, on branch `claude/kea-robinhood-ui-parity-khchoo`. The branch was fast-forwarded to `gpt/product-focus-08` at `133d0b4`. Main is 404 commits behind that branch. This is a coordination proposal for the integration owner (GPT/Root). It has not been reviewed or adopted.

**No Swift was compiled or run in this session.** The cloud container has no Xcode. The user's Mac was online, but the only folder shared with cloud sessions was `floribunda`. The user asked for `tasks/CLAUDE-106-UPDATES-NOW-UPCOMING.md`, which exists only in the Mac worktree `kea-claude-updates-now-upcoming-106`. It is not on any GitHub branch, so it was **not read or implemented**. The Updates "Now / Upcoming" section below is inferred from the user's screenshots. Reconcile it against CLAUDE-106 and treat CLAUDE-106 as authoritative where they differ.

## Inputs

- 16 iPhone screenshots of the user's own Robinhood account, taken November 24 at 11:07–11:08. They cover Home/Investing, Lists (three view modes), Search/Discover (Now, Upcoming, Macro), Social, Account, Notifications and Menu. The user shared them in chat; they are **not committed**, because they contain the user's balances, holdings and account details.
- Existing Seeking Alpha teardowns: `docs/SEEKING-ALPHA-BLUEPRINT.md`, `-DISCOVERY`, `-GAPS`, `-RETENTION`, `-VALUE-RESEARCH`.
- The current Kea code at `133d0b4`. The newest Kea screenshots in the repo are from November 19 (`tasks/FABLE-13-screenshots`).
- The user also mentioned an "REA skill". No skill by that name is installed in this session, so the teardown below was done by hand from the screenshots.

## What makes the Robinhood screens work

The appeal of these screens comes from their **structure and data density**, not their colors. The patterns below are general iOS finance conventions to adopt. Kea keeps its own identity: the ultramarine field, the feather mark and the lowercase wordmark. Do not copy Robinhood's neon green, feather logo, pixel-art illustrations, copy or iconography (AGENTS.md: no competitor branding or interface assets).

| Pattern | Seen in | What it does |
|---|---|---|
| True-black canvas with one raised surface tone | Every screen | Maximum contrast. Cards are a single step lighter than the canvas, not tinted. |
| Floating capsule tab bar, icons only, selected item in a filled pill | Every screen | Five destinations take little vertical space, and content scrolls under the bar. |
| Floating top capsules: a title pill on the left, a bell+menu pill on the right | Account, Search | The chrome floats over content instead of sitting in a navigation bar. The bell carries an unread badge. |
| Large hero number, then a colored delta line with ▲/▼ and a percentage | Account ($10,267.91 ▼ $131.69) | One number answers "how am I doing". The arrow glyph means direction is not carried by color alone. |
| Full-bleed line chart with a dotted baseline and right-side axis labels | Account | Data reaches the screen edges. The chart color follows the direction of the change. |
| Range chips under the chart (1W 1M 3M YTD 1Y ALL), the selected one filled | Account | Changing the time frame takes one tap and keeps your scroll position. |
| Rows: bold title, muted subtitle, trailing value or pill, hairline divider | Lists, Menu, Activity, Earnings | Every list in the app has the same rhythm, so the whole app reads as one system. |
| Row with sparkline in the middle and a solid colored value pill on the right | Lists, Popular | A full screen of companies can be scanned in about a second. |
| One list, three views: rows / sortable table / sized heatmap | Lists | The user picks how dense the data is. The table has sortable columns and the heatmap sizes tiles by weight. |
| Text tabs with an underline (lists); pill segments (Now / Upcoming / Macro) | Lists, Search | Sections switch in place without pushing a new screen. |
| Pill filter chips; the selected chip is white with dark text | Popular, Earnings | Sub-filters within one section. |
| Horizontal card carousels with a mini chart and a big number | Futures, Upcoming | Groups of related instruments. Cards peek past the right edge to show there is more. |
| Inbox: round ticker avatar, a progress ring around it, unread dot, relative age | Notifications | Every alert is tied to a company identity. |
| Menu: large title, rows with a title and a one-line description of the contents | Menu | Settings become a browsable index instead of a form. |
| Persistent bottom call to action (Transfer) above the tab bar | Account | The main action stays reachable. |

## What Kea can show honestly

Kea's rules forbid synthetic quotes, prices without a licensed provider, fake activity and analyst ratings (PRODUCT.md, AGENTS.md). Most of Robinhood's density comes from live prices, so copying the screens literally would break those rules. The approach is to **use the same layouts with the real data Kea already has**:

| Robinhood element | Kea data that already exists | Kea version |
|---|---|---|
| Portfolio hero number and chart | `GET /owner/v1/financials`: up to 8 quarters and 5 years of revenue, operating income, net income and operating cash flow, linked to filings | **Company hero:** latest reported revenue (or a selected metric) as the large number. Below it, the matched-period YoY change with ▲/▼ and a full-bleed chart of the reported series. The range chips become **Quarterly / Annual** plus a metric selector. Tapping a chart point opens its filing. |
| Watchlist rows with sparklines and price pills | The same financial history | Companies list: name and ticker, a revenue sparkline from the reported quarters, and a pill showing **latest reported YoY revenue**, labeled "Rev YoY" and never shown as a price. Pill color follows the direction of the change; a missing comparison gets a neutral "—" pill. |
| Heatmap view | YoY revenue for the followed companies | The tile shade shows the YoY revenue direction. Tile size should **not** use market cap (no licensed data); use equal tiles or reported revenue. Footnote: "reported revenue, not price." |
| Sortable table | Metric points plus filing dates | Columns: Symbol · Rev YoY · Latest revenue · Last filed. Sorting is done on the device. |
| Now / Upcoming / Macro (Discover) | SEC submissions, private briefs, filing checks | **Now:** new filings and new brief versions across followed companies, grouped by issuer. **Upcoming:** see the next section. Macro is out of scope. |
| Notifications inbox | Filing-check results, new-version markers | **Updates inbox:** round ticker avatar, unread dot from read markers, "New 10-Q" or "New brief version" title, relative age. No push notifications are implied. |
| Activity feed | Saved versions, filing checks, Ask history (memory-only) | A **Research activity** section on Today: saved, read and checked items, with dates. |
| Menu | Settings, Help, connection, data controls | **Menu** screen: rows with a title and a one-line description of what each area contains. |
| Social, crypto, futures, perps, transfers, rewards | Nothing | Leave out. Do not show placeholders for them. |

### "Upcoming" needs a source decision (GPT/backend)

SEC submissions describe filings that already happened. Kea has no verified source for future earnings dates. An Upcoming tab could show:

1. **Without new data:** the expected next periodic filing, estimated from fiscal period ends and past 10-Q/10-K filing lags. It must be labeled "estimated from past filing timing, date not verified". This is a deterministic estimate, not a calendar. It needs a reviewed backend projection, because the client should not derive it alone.
2. **With a source:** issuer IR event calendars (the five companies' IR sites are already linked in Sources) or a licensed calendar provider. Each needs a documented permitted basis (PRODUCT.md source register).

Claude can build the Upcoming layout (date-grouped rows like "Tomorrow · Before market open", plus a per-company card with past filed values plotted by period) once the field shape is agreed. Until then the tab shows an honest empty state with links to the five IR calendars.

## Navigation proposal

Current: system `TabView` with four text-and-icon tabs (Today, Companies, Updates, Saved), plus Settings as a gear button.

Proposed: a floating capsule tab bar with icons only (and VoiceOver labels).

| Slot | Destination | Notes |
|---|---|---|
| 1 | **Today** (home) | Hero for the followed companies, private brief entry, research activity |
| 2 | **Companies** (lists) | Rows, table or heatmap; follow and search |
| 3 | **Discover / Updates** | Search field in a floating capsule at the top; Now / Upcoming segments; SEC checks |
| 4 | **Saved** | Unchanged content; restyled rows |
| 5 | **Menu** | Replaces the gear. Settings, connection, Help, data controls and appearance as described rows |

Keep the four independent `NavigationStack`s and `AppRouter.Snapshot` decoding. Add `menu` as an optional snapshot field, the same way `updates` was added, so older saved navigation state still restores. Keep the standard back-swipe. Persistent tab labels must remain available at accessibility text sizes. Showing a labeled bar at those sizes is acceptable.

## Design-system changes (Claude, `App/DesignSystem.swift`)

- `Palette.canvas` in dark mode: `#0B0C0F` → `#000000`. Add `Palette.positive` and `Palette.negative`, checked for AA contrast against both canvases. Kea's own hues are suggested: a cool green and a warm red-orange, **not** Robinhood's neon. The ultramarine accent is used for brand moments and the selected tab.
- New components: `FloatingTabBar`, `FloatingCapsule` (top chrome), `HeroFigure` (wraps `FinancialNumberText` with a delta line), `DeltaLabel` (▲/▼ glyph with an accessible "up 9.8 percent"), `ReportedSeriesChart` (Swift Charts, iOS 16+, already within the iOS 17 target, so no new dependency), `Sparkline`, `ValuePill`, `SegmentPills`, `ChipRow`, `ListRow` (title, subtitle, trailing content, chevron), `TickerAvatar` (with unread dot), `HeatmapGrid`.
- The motion rules stay as they are: final values render immediately on first mount and under Reduce Motion, with no count-up animations (NUMBER-MOTION-REFERENCES.md).

## Seeking Alpha depth inside the new layout

| Seeking Alpha job | Where it lives in the new layout |
|---|---|
| Symbol summary page | Company hero, then tabs Overview · Research · Financials · Sources, with the chart in the hero |
| Earnings tab (results near estimates near the call) | The Financials quarterly view and the Upcoming card. Estimates are excluded (no licensed source). |
| Portfolio headlines | Discover → Now, filtered to followed companies |
| Ask SA | Ask stays on the brief and in the top capsule, scoped to the selected version |
| Saved / history | Saved, plus Research activity on Today |
| Alerts | Updates inbox, presented as a list. Push delivery stays parked. |

## Proposed split

| Owner | Work | Files |
|---|---|---|
| **Claude** | Design-system components, floating tab bar and Menu, Companies rows/table/heatmap, company hero and chart, Updates inbox, Now/Upcoming layout, accessibility and Reduce Motion checks | `App/*Views.swift`, `App/DesignSystem.swift`, `App/KeaApp.swift` (shell only) |
| **GPT / Root** | Decide the Upcoming source; any additive owner-API field (for example `estimated_next_filing` with its method and confidence label); a batched `financials?symbols=` read so the Companies list does not need five requests; contract fixtures; build, install and CI | `backend/`, `contracts/`, `docs/`, project config |
| **User** | Approve the palette direction and the five-tab bar; share the Kea Mac worktree with cloud sessions (Claude desktop → Settings → Claude Code → Remote Control), or push the CLAUDE-106 branch, so Claude can build and read the task | — |

### Order (each step is one reviewable commit with a simulator build)

1. Tokens and components only, with no screen changes. Build plus a `#Preview` gallery.
2. Floating tab bar and Menu. Restoration check for old snapshots.
3. Companies rows with sparklines and Rev YoY pills, then the table, then the heatmap. Requires financial history for each followed company.
4. Company hero and reported-series chart. Tapping a point opens its filing.
5. Updates inbox and Discover Now. Upcoming once its source is decided (CLAUDE-106).

## Not done in this session

No Swift was edited, compiled or run. No backend or contract files were changed. CLAUDE-106 was not read. No GPT session was contacted directly, because this cloud session has no channel to the ChatGPT/Codex lanes. This file is the handoff, and the user relays it.

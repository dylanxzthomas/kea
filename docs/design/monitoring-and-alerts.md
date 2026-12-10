# Monitoring and alerts

**Status:** current as of December 10, 2026.
Covers the filing watch, filing notifications, price alerts, the earnings calendar and reminders, news, and the watchlist digest.
**UI:** [Today and Updates spec](../ui/today-and-updates.md) · [tools spec](../ui/tools.md)

All alerts today are **local notifications** posted by the app. There is no remote push service, so an alert can only fire when the app runs: in the foreground, or in a background refresh that iOS schedules at its own discretion.

## Filing watch and filing notifications

| Layer | Source | Behaviour |
|---|---|---|
| Server watch | `backend/owner_filing_watch.py` | Checks NVDA, AAPL, GOOG, TSM, ANT, AMD and AVGO. Each issuer is due every 30 min (retry after 15). Keeps at most 100 items in a 256 KB state file. Can queue brief generation for qualifying layouts. Route `GET /owner/v1/filing-watch` |
| Listing watch | `backend/owner_listing_watch.py` | Companies the user follows, at most 20. Routes `GET/POST /owner/v1/listing-watch` |
| App delivery | `App/FilingAlertDelivery.swift` (`FilingAlertStore`) | Diffs each snapshot against a stored baseline (400 identities). Filings older than 7 days are recorded quietly, not announced. Notifications use stable IDs `kea.filing.v1:<id>`, so a repeat check never notifies twice |
| Cadence | `KeaApp.swift` | Foreground every 120 s. Background refresh (`com.dylanszeto.kea.filing-refresh`) earliest 30 min after backgrounding |
| Permission | Settings › Filing notifications, or onboarding | Asked only when the user turns it on |

**Requirement:** owner connection, onboarding complete, not in sample mode. Members have no filing alerts yet.

Detail: [FILING-WATCH.md](../FILING-WATCH.md).

## Price alerts

`App/PriceAlertsViews.swift`. Rules (company, above/below, USD price) live in UserDefaults `kea.price-alerts.live.v1`. `PriceAlertChecks` compares them with quotes from the owner market route, on demand ("Check active alerts") and while the Updates screen is open. Results stay in memory. Rules can be edited, paused, resumed and removed.

Members can't use it: there is no member quote source.

## Earnings calendar and reminders

- **Dates:** `backend/issuer_calendar.py` reads first-party investor-relations pages for eight issuers (30 min cache). Route `reporting-calendar`. The bundled `Listed-earnings*` archives cover reported quarters.
- **App:** `App/EarningsCalendarViews.swift` shows the month view (Upcoming/Reported, day chips, scope, dividends for linked accounts). `App/ReportingReminderViews.swift` schedules local `UNCalendarNotificationTrigger` reminders for confirmed dates only; an unconfirmed date never gets a reminder.
- `App/MacroCalendar.swift` holds macro events.

## News

| Source | Where | Notes |
|---|---|---|
| Issuer RSS | `backend/issuer_news.py`, route `issuer-news` | 14 symbols, 15 min cache, first-party only |
| Analyst news scan | `backend/analyst/newsscan.py`, `analyst-news` routes, Supabase `kea_news` | Fan-out web search, clustered and corroborated events ([analyst](analyst.md)). Available to members through Supabase |
| In-app alerts | `App/MarketNewsViews.swift` | The "News & alerts" sheet has articles and disclosures, plus in-app alert rules by company and topic. Read and unread state is kept on the device |

## Watchlist digest and audio briefing

`App/InvestorDigestViews.swift`: a dated digest of updates for the watchlist or linked holdings. **Play briefing** reads it aloud with on-device speech (`AVSpeechSynthesizer`; the `audio` background mode keeps it playing). There are chapter controls, a transcript and a mini-player above the tab bar.

## Intended versus actual

| Intended ([PRODUCT.md](../PRODUCT.md), [LAUNCH-FTUE](../LAUNCH-FTUE-AND-FUNNEL.md)) | Actual |
|---|---|
| Opt-in material-event alerts that open the relevant brief or memo | Filing alerts exist for the owner only. Memo change-condition alerts don't exist |
| Return triggers for members: filings, a requested analysis being ready, price levels, new calls | None can reach a closed app, because there is no remote push. See [future: push notifications](../future/push-notifications.md) |
| Independent licensed news | Issuer RSS and the analyst's web fan-out only |

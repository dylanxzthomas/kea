# Canonical native research workflows

Updated November 23, 2026. The table below describes the current development checkout. See [BUILD-STATUS.md](BUILD-STATUS.md) for simulator and iPhone verification. Read with [ARCHITECTURE.md](ARCHITECTURE.md), [API-CONTRACT.md](API-CONTRACT.md), [PRODUCT.md](PRODUCT.md), and [BRAND-AND-UX.md](BRAND-AND-UX.md).

## Product and navigation

Build a full company-research experience using Seeking Alpha's product workflow as a reference, with original native interaction, branding, writing and permitted data. **Design and execution can be the primary differentiation; novel AI features are unnecessary.** Do not reduce the app to filings, a chat box, a thesis journal or a contract calculator. Preserve expert depth through progressive disclosure instead of removing financial evidence.

Kea opens to Portfolio by default and has Today, Companies, Updates and Saved alongside it. Each tab retains its own navigation history. Settings is a toolbar destination. Company detail resolves current and locally saved research, and a saved private brief opens its exact retained version.

| Investor goal | Current route | Result |
|---|---|---|
| Scan the companies I follow | Today → Today watchlist | Followed companies can be sorted by saved order, latest reported period or comparable quarterly revenue growth. Edit changes the saved company selection and order. Each verified figure retains its exact period and original source. |
| See which followed stocks moved | Today → Watchlist market moves | With a configured price feed, Kea ranks large moves since the previous close from a common market day. Each company keeps its feed and trade time and opens the company screen. Fictional samples stay labeled. |
| Review my holdings | Portfolio → Manual portfolios → select one portfolio or All portfolios | See individual and combined local holdings grouped by portfolio, with cost and supported quote-based totals kept by currency. Tap a holding to open the company. Portfolio updates follows the selected scope. The explicit SEC check sends only held ticker symbols to the private service. |
| Review brokerage holdings | Portfolio → Linked accounts | Choose All accounts or one investment account. View positions, cash and reported sync times. A covered holding can open full research and show an independently timed price when the market source is configured. Other USD stocks and ADRs on supported exchanges open SEC records after Kea matches the ticker and venue. [Connection requirements](BROKERAGE-CONNECTION.md) |
| See the same stock across several accounts | Portfolio → Linked accounts → All accounts → Positions by stock | Review net shares and expand Accounts to see the individual positions and their quote times. Try sample accounts covers the same workflow offline with clearly labeled fictional data. |
| See the most important information about your holdings at launch | Portfolio → select an account or manual portfolio → What changed | The selected scope leads with checked position value or saved cost basis, followed by relevant filings. Covered issuer filings can appear while additional holdings are checked. The timestamp marks the oldest successful check across the covered scope. Track holdings manually opens the portfolio editor from an empty brokerage view. |
| See recent reports for manual holdings before connecting | Portfolio → Manual portfolios → What changed | Read original reports from the last 30 days in the included archive. The preview follows the selected portfolio and exact saved listings. Tap the source beside a reported figure. |
| See upcoming reports for your holdings | Portfolio → Linked accounts → choose an account or All accounts → Upcoming reports | Show confirmed dates for supported holdings with their original sources. The calendar opens in Upcoming, explains gaps, and returns to the selected account. |
| Check scheduled dividends for holdings | Portfolio → Linked accounts → Upcoming reports → Dividends | Read exact issuer-declared amounts for NVIDIA common shares and TSMC’s U.S. ADSs. Kea keeps estimated ADS amounts, record dates and scheduled payments distinct. Each line opens the original issuer source. |
| Connect a brokerage | Portfolio → Linked accounts → Connect a brokerage or Link another brokerage | A configured server opens the short-lived SnapTrade consent page after the reader taps. The reader grants read-only access there. Kea rechecks accounts on return and keeps their reported sync times visible. [Connection requirements](BROKERAGE-CONNECTION.md) |
| Explain a portfolio’s latest price move | Portfolio or Linked accounts → Since previous close | See the greatest estimated price effects within the chosen account or manual portfolio. Current recorded positions are weighted by their own checked price changes on the latest common market date. Quote coverage and source timestamps remain visible. |
| See account value over time | Portfolio → Linked accounts → Account value over time, or All accounts → Total value over time | Scrub provider-dated value estimates and switch time ranges. The combined chart adds values only on shared dates for accounts in the same reported currency. A coverage list names included and unavailable accounts. [SnapTrade estimated balance history](https://docs.snaptrade.com/reference/Experimental%20endpoints/AccountInformation_getAccountBalanceHistory) |
| Review account activity | Portfolio → Linked accounts → choose an account → Activity | See up to 100 recent provider-reported transactions from the past 90 days, including buys, sells, dividends, deposits and withdrawals. Kea preserves the dates and signs of the reported amounts and identifies their currencies. Sample accounts show labeled fictional activity. [SnapTrade account activities](https://docs.snaptrade.com/reference/Account%20Information/AccountInformation_getAccountActivities) |
| Listen to updates | Today → Watchlist digest, or Portfolio → Portfolio updates → Play briefing | Hear the selected day’s filings and issuer updates, plus dated price moves when quotes are available. While disconnected, the same player reads the included SEC reports for eligible followed stocks or manual holdings. Include stock screen ideas adds up to two stocks outside the selected list, ranked by reported quarterly revenue growth. The transcript keeps the stock screen's own date and SEC links. After play, the bottom bar keeps pause, resume and the same sourced transcript available across tabs. System controls use the title Kea briefing. [Apple system audio controls](https://developer.apple.com/documentation/mediaplayer/mpremotecommandcenter) |
| Check what changed across linked holdings | Portfolio → Linked accounts → choose an account or All accounts → Portfolio updates | The digest checks up to three recent SEC filings per eligible wider holding on open and refresh. These appear with the retained monitored events for the selected account. An exact filed event opens its original SEC document. |
| Follow filed changes for another company | Companies → SEC listing → Follow filings, then Updates → Followed stock filings | Confirm the exact company once. The private server checks the selected listing between app visits. See the original dated filings and the time of the last successful check. |
| Follow selected stocks from a portfolio | Portfolio → Follow filings → select eligible holdings | Select the stocks from the current account or manual portfolio. Updates shows their original filings, and Portfolio's What changed includes matching reported figures when the watch has verified them. |
| Bring in or export positions | Portfolio → Import positions from CSV when a brokerage is unlinked, or Manual portfolios → Manage portfolios | Open a current holdings file, map its columns and choose one account if needed. With a private connection, verify wider listings by ticker and any exchange or SEC issuer in the file. Choose the listing when the file has no exchange. Check the preview before saving. Exports keep positions and include the exchange and SEC issuer for verified wider listings. |
| Research a company | Companies → a ticker → Research or Financials | Original brief, filing, and issuer earnings links. Financials exposes Recent and Long term, cash flow and balance sheets, and the calculations in Fundamentals. |
| Scan followed companies before connecting | Today → Followed companies | See included SEC revenue for the followed stocks Kea has coverage for, with the fiscal period and year-over-year change when comparable. Open the company or the original filing from the same row. |
| Read financials before connecting | Companies → AAPL, NVDA, GOOG, GOOGL, TSM or ANT → Financials | Read the included public SEC figures, their original filing links and the dated history where covered. Anthropic opens its unaudited prospectus quarters and TSMC includes its verified quarterly report. Connecting allows the app to check for newer filings. |
| Compare reported numbers before connecting | Companies → Screen and compare, or Company → Financials → Compare with peers | Select a reporting period and add up to four supported listings. The table keeps each company’s original period, currency, basis and source visible. |
| Check a covered company's latest results | Company → Overview → Reported revenue | See the reported period, year-over-year change and, when operating income matches the same filing and period, calculated operating margin. The prior-year disclosure retains the amounts and any separate filing link. Tap revenue to open Financials for that reporting period. |
| Open a specific company section from search | Companies → type an exact covered ticker → Financials or Research | Opens the selected section. Back returns to the same search, including when Alphabet share classes have similar tickers. |
| Open an original statement from search | Companies → search `AAPL cash flow`, or choose Statements on an exact ticker result | Open the selected income statement, balance sheet or cash flow with its period and source. Switch statement or return to All financials in place. Back keeps the original query. |
| Investigate a historical reported figure | Company → Financials → Annual or Quarterly → Long term | On a covered issue, move through the chart or choose a fiscal date. See the reported amount and open the filing that contains it. The included archive works before connecting and quarterly gaps remain visible. |
| Check how the business is growing and how profitable it is | Company → Financials → Profit margins or Long-term revenue growth | Switch among eligible margins and pick a fiscal period. Open the two reported figures’ shared filing. Annual revenue shows three-year or five-year growth where both fiscal-year values are available. |
| Open longer financial history for an included directory listing | Companies → search a listing such as Micron → Financial history | Pick Annual or Quarterly, select a chart period and open the original filing. This path works before connecting for 24 exact listings. Compare annual figures also uses their longer eligible annual histories. |
| Read an included balance sheet or cash-flow statement | Companies → exact listing → Financial history → Balance sheet and cash flow | Choose a statement, Annual or Interim, and the period. Open the original SEC filing. Where an annual cash-flow proxy is available, DCF scenarios can use it with the user’s assumptions. |
| Read the public business and filing record | Companies → exact listing → About and filings | Open the latest included annual business discussion, check the SEC industry and browse dated originals before connecting. |
| See where a business earns its revenue | Company → About → Revenue breakdown | Choose Annual or Quarterly when available. Each row shows the segment’s actual amount, share of consolidated revenue and comparable prior-year change. Open the original report from the same reader. |
| Find another listed company | Companies → search by ticker or company name → SEC listing | On a connected private desk, read original business and revenue excerpts where available, browse annual and quarterly figures, switch among as-filed statements, and open their original sources. A covered listing opens its full Kea company screen when the issuer matches. |
| Add a verified listed holding | SEC listing → Add to portfolio | Pick a manual portfolio and enter shares. Add average cost when you have it. Listings in the included archive can be added before connecting. Kea retains the issuer, venue and ticker and opens the exact company from Portfolio. |
| Refresh a manual portfolio from a full holdings file | Portfolio → Manage portfolios → Import positions from CSV → Replace portfolio from file | Review the incoming holdings and the exact symbols absent from the file. A separate confirmation updates only the selected portfolio. Confirm import keeps holdings absent from the file. |
| Review Robinhood account activity before linking a broker | Portfolio → Manual portfolios → choose one portfolio → Imported activity → Import activity CSV | Choose a U.S. account activity report up to 1 MiB in Files. Review the account, date range, reported fill prices and new rows before confirming. Filter to trades, dividends or cash. Overlapping exports match the date, transaction, quantities and amounts and preserve repeated fills in the same report. Clear history from the Activity menu. [Robinhood activity reports](https://robinhood.com/us/en/support/articles/finding-your-reports-and-statements/) |
| Track shares with unknown cost | Portfolio → Manual portfolios → Add position | Save the stock, shares and currency. If Kea has a checked price, it can show market value. Cost basis and gains for that currency need every holding’s average cost. A holdings CSV can leave cost empty. |
| Understand what changed in the latest report | SEC listing → What changed | Read a quarterly or annual comparison with the issuer's reported prior period from the same filing. Figures and changes show the original unit, fiscal intervals and SEC source. |
| Compare two listed stocks | SEC listing → Compare with another stock, or Company Financials → Compare with peers → Compare with another listed stock | Choose another issuer and an annual metric. The chart keeps each stock’s reporting dates, and shared figures can be compared when the fiscal periods, units and accounting basis align. |
| Read analyst estimates and rating changes | Company → Research → Earnings & estimates | With the optional licensed provider, choose an annual period to see forecast ranges or read dated firm actions. Company-reported figures have their own section and sources. |
| Estimate a company's value | Company → Financials → Valuation and dividends → Discounted cash flow | Start with same-filing annual cash flow, a net debt proxy and reported common shares for Apple, Alphabet, Microsoft, NVIDIA or TSMC, or enter your own assumptions. The dated inputs are available offline. TSMC preserves original TWD and a per-ADS share basis. Edit growth, the discount rate, and long-term growth. Tap the five-year chart or check sensitivity to different rates. [Firm cash-flow valuation](https://www.cfainstitute.org/insights/professional-learning/refresher-readings/2026/free-cash-flow-valuation) |
| Understand where revenue comes from | Company Overview → About → Revenue breakdown, or Financials → Annual or Quarterly → Revenue breakdown | See the original categories, period totals, shares of revenue, prior-year growth and the original report. Amazon, Meta and Microsoft have three reported annual periods and the latest covered quarter against its comparable prior year. Microsoft's different quarterly and annual segment bases are labeled. NVIDIA shows its Data Center categories. TSMC highlights the largest year-over-year platform increase in New Taiwan dollars. |
| Compare TSMC's monthly sales | TSMC → Overview → Monthly revenue → View monthly history | Select a month on the chart or picker to view the current and prior-year amounts in New Taiwan dollars and open that month’s original Form 6-K. |
| Screen companies I follow or own | Compare → Screener → Companies | Apply an existing filter or saved screen to all covered companies, followed companies or one named portfolio. The selected comparison remains available above the screener. Holdings outside coverage and missing reports are identified. |
| Discover stocks by reported fundamentals | Companies → Stock screener | Rank covered SEC issuers by quarterly or annual revenue growth or operating margin, or compare annual operating and free cash flow margins. Expand Figures and source for the original reports, dates and amounts. Select a result to open that exact listing. |
| Screen by balance-sheet liabilities | Companies → Stock screener → Lower liabilities | Choose a quarterly or annual view with the lowest liabilities-to-assets ratios first. Expand the result to compare total liabilities and total assets from the same statement date and open the original filing. |
| Find improving or deteriorating profitability | Companies → Stock screener → Operating margin change | Choose quarterly or annual and optionally narrow to one SEC industry. Review both margins and the change in percentage points. Expand to verify the four amounts and both periods in one original filing. |
| Start a fundamentals screen quickly | Companies → Stock screener → Start with a screen | Choose Profitable growth, Improving margins or Cash generation. The screen sets the period, ranking metric and any thresholds. Edit the filters or keep the current industry. |
| Screen stocks before connecting | Companies → Stock screener | Use the dated included SEC archive for every ranking and both growth and margin thresholds. Open the stock’s available in-app Financials or included stock page and exact filing. Industry filters use the connected archive. |
| Compare two listed stocks before connecting | Included SEC listing → Compare annual figures | Search for a peer in the included SEC archive. Switch between available annual revenue, operating income and operating cash flow and open either original filing. Kea shows the difference when the reporting periods and accounting basis align. |
| Follow more listed stocks offline | Included SEC listing → Follow on this iPhone → Today | Keep the exact ticker and venue on this iPhone. The dated figures in Today open the same listing and original filing. For automatic filing alerts, connect and choose Follow filings on the company. |
| Find a wider SEC stock before connecting | Companies → search ticker or name → Included SEC listings | Open the verified ticker, issuer and exchange. Switch between available quarterly and annual figures, read the ratios by filing and open exact original reports. The connected directory has broader coverage. |
| Find companies that meet both growth and profitability criteria | Companies → Stock screener → Filter growth and margin together | Choose two minimum percentages. See both rates, rank by either measure, and expand the three reported values with their shared original filing. Kea saves the selection locally. |
| Screen one industry | Companies → Stock screener → Industry | Search by industry name or SEC code. Apply one of the reported rankings, or use the growth and margin floors together. Expand a row for both the original financial report and the issuer's SEC industry record. Kea remembers the selected industry. |
| Screen a company’s industry directly | Company → Overview → Same industry → Screen industry | Open the screener prefiltered to its verified SEC industry code. Back returns to the company. This visit keeps the general screener’s saved industry selection. |
| Reopen a peer group | Compare → Saved comparisons | Save two to four exact listings with the Annual or Quarterly period. Reopening uses current figures and identifies saved listings currently outside comparison coverage. The menu also supports renaming and removing a group. |
| Find a specific SEC filing | Company → Sources → Browse all filings | Search by accession, filing date or form and combine search with category filters. Open the original document or its filing index. Check for all supported recent filings from the same screen. |
| Compare or screen stocks | Companies → Screen and compare stocks, or a company’s Financials → Compare with peers | Up to four peers, retained reporting period, named filter rules, and sourced financial figures. Reported diluted EPS matches the selected fiscal interval. The table and CSV include the comparable prior-year figure and source when available. |
| See what changed | Today → What changed, or Updates → Now → Watchlist digest | Scan up to three distinct followed issuers. Each highlight opens its exact event in Updates. The digest includes dated filing events and issuer headlines. Updates keeps the selected Now or Upcoming view when returning. |
| See included reports from the watchlist | Updates → Now → What changed | Read the included filings published in the past 30 days for followed companies, with figures where the filing supports them. Open the original document or the exact company. The same preview can appear while the private service checks for newer items. |
| Read an original company announcement before connecting | Updates → Now → News & alerts | Open a dated issuer announcement or included SEC report. Filter to your watchlist or a single company and open the original publisher inside Kea. |
| Find a published Micron event before connecting | Updates → Upcoming → Earnings calendar → December 2026 | Browse the December 1 technology-conference appearance and December 17 earnings call, both with original issuer announcements. Following the exact Nasdaq listing also puts its included events in Upcoming. |
| Widen the filing feed | Updates → Now → My watchlist or All monitored | Start with announcements from the issuers you follow or switch to every monitored company. Kea remembers the view and its scope. Opening a specific filing still shows that filing even if its issuer is outside the selected scope. |
| Check what a company reported | Updates → Upcoming → Last reported or Earnings calendar → Reported | See the latest covered releases for followed companies and open the original evidence. The full calendar expands reported results for the fiscal periods and same-exhibit prior-year figures. |
| Find a confirmed investor event | Updates → Upcoming, or Company → Research → Next confirmed event | Open the event’s published time and announcement and set a device reminder. NVIDIA’s investor conferences are labeled separately from earnings calls. |
| Check published events before connecting | Updates → Upcoming | See included issuer dates for followed companies where available, then open the original calendar. The checked date identifies the snapshot. Set a company reminder after Kea can confirm the current schedule. |
| See U.S. economic dates for stock research | Updates → Upcoming → U.S. macro calendar | Open published jobs, CPI and Fed dates, with the publisher one tap away. Scheduled release times use the iPhone’s local time zone. Tentative meetings keep their announced Eastern calendar dates, including the October 2027 strategy meeting. [Fed announcement](https://www.federalreserve.gov/newsevents/pressreleases/monetary20261112a.htm) |
| Remember a reporting date | Updates → Upcoming → Remind me | Get an at-a-glance view of issuer-confirmed dates for followed companies and pick a local reminder. The notification opens the exact event and its original issuer schedule or the matching reported TSMC results. Kea identifies issuers whose current schedules it couldn't verify. The full earnings calendar remains available for broader or portfolio-specific views. |
| Get a notification for a new followed filing | Updates → Now → Filing notifications | Opt in and choose filing types. A first verified check records current filings quietly. The list keeps the latest 40 notifications scheduled for the active connection. Tap an alert or its history row to open the exact filing. Kea checks when you open or return to the app. With an active connection, iOS may also let Kea check in the background. |
| Check a share-price target | Updates → Price alerts, or a company’s Overview → Price alerts | Saved, pausable targets and an explicit comparison with a verified USD quote when available. Sample mode lets the user run the same check using fictional prices. |
| Check if a stock moved with the market | Company → Overview → Compare performance | Choose the S&P 500 fund SPY or Nasdaq-100 fund QQQ. Both percentage lines start at the first shared bar and keep the selected range. Scrub to read both values, or pick Price only to return to the stock chart. A configured price feed supplies the comparison. |
| Check which filings appeared in a chart range | Company → Overview → Filings on this chart | Visible earnings and periodic filings for the same issuer appear on the price chart. Open the original SEC document and return to the chart. Intraday marks use recorded publication times, and daily charts mark the matching exchange date. |
| Understand a company's business | Company → Overview → How it makes money | Read a one-sentence explanation, then jump to the revenue model, customers and company background. Covered companies also offer the reported Revenue breakdown and original filing. Anthropic and NVIDIA show sourced customer-concentration figures for the stated periods. |
| See what a company announced recently | Company → Overview → Company news, or About → Announcements | Scan up to two recent attributed publisher headlines and open the originals. Anthropic and TSMC link to their official news pages from About. |
| Scan recent filings, insider activity and similar companies | Company Overview or SEC listing → Latest filings, Insider activity or Same industry | Open one of three recent original filings, view the details of reported Form 4 transactions, or move to another supported company with the same verified SIC classification. The private service supplies each preview and Kea checks issuer identity before rendering it. |
| Compare your own valuation assumptions | Company → Financials → Valuation and dividends → DCF | Start with dated reported inputs where covered, edit the assumptions and save a Base, Downside or Upside case. TSMC’s original TWD inputs can seed the NYSE ADS calculation using the filed share ratio. Saved estimates retain the currency and share basis. |
| Check declared TSMC dividend dates | TSM Financials → Valuation and dividends → Declared dividends | See the U.S. ADS ex-dividend, record and scheduled payment dates, with the issuer’s estimate marker for USD amounts. Expand the separate Taiwan common-share terms or open the original announcement. |
| Read a full year through the latest comparable filing | Company → Financials → Trailing 12 months | See the exact period and financial figures. Open the calculation and original annual and interim filings. A full fiscal year is shown directly when it is the latest compatible period. |
| Compare two companies’ trailing financials | Trailing 12 months → Compare trailing financials | See common figures with each closing date, currency and accounting basis. Kea shows a comparison of operating margins when the windows align within seven days and the basis and currency match. Both companies’ sources remain available. |
| Read earnings and the original materials | Company → Research → View earnings documents | Choose a quarter in the revenue chart to read the reported revenue, diluted EPS and available margin figures. Linked investor materials follow the selected release date. Four included releases cover NVIDIA, Apple and Alphabet. TSMC shows two included releases in the issuer's stated currency and accounting basis. The original documents open online. |
| Check reported earnings before connecting | Updates → Upcoming → Last reported, or Earnings calendar → Reported | Open the latest included releases for followed companies or browse the included earnings by month with their exact sources. A connected calendar can add newer reports. |
| Check management’s outlook and earlier guidance | Company Research → View earnings documents | NVIDIA's earlier guidance range and reported quarter appear together when both original releases establish the same fiscal period. The next-quarter outlook stays dated. TSMC and Broadcom also show comparable results and earlier guidance where verified. |
| Reopen an exact piece of research | Saved → search by ticker, company or title → a brief | Retained version and original evidence, including offline saves with available access. Private research and Company notes remain available above the results. |
| Keep my own notes | Company Research → Company notes, or Saved → Company notes | Local thesis, original evidence links, decision criteria and questions. Notes use the exact stock and issuer and can be searched offline. |

### Route identity and return behavior

These are logical route names, **not registered URL schemes, shipped universal links or final API paths**:

| Route | Required identity | Landing and return |
|---|---|---|
| `today` | Filters and prior scroll anchor | Restore the previous feed after reader dismissal. |
| `company(symbol)` | Server-supported symbol/company identity | Company home, with origin retained if opened from Today. |
| `secListing(listing)` | Ticker, exchange and CIK confirmed by SEC | Opens the issuer record, annual financials and recent filings. Returning to Companies preserves the query. |
| `companySection(symbol, section)` | Registered company and one native company section | Opens Research, Financials or Sources directly and retains the originating tab. |
| `companyFinancials(symbol, selection)` | Registered company, period and metric | Preserves the comparison period when opening a peer and returning. |
| `brief(id, version?)` | Stable brief ID; optional immutable version | Reader. Resolve independently of the currently loaded feed. |
| `evidence(id, locator?)` | Stable evidence ID; optional supported locator | Sheet over the current reader; dismissal restores paragraph position. |
| `saved` | Local saved item/version | Open saved snapshot even if the latest service version is unavailable. |
| `earningsCalendar` | Local month, company and reporting-period selection | Opens from Updates and keeps the selected month and filter on return from a company. |
| `reportingEvent(symbol, eventID)` | Exact symbol and verified issuer event identity from the app’s notification | Opens the dated event, its original schedule and company research. If the issuer schedule changes, the event page leads back to the current calendar. |
| `filingUpdate(symbol, eventID)` | Exact ticker and filing event identity from a followed-company update or local notification | Opens that filing in Updates. If disconnected, reconnect from this page and keep the requested filing. |
| `investorDigest` | Private watchlist and reviewed date | Opens dated disclosure and issuer-news receipts with original-source or exact-brief actions. |
| `priceAlerts(symbol?)` | Optional directory ticker | Opens the general or company-specific rule list and preserves the originating stack. |
| `companyNotebook(symbol)` and `notebook` | Directory ticker for a company page, or the local archive | Opens company notes or the search index. A return to research checks that the current ticker still names the same issuer. |
| `alertPreferences(company?)` | Company/event family if applicable | Preference sheet; save returns to the company or Settings. |

The integration owner registers the eventual scheme/domain and validates external route input. Unknown IDs get a recoverable unavailable screen with Companies/Today navigation, not a blank view or unrelated fallback. A deep link must not require that a company is already followed. If a new window/session starts from a link, Back returns to its containing tab; if opened within an existing session, preserve that session's origin.

## Global state contract

- **Loading:** retain stable company identity and screen layout. Skeletons never display plausible generated facts. Loading one section must not block already-acquired sections.
- **Empty:** distinguish no followed companies, no matching items, no supported source, unsupported research section and successfully checked/no new material. Each offers the relevant next action.
- **Failure:** show the affected operation, retry and available retained material. Preserve local follow/save/question drafts. A source failure is not “no change.”
- **Partial:** render completed sections with section-specific coverage. Do not collapse the entire company page because a transcript or metric is unavailable. Do not imply an empty bull/bear array means no investment risks.
- **Read:** implemented local state records last opened brief ID, approximate reading anchor and viewed evidence IDs, alongside saved snapshots. Independent remote version-aware reading history remains a target. Opening is not evidence of comprehension.
- **Freshness:** publication, retrieval, last successful source check and feed assembly are different times. Show the relevant dates at the point of use; no “live” badge merely because a request succeeded.
- **Offline:** saved/cached content carries its timestamp and retained status. The app retains only connected items for still-followed companies during a refresh, labels failed-refresh retention and keeps the prior successful clock. Restored caches are semantically validated; rejected originals are preserved for recovery. Never claim a successful refresh or silently relabel an old item as new.
- **Fictional fixtures:** `mode=demo`, `is_demo=true`, `coverage=illustrative` stay visible on cards, company sections, reader, evidence, saved records and shares. Live failures never substitute samples. Switching modes cancels obsolete requests and does not mix datasets.

## 1. Onboard and follow

**Entry:** first launch → welcome → primary **Explore sample research** opens a clearly fictional brief directly. No company selection, account, permission, connection or paywall is required for that learning example. Company selection and connection are optional secondary actions. A returning empty following state offers Companies; each row's separate Follow control changes following without navigating. No fictional performance is represented as real company research.

**Next state:** selected company remains followed across restart. Following is not ownership and needs no shares, brokerage connection, risk quiz or trading credentials. Removing a company removes feed targeting; it does not delete saved research.

**States:** directory loading/error has retry; no search match says “not currently supported” rather than creating an invented company. Save failure retains the session choice and displays persistence status. Production onboarding must not ask ordinary users for a backend URL; current connection configuration remains a development-only flow until a hosted service is chosen.

**Dependencies:** v1 `GET /v1/companies`, local follow store and current feed request. Directory is currently bounded; no global ticker-search claim. Acceptance: choose/follow/unfollow/restart without duplicates or lost saved items.

## 2. Research a company for the first time

**Entry:** Companies → search → company, or ticker on a brief → company. The landing is an authoritative company workspace, **not only matching items from Today**. Follow is optional.

**Content order:** identity/coverage → business and revenue drivers → key operating questions → latest original research → relevant financials/earnings → constructive/cautious arguments → source history. Show a concise default and expand deeper metrics, statements and related documents in place. Do not show unsupported quotes, rating stars or buy/sell scores to imitate a complete platform.

**Actions:** expand a section; tap a metric for period/unit/accounting definition and calculation; switch comparable supported periods; open an event/research item; inspect supporting evidence; save research; ask a contextual follow-up when available. Back restores the company section, not the top of Today. Returning later resumes the company context while clearly indicating newly available research.

**States:** load overview and event list independently. “Business overview not acquired” is different from “business has no drivers.” Missing financials/earnings receive an honest section state and original-document route. No estimates or next earnings date unless verified. Show actual versus guidance versus consensus separately. No score is calculated from incomplete metadata.

**Dependencies:** additive `/v2/companies/{symbol}/overview` and `/v2/companies/{symbol}/briefs`, supported financial facts and source-backed overview. Current v1 company record has only symbol/name/CIK; feed filtering cannot supply business, drivers, risk or financial statements. A metadata-only company page does not pass the first-time research milestone.

**Acceptance:** a reader can explain the business, find a material numeric fact with its period and source, and locate a substantive open question. Unsupported sections remain clear without making the whole page unusable.

## 3. Read daily updates

**Entry:** Today, pull-to-refresh, company-follow change, or a later digest link. Cards show company, event/research headline, a short informative lead, type, publication time and coverage. Group repeated coverage of one underlying development once event identity is available; do not claim deduplication from identical titles alone.

**Action:** open card → brief; tap company → company; filter → matching items without clearing reading position unnecessarily. Returning restores scroll/filter and marks the opened version, rather than making the card vanish. New-version indicators are separate from unread indicators.

**States:** no companies → choose companies; no matches → clear filter; successful empty check → no new supported items; provider error → retry/partial actual items with warnings. A metadata filing card says **Filing notice** and opens source metadata, not fabricated performance analysis. Refresh should cancel outdated requests and prevent old results winning a race after changing follows/mode.

**Dependencies:** current `/v1/feed?symbols=…&mode=…` projection remains valid. v1 embeds Brief content; target event grouping/read-version metadata needs an additive contract. No continuous monitoring is implied by manual refresh.

## 4. Read original research or an event brief

**Entry:** Today, Company or Saved → `brief(id, version?)`. An original research article means our own permitted, attributable authored/synthesized work; a linked issuer document remains an external source. Do not display republished Seeking Alpha articles.

**Hierarchy:** title → company/date/coverage → central finding or overview → supporting facts and relevant metrics → competing assumptions/interpretations → known unknowns/what to watch → evidence. Original longer research can add headings/charts later; the current Brief schema is a short reader, not a rich-article schema.

**Actions:** bookmark; inspect claim citation; expand a metric; open company; optionally save a question; share only a provenance-bearing summary when the rights policy allows. Do not force symmetrical bull/bear paragraphs when evidence only supports one view. Clearly distinguish app interpretation, management statement and externally authored opinion. No fake author byline or consensus.

**States:** valid embedded v1/saved snapshot opens immediately. Independent deep-link loading uses target detail lookup. If updated, keep the viewed version and offer latest; never rewrite a saved conclusion silently. Unavailable detail offers original source if known. Reading/background/source visits preserve drafts and anchor.

**Dependencies:** v1 `Brief` for current reader; additive `/v2/briefs/{brief_id}` with immutable version identity and supported content blocks. Claims still reference existing evidence IDs. Acceptance includes correct labels and an independently resolvable brief outside Today’s current results.

## 5. Verify evidence

**Entry:** tap a claim’s evidence token or Sources section → evidence sheet. Lead with the exact acquired passage where permitted, source title/owner, publication/retrieval dates and how it supports the claim. Include qualifiers, metric period and original-link action.

**Action:** switch among supporting sources; open comparable baseline; open original externally; dismiss → same claim location. A locator may be a page, section or supported paragraph anchor; do not present a generic URL as an exact deep link. No unrestricted third-party website fetch is driven by an arbitrary pasted URL.

**States:** metadata-only has no alleged document excerpt. If passage extraction failed, say so and offer the source document/locator. Expired permissions or missing source must not fabricate replacement quotations. Offline cached passage remains dated. Fictional evidence never opens a fake company document as though real.

**Dependencies:** embedded v1 `Evidence` supports excerpt/source display today; additive `/v2/evidence/{id}` supports stable lookup, locator and rights/availability states. Returning from the browser is UI lifecycle behavior to test on device, not something an unsigned build proves.

## 6. Ask a contextual question

**Entry:** company, brief or selected metric → **Ask about this** sheet with visible scope and source cutoff. User types a question or chooses a clearly phrased suggested question. The prompt includes only selected context; it is not an empty chat-first home screen.

**Next state:** bounded answer with claim-level evidence and missing-context disclosure; citations open the evidence sheet, then return to the answer. Broader data is requested explicitly, not implied to have been searched. Save an answer only with question, context/version and citations intact.

**States:** dismissing the sheet does not claim to cancel or refund a server attempt. Question text and request identity survive temporary navigation in the same connection; reconnect/relaunch clears the private in-memory question session. Unsupported questions return an explanation and source routes; a lost response retains the same request identity for recovery. An explicit new attempt after a known failure is distinct from replay. No personalized trade instruction, invented current price or unstated full-market search. Absent capability leaves the reader/source paths available.

**Dependencies:** the optional private [assistant contract](PRIVATE-ASSISTANT-API.md) is implemented separately from public v1. Real supported and insufficient-evidence questions have passed loopback inference and Swift HTTP validation. Native presentation is built; the combined new touch journey remains an explicit acceptance check. The private operator token is distinct from the server-only provider credential. This does not enable public chat or full-market search.

## 7. Save and return

**Entry:** reader bookmark → full local snapshot; Saved → chosen item → original viewed version. Optional question entry sits beside the saved research; it is not required to use the product.

**Actions:** remove bookmark, reopen evidence, visit company, inspect a newer version if available. Removing a bookmark is reversible within normal local behavior and does not unfollow the company. A newer brief appears as a separate update, not an overwritten historical record.

**States:** empty Saved explains how to save; persistence error says session-only. Missing service/latest version does not destroy the saved original. Old snapshots retain their original timestamps, evidence and demo flags. Source access can still expire; disclose this without removing the stored context.

**Dependencies:** local-state v2 implements full snapshots, save times, approximate read anchors, viewed evidence and onboarding state, including v1 migration and unreadable-file preservation. A remote immutable version ID and optional question state remain future additions. Cross-device sync is future; no account/sync guarantee. Acceptance: restart, reopen and distinguish the saved original from the current feed without network access. Settings also provides local inspection/export and confirmed reset; reset scope excludes earlier exports, remote research and device backups.

## 8. Select alerts and return from them

**Entry:** Company → alert control or secondary Settings → Alerts. Choose company, supported event family and cadence; explain coverage before asking OS permission. No functioning alert control is presented until actual monitoring/delivery exists.

**Action:** opt in → stored preference; later notification → independently resolved brief/version with **Why you received this**. Denied OS permission offers in-app preference state and system-settings route; it does not falsely report enabled push. Disable stops future delivery but preserves research.

**States:** permission pending/denied, source-monitor outage, delayed delivery and no qualifying new event are distinct. Deduplicate per user/event/version. A removed brief resolves to source/context or an unavailable screen. Optional prediction context later requires exact permitted venue/contract identity and must not imply causal stock-return forecasts.

**Dependencies:** future durable preferences, monitoring event log, relevance/deduplication, notification credentials, delivery receipts and route resolution. Current manual v1 refresh has **no active alerts**. Manual company enrichment jobs also do not establish continuous coverage. Ship after reliable research, not as a decorative bell.

## 9. Discover and screen — future depth

**Entry:** Companies → secondary Discover, once sufficient coverage exists. Start with transparent curated supported-company collections; a later screener exposes explicit filters, definitions and coverage universe.

**Action:** choose collection/filter → results with inclusion reason → Company → research → Follow. Return preserves the query. Save a screen only if the backend can reproduce it. Ranking cannot be called quant outperformance without a validated methodology.

**States:** no match is not provider failure; missing metrics are not zeros. Show universe/freshness and excluded unsupported data. Do not turn a four-company directory into a fake global market search. No fabricated trending count or personalized recommendation.

**Dependencies:** directory works now; broad financial datasets, licensed display rights, comparable normalized metrics, filter evaluation and saved-query support are future. This is a substantial retained product direction, deferred because data breadth is not a UI-only task.

## Seeking Alpha feature mapping

Official documentation verified in the research package on November 18, 2026; no additional paid-app hands-on test is implied. The retained **function** does not authorize copying data, content, appearance or brand.

| Reference capability | Retain / simplify / defer | Implementation direction and official source |
|---|---|---|
| Portfolios with optional share entry | Retain following; simplify setup | Separate following from holdings; [add symbols](https://help.seekingalpha.com/basic/how-to-edit-a-portfolio-add-or-delete-tickers). |
| Portfolio headlines | Retain; elevate native return context | Today → reader/company → preserved Today; [mobile headlines](https://help.seekingalpha.com/how-to-view-portfolio-related-headlines-articles-on-mobile). |
| Summary, factors, opposing views, peers | Retain company research; defer proprietary ranks/full peers | A real company hub with progressively disclosed evidence; [company summary workflow](https://help.seekingalpha.com/premium/how-to-assess-any-stock-using-premium-features-on-symbol-summary-pages). |
| Financial statements and period controls | Retain bounded supported metrics; expand coverage later | Comparable units/period/basis before charts; [Financials](https://help.seekingalpha.com/premium/where-can-i-find-the-financial-data-of-a-company). |
| Earnings/estimates/transcripts/AI insights | Retain event/evidence journey; estimates/transcripts gated by access | Do not fill unavailable sections with samples; [Earnings workflow](https://help.seekingalpha.com/basic/what-is-the-earnings-tab-and-how-do-i-use-it). |
| Contributor research and author history | Retain attribution and inspectability; defer network | Original research and source labels, not invented analysts; [author history](https://help.seekingalpha.com/premium/how-do-i-know-that-the-analysts-on-the-seeking-alpha-sites-articles-are-credible). |
| Ask SA | Retain contextual inquiry; optional private exact-version questions now implemented | Broader search remains separate. Current official docs already support Premium/PRO natural-language research; [Ask SA](https://help.seekingalpha.com/ask-sa-getting-started). AI is not the novelty claim. |
| Saved articles and stock notes | Retain; unify reader-to-saved path | Snapshot plus optional question; [article saving](https://help.seekingalpha.com/basic/how-can-i-save-download-or-share-an-article), [mobile notes](https://help.seekingalpha.com/basic/how-do-i-add-notes-to-my-portfolio-on-the-app). |
| Alerts and named screens | Retain as staged depth | Deliver genuine monitoring/screening before enabled controls; [iOS alerts](https://help.seekingalpha.com/iphone-app/how-do-i-enable-notifications-on-my-iphone-or-ipad), [screeners](https://help.seekingalpha.com/premium/what-are-screeners-and-how-can-i-discover-stocks-using-them). |

## Contract and implementation handoff

**Preserve `/v1/companies`, `/v1/feed`, their fields/enums and current Swift Codable validation.** Do not remove `coverage`, timestamps, evidence references or demo guards to make a new design easier. A new overview object must not be stuffed into `summary` and called a complete v2 migration.

The integration-reviewed target adds the following separately; endpoint presence in this document is a plan, not implementation status:

| Target dependency | UI requirement |
|---|---|
| `/v2/companies/{symbol}/overview` | Business/drivers/risks, known unknowns, supported financial evidence/arguments, per-section status and freshness. |
| `/v2/companies/{symbol}/briefs` | Company research/events independent of following and Today’s loaded result set. |
| `/v2/briefs/{brief_id}` | Independent detail resolution, immutable viewed version, richer content with existing claim-evidence semantics. |
| `/v2/evidence/{id}` | Stable evidence resolution, acquired passage/locator and source/permission availability. |
| `/v2/research-jobs` | Operator-only pilot enrichment request for an existing company, idempotency and pollable job state; no client-side worker/model keys. The account-free public app's Refresh reloads published research and coverage, not paid generation. Public submission requires a separately reviewed authentication/entitlement contract. |
| Contextual questions | The private assistant has its own reviewed closed contract. Public chat/search entitlement remains future work. |
| Alerts and screens | Separate reviewed future contracts; do not guess payload shapes in the native lane. |

Claude can build presentation/states against **labeled fixtures** while GPT implements service contracts. The branches must use identical reviewed fixture definitions, including unavailable/partial/demo variants. No native ad hoc JSON assumptions become production contracts without integration review. The private assistant uses exactly `queued`, `running`, `succeeded`, `failed` and `blocked`; dismissing its UI is not a `cancelled` provider receipt. Execution success is independent of publication: validated coverage and publication eligibility must be checked before the UI presents new research or removes warnings. Root engineering docs define exact statuses and schemas. Pilot operator controls must not appear as enabled public generation controls.

## Release stages and acceptance walkthrough

| Stage | Required flows | What may honestly be claimed |
|---|---|---|
| Current scaffold | v1 directory/following, demo/live feed reader, embedded sources and local saved Brief | Native reader scaffold; live coverage is SEC filing metadata. Generic builds and fixtures are not device UX or provider-quality tests. |
| Native design proof | Three-tab target; full company/reader/evidence/Saved states using visibly fictional fixtures | Original design and interaction prototype, not acquired current company research. |
| Minimal first research release target | 1–5 and 7 end to end for a small supported universe, including substantive source-backed company overview and at least one original supported research brief | A bounded company-research app. No automated alerts, broad screens, contributor network or contextual chat unless separately completed. |
| Expanded release | 6, 8 and 9 after their service/data gates; richer financials and earnings coverage | Only actually operating and verified features, with coverage stated. |

Implementation acceptance scenario: launch → choose a supported company → explain its business from acquired material → inspect a financial fact's period/source → open original research → inspect a deciding passage → return to the exact reading location → save → restart → reopen the same version → refresh → distinguish a genuine new update from a source failure. Repeat with partial source coverage, no network, missing detail ID, denied persistence, changed company selection during load and explicitly fictional mode. A successful first release must pass the non-chat research journey; a beautiful metadata feed alone does not satisfy it.

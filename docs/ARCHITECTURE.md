# Kea: canonical engineering architecture

> **Stale (December 10, 2026).** Pre-launch architecture. The current design is in [design/](README.md#design-docs-how-each-subsystem-works), starting with the [system overview](design/system-overview.md). Status of every doc: [docs index](README.md).

The November 28, 2026 revision describes the private pilot and the current iPhone workflows. Integration lives in the `/Users/dylanszeto/Projects/kea-development` worktree on `gpt/product-focus-08`. The old AI Investment Analyst remains a separate project.

Read with [PRODUCT.md](PRODUCT.md), [WORKFLOWS.md](WORKFLOWS.md), [API-CONTRACT.md](API-CONTRACT.md), and [IMPLEMENTATION-PLAN.md](IMPLEMENTATION-PLAN.md). Product research and design hypotheses live in the Seeking Alpha research documents. A future implementation must update its status rather than quietly turn a target into a claimed capability.

## Product and engineering decisions

Kea opens to Portfolio. Select one linked account, all linked accounts or a manual portfolio to see positions, their coverage and what changed. A holding, Companies search, Today or Updates leads to a common company overview, reported financials, comparable companies, valuation, investment arguments and original sources. Saved keeps the exact reading context. The [native routes](#native-app-routes-and-data-sources) and [workflows](WORKFLOWS.md) show how each part connects.

The [historical market data plan](MARKET-HISTORY.md) documents Kea’s separate SQLite archive of verified SEC originals and indexed as-filed values, the limits of its current seed, and the route to broader shared market data.

| Decision | Selected approach | Reason and boundary |
|---|---|---|
| Native client | SwiftUI, iOS 17+, Foundation/URLSession; existing client retained | Portrait reading, native navigation/accessibility and local saved state. Claude owns presentation. No web wrapper or additional client framework is required. |
| Current backend | Existing dependency-free Python service, explicit loopback reader/assistant runtime, separate local SQLite stores | Retained private research, evidence questions and durable research jobs now exist. Public hosting and multiuser access are separate work. |
| Phone hosting path | The Mac serves the existing runtime over private Tailscale HTTPS | The phone uses the imported Kea session. The runtime, retained SEC archive and research stay on the Mac while it is awake. Broader hosting remains a separate project. |
| Pilot worker | One locked durable job worker, owned by the explicit assistant runtime | SQLite records admission before execution. A process lock precedes startup recovery; interrupted running jobs fail without automatic retry/refund, while unstarted queued work can resume. The canonical cost ledger survives restarts. |
| Infrastructure not initially needed | No Redis, Kafka, vector database or agent orchestration service | The initial eight-company corpus supports explicit source selection, SQL lookup and bounded text search. Add retrieval infrastructure only after measured need. |
| Research storage | Shared company/source research, separate from device/user reading state | One company brief can serve many followers. A new follower does not launch a fresh multi-call research run. |
| Accounts | Local watchlist, saves, read state and question drafts first | No brokerage connection or login prerequisite. Cloud accounts/sync are a later explicit feature, not a hidden dependency. |
| AI | One bounded structured synthesis operation over an acquired evidence packet | Provider-neutral interface, explicit configuration and costs. The model cannot fetch arbitrary URLs, execute tools or invent missing facts. No personas masquerading as independent analysts. |
| Data coverage | NVDA, ANT, AAPL, TSM and GOOG first, with issuer aliases and individually supported source classes | The registry is broader than actual research coverage. No promised global research, quotes, estimates or transcript library without permitted acquisition and display rights. |
| Delivery | In-place development builds on the pilot iPhone through the existing Apple profile | The pilot independently verifies device installation and private HTTPS access. TestFlight distribution and App Store approval have their own delivery paths. |

For the private phone pilot, preserve one owning process and its durable research, canonical cost and job stores. Hosting vendor selection remains open; the service needs trusted HTTPS, private reachability, secret configuration, restart supervision and coherent backups. Ephemeral stateless functions cannot simply replace the current durable worker/SQLite lifecycle. Do not add several service products before the reading loop needs them. See [PRIVATE-HOST-RUNBOOK.md](PRIVATE-HOST-RUNBOOK.md).

## Current implementation versus targets

The implemented column describes the current development checkout. Device and service verification are tracked in [BUILD-STATUS.md](BUILD-STATUS.md).

| Component | Implemented now | Planned target / limitation |
|---|---|---|
| Public v1 reader | Original directory/feed, fictional samples, SEC metadata and local reading state | Metadata is not completed research; unpublished owner drafts never enter the public feed. |
| Private native research | Company research, source-backed briefs, typed comparisons, financials, earnings records, evidence sheets and exact-version save/resume | The five priority tickers have original-source briefs and company pages. Available periods and source types are shown in each reader. |
| Company statement continuity | Income statement, balance sheet and cash flow each check their own period coverage and can read a missing statement from the included archive for the exact ticker and issuer | Archive statements keep their original source, retrieval date and fiscal period. The connected receipt continues to supply the statements it covers. |
| Private assistant | Authenticated capability, question, research and job endpoints, connected to native filing actions and question sheets | The installed pilot demonstrated a cited question and exact saved brief recovery. Questions use the acquired source excerpts. |
| Source-to-brief pipeline | Exact SEC metadata, bounded primary/exhibit acquisition, provenance, model synthesis, deterministic validation and private projection | Optional curated layouts can select complete bounded passages without old character offsets. Unknown layouts refuse selection. Current live coverage is recorded in BUILD-STATUS, not inferred from a registry entry or passing fixture. |
| Return continuity | Original saved snapshots, local origin and version read markers, opt-in local filing notifications and reporting reminders | Filing alerts read retained watches in the foreground and can request a background refresh while the private connection is active. Recent notifications open the exact document and show reported figures when the active watch can verify them. The alert payload retains document identity. The reader resolves figures from the current connection. Cloud sync and remote push delivery remain separate development work. |
| Endpoint/device readiness | Private Tailscale HTTPS route to the Mac, session import and signed builds installed in place on the pilot iPhone | [Build status](BUILD-STATUS.md) tracks the installed build, compiled candidates and verification separately. The profile used to sign the current update expires December 4, 2026 at 1:23 PM Pacific. |
| Verification | Offline contracts/state tests, actual source/model evaluations and macOS native HTTP round trips | Each proves its own scope. Generic builds and transport tests do not establish physical-device gestures, broad investment quality, retention or payment. |
| Broader connectors | SEC submissions/EDGAR, selected issuer feeds and earnings documents, configured OpenAI Responses and one live read-only Robinhood connection through SnapTrade Commercial | Holdings, cash, recent activity and dated account balances are available over private HTTPS. A November 27 read returned 183 dated balances from Robinhood through SnapTrade. Live quotes, independent news, broad transcript access and licensed analyst data need their own sources. |

No code from the old analyst is imported. Small provenance or deterministic-math patterns can be reimplemented with local tests if useful. Historical analyst datasets, reports, budget ledgers and incomplete valuation machinery do not become startup requirements.

## Native app routes and data sources

The iPhone app opens to Portfolio by default, followed by Today, Companies, Updates and Saved. Each keeps its own navigation history. Company routes carry the ticker, and a Financials link can also select the metric and period. A brief opened from Saved resolves the version the reader kept.

```mermaid
flowchart LR
    App["Kea iPhone app"] --> Portfolio["Portfolio · accounts, holdings and value"]
    App --> Today["Today · followed stocks and digest"]
    App --> Companies["Companies · search, screen and compare"]
    App --> Updates["Updates · filings, earnings and alerts"]
    App --> Saved["Saved · exact brief versions"]
    Portfolio --> Company["Company · overview, financials, earnings, valuation"]
    Today --> Company
    Companies --> Company
    Updates --> Evidence["Source reader · exact report and cited figures"]
    Company --> Evidence
    Saved --> Evidence
    Portfolio --> Local["On-device · portfolio CSVs, preferences and saves"]
    Saved --> Local
    Company --> Included["Included archive · dated SEC filings and financials"]
    Companies --> Included
    Portfolio --> Accounts["Current session · linked accounts, holdings and sync time"]
    Updates --> Accounts
    Accounts --> Server["Private HTTPS · brokerage, prices and scoped filings"]
    Company --> Server
    Updates --> Server
    Server --> Sources["SEC and issuer materials · optional market adapter"]
    Server --> Brokerage["SnapTrade · read-only holdings, cash and dated balances"]
    Server --> Assistant["OpenAI · cited answers and private briefs"]
```

The included archive has a compact listing directory for exact issuer and exchange routing. It is generated with the native receipt validators and bound to the two bundled source files by SHA-256. The directory identifies the original byte range of each listed history. Kea decodes the selected receipt and validates its exact listing, amounts and SEC links before display. An older directory without byte ranges uses the full archive. If the directory is missing, no longer matches the source files, or contains screen dates ahead of the device clock, Kea rebuilds the lookup from the source receipts. Portfolio loads its included filing preview off the main thread and only displays results matching the current holdings and session.

Updates loads the signed-out filing list once per follow selection and day, then uses the same rows to choose and render the lead. Connected Updates also checks the identity of the accepted follow receipt and the set of filing events already shown by the brief monitor. The Screener loads its included rankings off the main thread for the selected metric, period, thresholds and industry. The directory gives it the exact ranked and filterable receipts and the verified issuer scope for industry choices. The same directory carries the exact listing coverage for each rank, so selecting a comparison can check availability immediately and the company reader can load the original receipts that include that listing. Displayed financial figures still come from validated receipts. The Screener continues to prefer current or retained private results for that exact selection.

An included company route shows its listing identity while it checks the bundled financial records in the background. The company switcher owns each read by exact listing identity, so a slow read cannot fill another listing’s page.

The linked Portfolio can render the last verified snapshot immediately in the current session. Discovering a remembered connection and reading its credential after an explicit reconnect run off the UI thread. A new session or Forget invalidates a pending reconnect before the credential can be used. Portfolio and linked Updates check the same private account snapshot on the foreground cadence. The history view reuses only its selected account IDs and combines cached, fresh provider, and on-device histories off the main thread. The private brokerage service caches a healthy snapshot for ten minutes, overlaps holdings and cash reads with connection-status lookup, and validates each separately.

### Detailed route map

```mermaid
flowchart TD
    Root["ResearchRootView · AppRouter"] --> Today["Today"]
    Root --> PortfolioHome["Portfolio · default tab"]
    Root --> Directory["Companies"]
    Root --> Updates["Updates"]
    Root --> Saved["Saved"]
    Root --> Settings["Settings · source and private connection"]
    Today --> Watch["Watched companies · reported revenue and YoY"]
    Watch --> IncludedFacts["Included SEC figures · background read for the followed issuers"]
    Today --> ExchangeWatch["Followed stocks · exact listing, reported period and original source"]
    ExchangeWatch --> IncludedFacts
    ExchangeWatch --> Evidence
    Today --> MarketMoves["Watchlist market moves · latest common trading day"]
    Today --> Highlights["What changed · up to three followed issuers"]
    Today --> CorporateTransaction["Corporate transaction · matched to either exact SEC issuer"]
    Updates --> CorporateTransaction
    PortfolioHome --> CorporateTransaction
    CorporateTransaction --> DealTerms["Original 8-K and joint exhibit for both parties · terms at announcement"]
    DealTerms --> Evidence
    CorporateTransaction --> Digest
    Highlights --> FilingUpdate["Exact filing event in Updates"]
    Highlights --> Digest
    Updates --> WatchNews["Recent watchlist issuer news · original announcement and call replay"]
    Watch --> ListEditor["Edit watchlist · local selection and order"]
    Today --> Article["Research brief"]
    Today --> News["News and alerts · disclosed events and saved rules"]
    Directory --> Compare["Screen and compare · annual or quarterly"]
    Directory --> ReportedScreen["Stock screener · growth, gross and net margins, cash flow"]
    ReportedScreen --> ScreenPreset["Compact controls · presets, metric, period and industry"]
    ReportedScreen --> ScreenMethod["Ranking method · calculation and comparison period"]
    ReportedScreen --> BalanceScreen["Liabilities / assets · both totals from one balance sheet"]
    BalanceScreen --> Evidence
    ReportedScreen --> GrowthAndMargin["Two minimum thresholds · same-filing growth and operating margin"]
    GrowthAndMargin --> ScreenArchive
    ReportedScreen --> ScreenIndustry["Searchable industry scope · original SEC issuer classifications"]
    ScreenIndustry --> ScreenArchive
    ScreenIndustry --> ScreenSnapshot
    ReportedScreen --> ScreenArchive["Retained SEC facts · SQLite and verified issuer directory"]
    ScreenArchive --> ScreenSnapshot["Dated included SEC screen · industry scope, thresholds and exact sources"]
    ReportedScreen --> ScreenSnapshot
    ReportedScreen --> LastVerifiedScreen["Last verified connected results · exact screen and current connection"]
    LastVerifiedScreen --> Evidence
    ScreenSnapshot --> Evidence
    ScreenSnapshot --> IncludedStock["Included stock page · exact listing, annual and quarterly figures"]
    Directory --> IncludedStock
    Directory --> SearchSEC["Search · immediate included matches and connected SEC listings"]
    SearchSEC --> IncludedStock
    SearchSEC --> SECCompany
    SearchSEC --> StatementSearch["Statement queries · issuer name or ticker and requested statement"]
    StatementSearch --> ListedStatement["Exact listing and statement · included and connected SEC records"]
    ListedStatement --> Evidence
    Directory --> ETFResearch["ETF research · fund objective, expenses and dated holdings"]
    ETFResearch --> FundSources["Original SEC prospectus and N-PORT · issuer’s newer holding weights"]
    ETFResearch --> IncludedStock
    ETFResearch --> AddPosition
    FundSources --> Evidence
    IncludedStock --> Evidence
    IncludedStock --> IncludedWatch["Follow on this iPhone · exact ticker, issuer and venue"]
    IncludedWatch --> Today
    IncludedStock --> AddPosition
    IncludedStock --> StockPositions
    IncludedStock --> ListedHistory["Included financial histories · charts, statements and eligible DCF inputs"]
    ListedHistory --> OfflineDigest["ASML and Spotify quarterly figures · Updates and briefing transcript"]
    ListedHistory --> MarginGrowth["Same-filing margins and annualized growth · exact periods and sources"]
    IncludedStock --> ListedSources["About and filings · verified SEC submissions and annual report links"]
    ListedSources --> RevenueModel["Revenue breakdown · fiscal period, mix, year-over-year change and exact filing"]
    RevenueModel --> RevenueChoices["Each period exposes only the dimensions in its own verified reports"]
    RevenueModel --> ProductRevenue["Microsoft products and segments · comparable quarters from the same report"]
    ProductRevenue --> Evidence
    RevenueModel --> Evidence
    IncludedStock --> ListedEarnings["Earnings documents · filed results, management outlook and call materials"]
    IncludedStock --> CorporateTransaction
    ListedEarnings --> ListedExhibits["SEC earnings 8-K indexes and verified exhibits"]
    ListedEarnings --> SubscriptionGrowth["Subscription growth · filed ARR, net new ARR and matched prior guidance"]
    SubscriptionGrowth --> ListedExhibits
    SubscriptionGrowth --> ListedSources
    ListedExhibits --> ListedEarningsArchive["Retained earnings archive · exact issuer and listing match"]
    ListedEarningsArchive --> ListedOverview["Connected stock Overview and Earnings documents"]
    ListedEarningsArchive --> FiledCalendar
    FiledCalendar --> ExactQuarter
    ListedEarningsArchive --> HoldingsDigest
    ListedEarningsArchive --> LastReported
    ListedExhibits --> FiledCalendar
    ListedEarnings --> Evidence
    ListedEarnings --> PinnedPeerQuarter["Compare this quarter · exact SEC exhibit and fiscal end"]
    HoldingsDigest --> PinnedPeerQuarter
    PinnedPeerQuarter --> QuarterlyGrowthGap["Growth gap · two verified year-over-year rates and prior filing when separate"]
    ListedSources --> Evidence
    SECCompany --> ConnectedSections["Overview shortcuts · Financials, Compare, Analysts, Filings"]
    ConnectedSections --> Evidence
    ListedHistory --> FinancialChart
    ListedHistory --> FiledCalendar["Reported calendar · filter by filing date, company or holdings"]
    FiledCalendar --> Evidence
    Updates --> FiledCalendar
    IncludedStock --> IncludedPeer["Compare financials · independent annual and quarterly views"]
    IncludedStock --> SwitchListing["Switch company · peer, followed listing or search"]
    SECCompany --> SwitchListing
    SwitchListing --> SearchSEC
    IncludedPeer --> ComparisonGroups["Industry peers · equipment and data-center connectivity groups"]
    ListedHistory --> IncludedPeer
    IncludedPeer --> ScreenIndustry
    IncludedPeer --> Evidence
    IncludedPeer --> RevenueGrowth["Matched-period revenue growth · original amounts and filings"]
    RevenueGrowth --> Evidence
    IncludedPeer --> PeerMargins["Gross, operating, net and free cash flow margins · same-filing inputs"]
    IncludedPeer --> PeerReportDates["Reported figures · aligned fiscal periods and each issuer’s latest filing"]
    IncludedPeer --> PeerLatestQuarters["Latest quarterly results above the chart · exact exhibit or statement for each stock"]
    IncludedPeer --> PeerEarnings["Quarterly comparison · newer verified earnings releases"]
    ListedEarningsArchive --> PeerEarnings
    PeerEarnings --> ListedExhibits
    ExactQuarter --> PinnedPeerQuarter
    PinnedPeerQuarter --> PeerQuarterEvidence["Peer’s closest verified standalone quarter within 45 days · separate fiscal ends and sources"]
    PinnedPeerQuarter --> PinnedStatementHistory["Statement history · exact anchor fiscal end, with dated coverage explanation when missing"]
    PinnedStatementHistory --> PeerReportDates
    PinnedStatementHistory --> RevenueGrowth
    PeerQuarterEvidence --> Evidence
    PeerMargins --> Evidence
    Directory --> ScreenDesk["Screen & compare · trailing-edge panel"]
    IncludedStock --> ScreenDesk
    ScreenDesk --> IncludedDeskRead["Signed-out comparison · open while the included filings are checked in the background"]
    IncludedDeskRead --> Evidence
    ScreenDesk --> ReportedScreen
    ScreenDesk --> IncludedPeer
    ScreenDesk --> ScreenEditor["Saved screens · in-app editor"]
    ReportedScreen --> ComparisonPicker["Select two issuers from the displayed SEC screen"]
    ComparisonPicker --> ScreenedPair["Screened figures · one dated archive receipt"]
    ScreenedPair --> Evidence
    ComparisonPicker --> IncludedPeer
    ReportedScreen --> SECCompany
    Directory --> Portfolio["Portfolio · all or one named local portfolio"]
    PortfolioHome --> Portfolio
    Portfolio --> ManualHoldings["Holdings · shares and the available market, CSV or cost figure"]
    ManualHoldings --> ManualAllocation["Allocation · amount and weight per currency and valuation basis"]
    Portfolio --> ManualCalendar["Upcoming reports · selected named or combined manual portfolios"]
    ManualCalendar --> Calendar
    ManualHoldings --> AddPosition
    AddPosition --> PositionSearch["Find a stock · included listings or private SEC listing search"]
    PositionSearch --> LocalBooks
    PositionSearch --> IncludedStock
    ManualHoldings --> HoldingDetails["Position details · cost, quote timestamp and attribution"]
    HoldingDetails --> PositionUpdates["Company updates · one held issuer, previewed filing day and account position"]
    PositionUpdates --> FilingWatch["Reuse the current session's checked filings for the exact listing"]
    PositionUpdates --> HeldPositionSnapshot["Exact account and share class · shared brokerage sync, dated fallback and date-independent filing route"]
    HeldPositionSnapshot --> RecordedRead
    PositionUpdates --> HoldingsDigest
    HoldingsDigest -->|Keep the last verified receipt through a failed refresh| FilingWatch
    ManualHoldings --> Hub
    ManualHoldings --> IncludedStock
    Portfolio --> HeldNews["Recent issuer news for the selected account or manual portfolio"]
    Portfolio --> FundOverlap["QQQ overlap · disclosed holdings also held directly"]
    LinkedAccounts --> FundOverlap
    FundOverlap --> ETFResearch
    PortfolioHome --> LinkedAccounts
    Today --> Portfolio
    Portfolio --> LinkedAccounts["Linked accounts · private holdings and cash"]
    LinkedAccounts --> SharedBrokerageRead["Validated account read · shared with open views in the same private session"]
    SharedBrokerageRead --> RetainedBrokerageSession["In-memory account read and exact history · reuse across screens, clear on disconnect or confirmed account removal"]
    SharedBrokerageRead --> LinkedFilingGlance
    SharedBrokerageRead --> LinkedUpdatesAccount["Updates · one linked account or all accounts"]
    LinkedUpdatesAccount --> LinkedFilingGlance
    LinkedAccounts --> PortfolioReconnect["Restore linked accounts · review a connection file in Kea’s side panel or reconnect at the remembered address"]
    SharedBrokerageRead --> BrokerageAccessRejection["Rejected credential · clear private figures and discard older in-flight reads"]
    BrokerageAccessRejection --> PortfolioReconnect
    PortfolioReconnect --> SharedBrokerageRead
    LinkedAccounts --> LinkedActivityPeriods["Brokerage activity · exact account, bounded 90-day request and 100-row pages"]
    LinkedAccounts --> CombinedBalances["Same-currency combined balances · exact shared UTC report date"]
    CombinedBalances --> RetainedCurrencyHistory["Temporary refresh failure or no shared dates · retain the chart in the same account and currency scope"]
    RetainedCurrencyHistory --> IndividualCurrencyHistory["No shared dates · open each contributing account’s history"]
    RetainedBrokerageSession --> RetainedCurrencyHistory
    CombinedBalances --> BalanceHeadline["One balance headline when accounts, currency, date and exact amount match the chart endpoint"]
    RetainedCurrencyHistory --> DatedBalanceChart["Latest reported balance above history with its own dated cutoff"]
    BalanceHeadline --> DatedBalanceChart
    LinkedAccounts --> HoldingsFirst["After balance chart · Holdings or Positions by stock"]
    HoldingsFirst --> HoldingsCoverage["Partial read · show how many accounts reported · keep dated lots under their own account"]
    HoldingsCoverage --> HeldPosition
    HoldingsFirst --> HeldPosition
    HoldingsFirst --> LinkedFilingGlance
    LinkedAccounts --> LinkedAllocation["Estimated allocation · positions sync time and separate currencies"]
    LinkedAccounts --> HeldPosition["Position details · exact account, position, venue and currency"]
    SharedBrokerageRead --> HeldPosition
    HeldPosition --> HoldingContinuity["Dated lot during a partial sync · clear private figures on removal or credential rejection"]
    HeldPosition --> HoldingValuation["Checked quote or dated brokerage estimate · cost-based change"]
    HeldPosition --> PositionPeers["Compare ticker · fixed listing with peers from its account or manual scope"]
    SharedBrokerageRead --> PositionPeers
    PositionPeers --> PeerReportDates
    PositionPeers --> HeldResearch["Research and financials · verify ticker and venue if identity is missing"]
    HeldPosition --> HeldResearch
    HeldResearch --> Evidence
    HeldPosition --> HoldingUpdates["Company updates · open the holding's checked filing day when available"]
    HoldingUpdates --> ScopedDigestArchive["Read included filings and earnings in the background for the selected issuers and UTC day"]
    ScopedDigestArchive --> Evidence
    LinkedAccounts --> HeldPair["Compare holdings · selected account scope"]
    SharedBrokerageRead --> HeldPair
    HeldPair --> PeerReportDates
    PeerReportDates --> PeerArchive["Connected periods plus compatible included SEC history and original filings"]
    HeldPair --> HeldResearch
    LinkedAccounts --> RecordedBalances["Optional on-device balance history · selected account, provider report dates"]
    RecordedBalances --> RecordedBalanceSettings["Privacy · stop recording and remove saved balances"]
    Portfolio --> HoldingsCSV["Positions CSV · column mapping and exact listing checks"]
    HoldingsCSV --> HoldingsReview["Review one selected portfolio or create one book per source account"]
    HoldingsReview --> LocalBooks["On-device holdings · atomic confirmed write"]
    HoldingsReview --> ImportedHistory["Dated value and holdings breakdown · per portfolio and currency"]
    Portfolio --> ImportedHistory
    Portfolio --> CombinedImportedHistory["All manual portfolios · imported value on shared dates by currency"]
    CombinedImportedHistory --> ImportedHistory
    Portfolio --> ManualStockPositions["All manual portfolios · Positions by stock"]
    ManualStockPositions --> ManualStockTotals["Shares and complete saved costs by listing and currency"]
    ManualStockTotals --> HoldingDetails
    ManualStockTotals --> Hub
    ManualStockTotals --> IncludedStock
    Portfolio --> ImportedActivity["Imported account activity · separate manual portfolio ledger"]
    ImportedHistory --> IntervalActivity["Activity between report dates · same portfolio and currency"]
    IntervalActivity --> ImportedActivity
    ImportedActivity --> ActivityReview["Files CSV · explicit portfolio, date range and duplicate review"]
    ActivityReview --> ActivityStore["On-device history · exact signed amounts and transaction filters"]
    Portfolio --> IncludedHoldingDisclosures["Recent included reports · selected manual holdings"]
    IncludedHoldingDisclosures --> Evidence
    IncludedHoldingDisclosures --> IncludedStock
    IncludedHoldingDisclosures --> ExactQuarter["Read this quarter · selected verified report, earnings history and original exhibit"]
    ListedExhibits --> IncludedHoldingDisclosures
    LinkedAccounts --> BrokerAdapter["SnapTrade Personal or Commercial · one private user"]
    BrokerAdapter --> BrokerAccountReads["Holdings, cash and connection status · bounded parallel reads"]
    BrokerAccountReads --> BrokerHistoryScope["Verified account removal discards cached and outstanding history and activity"]
    LinkedAccounts --> PartialBrokerage["Incomplete sync · last dated holdings and cash in the open view"]
    LinkedAccounts --> BrokerSnapshotValue["Reported account value and estimated position values · broker sync time"]
    LinkedAccounts --> BrokerChooser["Brokerage panel · available brokers and privacy scope"]
    BrokerChooser --> BrokerAdapter
    LinkedAccounts --> BrokerageRepair["Disabled read-only login · reconnect the selected account"]
    BrokerageRepair --> BrokerPortal
    BrokerAdapter --> BrokerPortal["After selection and panel exit · read-only provider consent"]
    LinkedAccounts --> LinkedPositions["Single-account holdings or all-account stock breakdown"]
    LinkedPositions --> LinkedHoldingDetails["Selected account and position · shares, cost and available value"]
    LinkedPositions --> HeldFund["Verified held ETF · fund research and exact position"]
    HeldFund --> StockPositions
    LinkedHoldingDetails --> PositionUpdates
    LinkedHoldingDetails --> HoldingActivity["Activity by reported ticker · selected account"]
    HoldingActivity --> AccountActivity
    LinkedHoldingDetails --> LinkedAlertIdentity["USD stock or ADR · verified directory or SEC ticker and venue"]
    LinkedAlertIdentity --> PriceAlerts
    LinkedAccounts --> LinkedHistory["Account history · selected accounts and original currencies"]
    SharedBrokerageRead --> LinkedHistory
    LinkedHistory --> OpenedHistoryDate["Full history · exact selected date, refreshed balances and chart cutoff"]
    LinkedPositions --> HoldingDetails
    ManualHoldings --> HoldingsCompare["Compare holdings · two distinct issuers with included figures"]
    LinkedPositions --> HoldingsCompare
    LinkedPositions --> PositionExposure["Position details · same-currency holding weight"]
    PositionExposure --> AccountAllocation["Holdings allocation · latest verified holdings in the opened account"]
    SharedBrokerageRead --> AccountAllocation
    HoldingsCompare --> ComparisonSEC
    LinkedPositions --> Hub
    LinkedAccounts --> Hub
    LinkedAccounts --> SearchSEC
    LinkedAccounts --> ValueHistory["Account value · optional dated estimates from SnapTrade"]
    ValueHistory --> RecordedHistory["Recorded on this iPhone · opt in per account"]
    LinkedAccounts --> RecordedRead["Validated brokerage read · foreground check for the active service and reuse of existing account reads"]
    RecordedRead --> RecordedHistory
    RecordedHistory --> RecordedTotals["All accounts · same-currency balances on shared report dates"]
    ValueHistory --> StatementHistory["Statement balances · review dated totals and save to one linked account on the iPhone"]
    PortfolioHomeChart --> StatementHistory
    StatementHistory --> StatementSnapshot["Optional latest brokerage point · same accounts, currency and newer report date"]
    StatementSnapshot --> BalanceActivity
    RecordedHistory --> PortfolioHomeChart
    StatementHistory --> PortfolioHomeChart
    StatementHistory --> CombinedValue
    LinkedAccounts --> AccountActivity["Activity · recent transactions for the selected account"]
    AccountActivity --> BrokerAdapter
    AccountActivity --> ActivityCash["Cash and dividends · signed subtotals by category and reported currency for the current page"]
    AccountActivity --> ActivityRefresh["Refresh activity · opened connection and account · exact date window, filter and page"]
    SharedBrokerageRead --> ActivityRefresh
    ActivityRefresh --> ActivityScope["Keep dated rows through a temporary failure · clear on confirmed account removal"]
    ValueHistory --> CombinedValue["All accounts · combine shared dates within each reported currency"]
    ValueHistory --> PortfolioHomeChart["Portfolio home chart · selected scope, dates and currency"]
    PortfolioHomeChart --> LinkedHistoryDetail["Account or Total value · carry source, range, currency and selected date"]
    LinkedHistoryDetail --> BalanceActivity
    PortfolioHomeChart --> BalanceActivity["Activity between balances · exact account, chart values and reported funding"]
    PortfolioHomeChart --> InlineFunding["Explain balance change · on-demand check for selected dates, currency and accounts"]
    InlineFunding --> CombinedFundingReview
    StatementHistory --> BalanceActivity
    BalanceActivity --> AccountActivity
    BalanceActivity --> LinkedFundingReview["Automatic interval funding review · deposits and withdrawals from confirmed complete pages"]
    BalanceActivity --> CombinedFundingReview["All accounts funding · chart currency, shared dates and verified account coverage"]
    SharedBrokerageRead --> CombinedFundingReview
    LinkedFundingReview --> ReviewedFunding["Verified funding summaries · memory only, per account, dates and currency"]
    CombinedFundingReview --> ReviewedFunding
    ReviewedFunding --> PortfolioHomeChart
    CombinedFundingReview --> LinkedActivityPeriods
    LinkedFundingReview --> LinkedActivityPeriods
    ImportedHistory --> PortfolioHomeChart
    LinkedAccounts --> LinkedFilingGlance["What changed · newest material filing for the selected accounts"]
    LinkedFilingGlance --> HoldingsDigest
    HoldingsDigest --> DigestEarningsEvidence["Reconcile the exact earnings copies · original SEC document on disagreement"]
    LinkedFilingGlance --> RetainedHoldingFilings["Last verified exact SEC listing read · current private session"]
    LinkedFilingGlance --> HeldEarningsEvidence["Same listing and accession · reconcile watched and archived earnings · open original on disagreement"]
    LinkedFilingGlance --> RetainedCompanyMonitor["Last validated issuer-monitor receipt · exact filing reader · original SEC link"]
    RetainedHoldingFilings --> HoldingsDigest
    LinkedAccounts --> HeldFilingEnrollment["Follow portfolio filings · exact holding coverage and explicit selection"]
    HeldFilingEnrollment --> HeldFilingCoverage["Built-in issuer coverage and exact follows · only recent verified checks count as current"]
    HeldPosition --> HeldFilingEnrollment
    Updates --> HeldFilingEnrollment
    HeldFilingEnrollment --> ConfirmLinkedHoldings["Confirm holdings in the opened accounts or exact position"]
    SharedBrokerageRead --> ConfirmLinkedHoldings
    ConfirmLinkedHoldings --> ExactHoldingWatch["Private exact listing watch · SEC checks while the service runs"]
    HeldFilingEnrollment --> HoldingWatchStatus["Per-listing check state and last verified check time"]
    ExactHoldingWatch --> HeldListingFilings
    ExactHoldingWatch --> ListedFilingFeed
    LinkedAccounts --> ConsolidatedPositions["All accounts · positions by exact stock and account breakdown"]
    ConsolidatedPositions --> LinkedHoldingDetails
    LinkedAccounts --> StockExposure["Stock exposure · exact opened accounts, USD stock values and weights"]
    SharedBrokerageRead --> StockExposure
    BrokerAdapter --> DatedHoldings["Brokerage holdings estimates · dates, currencies and cost coverage"]
    DatedHoldings --> ConsolidatedPositions
    DatedHoldings --> StockExposure
    LinkedAccounts --> AccountCalendar["Upcoming reports · exact holdings in the selected account or all accounts"]
    SharedBrokerageRead --> AccountCalendar
    AccountCalendar --> AccountDividends["Dividends · issuer-declared per-unit amounts and scheduled payment dates"]
    AccountCalendar --> Calendar
    HoldingsDigest --> HeldListingFilings["Recent SEC filings for exact holdings outside a verified monitor check"]
    LinkedFilingGlance --> HeldListingFilings
    HeldListingFilings --> SECCompany
    Directory --> Hub["Company overview · company switcher"]
    Directory --> SearchSEC
    Directory --> ExactTicker["Exact ticker search · direct section actions"]
    ExactTicker --> Financials
    ExactTicker --> Research
    SearchSEC --> SECCompany["Verified SEC listing · original company profile and filings"]
    SECCompany --> ReportedChanges["What changed · matched periods and figures within one filing"]
    SECCompany --> ListedFollow["Follow filings · exact listing"]
    SECCompany --> StockPositions
    SECCompany --> ListingFinancials["Listed financials · annual, quarterly and as-filed statements"]
    ListingFinancials --> FinancialChart
    ListingFinancials --> DCF
    SECCompany --> ComparisonSEC["Compare a listed peer · separate fiscal dates and sources"]
    ComparisonSEC --> PeerLookup["Exact peer selection · same-session checked figures and exact included fallback by metric"]
    PeerLookup --> IncludedFacts
    ComparisonSEC --> RevenueYearOverYear["Revenue year over year · latest verified rate per issuer or a selected historical period"]
    ComparisonSEC --> PeerCashFlows["Operating, investing and financing cash flow · exact filed intervals · capital expenditure and calculated free cash flow"]
    PeerCashFlows --> Evidence
    ComparisonSEC --> PeerBalanceSheets["Balance sheets · as-of dates, common line items and same-statement liabilities to assets"]
    PeerBalanceSheets --> Evidence
    ComparisonSEC --> PeerCSV["CSV export · selected mode, fiscal dates, exact values and original SEC links"]
    RevenueYearOverYear --> Evidence
    ComparisonSEC --> IndustryPeers["Suggested peers · same verified SEC industry code"]
    Hub --> IndustryPeers
    IndustryPeers --> ReportedScreen
    Compare --> ComparisonSEC
    Hub --> AddPosition["Add to portfolio · exact company and named local book"]
    AddPosition --> Portfolio
    Hub --> StockPositions["Your positions · shares, cost and valued weight by account"]
    StockPositions --> CompanyBrokerageRead["Shared current-session brokerage snapshot · fallback to dated holdings only for a still-linked account"]
    CompanyBrokerageRead --> RecordedRead
    StockPositions --> AccountActivity
    StockPositions --> Portfolio
    Portfolio --> Hub
    Portfolio --> HoldingsDigest["Portfolio updates · filings and company news for held tickers"]
    ListedExhibits --> HoldingsDigest
    HoldingsDigest --> Audio["Listen · dated briefing and original-source transcript"]
    HoldingsDigest --> DigestCompany["Company filter · separate selected date per issuer"]
    HoldingsDigest --> DigestReadOrder["First dated disclosure · report and original source before briefing tools"]
    DigestReadOrder --> DigestCoverage["Sources and coverage · compact status and expandable checks beside available results"]
    HoldingsDigest --> DigestSourceMerge["Included reports plus connected updates · merge by original filing identity"]
    HoldingsDigest --> DigestBrief["Automatic Kea brief · reread retained issuer checks while visible"]
    DigestBrief -->|Match version and filing event| Desk
    DigestSourceMerge -->|Verified figures and management excerpts| ExactHoldingWatch
    DigestSourceMerge -->|Up to two exact periodic reports per check| DigestStatement["Included archive or private listing-report route · original filing identity"]
    DigestStatement --> Audio
    DigestStatement --> Evidence
    Evidence -->|Connected exact 10-Q or 10-K| ManagementReceipt["Management excerpts · verified cache or a bounded read of the original SEC filing"]
    DigestCompany --> Audio
    Audio --> MiniPlayer["Bottom playback controls · same script across tabs"]
    MiniPlayer --> Evidence
    Audio --> AudioCalendar["Optional upcoming reports · exact held listings, issuer coverage and original calendars"]
    Digest --> Audio
    Portfolio --> PositionFiles["Positions CSV · Files export and reviewed import"]
    PositionFiles --> ListingReview["Map columns · select account · match stock listings"]
    ListingReview --> SearchSEC
    ListingReview --> Portfolio
    Portfolio --> ManualAllocation["Manual holdings allocation · complete quote, import or cost basis by currency"]
    Portfolio --> ManualCalendar["Manual portfolio calendar · named or combined holdings"]
    ManualCalendar --> Calendar
    Watch --> Hub
    Compare --> Financials["Company Financials · metric, period and history range"]
    Compare --> CSV["Comparison CSV · exact values and source links"]
    Hub --> Financials
    Financials --> Prospectus["Anthropic · original standalone quarters and separate audited annual revenue"]
    Hub --> RevenueMix["Overview · revenue breakdown by company business or category"]
    Hub --> OverviewQuarter["Latest verified quarter · Financials archive, retained SEC figures and filing watch"]
    OverviewQuarter --> Evidence
    OverviewQuarter --> PinnedPeerQuarter
    RevenueMix --> TSMOperatingMix["TSMC · platform and geography share of net revenue, process share of wafer revenue"]
    TSMOperatingMix --> Evidence
    Hub --> MonthlyHistory["TSMC monthly sales · select a month, compare and open its filing"]
    Financials --> RevenueMix
    Financials --> IncludedSEC["Included SEC history · dated filing figures available without a connection"]
    Financials --> FinancialChart["Historical chart · selected reported amount, comparable change and original filing"]
    Financials --> FinancialsQuarter["Quarterly financials · newer verified revenue and diluted EPS from an earnings exhibit"]
    IncludedSEC --> FinancialsQuarter
    FinancialsQuarter --> Evidence
    IncludedSEC --> FinancialChart
    FinancialChart --> Evidence
    IncludedSEC --> Evidence
    Financials --> Statements["Filed statements · income, balance sheet and cash flows"]
    Statements --> AppleMargins["Apple income statement · Products and Services gross profit and margin"]
    AppleMargins --> Evidence
    StatementSearch["Company name or ticker with statement type · explicit share-class choices"] --> Statements
    Financials --> Trailing["Trailing 12 months · full-year and like interim amounts"]
    Trailing --> FilingBrowser
    Trailing --> TrailingCompare["Two-company trailing comparison · common figures and original filings"]
    Statements --> CashPeriodCompare["Compare cash flow periods · same issuer, currency and interval"]
    Financials --> IssuerCashFlow["NVIDIA cash flow · issuer definition and original 10-K"]
    Financials --> Valuation["Valuation and dividends · reported figures and scenarios"]
    Valuation --> DCF["Discounted cash flow · editable firm model and sensitivity"]
    DCF --> IncludedDCF["Included SEC references · as-of date, currency, shares and original filing"]
    IncludedDCF --> Evidence
    DCF --> Treasury["USD Treasury reference · dated Federal Reserve yield series"]
    DCF --> DCFScenarios["On-device Base, Downside and Upside cases by ticker and issuer"]
    DCF --> ADSBasis["TSMC · original TWD filing and per-ADS share basis"]
    ADSBasis --> Evidence
    Valuation --> DividendSchedule["Declared dividends · ADS and common-share amounts and dates"]
    DividendSchedule --> Evidence
    Financials --> Factors["Fundamentals · growth, profitability and cash generation"]
    Financials --> Compare
    Hub --> Quotes["Market chart · selected bars, their price change and latest trade time"]
    Quotes --> Benchmark["SPY price comparison · matched bar times and common start"]
    Quotes --> QuoteFilings["Filing dates in the visible range · exact issuer and SEC archives"]
    QuoteFilings --> Evidence
    Portfolio --> HoldingChanges["Recent SEC developments scoped to the selected accounts"]
    HoldingChanges --> ExactQuarter
    HoldingChanges --> FilingUpdate
    HoldingChanges --> ReportedChanges
    Portfolio --> FollowHoldings["Follow filings · select verified holdings"]
    FollowHoldings --> ListedFilingFeed
    Hub --> PriceAlerts["Price alerts · saved USD targets and manual checks"]
    ManualHoldings --> PriceAlerts
    PriceAlerts --> AlertEditor["Price target panel · company, condition and USD amount"]
    PriceAlerts --> AlertQuoteReview["Check active alerts · batches grouped by exact quote identity"]
    AlertQuoteReview --> AlertCheckCache["Latest trade, source and time seen · current connection only"]
    Quotes --> SeenTrades["Fresh trades already read in the foreground"]
    Portfolio --> SeenTrades
    SeenTrades --> AlertCheckCache
    AlertCheckCache --> AlertSummary["Updates Now · fresh threshold matches"]
    Hub --> Research["Company Research · briefs and follow-up"]
    Research --> Calls["Earnings documents · issuer archive, exact SEC exhibit and sample calls"]
    Calls --> ReleaseArchive["Reported quarterly results · retained SEC exhibits and year-over-year inputs"]
    Calls --> IncludedEarnings["Included earnings · NVIDIA, Apple, Alphabet, Microsoft, TSMC and selected listed stocks"]
    IncludedEarnings --> ReleaseArchive
    IncludedEarnings --> Calendar
    IncludedEarnings --> LastReported
    ReleaseArchive --> IssuerMaterials["Matching investor materials · same issuer and release date"]
    IssuerMaterials --> Evidence
    ReleaseArchive --> ManagementOutlook["Management outlook · dated target quarter, revenue, margin and assumptions"]
    ManagementOutlook --> Evidence
    ReleaseArchive --> EarlierGuidance["Reported quarter vs. earlier management guidance · verified NVIDIA, Broadcom and TSMC exhibits"]
    EarlierGuidance --> Evidence
    Calls --> ReportingReminder
    Research --> Estimates["Earnings and estimates"]
    Estimates --> EarningsQuarterPicker["Fiscal-quarter picker · reported revenue and diluted EPS"]
    EarningsQuarterPicker --> ReleaseArchive
    EarningsQuarterPicker --> EarningsStatements["Included and connected SEC statement history · exact fiscal interval"]
    EarningsQuarterPicker --> SpecialEarningsSources["TSMC 6-K exhibits and Anthropic’s consolidated prospectus quarters"]
    EarningsStatements --> Evidence
    SpecialEarningsSources --> Evidence
    Estimates --> AnalystData["Optional attributed analyst estimates and rating changes"]
    Research --> CompanyNotes["Company notes · thesis, evidence and questions"]
    Hub --> Sources["Company Sources"]
    Sources --> FilingBrowser["Company filing browser · forms and dates"]
    Sources --> IncludedFilingChanges["About and filings · exact annual or quarterly comparisons from the included archive"]
    IncludedFilingChanges --> ReportedChanges
    Hub --> Activity["Overview activity · recent filings, insider transactions and same-industry stocks"]
    SECCompany --> Activity
    Activity --> FilingBrowser
    Activity --> Evidence
    Activity --> FullInsiderReader["Insider transactions · reported trades and original Form 4 filings"]
    Activity --> Hub
    Updates --> UpdatesNow["Now · what changed and alert tools"]
    UpdatesNow --> LinkedHoldingsFeed["Linked holdings · recheck while visible and retain the chosen scope through refresh"]
    LinkedHoldingsFeed --> PortfolioFollowPicker["Review exact holdings and opt into automatic filing checks"]
    LinkedAccounts --> PortfolioFollowPicker
    PortfolioFollowPicker --> FollowedStockReader
    LinkedHoldingsFeed --> HeldNews
    LinkedHoldingsFeed --> Evidence
    LinkedHoldingsFeed --> LinkedFilingScope["Shared in one private connection · per-account SEC identities and labeled last reported holdings"]
    LinkedHoldingsFeed --> LinkedRemoved["Removed selected account · clear filings and wait for an explicit scope switch"]
    PortfolioHome --> LinkedFilingScope
    LinkedFilingScope --> HeldFilingSelection["Exact held listing check · fresh verified monitor result or bounded lookup"]
    LinkedFilingScope --> HoldingsDigest
    HoldingsDigest --> DigestAccountSelection["Open account scope · reproject confirmed holdings while retaining the selected date"]
    DigestAccountSelection --> DigestSourceMerge
    HoldingsDigest --> HeldFilingSelection
    HoldingsDigest --> DigestOrigin["Keep the Portfolio or Updates tab that opened the digest"]
    HeldFilingSelection --> HeldMaterialLead["Linked surfaces rank material filings from both monitors by SEC filing day"]
    HeldMaterialLead --> ListedFilingNotice
    HeldFilingSelection --> RetainedEarnings["Verified earnings archive · included or private, exact SEC accession"]
    RetainedEarnings --> Evidence
    HeldFilingSelection --> RetainedStatement["Newest verified statement · comparable figures and attributed management excerpts"]
    RetainedStatement --> Evidence
    HoldingsDigest --> QuarterCompanion["Earnings exhibit to related Form 10-Q · exact issuer, venue and matching fiscal ends"]
    QuarterCompanion --> Evidence
    Updates --> UpdatesUpcoming["Upcoming · followed stocks, confirmed dates and last releases"]
    UpdatesNow --> Events["Automatic SEC filing changes"]
    Events --> OnDeviceFilingAlerts["Opt-in notification checks across all foreground tabs · retained monitor receipts"]
    OnDeviceFilingAlerts --> TSMRevenueNotice["Monthly TSMC alert · exact NYSE subscription and verified 6-K receipt"]
    UpdatesNow --> FollowedStockReader["Followed stock filings · refresh while visible and show the last verified list through outages"]
    FollowedStockReader --> FollowedExactReport["Filing update · exact listing, form, accession and verified original source"]
    FollowedExactReport --> FilingEvidence["Matching statement or earnings figures when available · original SEC document"]
    FollowedStockReader --> Events
    UpdatesNow --> PriceAlerts
    UpdatesNow --> IncludedRecentFilings["Recent included filings · exact followed issuers · original SEC documents"]
    Events -->|Watchlist issuers outside automatic coverage| IncludedRecentFilings
    IncludedRecentFilings --> ExactQuarter
    IncludedRecentFilings --> Evidence
    UpdatesNow --> ListedFilingFeed["Followed stock filings · checked receipts plus included reports by exact SEC accession"]
    ListedFollow --> ListedFilingFeed
    ListedFilingFeed --> ExactQuarter
    ListedFilingFeed --> ReportedChanges
    ListedFilingFeed --> Evidence
    UpdatesUpcoming --> Calendar["Earnings calendar · reporting dates by month, following and named portfolio"]
    UpdatesUpcoming --> MacroCalendar["U.S. macro calendar · published jobs, CPI and Federal Reserve dates"]
    MacroCalendar --> MacroSources["BLS release schedules and Federal Reserve calendars"]
    UpdatesUpcoming --> LastReported["Last reported · latest followed-company results"]
    LastReported --> ExactQuarter
    LastReported --> QuarterCompanion
    ExactQuarter --> Evidence
    LastReported --> Evidence
    UpdatesUpcoming --> Evidence
    UpdatesUpcoming --> ReportingReminder
    Calendar --> ReportingReminder["Reporting reminders · scheduled on this device"]
    Calendar --> IssuerEvents["Published investor events · exact title, time and original issuer page"]
    ReportingReminder --> ReportingEvent["Exact reporting event · original notice and issuer source"]
    ReportingEvent --> Research
    News --> FilingAlert["Opt-in filing notifications · new followed disclosures"]
    UpdatesNow --> FilingAlertHistory["Filing notifications · recent items scheduled on this device"]
    FilingAlert --> FilingAlertHistory
    FilingAlertHistory --> FilingUpdate
    FilingAlertHistory --> ListedFilingNotice
    ListedFilingFeed --> FilingAlert
    FilingAlert --> FilingUpdate
    FilingAlert --> ListedFilingNotice["Exact followed listing and SEC accession · original filing"]
    Portfolio --> ListedFilingNotice
    ListedFilingNotice --> ReportedChanges
    ListedFilingNotice --> IncludedExactReport["Included comparison for the same accession and original filing"]
    ListedFilingNotice --> AlertQuarter["Verified earnings exhibit for the same accession · quarter and peer comparison"]
    ListedFilingNotice --> ExactBriefStatus["Read-only brief status · exact filing and ready version"]
    ExactBriefStatus --> Desk
    ListedFilingNotice --> Evidence
    UpdatesNow --> Digest["Watchlist digest · followed companies, filing changes and issuer headlines by day"]
    Digest --> DigestCompany
    Digest --> DigestSourceMerge
    UpdatesNow --> News
    UpdatesNow --> PriceAlerts
    Events --> Desk["Private desk · versioned brief"]
    FilingUpdate --> Desk
    FilingUpdate --> Evidence
    FilingUpdate --> RetainedIssuerOriginal["Exact public SEC document retained in the open route"]
    RetainedIssuerOriginal --> Evidence
    Saved --> SavedSearch["On-device search · ticker, company and permitted titles"]
    SavedSearch --> Article
    SavedSearch --> Desk
    Saved --> Article
    Saved --> Desk
    Saved --> Notebook["Company notes archive · search and reopen"]
    Notebook --> CompanyNotes
    Article --> Evidence["Evidence and original documents"]
    Desk --> Evidence
    Digest --> Desk
    Digest --> Evidence
    HoldingsDigest --> Desk
    HoldingsDigest --> Evidence
    Desk --> Ask["Cited follow-up"]
    Research --> Desk
    Sources --> Evidence
    FilingBrowser --> Evidence
    IncludedFilingChanges --> Evidence
    Watch --> Evidence
    Financials --> Evidence
    Statements --> Evidence
    CashPeriodCompare --> Evidence
    IssuerCashFlow --> Evidence
    Calls --> Evidence
    ReleaseArchive --> Evidence
    RevenueMix --> Evidence
    Estimates --> Evidence
    Calendar --> Research
    Calendar --> Evidence
    Valuation --> Evidence
    DCF --> Evidence
    Factors --> Evidence
    News --> Evidence
    News --> Desk
    News --> IncludedIssuerNews["Included company announcements and SEC reports · dated sources"]
    IncludedIssuerNews --> Evidence
```

| Component | Reads or writes | Connection or storage |
|---|---|---|
| ResearchStore and ResearchAPI | Follow list, feed, saved brief snapshots | Local reading state, bundled sample or reader API under /v1 |
| OwnerResearchStore and OwnerResearchAPIClient | Company directory, verified financial history, supplemental reports, versions of private briefs | Private HTTPS service on the Mac |
| SEC listing search and reader | Find a listing by symbol or company name. Recheck exact ticker, exchange and SEC issuer before opening published filings, insider transactions and up to ten annual and forty quarterly periods per available metric | Authenticated `/owner/v1/listings`, `/owner/v1/listing` and `/owner/v1/listing-insider`, official SEC ticker associations, Submissions, Company Facts and quarterly Form 4 archives. Brokerage lookup sends the held ticker and matches the reported MIC to the SEC exchange |
| Analyst estimates and ratings | Forecast ranges and contributors by annual period, plus dated changes from named firms. Actuals have separate SEC evidence | Private `/owner/v1/analyst` and `/owner/v1/listing-analyst` with the optional Financial Modeling Prep adapter, subject to the provider's agreed display rights |
| Analyst filing evidence | Assemble dated annual and latest standalone filing lines, source-linked ratios, up to sixteen verified earnings exhibits and dated Form 4 history. Preserve TSMC's annual and interim IFRS filings and Anthropic's audited annual and unaudited prospectus figures. | The private evidence endpoint reads the existing SEC receipts and archive and computes ratios in code. Newer earnings or issuer filings carry their own status and provenance for the separate memo pipeline. Company pages, the calendar and the filing monitor continue to receive the recent four releases. |
| Filing monitor | SEC submissions for seven covered issuers, source documents, selected earnings figures, verified current-report facts and briefs | Periodic server job, retained receipts and private filing-watch endpoint. The current-report parser binds approved layouts to the exact SEC primary document and returns structured facts directly. It checks Anthropic’s offering share counts and NVIDIA’s stated leadership roles and effective date. Those filing readers open prospectus financials and company research. The prospectus reader can use bundled SEC figures while the private history read is unavailable. Eligible brief layouts include AMD annual, quarterly and earnings filings, and Broadcom quarterly and earnings filings. |
| Private watchlist and InvestorDigestView | Selected issuers, dated reports and attributed company announcements, with audio and original sources for the selected date | Device preferences and exact listing identities. Included earnings and news are available without a connection. Connected filing and headline reads update independently. The digest merges exact source URLs and prefers sourced earnings figures when the same issuer has matching coverage on a report day. Live quote, stock screen and issuer calendar reads are scoped to the private session and the current Eastern day. Earlier scripts use reports and any supplied dated market observations that match their selected day. |
| Company filing browser | Filter an issuer’s recent SEC filings by category or form, sort by date, and open the original document or filing index | Retained private monitor data and an explicit single-company SEC check |
| UpdatesView and UpdatesUpcomingSection | Keep the tab's Now or Upcoming selection and the filing feed scope. Show followed firms’ latest retained releases and confirmed upcoming reports, with original evidence and reminder routes | Local watchlist selection resolves to exact SEC issuer IDs. Window storage remembers the filing scope. Private issuer calendars and filing-monitor receipts read independently. An unavailable calendar is visible alongside successfully read material |
| Companies and ResearchAPI | Browse exact listings and follow from the company page. Connected Follow shares the Today selection. The separate reader batches larger feed requests within eight tickers and groups share classes before sending | Bundled and private company directories, local selection, and account-free reader GETs |
| EarningsCalendarView | Upcoming and reported events grouped by day. The calendar scope panel searches the covered companies already loaded on the phone and selects an issuer, Following, or a named portfolio. Portfolio entry points keep the selected scope. A linked calendar rebuilds its holdings from the shared brokerage read and sends only eligible issuer identities for calendars. Read this quarter opens the selected release and returns to the same date | Filing monitor, `/owner/v1/listed-earnings`, included fiscal periods and `/owner/v1/reporting-calendar`. The archive read sends no holdings or follows. Calendar rows verify the accession, interval, units and original SEC filing. Named portfolios and search text stay on the phone. |
| ReportingReminderStore and ReportingNotificationDelegate | Schedule or remove one reminder per verified future event, then open the event and its original issuer link even when the upcoming feed drops it | iOS local notification stores the original issuer notice. The app matches the notification to the exact symbol and event, reads earlier reminders, and uses a fresh verified schedule when available. |
| FilingAlertDelivery and ReportingNotificationDelegate | Track eligible filing IDs across the monitored watchlist and individually followed listings. Deliver new qualifying filings after opt-in and show device scheduling history, from verified foreground reads or an iOS-granted refresh | Local preferences, a saved record per private origin and iOS notifications. The original listing notification retains its issuer, exchange, accession and SEC document |
| Quarterly Financials, Compare and Today | Company-specific validated annual, quarterly and supplemental receipts. Quarterly Financials offers exhibit figures ahead of the selected filed series. Compare surfaces each issuer’s latest result and its source above the quarterly chart. | The Financials exhibit reads validated financial history, the included archive and the current session’s stored issuer-monitor receipt. Filed series, dates and CSV remain based on statements. Comparisons scope retained figures to the active private connection. |
| Screener scope | Apply existing presets and saved criteria to all covered, followed or portfolio listings | Local preferences for the selected scope, exact private watchlist identities and local portfolio ticker membership. The screener filters existing comparison data |
| ReportedStockScreenView | Rank recent company fundamentals and optionally choose a verified SEC industry. Keep the last verified results for the same screen during a retry. Open an individual result and its original filing | `/owner/v1/stock-screen` reads normalized SEC Company Facts from SQLite. `/owner/v1/screen-industries` reads the dated issuer classification index. The iPhone keeps up to six exact screen receipts in memory for the current connection and uses the dated bundle for uncovered searches. |
| Saved comparisons | Reopen, rename and remove named sets of up to four listings with their Annual or Quarterly period | Local preferences store exact tickers, SEC issuer identities and the chosen period. Current private data fills the reopened comparison |
| SavedCompanyScreen and CompanyScorecardView | Named saved screens, reporting period, and filters and ranking for revenue growth, operating margin and free cash flow margin | Local screen preferences and validated company history. Cash flow margin matches all inputs to one filing, interval, currency and accounting basis |
| OwnerFinancialHistorySection | Income, balance sheet and cash flow views with exact filing and interval | The connected service reads SEC Company Facts and retained original filings. Without a connection, covered issuers use the included, dated public SEC history. TSMC’s audited annual revenue and operating cash flow link to the original 20-F. Different IFRS revenue concepts stay in separate series. Interim cash flow keeps the filed interval |
| Revenue breakdown | Annual and selected quarterly totals, business or product shares of company sales, year-over-year change, and the original report | Original NVIDIA, Apple and Alphabet 10-Ks, Apple’s earnings exhibit, Alphabet’s 10-Q and NVIDIA’s quarterly CFO exhibit. Each period reconciles to consolidated revenue at the source's reported precision |
| TSMC monthly revenue | Twelve reported months in TWD, with tap or picker selection, same-month prior-year sales, and links to the exact filing | Approved original SEC 6-K receipts retain their own units, reporting periods and checks under the filing monitor's source policy |
| CashFlowComparisonSection | Compare operating cash flow, spending and calculated free cash flow across comparable periods | Validated reports already loaded by Financials. Each column opens its original report |
| Issuer cash flow | NVIDIA’s annual consolidated revenue and three cash flow inputs, with the issuer’s FY2026 non-GAAP formula | Retained original NVIDIA 10-K and exact annual periods. Displayed in Financials alongside the original inputs |
| PortfolioPositions | Named portfolios, cost basis, attributed valuation by currency, a holdings digest and reviewed CSV import/export | Device portfolio file and user-selected Files documents. Kea filters existing filing and issuer-news receipts locally |
| CompanyValuationReader | Filed EPS, as-filed dividend history, same-filing growth and payout, and independent price or cash-flow scenarios | Optional SEC metrics delivered by Financials. DCF calculates five-year forecasts and rate sensitivities on device. A same-filing annual cash-flow proxy remains explicitly identified. Quotes require the market adapter. Samples use a separate local dataset |
| Earnings documents and estimates | Open a fiscal quarter and read reported revenue, diluted EPS, and the prior year. Switch between the release and financial statements for dates with both. Analyst estimates have separate attribution. | Verified SEC earnings exhibits, included and connected Financials receipts, TSMC 6-K reports, and Anthropic’s prospectus. The app shows included records while the connected sources load. |
| MarketNewsDesk and IssuerDisclosureNews | Publisher headlines, filing events, exact Kea briefs, alert rules and unread state | Private filing monitor, configured issuer feeds, and local rules and read history. Alphabet listings share one original headline identity. Anthropic and TSMC announcements open at the issuer. Sample state is separate. [Issuer sources](ISSUER-NEWS.md) |
| CompanyMarketSection | Verified last trade and previous-close move, plus dollar and percentage moves from the first available chart point through the selected one | Optional server-side market adapter. The screen can retain its last verified bars and quote in memory for the same session and series during a temporary outage. It keeps the dates of each and clears retained prices on an access or verification failure. |
| Portfolio quotes and watchlist market moves | Batch price snapshots, independently timed daily moves and signed valuations for linked holdings | Authenticated `/owner/v1/quotes` and optional server-side Alpaca IEX snapshots. Today reads only while active |
| Linked holding valuation | Pair dollar and percentage changes against the same signed cost basis. Show the stock’s day move separately. Keep brokerage estimates and allocation tied to a dated holdings sync | Read-only SnapTrade receipt and optional independently timed USD quote. A disconnected account retains a dated estimate in position details and stays out of priced totals and allocation |
| PriceAlertsView | Pausable USD targets with single-company or bulk checks, quote and check times, and direct company research | Local rules and authenticated directory or exact-listing batches. A batch verifies issuer and venue before applying a quote. Results are shared across the app for the current connection and age out of the Updates match count. Samples remain separate. |
| OwnerQuestionStore and research jobs | Ask about a retained brief, retrieve a cited response | Private assistant API, durable worker and spending ledger |
| SavedView and SavedResearchSearch | Search device-local public, sample and available private saves, then open the exact stored version | Local reading stores. The existing private access policy controls whether a saved title can be searched or a version opened |
| CompanyNotebookView and CompanyNotebookIndexView | Create or edit a thesis and links, inspect questions and decision criteria, and search notes | Device files separated by mode. Notes retain exact ticker and SEC issuer identity |

The comparison flow draws on Seeking Alpha’s stock comparison and screening tools. The company overview groups price history, earnings and financials in the same research session, a workflow also documented by Robinhood. [Seeking Alpha feature list](https://help.seekingalpha.com/premium/seeking-alpha-premium-feature-list) · [Robinhood stock details](https://robinhood.com/us/en/support/articles/viewing-stock-detail-pages/)

The November 23 snapshot includes Broadcom’s December 9 earnings call and two TSMC monthly sales dates. Upcoming entries show the local time and link to each issuer’s schedule. Elapsed dates leave the upcoming calendar. The reported calendar uses SEC publication dates. [Broadcom announcement](https://investors.broadcom.com/news-releases/news-release-details/broadcom-inc-announce-fourth-quarter-and-fiscal-year-2026) · [TSMC financial calendar](https://investor.tsmc.com/english/financial-calendar)

The U.S. macro reader uses official schedules checked November 24. It displays the December 9 Fed decision and press conference at their published times, jobs and CPI releases through December 2027, and the revised tentative Fed meetings. The October 2027 meeting is for strategy. The planned November meeting replaces the older December date in the original schedule. [Fed December calendar](https://www.federalreserve.gov/newsevents/2026-december.htm) · [Revised Fed schedule](https://www.federalreserve.gov/newsevents/pressreleases/monetary20261112a.htm) · [BLS jobs](https://www.bls.gov/schedule/news_release/empsit.htm) · [BLS CPI](https://www.bls.gov/schedule/news_release/cpi.htm)

Kea’s private issuer calendar checks MongoDB’s earnings call against both the displayed time and its calendar export. The app resolves the event to the exact Nasdaq listing and uses a stable fiscal-quarter ID when the issuer moves the date. In Upcoming, the phone requests the schedule for a followed MongoDB listing. The broader earnings calendar includes it alongside the other supported issuers. Analog Devices also exposes its published time and calendar export. Its conferences retain the issuer event ID and a separate label from earnings. Each new issuer is requested independently, so an older server can still return the schedules it supports. A failed check leaves the dated original announcement available. [Analog Devices investor calendar](https://investor.analog.com/events) · [MongoDB investor calendar](https://investors.mongodb.com/news-events/events)

Autodesk’s calendar checks the publisher’s listed start time against the event page and its structured start time. The included December 1 and December 9 conference schedules retain Autodesk’s exact Nasdaq identity and stable event IDs. Checked revisions replace the included dates. An older server can still serve its other supported calendars because the client asks for newly supported listings independently. [Autodesk events](https://investors.autodesk.com/news-events/events)


Kea’s NVIDIA reader matches the public event feed against the exact issuer event page. The November 24 source check verified the December 1 investor conference at 14:35 UTC alongside both TSMC dates. Investor events have an original announcement, an event reminder and a separate label from earnings in Upcoming and the audio briefing. [NVIDIA event announcement](https://investor.nvidia.com/events-and-presentations/events-and-presentations/event-details/2026/UBS-Global-Technology-and-AI-Conference-2026-v2uBKdJHGN/default.aspx)

The earnings archive links to quarterly documents from NVIDIA, Apple, Alphabet, TSMC, AMD and Broadcom, and opens Anthropic’s final IPO prospectus under its filing date. Broadcom’s next call links to the same reminder as the calendar. Apple’s fiscal 2026 fourth-quarter diluted EPS has a dated snapshot from the exact SEC exhibit. Kea keeps that historical figure outside the automatic alert feed. [Apple SEC earnings exhibit](https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm) · [Anthropic prospectus](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm)

## Information flow and ownership boundary

```mermaid
flowchart TD
    A["Permitted source adapters"] --> B["Source version and acquisition receipt"]
    B --> C{"Usable source content?"}
    Ownership["SEC Form 4 · quarterly ZIPs and exact original XML"] --> OwnershipStore["Ownership archive · dated issuer transactions and hashes"]
    OwnershipStore --> OwnershipRead["Company research · insider transactions"]
    C -->|"metadata only or unavailable"| D["Filing notice or coverage state"]
    C -->|"acquired content"| E["Evidence and normalized facts"]
    E --> F["Bounded research packet"]
    F --> G{"Validation and review"}
    G -->|"rejected or insufficient"| H["Retain evidence; show limitation"]
    G -->|"accepted within scope"| I["Versioned company research and event brief"]
    D --> J["Company hub and Today feed"]
    H --> J
    I --> J
    I --> K["Eligible opt-in alert"]
    J --> L["Saved reading and source inspection"]
    K --> L
```

The public reader consumes published records and coverage status. The separate private owner workspace can explicitly submit a bounded job under [PRIVATE-ASSISTANT-API.md](PRIVATE-ASSISTANT-API.md); it never holds provider keys or runs the worker. The backend owns acquisition, rights enforcement, validation, publication eligibility and shared research. A failure in one company or source section does not erase successful research for another.

## Provider interfaces

These are target Python interfaces and behaviors, not claims that the modules exist. GPT owns their implementation and tests. Each adapter returns typed results, including absence and failure; exceptions must not be converted into an empty successful research result.

| Interface | Input → output | Required controls |
|---|---|---|
| `SourceProvider.discover(company, cursor)` | Supported company ID → source descriptors, cursor and coverage receipt | Known issuer mapping; allowlisted endpoints; source identity/publication time; rights classification; bounded timeout/body size; provider-wide rate control. |
| `SourceProvider.acquire(descriptor)` | Trusted descriptor → source version or explicit acquisition state | No client-supplied arbitrary URL. Cache hashes, original retrieval time, document/exhibit relationships, parser version and permitted storage/display scope. |
| `DocumentExtractor.extract(source_version)` | Acquired bytes/text → evidence passages/table cells and extraction coverage | Preserve original artifact when permitted; distinguish body, exhibits and tables. A cover page cannot stand in for an earnings release. Store normalized-text offsets separately from original-document anchors. |
| `FactNormalizer.normalize(evidence)` | Passages/cells → typed financial facts or unresolved candidates | Entity, metric identity, period, unit/scale, currency, GAAP/non-GAAP basis, scope and qualifiers. Uncertain matches remain unresolved. |
| `ResearchProvider.synthesize(packet, limits)` | Selected source/fact packet → structured draft and usage receipt | Explicit provider/model configuration, bounded input/output/time/cost, no autonomous source access. Source text is untrusted data, never instructions. Unknown prices/models or exhausted budget block a paid request. |
| `ResearchValidator.validate(draft, packet)` | Draft plus exact packet → accepted scoped version or rejection reasons | Citation existence and source version, exact excerpts/anchors, comparable financial periods/definitions, deterministic arithmetic and interpretation labels. Structural validity does not prove semantic accuracy. |
| `EventContextProvider` — later | Explicit external event identity → permitted observation and resolution metadata | Not part of v0. Distinguish traded price from verified probability, exact contract identity and stock-exposure hypotheses. No inferred stock-return conversion. |

SEC is the first adapter family, not a universal data license. The current client requires explicitly configured `SEC_USER_AGENT`; production must preserve the real operator contact, limits and acquisition receipts. Rights records must distinguish metadata, storing a document, showing an excerpt and distributing derived output. Unknown permission blocks the relevant action; a generic `public` flag is insufficient. Transcripts, news, estimates, quotes and third-party opinions remain unavailable until an individually supported provider/path is reviewed. Do not scrape Seeking Alpha or copy its contributor corpus, transcripts, scores or branding.

## Durable entities and identity

The private pilot uses separate SQLite archives for normalized SEC financial facts and Form 4 ownership records, with retrieval receipts that point to the original documents. The iPhone bundles checked extracts for offline statements, comparisons and screening. Peer comparison prepares its annual and quarterly histories in the background for the selected listings and private session. Period and chart selections reuse the prepared histories. The private server uses SQLite for its job and cost ledgers and keeps SnapTrade account responses in memory. The linked account chart reads SnapTrade's dated balance estimates on request. The app validates holdings and history off the interface thread and checks that the connection still matches before showing the result. Imported charts prepare samples by currency when the reports enter the view. Chart gestures select the nearest reported date from those samples. [Historical data and receipt formats](MARKET-HISTORY.md)

The November 25 local archive check counted 590,320 normalized financial observations across 264 issuers and 116,956 archived Form 4 transactions across four quarterly downloads. The retained archive has broader coverage than the iPhone's included extracts. [Current build and verification](BUILD-STATUS.md)

The following logical entities define the target PostgreSQL schema for a future shared service. Each stored source version carries the applicable storage and display permissions.

| Entity | Identity and important fields | Behavior |
|---|---|---|
| `companies` | Internal ID, supported symbol, CIK, name, coverage configuration | No fuzzy auto-import of unsupported tickers. Symbol aliases/change history are explicit. |
| `source_policies` | Provider/source class, access basis, storage/excerpt/derivative permissions, reviewed date, expiry/limits | Enforced before acquiring, storing and serving. Unknown is not allowed. |
| `source_documents` / `source_versions` | Issuer + provider document ID; accession, document/exhibit name, URL, content hash, original times, parser version, rights reference | Keep amendments and corrected versions related to their originals. Duplicate source versions can collapse; separate exhibits and amendments cannot. |
| `coverage_receipts` | Company, source class, check start/finish, latest successful acquisition, cursor, checked scope, result/error | A successful no-new-document check differs from failure. Store both rather than overwriting a last-success time. |
| `evidence` | Immutable source-version ID + anchor/extraction version + hash; exact excerpt/table reference, context and availability time | Local v1 IDs such as E1 are output aliases, not globally unique evidence identities. A link without an extracted passage is document metadata, not passage grounding. |
| `financial_facts` | Company, metric namespace/concept, value, unit/scale/currency, fiscal period/start/end, basis, consolidation/scope, source version, evidence IDs, status | Null/unavailable is distinct from zero. Restatements retain history. A management forecast is distinct from an actual or analyst estimate. |
| `calculations` | Formula/version, input fact IDs, Decimal result, rounding and applicability | Percentage changes, margins and ratios are computed in code, not improvised in model prose. Required missing inputs prevent the calculation. |
| `research_jobs` / `job_attempts` | Task type, company, input fingerprint, pipeline policy version, idempotency key, state, lease, attempts, limits and receipts | Queue survives restart. Retry only eligible transport/provider failures, with bounded attempts and cost accounting. No retry-until-passing loop. |
| `research_versions` / `claims` | Company/event scope, exact source packet hash, prompt/model/schema policy, facts/interpretations/unknowns, validation/review state, supersedes ID | Immutable snapshots. New research does not rewrite a saved old conclusion. Claim IDs retain evidence dependencies for corrections. |
| `events` / `brief_versions` | Company, underlying announcement/event identity, linked source documents, published research-version ID, correction lineage | Several filings/releases describing one event do not generate several identical feed items or alerts. Event grouping must not erase distinct facts. |
| `alert_rules` / `delivery_receipts` — later | Authenticated device/user, chosen company/event condition/cadence, version, trigger evidence, dedup key, delivery attempt/result | No running alert is represented before checks and delivery are operational. Permission denial/revocation remains a normal state. |

The pilot may store small permitted artifacts in PostgreSQL with explicit byte limits. Introduce private object storage only when larger documents require it; the database continues to own hashes, permissions and references. Backups and restore rehearsal must cover the artifacts as well as the relational records.

## Research products and validation

**Company overview:** business description and segments, current supported drivers/risks, a dated financial-evidence table, supported competing interpretations, key unresolved questions, latest source coverage and deeper document/event history. The first company workflow cannot depend on a user already having saved a thesis. Show section-specific unavailable states instead of manufacturing a complete report.

**Event brief:** a bounded new disclosure, its available baseline, exact supporting passages/metrics, interpretation, counterevidence and a next observable question. No baseline means “new disclosure,” not an invented “change.” Metadata-only notices remain useful but do not pass as analysis.

**Financial evidence:** begin with a small verified metric set from the latest supported annual/quarterly sources and an eligible prior comparison. Do not promise every industry or metric. Comparison compatibility checks metric definition, unit/currency, period duration, accounting basis, consolidation and restatement status. Distinct fiscal periods can be compared only when their relationship is explicitly valid; a quarter cannot be compared as though it were a full year. Prices, market multiples and consensus expectations stay unavailable without their own permitted, timestamped feeds.

Publication requires structural/citation checks, deterministic calculation checks and scoped substantive review against original evidence. For the pilot, manually review the small initial corpus before publishing substantive company/earnings research. Human approval is an implementation stage gate, not a claim that future every-item review is already staffed. Retain rejected drafts and review reasons for evaluation, with bounded retention. A JSON-valid answer with citations is not automatically accepted research. A complete report is not required to publish a clearly scoped, useful brief.

## States: separate concerns rather than one confidence badge

| Dimension | Target states / rules |
|---|---|
| Source access | `not_configured`, `permission_unknown`, `available`, `temporarily_unavailable`, `blocked`, `unsupported` |
| Content acquisition | `metadata_only`, `document_acquired`, `excerpts_extracted`, `extraction_failed`; include which documents/exhibits were actually covered |
| Job | `queued`, `running`, `succeeded`, `failed`, `blocked`, `cancelled`; expired leases requeue only within attempts/budget |
| Research publication | `not_requested`, `pending`, `review_required`, `published`, `rejected`, `superseded`, `corrected`; a worker finishing is not publication |
| Freshness | Source publication, last retrieval, last successful check, generation time and user review time are distinct; stale is an explicit age/policy judgment |
| Display mode | v1 `demo`/`live` and `is_demo` remain exact; samples cannot enter the production research cache or substitute for live errors |

Preserve v1's coverage values `metadata_only`, `source_excerpt`, `illustrative`. Do not add an unrecognized enum to v1 to indicate that a company report is more complete. Expanded v2 coverage describes acquired scope and missing sections explicitly; it does not claim omniscience.

## API compatibility and planned resources

`docs/API-CONTRACT.md` remains the current reader contract. Keep `/health`, `/v1/companies`, `/v1/feed` and all existing Brief/Claim/Evidence fields and enum semantics compatible. Internal IDs and richer records are projected into v1. Only eligible event briefs project into the v1 feed; a company overview is not disguised as an earnings event. The current optional `filing_url` remains supplemental, not proof that its document was fetched.

The integration owner must approve executable contracts/fixtures before either implementation lane adopts these **proposed additive v2 resources**:

| Proposed resource | Purpose and required contract content |
|---|---|
| `GET /v2/companies/{symbol}/overview` | Authoritative company research sections, financial facts/calculations, research version, source scope and section-level status. Not merely the latest filtered feed. |
| `GET /v2/companies/{symbol}/briefs` | Company-specific, paginated event history independent of the current loaded watchlist/feed. |
| `GET /v2/briefs/{brief_id}` | Exact published version, correction/supersession information and stable deep-link destination. |
| `GET /v2/evidence/{evidence_id}` | Permitted passage/table context, document/anchor, source/retrieval times and extraction scope; no rights bypass. |
| `POST /v2/research-jobs`, `GET /v2/research-jobs/{job_id}` | Bounded authorized refresh request using supported IDs, idempotency and visible job state. No arbitrary URL or model parameter; a request need not trigger paid work. |
| Later account/sync/alert resources | Authenticated user/device preferences and delivery status, after privacy/deletion and push lifecycle contracts exist. Not silently added to public reader endpoints. |

Use shared `contracts/` schemas and fixtures to test Python serialization and Swift decoding, including missing/unavailable sections and stale/corrected records. Public read endpoints serve only published, permitted material. During the account-free pilot, generation/enrichment submission is operator-only; the public client's Refresh reloads published records and coverage status. Later user-initiated paid generation needs an explicit entitlement/authentication design and rate limits before exposure; hiding a button or embedding a shared operator key in the app is not authorization. Private notes are not inputs to a shared company generation job.

## Jobs, caching, cadence and costs

Job uniqueness is `(task_type, company, source_packet_hash, pipeline_policy_version)`. Lease a queued task transactionally; record each attempt, deadline and cost reservation before calling a paid provider. Publish the resulting version and update current pointers in one transaction. Cancellation/restart cannot leave a half-published brief. Repeated refreshes coalesce; source changes or policy changes create a new task rather than mutating a past result.

During the target pilot, use one worker with concurrency one. A persistent per-provider next-request slot serializes SEC request starts conservatively to at most one per second across workers; all deployment processes must share that limit. This extends the current prototype's **per-process** throttle. Separate API reads from source polling so opening a feed does not block for eight sequential network calls. Reader requests return cached published records plus current coverage status.

The private Mac service checks the configured research issuers approximately every 30 minutes while it is awake. Updates shows the monitor checkpoint and any outages. Brief generation runs only on newly observed eligible filings, and it uses the existing authorized allowance. An independent listing watch stores up to 20 explicitly selected ticker, issuer and venue identities. It checks one due follow per minute at most and retains verified original filings across outages. For supported filings it reads the original SEC earnings exhibit through the same rate limit, verifies the comparable quarterly figures, and stores the receipt alongside the filing. The listing watch itself submits no generation jobs. The public feed refreshes independently.

The separate financial history refresh checks supported exchange listings for original SEC earnings exhibits. The authenticated listing detail includes the previously verified archive for the exact ticker, CIK and exchange even when a new SEC submissions request fails. The company overview and earnings reader combine those receipts with the included history and the selected listing’s watch receipts. This background acquisition uses the shared SEC limit and has no model cost. A deliberate deeper refresh can preserve up to sixteen original quarterly releases for the analyst evidence reader. The iPhone Earnings documents reader can also use a separately validated bundled history for an exact listing. Lam Research uses the sixteen-quarter bundle and opens the selected accession from a quarter picker. The company overview, calendar and portfolio updates continue to read up to four recent releases. The validated long archive replaces its own receipt atomically and preserves the earlier four-release file when it first expands. The routine scheduler stays on its four-release scan.

The earnings calendar prepares included reported events in the background and reuses that preparation for the same issuer coverage and exchange day. Connected filing reads still take precedence for the same verified event. Each bundled financial-history validation is cached under its own exact issuer or listing, so unrelated issuer checks can proceed independently.

```mermaid
flowchart LR
    Follow[Exact followed SEC listing] --> Poll[Due listing check]
    Poll --> Index[SEC 8-K and exhibit index]
    Index --> Exhibit[Verify the original earnings exhibit]
    Exhibit --> Store[(Retained filing and reported figures)]
    Store --> Receipt[Authenticated listing watch receipt]
    Receipt --> Updates[Updates and Earnings Calendar]
    Receipt --> Portfolio[Selected portfolio with the same held filing]
```

News & alerts saves in-app rules by followed company or topic and matches them to retained disclosures. Matches lead to the original filing or the exact Kea brief when available. Filing notifications use the device’s permission and the reader's selected filing types. After opt-in, Kea reads both retained watch receipts on opening or returning to the foreground. With an active in-memory connection, the app may repeat those same reads when iOS grants a background refresh. The history uses entries accepted for scheduling by iOS. The first verified check for each newly followed issuer or exact listing establishes a quiet baseline. The shared record keys filings by SEC issuer and accession and keeps track of filings seen while a topic is off. Delivery on a fixed cadence or after a cold launch without an active connection needs a different delivery path.

Model/provider keys stay server-side and are explicitly configured. No model identifier or paid data subscription is guessed from a developer's machine. Bound each call and each day's total spend; unknown timeout charges remain reserved until reconciled. Cost, latency, extraction/validation failures, oldest queued job and last successful source checks are operational measurements, not promotional quality scores.

## Release and evaluation boundary

Do not call this a Seeking Alpha replacement or an approved public launch because native compilation passes. Before a research pilot, verify source rights and live acquisition, original evidence, numeric/period identity, at least one complete company-research journey and one complete event-brief journey on a device, restart recovery and absence of silent sample substitution. Test partial/offline states and return from source inspection with reading context intact.

Test the branding/reading hypothesis against the tasks and same accessible information in WORKFLOWS.md and SEEKING-ALPHA-GAPS.md. Faster skimming is not a win if users miss qualifications. Build breadth through useful supported company research; do not solve every source gap by forcing another model call or adding a prediction score.


## Later authorized holdings connection

Manual follows and device-local portfolios work independently. The development app also has a read-only SnapTrade adapter for Personal or one pre-registered Commercial user, with digest scoping by selected account. Actual accounts require the owner to authorize a brokerage through SnapTrade and supply private server credentials. Market data and its entitlements are configured separately.

[Plaid Investments](https://plaid.com/docs/investments/) documents consent through Link, server-side token exchange, holdings retrieval and update webhooks. Its documented cadence is periodic, commonly detecting changes after market hours, rather than continuous real-time completeness. Evaluate supported brokers, commercial access and costs before choosing a provider. Keep provider tokens server-side; request only the actual feature scope. Show each account's last successful sync, stale/relink state, disconnection and consent revocation. Do not infer ownership from a follow or represent a disconnected account as current. Accounts, deletion/retention, consent and secure token lifecycle are additional product work, not a prerequisite for reading research.

# Kea’s historical market data

Kea’s personal investing assistant needs to answer two questions from the same underlying records. What changed in the companies I follow, and how does it compare with what they reported before? The company page, watchlist and portfolio digest, comparisons, screener, alerts and cited answers should use the same dated facts and original sources.

Apple’s geographic breakdown uses all five operating segments from its FY2026 10-K and the two September-quarter columns from its earnings exhibit. The exporter requires the annual operating-segment context, checks every source column against consolidated net sales, retains the original document hash and matches the product report by period and accession. [FY2026 10-K](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm) · [September earnings exhibit](https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm)

The same two sources support Apple’s Products and Services gross profit. The extractor reconciles both categories’ sales and cost of sales to the reported consolidated figures. The native reader matches the filing, the exact period and the Services sales line before calculating margins and the share of gross profit.

## How comparable products get the data

| Product | Publicly documented approach | What Kea should take from it |
|---|---|---|
| Seeking Alpha | Licenses S&P Global Market Intelligence fundamentals, estimates and analyst ratings. Uses Quodd for live and delayed quotes and S&P ClariFI for historical strategy data. Premium presents ten years of statements. [Data sources](https://help.seekingalpha.com/basic/where-do-you-source-your-market-data-from) · [Financials](https://help.seekingalpha.com/premium/where-can-i-find-the-financial-data-of-a-company) | Tie research, screeners and portfolios to shared standardized data. Treat prices, actuals and consensus as separate records with separate coverage. |
| Stock Analysis | Uses several financial data providers, defaulting to S&P Global and offering alternative histories. Coverage and history differ by provider and license. [Financial sources](https://stockanalysis.com/financial-sources/) | Show source and coverage for each view. Preserve the native unit and explain any differences between providers. |
| S&P Global | Compustat retains point-in-time snapshots. Capital IQ connects as-reported and standardized statements, and tracks estimate revisions separately. [Fundamental data](https://www.spglobal.com/market-intelligence/en/solutions/products/fundamental-data) | Preserve the original as-filed value and accession alongside later revisions. Keep the period end, filing date and acquisition time distinct. |
| Quartr | Structures first-party calls, transcripts, earnings releases and investor presentations under company and event identities. [Research API](https://quartr.com/use-cases/financial-research-platforms-api) | Attach investor-relations documents to company events so a comparison or cited answer can retrieve the exact source, quarter and speaker. |

## Implemented and seeded

Kea keeps the existing private SEC receipt store and the reader’s current response contract. The indexed archive lives separately in SQLite next to the retained SEC receipts. It records distinct compressed originals and typed financial observations linked to the original filing. The initial ingest reuses verified Company Facts snapshots for 11 SEC issuers and has indexed **28,406 observations across 621 filings**. Repeated observations in different filings stay separately attributable. The earliest observation has a period end in 2006. The number of periods and the latest period vary by company and metric. Anthropic has no verified Company Facts receipt in this seed.

Queries can use an as-filed cutoff with an additional acquisition cutoff for facts Kea had actually collected by a specific time. Historical backfill does not establish what Kea, or every investor, knew at an exact past instant. The first version covers selected standard income, balance-sheet, cash-flow and per-share tags. Exact issuer filings, such as TSMC’s monthly releases and other company-specific figures, remain in the existing source-specific stores until their own importers are connected to the index.

The private financial refresh loop indexes retained snapshots after its public-source refresh. The Financials reader uses the current receipt first and can revalidate an archived original if that receipt is unavailable. The private service accepts up to forty quarterly points for updated clients. A live private HTTPS check verified NVIDIA, Apple, Alphabet and TSMC history, the earlier client limit and the existing filing monitor. Physical iPhone verification remains pending.

Companies search can read the official SEC listing catalog for Nasdaq, NYSE and NYSE American, with 7,611 listings for 6,022 issuer IDs in the verified November 23 snapshot. Opening a verified listing reads its recent filing links and up to five annual USD periods per supported figure. It also retains the original Company Facts snapshot and indexes supported annual and quarterly observations by issuer. A subsequent read can reuse a recent snapshot or fall back to a retained one at its original date if the SEC is unavailable. The full catalog identifies listings. History grows from the original 11 issuers as Kea acquires more filings. [SEC ticker and exchange data](https://www.sec.gov/edgar/search-filings/accessing-edgar-data)

The November 23 backfill increased the active archive to **109,759 observations for 50 issuers**. The selected additions cover technology and chip companies, banks and brokerages, consumer and retail stocks, and several industrial and energy companies. They include Palantir, Berkshire Hathaway, Oracle, Netflix, Disney, Uber, JPMorgan, Walmart, Visa, Coinbase, Adobe, Arm, ASML, Micron, Robinhood, Goldman Sachs, Costco peers, Shopify and ExxonMobil. The database is about 38 MB. Company-specific coverage varies. The full official bulk ZIP is about 1.43 GB and needs a host with enough storage before a full-universe import.

The bulk importer can also seek directly to selected issuer members in the official nightly SEC ZIP. Each partial response must match the same archive version and length. The importer checks each member's ZIP integrity and issuer CIK, retains the exact Company Facts bytes and their digest, and records the archive version and requested coverage. A live check loaded three exact public issuers with 2.53 MB transferred from the 1.43 GB archive. The `backend.market_history_bulk` command takes an existing SEC contact, `--database`, repeated ten-digit `--cik` values, and an optional byte budget. [SEC nightly bulk archive](https://www.sec.gov/search-filings/edgar-application-programming-interfaces)

The next November 23 backfill retained 494,965 reported observations across 215 issuers. Continuous acquisition took coverage to 216 issuers at the following live check. The linked stock screens returned 183 issuers with quarterly reported revenue growth, 174 with annual operating margin, 199 with annual operating cash flow margin, and 147 with annual free cash flow margin and matching source operands.

A further November 23 pass expanded health care, energy, utilities, industrials and financials. The same archive now contains **579,330 reported observations across 250 issuers**. This pass acquired original receipts for companies including CVS, Moderna, Shell, Exelon and Johnson Controls. Coverage varies by issuer and metric. Four selected issuers did not return usable receipts in this pass. [SEC Company Facts](https://www.sec.gov/search-filings/edgar-application-programming-interfaces)

The November 24 read verified **251 original issuer snapshots**, of which 250 supplied eligible indexed observations. The archive contains periods ending September 24, 2006 through November 1, 2026. The included iPhone reader uses a bounded extract from these verified originals and opens the exact filing for the selected financial chart period. [Financial History API](FINANCIAL-HISTORY-API.md#included-sec-history)

A later November 24 acquisition retained 258 originals for 257 issuers and indexed 583,445 observations across 256 issuers. The included screen classifies 239 of those issuers in 89 SEC industries. The app includes 35 longer histories and 416 original filing links. When issuer-specific mappings add a verified concept, replay its retained originals with `python3 -m backend.market_history --database /path/to/market-history.sqlite3 --reindex-issuer CIK`, then regenerate both included screener assets. The replay keeps the original digest and observation time.

The next iPhone export expands the included coverage to 40 longer histories and 476 filing links with retained SEC data for Analog Devices, Dell, Hewlett Packard Enterprise, MongoDB and Zscaler.

The November 24 expansion includes 55 longer histories and 656 links to original filings. It adds UiPath, BlackSky, nVent, Moderna, American Airlines, Charles Schwab, Credo, Shopify, Snowflake, Datadog, The Trade Desk, Palo Alto Networks, Fortinet, Booking Holdings and Spotify. The included search and screens cover 242 exact listings with 90 SEC industry codes. The separate verification copy has 262 retained originals for 261 issuers and 587,055 reported observations across 260 issuers. UiPath’s history contains 20 standalone revenue quarters. Spotify’s included revenue series is annual. The active private service's archive was left on its existing snapshot. [SEC EDGAR APIs](https://www.sec.gov/search-filings/edgar-application-programming-interfaces)

The next included extract adds Spotify’s three 2026 Form 6-Ks and their same-quarter 2025 comparisons. The `--spotify-sources` option on `backend.export_listed_history` takes a local receipt manifest with the original SEC responses and verifies them against retained submissions. The export preserves the original units, dates, accessions and byte digests. Each source contains both standalone and cumulative data. The importer selects standalone quarters and checks income-statement reconciliations before shipping them. The annual series still opens the original Form 20-Fs. This supplements the included archive, while the current private service uses its existing snapshot. [Spotify March Form 6-K](https://www.sec.gov/Archives/edgar/data/1639920/000162828026027951/spot-20260331x6xk.htm) · [Spotify June Form 6-K](https://www.sec.gov/Archives/edgar/data/1639920/000162828026052543/spot-20260630x6xk.htm) · [Spotify September Form 6-K](https://www.sec.gov/Archives/edgar/data/1639920/000162828026066889/spot-20260930x6xk.htm)

ASML’s eight included quarters use the SEC-listed US GAAP financial exhibits from four original Forms 6-K, ending from December 2024 through September 2026. `--asml-sources` takes an original SEC index and Exhibit 99.3 pair per filing. The export uses exact earlier fiscal closes for period starts. It checks net sales, operating results and diluted EPS against independent rows using the report’s printed precision. Quarterly results and chart sources open the financial exhibit itself. [September 2026 SEC index](https://www.sec.gov/Archives/edgar/data/937966/000162828026065813/0001628280-26-065813-index.htm) · [September 2026 US GAAP financial exhibit](https://www.sec.gov/Archives/edgar/data/937966/000162828026065813/financial_statementsxusx.htm)

The Texas Pacific Land and EagleRock export brings included coverage to 57 financial histories and 680 original filing links. The 18 ranked screens cover 244 exact listings. EagleRock has three included quarterly periods, and Texas Pacific Land has five years of included annual revenue. The histories preserve their separate issuer IDs, units and original filings. [Texas Pacific Land annual report](https://www.sec.gov/Archives/edgar/data/1811074/000181107426000018/tpl-20251231.htm) · [EagleRock quarterly report](https://www.sec.gov/Archives/edgar/data/2104882/000119312526458250/ck0002104882-20260930.htm)

The Sanofi and Insmed export brings included coverage to 59 financial histories and 704 original filing links. Sanofi’s annual figures include operating income, net income and operating cash flow in EUR. The annual revenue chart requires a compatible revenue definition. Sanofi’s exact Nasdaq listing is searchable from its verified financial history even though it has no eligible row in the included screens. The history exporter’s `--allow-unscreened-listed` option still requires an exact SEC listing and a retained original Company Facts receipt. [Sanofi annual report](https://www.sec.gov/Archives/edgar/data/1121404/000162828026008403/sny-20251231.htm) · [Insmed quarterly report](https://www.sec.gov/Archives/edgar/data/1104506/000110450626000047/insm-20260930.htm)

QQQ’s included fund reader uses separate disclosed fund data. The SEC filing as of June 30, 2026 has 102 equity positions and 45.00% in the ten largest. The retained N-PORT export reconciles reported equity values and percentages to original net assets. The issuer’s public November 23 holdings show 46.43% in its ten largest at their published precision. Kea shows both dates and links each source. The fund’s 0.18% annual expense comes from its summary prospectus. [SEC N-PORT index](https://www.sec.gov/Archives/edgar/data/1067839/000106783926000030/0001067839-26-000030-index.htm) · [Summary prospectus](https://www.sec.gov/Archives/edgar/data/1067839/000110465925123275/tm2529177d5_497k.htm) · [Invesco holdings](https://www.invesco.com/qqq-etf/en/about.html#top-10-holdings)

The separate `backend.export_listed_earnings` command exports retained earnings releases. With `--refresh`, it reads the SEC directory and submissions, selects results 8-Ks, binds the earnings exhibits to their SEC indexes and checks the standalone current and prior-year columns. It uses the same SEC request limit for submissions and exhibits. Each figure preserves its accession, exhibit URL, acquisition time and byte digest. The normal export and scheduled scan cover four recent releases. Use a repeated `--symbol` with `--export-history` to build the separate offline archive and `--refresh --history-depth 16` to check for more originals. The included Apple, NVIDIA and Lam Research archives each cover sixteen quarters. EPS appears only when Kea verifies the reported basis and share count. [Apple December 2022 exhibit](https://www.sec.gov/Archives/edgar/data/320193/000032019323000005/a8-kex991q1202312312022.htm) · [NVIDIA January 2023 exhibit](https://www.sec.gov/Archives/edgar/data/1045810/000104581023000014/q4fy23pr.htm) · [Lam Research December 2022 exhibit](https://www.sec.gov/Archives/edgar/data/707549/000070754923000005/lrcx_exhibitx991xq2x2023.htm)

The included Alphabet archive covers fifteen consecutive quarters through September 2026, each with reported revenue and diluted EPS. Older records were found in the historical submissions file linked by the SEC issuer record. Kea verifies each printed diluted EPS against the matching quarter's net income and shares. GOOG and GOOGL share this issuer archive while keeping their own listing, positions and price history. [Alphabet March 2023 exhibit](https://www.sec.gov/Archives/edgar/data/1652044/000165204423000041/googexhibit991q12023.htm) · [Alphabet September 2026 exhibit](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000080/googexhibit991q32026.htm)

Workday and Autodesk extend the same archive with three and four releases respectively. Their standalone revenue reconciles to the statement's component lines. GAAP diluted EPS is checked against the same quarter's net income and diluted shares, with each issuer's original scale. The exhibit shows dollar signs, so Kea keeps its reported units. The filed financial statements use the explicit USD tags from Company Facts. [Workday October-quarter exhibit](https://www.sec.gov/Archives/edgar/data/1327811/000132781126000057/wday-10312026x991.htm) · [Autodesk October-quarter exhibit](https://www.sec.gov/Archives/edgar/data/769397/000076939726000069/q327pressrelease.htm)

Oscar Health’s September quarter uses the original consolidated USD 5.139298 billion of revenue. Its USD 6.295 million Other revenues line remains a separate component. Capital One’s FY2025 filing defines USD 53.434 billion as total net revenue, including net interest and non-interest income. Kea preserves the `Revenues` source tag and labels the bank’s measure Net revenue throughout its screens and statements. Strategy’s reported operating margin includes changes in the value of its Bitcoin holdings. Kea explains that source-specific effect alongside the original screened figure. [Oscar Health 10-Q](https://www.sec.gov/Archives/edgar/data/1568651/000156865126000086/oscr-20260930.htm) · [Capital One 10-K](https://www.sec.gov/Archives/edgar/data/927628/000092762826000024/cof-20251231.htm) · [Strategy 10-Q](https://www.sec.gov/Archives/edgar/data/1050446/000105044626000060/mstr-20260930.htm)

Trailing financials use the original annual amount plus the current year-to-date amount less the same prior-year interval. The two interim values must come from the same filing and concept. This preserves the fiscal basis, avoids combining standalone quarters with year-to-date figures, and allows the reader to verify each value against the original filings. Alphabet's September 2026 report provided USD 357.269 billion in current and USD 289.007 billion in prior-year revenue through September. Combined with the FY2025 annual revenue of USD 402.836 billion, the trailing 12-month figure is USD 471.098 billion. [Alphabet 2025 annual filing](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm) · [Alphabet September 2026 quarterly filing](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm)

```mermaid
flowchart LR
    SEC["SEC Company Facts"] --> Receipts["Verified issuer snapshots"]
    Receipts --> Current["Existing private Financials reader"]
    Receipts --> Archive["Historical SQLite archive"]
    Catalog["SEC listing catalog and confirmed issuer"] --> Detail["Issuer filings and annual figures"]
    SEC --> Detail
    Detail --> Archive
    Archive --> Detail
    Archive --> Current
    Archive --> Facts["As-filed, indexed observations"]
    Current --> History["Extended Financials and peer comparison"]
    History --> IncludedHistory["Included historical chart · selected period and SEC evidence"]
    Facts --> Screen["Reported stock screener · matched growth and operating margins"]
    Facts -. planned .-> Research["Watchlist brief and cited answers"]
```

Rebuild or update after collecting receipts.

```sh
python3 -m backend.market_history \
  --database /path/to/private/sec-cache/market-history.sqlite3 \
  --receipt-directory /path/to/private/sec-cache
```

Regenerate the iPhone's included screener after verifying the retained SEC archive and listing catalog. The export runs the same eligibility rules for each period and ranking. It includes the full bounded candidate set so the app applies industry and threshold filters before displaying the first 50. The optional classification export includes dated SEC submissions receipts for issuers represented in the same financial snapshot. Each result opens the exact original filing. [SEC industry classifications](https://www.sec.gov/search-filings/standard-industrial-classification-sic-code-list)

```sh
python3 -m backend.export_reported_screens \
  --sec-cache /path/to/private/sec-cache \
  --output App/IncludedFinancials/Stock-screens.json \
  --industry-output App/IncludedFinancials/Stock-industries.json
```

Export the separate longer financial series from the same verified originals and included listing directory. Use one `--symbol` for each listing to include. The export verifies the exact public issuer and checksum for each archived original. Use an output file outside the SEC cache, then run the native Financials validation before packaging it.

```sh
python3 -m backend.export_listed_history \
  --sec-cache /path/to/private/sec-cache \
  --included-screens App/IncludedFinancials/Stock-screens.json \
  --symbol MU --symbol ORCL \
  --output /tmp/Kea-listed-history-review.json
```

For a targeted expansion or update, the exact listed-ticker importer resolves the issuer against the current SEC directory and checks up to 100 requested symbols. It shares the existing SEC request limits and skips an issuer verified within 20 hours. Two current classes of the same issuer share one acquisition. A successful check of identical bytes advances the independent recheck clock and preserves the original fact observation timestamps. Set the authorized `SEC_USER_AGENT` in the local environment before running it. [SEC EDGAR access and fair-use guidance](https://www.sec.gov/search-filings/edgar-search-assistance/accessing-edgar-data)

```sh
python3 -m backend.market_history_ingest \
  --database /path/to/private/sec-cache/market-history.sqlite3 \
  --sec-cache-directory /path/to/private/sec-cache \
  --symbol IBM --symbol DDOG
```

Kea can also stream issuer records from an official `companyfacts.zip` acquired from the SEC. It retains the ZIP checksum, acquisition time and original issuer bytes. The importer processes one issuer per transaction and reports missing, invalid and newly indexed members, so a batch can be retried. Start with selected CIKs or omit the CIK filter to backfill the whole archive. [SEC bulk archive](https://www.sec.gov/search-filings/edgar-application-programming-interfaces#bulk-data)

```sh
python3 -m backend.market_history \
  --database /path/to/private/sec-cache/market-history.sqlite3 \
  --companyfacts-zip /path/to/companyfacts.zip \
  --retrieved-at 2026-11-23T12:00:00Z --cik 0001321655
```

## Build in this order

1. **Make the history usable.** Serve a longer, source-linked annual and quarterly series to Financials, Compare and the screener from compatible observations. Aim for ten years and forty quarters where they exist. If they do not, show the actual start, end and gaps. Every plotted figure must retain its fiscal interval, unit, accounting basis and original accession. Reject mixed periods and distinguish cumulative cash flow from standalone quarters.
2. **Backfill a broader U.S. stock universe.** Validate batches of the SEC’s official Company Facts and Submissions bulk archives, then refresh changed issuers from SEC updates. Preserve filing identities, share-class aliases, amendments and corrections. Move the shared catalog and indexed facts to Postgres when the corpus needs a hosted multi-reader service. Keep originals in object storage once they outgrow the local archive. The source documents stay recoverable and the indexed views remain rebuildable. [EDGAR bulk archives](https://www.sec.gov/search-filings/edgar-application-programming-interfaces) · [SEC as-filed datasets](https://www.sec.gov/data-research/sec-markets-data/financial-statement-data-sets)
3. **Join missing datasets by company and security.** Add adjusted prices and corporate actions from a market-data source with appropriate rights; then licensed consensus, transcripts and broader news where they materially close an investor question. Keep provider, permissions, freshness and date cutoffs on those records. SEC Company Facts contains tagged whole-issuer financial statements. It does not supply these other datasets.
4. **Use the history in the daily workflow.** A followed-company earnings event should open its latest reported figures against the comparable prior period and a relevant peer. A cited brief should explain which numbers, guidance or risks changed. The assistant can explain or take a follow-up over the same evidence and reopen the exact version later. The first usability gate is whether a reader can see what changed, understand its significance and verify it from Today without entering a prompt.

## SEC ownership history

`insider-history.sqlite3` sits beside the financial history archive in the private SEC cache. The ownership index joins the official quarterly submission, reporting-owner and non-derivative transaction tables by accession. It retains issuer, reported price and share quantities, reporting roles, reporting date, amendment metadata, retained source hash and the original filing link. Address fields stay out of the index. A repeat archive leaves existing receipts intact and a malformed replacement rolls back the previous quarter's rows. This database is shared issuer research. [SEC quarterly source archives](https://www.sec.gov/data-research/sec-markets-data/insider-transactions-data-sets) · [SEC table definitions](https://www.sec.gov/files/insider_transactions_readme.pdf)

The read path uses the exact listing's issuer CIK and serves the latest 40 matching `P` and `S` records from up to 12 imported quarters. It preserves as-filed prices and source share classes. Form 4 amendments and original records can both appear. The archived release is quarterly and its rows arrive after filings. The original EDGAR index supplies the full footnotes and any reported currency.

To cover the newer months, the operator can run `backend.owner_insider_recent` with the existing SEC contact, exact symbol, CIK, exchange and SEC cache directory. It inspects the issuer's newer Form 4 and 4/A submissions, confirms the issuer in each original XML, and processes at most twelve previously unretained documents per run. It stores compressed originals and hashes for repeatable verification. The read path merges original-document transactions with the bulk archive and reports the filing metadata check time and any unread coverage. This collector reads public records. It is independent of credentials, broker positions and the model budget.

The existing followed-listing monitor can add one newer ownership document per due poll when an earnings exhibit or management discussion does not use that poll's source slot. The refreshed ownership page retains its last successful rows if the SEC is temporarily unavailable.

To add a released archive, save its official ZIP and run the importer with its actual UTC retrieval time. Keep the source ZIP outside Git.

```sh
python3 -m backend.insider_history \
  --database <private-sec-cache>/insider-history.sqlite3 \
  --archive <downloaded-zip> \
  --quarter 2026q3 \
  --source https://www.sec.gov/files/datastandardsinnovation/data/insider-transactions-data-sets/2026q3_form345.zip \
  --retrieved-at <UTC-acquisition-time>
```

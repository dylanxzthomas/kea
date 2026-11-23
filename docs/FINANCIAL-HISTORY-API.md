# Kea financial history

`GET /owner/v1/financials?symbol=NVDA` retrieves reported financial history for one company. It uses the private owner server's existing authentication, origin controls and request limits. The endpoint accepts exactly one case-sensitive symbol from the company registry. The assistant runtime uses its existing SEC client. For the standalone owner server, enable it with `--enable-financial-history` and configure the genuine `SEC_USER_AGENT` on the server.

## Response

| Field | Shape |
| --- | --- |
| `schema_version` | `financial-history-v1` |
| `symbol` | Requested registry symbol |
| `cik` | Ten-digit SEC issuer identifier |
| `status` | `available` when at least one metric has data, otherwise `unavailable` |
| `source_url` | The issuer's canonical SEC Company Facts JSON URL |
| `retrieved_at` | Original UTC acquisition timestamp, or null for a Company Facts 404 |
| `metrics` | Revenue, operating income, net income and operating cash flow, in that order |

Each metric has exactly `id`, `label`, `status`, `accounting_basis`, `taxonomy`, `concept`, `unit`, `annual` and `quarterly`. The metric IDs are `revenue`, `operating_income`, `net_income` and `operating_cash_flow`. A metric with usable periods has `status: available`. Its accounting basis is `US GAAP` or `IFRS`, its taxonomy is `us-gaap` or `ifrs-full`, and its concept is the original XBRL tag. Its unit is the issuer's configured presentation currency. A metric with `status: unavailable` has null accounting basis, taxonomy, concept and unit, and empty period arrays.

When matching facts are available, `supplemental_metrics` includes gross profit, capital expenditure, diluted EPS, and dividends declared per share, in that order with unavailable series omitted. Capital expenditure and the per-share series use exact US GAAP tags. EPS and dividends carry the `USD/shares` unit for US dollar issuers. The four required v1 metrics still establish the core response status, and older clients can ignore the optional field.

Each point has exactly `value`, `period_start`, `period_end`, `form`, `filed_at`, `accession` and `filing_url`. Value is a base-10 decimal string in full reported currency units. The period and filing dates are ISO calendar dates. Link the point to its official filing index with `filing_url`. Show period-end dates for fiscal context. Preserve the filing date separately because later filings may report prior periods.

Annual and quarterly periods arrive newest first. By default a response contains up to five annual and eight quarterly observations per series. Adding `&history=extended` requests up to ten annual and twenty quarterly observations. New clients sending `Kea-Financial-History: 2` with that query receive up to forty quarterly observations. All windows use the same verified Company Facts receipt, retrieval time and accounting concepts. Coverage varies with the issuer and reporting history. Annual periods come from forms 10-K, 20-F and 40-F, including amendments. Each quarterly metric point requires a three-month duration reported on form 10-Q or an amendment. A metric can have annual data and an empty quarterly series, as with foreign private issuers or cash flow tags reported only on a year-to-date basis. Give each series room to show gaps. The service leaves gaps where dates or figures do not qualify and returns the issuer's configured presentation currency. TSM reports in TWD even though the ADR trades in USD.

When the same period appears in more than one filing, the projection uses the latest eligible filing date. A period with conflicting start dates or values on that date is omitted. Use these observations for within-issuer history and check the linked filing for accounting detail. The SEC Company Facts API selects standardized, whole-entity XBRL tags. Custom tags and filing-specific context may be present only in the underlying filing.

## Balance sheets

The optional `balance_sheets` object contains annual and quarterly statements for the requested window, newest first. A statement groups `values` from one accession, currency, taxonomy and balance-sheet date. Each carries `as_of`, `form`, `filed_at`, `accession`, `filing_url`, `unit` and `accounting_basis`. Its optional value keys are `cash`, `assets`, `liabilities`, `equity` and `parent_equity`. The final two describe consolidated equity including noncontrolling interests and equity attributable to the parent respectively. A missing key means that figure was unavailable.

Only whole-issuer instant facts qualify. The as-of date must match both the latest eligible income-statement period in that filing and the newest balance-sheet instant. This keeps a prior fiscal year-end comparative column in a 10-Q out of quarterly history. Conflicting values for the same tag, date and filing are omitted. For multiple eligible filings with the same period end, the latest eligible filing date wins. Same-day filings with different values or bases are excluded.

## Cash flow statements

The optional `cash_flow_statements` object contains `annual` and `quarterly` arrays. A report groups `values` from one accession, issuer, currency, taxonomy and exact interval. It carries `period_start`, `period_end`, `form`, `filed_at`, `accession`, `filing_url`, `unit` and `accounting_basis`. `operating`, `investing` and `financing` are signed totals from whole-issuer US GAAP or IFRS tags. `capital_expenditure`, `dividends_paid` and `repurchases` are positive or zero US GAAP cash outlays. Missing keys signal incomplete tagged coverage.

The most recent eligible income-statement date anchors each filing. For interim filings the original cash flow interval can span three, six or nine months. When more than one interval ends on the reporting date, the projection uses the longest eligible interval containing an unambiguous operating total if available. The UI displays both dates and links the exact filing. It can calculate free cash flow from operating cash flow and capital expenditure within that one report. [Apple FY2026 cash flow statement](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm)

TSMC’s optional `filed_cash_flow_statements` array carries the consolidated annual cash flow statements within the FY2025 Form 20-F in TWD. Each row also includes `document_url` and its own `retrieved_at`. The server checks the original bytes and extracts whole-issuer IFRS facts with exact fiscal-year dates. Positive capital expenditure and dividend payments use TSMC’s IFRS tags. Financials chooses one report per period by filing date, favors the original report when dates tie, and applies the selected history limit. The original document and Company Facts retain their own acquisition dates. [TSMC FY2025 Form 20-F](https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/tsm-20251231.htm)

A TSMC original statement can also carry `annual_revenue`, a positive decimal string in full TWD. It is the undimensioned consolidated `ifrs-full:RevenueFromContractsWithCustomers` value for that exact fiscal period in the same 20-F. The app can pair it with operating cash flow and capital expenditure from that filing to calculate annual free cash flow margin. If SEC Company Facts supplies a different IFRS revenue concept, its earlier periods remain a separate series and any quarterly series keeps its own basis and source. Older receipts can omit `annual_revenue`. [TSMC consolidated statements](https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/tsm-20251231.htm)

## NVIDIA's cash flow definition

For NVDA, the optional `issuer_free_cash_flow` array carries up to three consolidated annual periods from its FY2026 10-K in USD. Each row carries `period_start`, `period_end`, `form`, `filed_at`, `accession`, `source_url`, `retrieved_at`, `unit`, `method` and `values`. Under `method: nvidia-free-cash-flow-fy2026`, `values` contains `revenue`, `operating_cash_flow`, `purchases_of_property_equipment_and_intangible_assets`, and `financed_asset_principal` as full USD decimal strings. All four inputs come from the same filing and exact fiscal interval. Purchases and principal are nonnegative outlays. Revenue must be positive.

The reader applies NVIDIA’s FY2026 non-GAAP definition to each displayed year. It deducts both outlays from operating cash flow, and divides that result by revenue for the margin. This series stays separate from Kea's standardized free cash flow screener and peer comparison. The original 10-K provides the inputs, and the issuer's FY2026 release provides the definition and reconciled FY2026 and FY2025 totals. [NVIDIA 10-K](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm) · [NVIDIA earnings reconciliation](https://nvidianews.nvidia.com/news/nvidia-announces-financial-results-for-fourth-quarter-and-fiscal-2026)

## Recent SEC earnings releases

`earnings_releases` is optional and contains up to four distinct standalone quarters for each supported issuer. Apple, Alphabet and NVIDIA are supported on all app versions that read the archive. Financials requests with `Kea-Earnings-Archive: 2` also receive AMD and Broadcom releases when available. GOOG and GOOGL read the same issuer releases. Each entry uses the filing item shape from the [private read contract](PRIVATE-OWNER-API.md), with `form: 8-K`, `notice_kind: earnings_release`, `status: filing_available` and a null `version_id`. The row binds the issuer, original 8-K and acceptance time to `reported_revenue` and, where verified, `reported_eps` from one exact exhibit. Values stay in the originally reported units. The array is newest quarter first and has the same window in both Financials modes.

The background financial refresh can inspect one newly published item 2.02 filing per supported issuer. It uses the existing SEC throttle, binds the exhibit through the original index and retains only verified numerical fields and their provenance. The archive remains after filings leave Updates. Reading or refreshing these figures spends no inference budget.

## Revenue breakdowns

`annual_revenue_mix` is optional. It represents NVIDIA's end markets, Apple's reported net sales categories, or Alphabet's businesses with its hedging adjustment. It carries `kind`, `source_url`, `accession`, `filed_at`, `retrieved_at`, `unit` and `periods`. Periods are ordered newest first and each has `fiscal_year`, `period_start`, `period_end`, `total` and `components`. The totals and components are decimal strings in full USD. Both Alphabet listings share the issuer breakdown.

The source is one retained original 10-K per issuer, with up to three years in the filing's comparable presentation. Eligible facts must match its issuer, annual dates, currency, taxonomy, and exact dimension and member. The disaggregated lines including any reconciliation must add to consolidated revenue. Alphabet's hedging line can be negative and appears as a reconciliation item. Kea calculates growth from the adjacent year if both values are available. The original filing links and retrieval time are independent of Company Facts. [NVIDIA 10-K](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm) · [Apple 10-K](https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm) · [Alphabet 10-K](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm)

`quarterly_revenue_mix` is independently optional and adds `fiscal_quarter` to the same structure. It contains the current and matching prior-year quarter from one retained document. Apple's fiscal Q4 category rows come from the original earnings exhibit and reconcile with its consolidated net sales. Alphabet's fiscal Q3 figures use the original 10-Q's exact standalone quarter contexts. Both Alphabet share classes receive the same receipt. The iPhone reader initially shows the quarter when available and displays its original exhibit or filing. Fiscal-year figures remain available through the period control. [Apple earnings exhibit](https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm) · [Alphabet 10-Q](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm)

TSMC's fiscal Q3 receipt uses `kind: sales_platforms` and `unit: TWD`. It contains the six platform lines, exact standalone quarter totals and the matching quarters in 2026 and 2025. The amounts reconcile to the consolidated statement and preserve the filing's thousands-of-TWD precision. Financials requests with `Kea-Revenue-Breakdown: 2` receive the receipt from the TSM endpoint. [Original TSMC Form 6-K financial statements](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm)

NVIDIA's quarterly `market_platforms` breakdown comes from its Q3 FY2027 CFO exhibit. Amounts are in full USD at the exhibit's published $100 million precision. Data Center is a subtotal of Hyperscale and AI Clouds, Industrial & Enterprise. Data Center and Edge Computing reconcile to consolidated revenue at the reported precision. The current period's `reported_growth_percent` uses the issuer's whole percentages, calculated by the issuer using its amounts in millions. The older NVIDIA 10-K end-market categories use a separate Annual view and source. [NVIDIA CFO exhibit](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27cfocommentary.htm)

## Availability and operation

- `200` with `status: unavailable` means the SEC returned no Company Facts file or no compatible observations. For a verified file containing no compatible observations, `retrieved_at` identifies the acquisition.
- `503` means the capability is disabled, the source is temporarily unreachable or the response could not be verified. A request already in flight for the issuer, or two other active acquisitions, returns `503` with `Retry-After: 1`. The client should allow an explicit retry.
- The SEC transport shares the existing throttle, enforces a 12-second acquisition deadline, and caps each public response at 20 MB. The server caches projections for five minutes without updating the original retrieval time. GOOG and GOOGL share one issuer cache.
- Accessing Financials reads published SEC data. It uses neither an AI call nor a research or budget database.

[SEC EDGAR Application Programming Interfaces](https://www.sec.gov/search-filings/edgar-application-programming-interfaces) · [SEC developer resources and fair access](https://www.sec.gov/about/developer-resources) · [SEC note on using filing documents](https://www.sec.gov/edgar/searchedgar/aboutedgar.htm)

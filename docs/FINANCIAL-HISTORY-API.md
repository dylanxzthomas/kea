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

Annual and quarterly periods arrive newest first. By default a response contains up to five annual and eight quarterly points per metric. Adding `&history=extended` requests up to ten annual and twenty quarterly points for every available metric and balance-sheet series. Both windows use the same verified Company Facts receipt, retrieval time and accounting concepts. Coverage varies with the issuer and reporting history. Annual periods come from forms 10-K, 20-F and 40-F, including amendments. Quarterly periods require a three-month duration reported on form 10-Q or an amendment. A metric can have annual data and an empty quarterly series, as with foreign private issuers or cash flow tags reported only on a year-to-date basis. Give each series room to show gaps. The service does not derive Q4, convert currencies or join an older tag to a newer series. TSM reports in TWD even though the ADR trades in USD.

When the same period appears in more than one filing, the projection uses the latest eligible filing date. A period with conflicting start dates or values on that date is omitted. Use these observations for within-issuer history and check the linked filing for accounting detail. The SEC Company Facts API selects standardized, whole-entity XBRL tags. Custom tags and filing-specific context may be present only in the underlying filing.

## Balance sheets

The optional `balance_sheets` object contains annual and quarterly statements for the requested window, newest first. A statement groups `values` from one accession, currency, taxonomy and balance-sheet date. Each carries `as_of`, `form`, `filed_at`, `accession`, `filing_url`, `unit` and `accounting_basis`. Its optional value keys are `cash`, `assets`, `liabilities`, `equity` and `parent_equity`. The final two describe consolidated equity including noncontrolling interests and equity attributable to the parent respectively. A missing key means that figure was unavailable.

Only whole-issuer instant facts qualify. The as-of date must match both the latest eligible income-statement period in that filing and the newest balance-sheet instant. This keeps a prior fiscal year-end comparative column in a 10-Q out of quarterly history. Conflicting values for the same tag, date and filing are omitted. For multiple eligible filings with the same period end, the latest eligible filing date wins. Same-day filings with different values or bases are excluded.

## Availability and operation

- `200` with `status: unavailable` means the SEC returned no Company Facts file or no compatible observations. For a verified file containing no compatible observations, `retrieved_at` identifies the acquisition.
- `503` means the capability is disabled, the source is temporarily unreachable or the response could not be verified. A request already in flight for the issuer, or two other active acquisitions, returns `503` with `Retry-After: 1`. The client should allow an explicit retry.
- The SEC transport shares the existing throttle, enforces a 12-second acquisition deadline, and caps each public response at 20 MB. The server caches projections for five minutes without updating the original retrieval time. GOOG and GOOGL share one issuer cache.
- Accessing Financials reads published SEC data. It uses neither an AI call nor a research or budget database.

[SEC EDGAR Application Programming Interfaces](https://www.sec.gov/search-filings/edgar-application-programming-interfaces) · [SEC developer resources and fair access](https://www.sec.gov/about/developer-resources) · [SEC note on using filing documents](https://www.sec.gov/edgar/searchedgar/aboutedgar.htm)

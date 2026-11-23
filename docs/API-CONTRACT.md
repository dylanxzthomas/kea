# Research prototype API v1

Kea provides a personalized company research feed. This interface supports the native reader and its current source coverage.

GET /health -> {"status":"ok"}

GET /v1/companies -> {"companies":[{"symbol":"NVDA","name":"NVIDIA","cik":"0001045810"},...]}

GET /v1/feed?symbols=NVDA,MSFT&mode=demo|live -> {"mode":"demo|live","generated_at":"ISO8601","items":[Brief],"warnings":["string"]}

Brief = {"id":"stable-string","symbol":"NVDA","company_name":"NVIDIA","title":"string","published_at":"ISO8601 or YYYY-MM-DD","retrieved_at":"ISO8601","kind":"filing|earnings|company_update","summary":"string","facts":[Claim],"bull_case":[Claim],"bear_case":[Claim],"watch_next":["string"],"sources":[Evidence],"coverage":"metadata_only|source_excerpt|illustrative","is_demo":true|false}

Claim = {"text":"string","evidence_ids":["E1"],"type":"fact|interpretation"}

Brief also accepts optional `analysis: [Claim]`, a neutral analysis section independent of `bull_case` and `bear_case`. Omission is equivalent to an empty array when decoding legacy payloads/data; an explicit `null` is invalid. It contains at most 8 claims, each with `type: "interpretation"`, nonblank text of at most 2000 Unicode code points, and nonempty, unique evidence IDs referring to sources in that brief. Metadata-only coverage permits only empty or omitted analysis. Existing required fields and their meanings are unchanged.

Brief also accepts optional `comparisons`, at most three selected deterministic year-over-year comparisons. Omission decodes to `[]`; null is invalid, and metadata-only coverage permits only empty or omitted comparisons. Each comparison retains exact previous/current figure identities, Decimal value and scale strings, currency, period, accounting basis, exact source quotes, formula and a half-even result rounded to two decimal places. The complete closed shape and eligibility rules are in [BRIEF-COMPARISONS.md](BRIEF-COMPARISONS.md) and the executable schema. This is a brief section, not a company financial-statement endpoint. Backend and native validators recheck arithmetic, source/issuer references and compatible periods; they cannot establish a quote's financial meaning. Legacy saved versions never acquire new calculations automatically.

The reviewed-research exporter maps already reviewed interpretations into `analysis` and appends the enforced qualifier `Possible interpretation, not a forecast.` to each text, including it in the 2000-character bound. It rejects oversized output rather than truncating reviewed reasoning. It does not infer a bull/bear stance, generate new analysis, change the quote-based summary/facts, or replace a substantive review. The native section is labeled “Our analysis”; these are qualified interpretations, not established facts or forecasts. The generic wire validator checks structure, bounds and evidence references; it does not prove entailment, authenticate review, or require that every external producer use this exporter's exact qualifier wording.

Evidence = {"id":"E1","title":"string","url":"https://...","published_at":"ISO8601 or YYYY-MM-DD","retrieved_at":"ISO8601","excerpt":"exact source excerpt or clearly labeled fictional text"}

Claims must reference existing evidence IDs. Facts and interpretations have separate labels. Metadata-only filings are never advertised as company-performance research. No generated bull/bear arguments until actual supported source text exists. Empty arrays plus explicit coverage warning are preferable to fabricated content.

Demo mode is synthetic, clearly labeled in app and payload, and never silently substituted after a live failure. Live source errors are warnings with empty or partial actual items. Display both publication and retrieval dates; neither implies continuous monitoring. No market-price data, trade execution or prediction-market connection in this version.

The local prototype server is HTTP on 127.0.0.1:8787 by default; native URL is configurable and HTTPS required outside loopback. SEC_USER_AGENT must be explicitly configured with a real operator contact before live requests. No invented contact identity.

## Private company analyst data

`GET /owner/v1/analyst?symbol=AAPL` uses the private owner bearer and an exact curated ticker. The response `analyst-snapshot-v1` carries `symbol`, `cik`, `status`, `provider`, `estimates_retrieved_at`, `ratings_retrieved_at`, `annual_estimates` and `rating_actions`. Status is `available`, `not_configured`, `unsupported` or `unavailable`. Each source section has an independent UTC retrieval time. An empty array and a retrieval time record a completed read without qualifying entries. A null retrieval time means that section is unavailable.

`provider` is null when unconfigured or unsupported, or an object with `name`, `estimates_reference` and `ratings_reference`. An annual estimate carries `period_end`, `eps` and `revenue`. Each metric is null or a range with `low`, `average` and `high` as decimal strings and an integer `contributors`. The response provides up to five upcoming annual period ends. The source does not provide a currency, period start, estimate vintage or EPS accounting basis per record. The app can show the figures in the provider's reported currency but cannot compute a historical earnings surprise from them.

Up to twelve rating actions carry `date`, `firm`, `new_grade`, `action` and nullable `previous_grade`. Each date belongs to the provider's rating action. The provider's retrieval date stays separate. Use the provider's exact wording and source attribution. [Financial estimates](https://site.financialmodelingprep.com/developer/docs/stable/financial-estimates) · [Stock grades](https://site.financialmodelingprep.com/developer/docs/stable/grades)

## Private SEC listing profile

`GET /owner/v1/listing` keeps its existing filings and annual figures. On a verified Submissions read it also returns `company_profile` with an optional SEC `industry` classification (`code`, `name`), up to eight `former_names` (`name`, `from`, `to`, with nullable dates), and the latest original `business_report` if it is available. The report uses the same fields as a filing, with form `10-K`, `20-F`, or `40-F` and an original issuer-bound archive URL. The annual report can precede the visible recent filings. The profile uses `filings_retrieved_at`. An unavailable snapshot returns `company_profile: null`, and previous servers may omit the field. [SEC Submissions and Company Facts](https://www.sec.gov/search-filings/edgar-application-programming-interfaces)

`GET /owner/v1/holdings-filings?listing=PLTR%40Nasdaq&listing=BRK.B%40NYSE` checks up to ten distinct ticker and venue pairs. The private bearer is required. `sec-holdings-filings-v1` returns one result per request, in request order, with `requested_symbol`, `exchange`, `status`, `listing`, `filings_retrieved_at` and up to three original `filings`. Status is `available`, `unconfirmed` or `unavailable`. Only verified results carry an issuer, retrieval time and filing links. The client can batch requests for a larger selected portfolio. The route accepts ticker and venue only.

Listing and holding filings may include `notice_kind` on 8-K forms when SEC item codes identify financial results, acquisitions or dispositions, financial statement notices, or director and officer notices. The underlying original document and filed date remain available.

Listing detail also returns `quarterly_metrics` in the same format as `annual_metrics`. Older readers can omit the added field from their decoding. A quarterly series shows up to twelve periods, bound to an original 10-Q or 10-Q/A with an inclusive interval of 77–105 days. Cumulative interim cash-flow periods stay outside these standalone quarters.

Optional `balance_sheets` and `cash_flow_statements` use the same annual and quarterly report shapes as private Company Financials, with up to five annual and twelve interim periods. Balance sheets carry their observation date. Cash-flow periods carry both dates, including the issuer's reported three-, six- or nine-month intervals. The exact filing, accounting basis and currency remain attached. Reports only carry fields present in that filing at the given interval.

Native clients send `Kea-Listing-History: 2` to request up to ten annual and forty standalone quarterly points per metric. The listing reader returns `financials_depth: "extended"` when it supports the request. Older readers and servers retain the five-year and twelve-quarter shapes. The current statement and filing list limits are independent of this chart window.

`Kea-Listing-Currency: 2` on the listing and statement readers permits their original reported currency and per-share unit instead of restricting metric display to USD. Kea selects a pinned issuer currency or one uniquely present in the latest qualifying financial period and filing. Ambiguous observations are withheld. Calculations and peer comparisons require matching units. Values are never converted in these readers.

Optional `reported_changes` contains `annual`, `quarterly`, or both. Each grouped comparison includes `period_start`, `period_end`, `previous_start`, `previous_end`, exact `filed_at`, `form`, `accession`, `filing_url` and `metrics`. A metric carries its existing `id`, `label`, `unit`, `accounting_basis` and exact decimal-string `current` and `previous` amounts. Each pair is the same concept and unit reported in the same SEC filing. The two complete periods must be roughly one year apart with durations within a week of each other. Ambiguity, missing comparisons and cumulative interim periods are omitted. This field contains reported amounts without a modeled conclusion.

`GET /owner/v1/listing-report` adds the exact `accession` to the listing identity query. It returns `sec-listing-report-v1` with `listing`, the original `filing` in the listing-filing shape, `financials_retrieved_at`, optional `comparison` in the paired-period shape above, and `status`. An `available` comparison is computed only from the requested filing's observations. `no_comparable_period` retains the original filing when that report lacks a supported matched period. `unavailable` retains the original filing when financial facts could not be verified. An unconfirmed or non-statement accession returns 404. This route does not run generation.

An enriched `company_profile` can include optional `business_passages` from the current original annual report. This record carries `schema_version: "sec-business-passages-v1"`, `parser_version`, `cik`, the exact `report` matching `business_report`, `retrieved_at`, `source_sha256`, and `passages`. Each passage has `text` and `truncated`. The supported keys are `business` and optional `revenue`. These are short excerpts from the issuer's filing and each quote links to that original. An annual report with no verified passage retains the ordinary source link.

## Private listing follows

`GET /owner/v1/listing-watch` returns `sec-listing-watch-v1` with up to 20 `results`. Each result contains the exact verified `listing`, `followed_at`, optional `filings_retrieved_at`, `status`, and up to 12 `filings` matching the listing detail filing shape. A new follow starts with `starting`. `watching` records a verified read, `unavailable` records a failed attempt, and `unconfirmed` means a subsequent SEC read did not confirm the identity. Previously verified filings keep their original acquisition date and can remain visible after either failure. An initial read contains recent history. A date-only filing on the day of enrollment has indeterminate order relative to enrollment.

A watched original `8-K` with `notice_kind: earnings_release` can also contain `earnings_exhibit_url`. The background watch resolves at most one exhibit index per due listing check, after retaining the original filings. The URL requires one unambiguous HTML `EX-99.1` in the original SEC index, verified against the accession, issuer, and document rows. An unavailable index leaves the original report reachable. This is a direct link to the SEC earnings exhibit. Reported figures are separate fields on the routes that independently verify them. [SEC Form 8-K](https://www.sec.gov/forms/form8-k.pdf)

`POST /owner/v1/listing-watch` takes exactly `symbol`, `cik`, `exchange`, and Boolean `followed`, and returns the updated snapshot. Adding resolves the current SEC listing identity. Removing uses the stored exact identity. Repeating the same state is idempotent. An unknown listing or absent older capability returns 404, a full set returns 409, and a transient source or store failure returns 503. Both routes require the existing private bearer. The server records listed securities selected by the owner and their public SEC source records. It does not enroll inferred holdings or submit an AI job. It checks one due follow per minute at most, usually about every 30 minutes per healthy follow while the service is running.

## Private batched market prices

`GET /owner/v1/quotes?symbols=AAPL,NVDA` returns `market-quote-batch-v1` with `quotes` in exactly the requested order. The request accepts distinct symbols from the private company directory and uses owner authentication. Each quote has the existing market fields, with `range: "1D"` and no chart points. A configured Alpaca IEX connector obtains missing snapshots in one provider call. A quote reports the trade timestamp and its feed. Change and change percentage use the provider's previous daily close when that basis is verified. Missing and unconfigured entries remain independently unavailable.

`GET /owner/v1/listing-market?symbol=PLTR&cik=0001321655&exchange=Nasdaq&range=1M` returns `sec-listing-market-v1` with an exact `listing` and `market` in the existing single-ticker price shape. The listing must match the current SEC catalog and identify a unique market ticker. Wrong identity returns 404 and an unavailable current catalog returns 503. A confirmed issuer with no configured quote source returns a normal `market.status` of `not_configured`.

`GET /owner/v1/listing-quotes?listing=PLTR%40Nasdaq` returns `sec-listing-quotes-v1` with up to ten `results`, in the precise requested order. Each row carries `requested_symbol`, `exchange`, `status`, optional `listing`, and optional `market`. `confirmed` includes the canonical listing and its market receipt with range `1D` and no chart points. A missing or ambiguous ticker and exchange pair returns `unconfirmed`; absent catalog coverage returns `unavailable`. Only confirmed securities are sent to the quote source. Class aliases with a dot or hyphen are resolved using the SEC directory, and the vendor is queried with the returned exact symbol. Account identifiers, prices paid and position sizes stay out of both routes.

## Private account value history

`GET /owner/v1/brokerage-history?account=<opaque-id>` reads one currently eligible linked investment account, identified by the same 64-character opaque ID as `/owner/v1/brokerage`. It returns `brokerage-value-history-v1` with `account_id`, `status`, optional `source`, optional `retrieved_at`, optional ISO currency, and `points`. Each point contains a `date` (`YYYY-MM-DD`, the provider's date) and a decimal-string `value`. Up to 366 distinct daily points cover the previous year. `available` includes one or more points. `empty` has verified source, currency and retrieval date but no points. `account_unavailable` and `unavailable` have source only. `not_configured` has no source. No status exposes the provider account ID.

The source estimates account value including cash. Dates and currencies are preserved and successful requests replace the previous cached series. The response has no deposits, withdrawals or performance calculation. Account history is separate from market quotes, the historical stock database, and model access. [SnapTrade balance history](https://docs.snaptrade.com/reference/Experimental%20endpoints/AccountInformation_getAccountBalanceHistory)

## Private analyst data by listed stock

`GET /owner/v1/listing-analyst?symbol=PLTR&cik=0001321655&exchange=Nasdaq` returns `sec-listing-analyst-v1` with an exact `listing` and `analyst` in the existing `analyst-snapshot-v1` shape. The listing and the vendor's ticker must resolve uniquely in the current SEC catalog. The same licensed-config requirement, annual estimate ranges and attribution apply. Forecasts, dated firm actions and company filings remain separate. The original curated `/owner/v1/analyst` continues to support its existing set.

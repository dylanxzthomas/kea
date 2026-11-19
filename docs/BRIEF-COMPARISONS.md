# Selected year-over-year comparisons in a research brief

Integration decision, November 19, 2026. This closes one part of the existing “understand what changed” job. It does not introduce a screener, valuation model, stock rating, complete Company Financials endpoint or automatic financial extraction. Implementation status is recorded separately in BUILD-STATUS.

## Approved additive reader shape

`comparisons` is an optional Brief array, at most three items. Omitted means `[]` for legacy responses and saved snapshots; explicit null is invalid. A metadata-only brief cannot contain comparisons. Each item has exactly:

- `id`: bounded nonempty calculation identity, maximum 300 characters.
- `kind`: `relative_percent` only.
- `comparison_basis`: `year_over_year` only.
- `result`: signed decimal **string**, canonical integer part (no leading zeroes), exactly two fractional digits, at most 14 integer digits, no exponent, no `-0.00`.
- `result_unit`: `percent_change`.
- `formula`: `(current - previous) / previous * 100`.
- `rounding`: `half_even_2dp`.
- `previous` and `current`: typed source-figure objects below.

Each source figure has exactly `id`, `entity`, `metric`, `definition`, `value`, `unit`, `currency`, `scale`, `period_start`, `period_end`, `period_type`, `fiscal_period`, `accounting_basis`, `scope`, `fact_kind`, `citations`.

Nonempty identity/definition text is bounded at 300 characters. `entity` is the issuer's zero-padded nonzero ten-digit CIK. `value` is a signed decimal string, canonical integer part, at most 14 integer digits and at most four fractional digits; no exponent, leading plus or negative zero. `scale` is a decimal string from `1`, `1000`, `1000000`, `1000000000`. `unit` is `currency` or `count`; currency is an uppercase three-letter code for currency values and null for counts. `period_type` is `quarter` or `year`, dates are real ISO calendar dates, `accounting_basis` is GAAP/non-GAAP/IFRS/not_applicable, `fact_kind` is `actual`. `citations` has 1–4 distinct `{evidence_id, quote}` objects; quote is nonblank, at most 12,000 characters, and an exact substring of that evidence's acquired excerpt in the same brief. No per-fact source version is invented: the immutable evidence ID binds the original source version internally.

Every comparison requires matching entity, metric, definition, unit, currency, scale, period type, fiscal period, accounting basis, scope and fact kind. Previous/current IDs differ; one fact ID cannot denote conflicting content anywhere in a brief. Previous value is strictly positive. Quarter duration is 70–105 days, year duration 350–380 days, duration difference at most seven days, periods do not overlap, current period ends later, and period ends are 350–380 days apart. The current period cannot end after its cited source's publication day. Both facts may cite the **same acquired source**, such as comparative columns in the current 10-Q. The existence/order of two filings never establishes fiscal comparability.

The server rederives calculations from the immutable typed packet via `comparable_change`; it never extracts a change from model prose. Result is rounded with Decimal `ROUND_HALF_EVEN` to two places under a local high-precision context. Wire and native validators independently recheck the bounded arithmetic using decimal operations, not binary Double. Roundtrip through save/export/reopen preserves all input identities and citations. Structural validation does not prove the table header, metric or quote meaning: substantive source review remains required.

Live comparison entity/source links must bind to the selected company's CIK. For canonical SEC archive evidence, the `/Archives/edgar/data/<CIK>/` issuer component must equal the figure entity. Synthetic fixtures identify themselves as synthetic and use the same issuer-shaped URL if exercising that check; URL shape does not establish acquisition or live authenticity.

## Operator input

An optional `financial_context` object in `operator-generation-v1` has exactly `facts` and `comparisons`. `facts` contains at most six declared figure objects. They have the same shape above except each citation is `{source_role, quote}` with source_role `current` or `baseline`, resolved only against actual acquired sources. The operator supplies normalized metric/period/unit/header identity explicitly; the model does not normalize it. Both prior/current figures can use source_role current. `comparisons` contains 1–3 `{previous_fact_id, current_fact_id}` requests; both IDs must resolve uniquely and produce the approved YoY relative-percent calculation. Every declared fact must participate. No source text, URL, credential, reviewer or result may be supplied in this context. Empty/null/unknown/malformed input fails without a paid call or fallback to an untyped packet.

Resolve quotes against acquired source windows, construct `NormalizedFact`, call `comparable_change(..., comparison_basis="year_over_year")`, then pass typed facts/calculations into the existing bounded packet. Preserve the whole-packet input cap, single model attempt, permissions, cost reservations and separate substantive review/publication. Financial context does not require baseline_source; it is a distinct optional feature. It must work with one comparative current filing. No model claim or current issuer metric is fabricated to demonstrate the feature.

## Projection and presentation boundaries

Project only supported, reviewed packet calculations. Existing unsupported calculation kinds/precision remain in the full record; they must not be reinterpreted as an eligible comparison. Limitations disclose that the reader shows selected comparisons rather than complete financial coverage. Do not label generic period_over_period as quarter-over-quarter.

The reader labels the section **Financial comparison**, shows the metric and signed percent with “year over year,” and makes the exact previous/current figures, periods, accounting basis, scale, formula and source tokens inspectable. Preserve source/AI/calculation distinctions and accessible reading order. Scale must remain visible: 92,279 at scale 1,000,000 is not 92,279 dollars. Missing comparisons do not create empty financial UI. Debug fixture previews stay synthetic and read-only. No preview is counted as a first useful real-company result.

Share/export text retains the metric, both values/scale/periods, result, calculation label and original source attribution. Evidence backlinks identify figures/comparisons without pretending they are source quotations or independent analyst claims.

## Delivery sequence

1. Root reviews the shared fixture/schema/checker and this scope before either lane consumes it.
2. Backend pure projection/validation and operator normalization land with meaningful arithmetic/identity/provenance tests.
3. Native model/validation/persistence compatibility lands against the same reviewed fixture, followed by Claude presentation/runtime QA.
4. Integrated offline checks/builds pass; real configured source/model/context review remains a separate gate. No live financial capability is claimed from fixtures alone.

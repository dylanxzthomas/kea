# Exact-accession XBRL confirmation: feasibility only

November20,2026. No product code, connector, issuer rule or live-data acquisition
was added. Read current FinancialContext/NormalizedFact/comparability/projection
code and public **official documentation only**. No SEC data endpoint, filing,
Root private cache, credential, provider or app container was accessed.

## Recommendation

**Future bounded opt-in confirmation, not before7AM integration.** Exact-accession
XBRL can corroborate an already selected typed figure. It cannot alone discover a
safe HTML financial-column mapping or establish every accounting identity needed
by the existing comparison contract. Source-only briefs plus the demonstrated
financial questions already provide value; unverified metric coverage would reduce
trust. A pure authored matcher could be a later half-day prototype; acquisition,
document binding, provenance integration and real-layout QA deserve a separate
roughly1–2-day slice. These are estimates, not a delivery commitment.

## Official documentation establishes

SEC's public data APIs need no API key. Companyfacts returns company concepts;
companyconcept narrows to one explicit taxonomy/tag with unit-separated facts.
The XBRL aggregates cover non-custom taxonomy concepts applying to the filing
entity, not all custom/dimensional disclosures. Frames choose calendar-aligned
observations and warn about differing fiscal dates, so frames are unsuitable for
an exact-accession confirmation. These APIs aggregate across submissions; they are
not a guarantee that a selected filing contains a requested concept. [SEC EDGAR
API documentation](https://www.sec.gov/search-filings/edgar-application-programming-interfaces)

Inline XBRL combines readable reporting with tagged contextual data. SEC describes
period/definition information on individual tagged values, while tagging
requirements differ across forms: certain8-K/6-K financial information is tagged;
that does not promise every press-release exhibit is. [SEC Inline XBRL
documentation](https://www.sec.gov/structureddata/osd-inline-xbrl.html)

The public API landing page does **not** supply a complete closed per-row schema.
No actual endpoint payload was inspected here. Before implementation, obtain an
explicitly authorized credential-free official response fixture and verify the
precise row fields/types and absence behavior. The fields below are a proposed
internal matching contract, not a claim this documentation proves every payload.

## What one match can and cannot confirm

Require exact issuer CIK, accession, curated taxonomy/concept, unit, period start
and end, and Decimal value. Both prior/current observations should come from the
**same exact current accession** when confirming its comparative columns. Never
select the latest observation, substitute another filing, or treat fiscal/frame
labels as the source period. No annual-minus-YTD or inferred fourth quarter.

Even a unique matching tuple does not independently prove the selected HTML
document/row/column: accession alone is not a document filename, original body hash
or row-context identity. Equal numbers can appear in multiple rows. A future rule
must bind the exact selected evidence/version, complete row/period/unit headers
and explicit accounting/scope semantics. Taxonomy spelling or bare `$` is not
permission to guess GAAP, currency, consolidation or metric equivalence.

The document's displayed value and scale need separate checks. For a figure shown
as31,228 at scale1,000,000, require `Decimal(display_value) * scale == API_value`.
Do not use31228000000 as the existing fact's displayed value if that token is
absent from its source quotation. Parse JSON decimals exactly, never via binary
float. An exact-only first version should reject rounded/precision mismatches;
adding tolerance later needs actual tagged precision evidence, not an invented
rounding rule.

No matching accession/concept/unit/period in an8-K earnings release,6-K report or
424B4 prospectus means **unavailable**, not zero or a fallback to the issuer's next
10-Q/10-K. Missing custom concepts or context details likewise remain unavailable.
Conflicting duplicate rows must not become first/last-wins. Exact duplicates may
only collapse deterministically while retaining their observation count/receipt.

## Minimal prospective closed seam

Pure first, no model or network:

```text
confirm_filing_figures(
  snapshot: AcquiredXBRLSnapshot,
  document: AcquiredSelectedDocument,
  specs: tuple[CuratedFigureWitness, ...]  # at most6
) -> FigureConfirmation
```

`AcquiredXBRLSnapshot` would retain canonical server-constructed URL, issuer,
original API body SHA, parser version, actual retrieval/cache/contact clocks and
bounded parsed observations. `AcquiredSelectedDocument` retains existing original
filing/evidence identities, raw/normalized hashes and selected quote offsets.

Each frozen server-owned witness specifies metric/definition, taxonomy/concept,
exact unit, start/end, displayed value/scale, period type/fiscal identity,
accounting basis/scope/actual kind, and original row/header/unit quote bindings.
These are not client parameters or model guesses. A document rule must establish
those bindings before the API value is consulted; a number-occurrence search is
insufficient.

Proposed result: exact keys `schema_version=sec-figure-confirmation-v1`, `status`
(`confirmed|unavailable|conflict`), `filing_id`, `document_version`, `witness_ids`,
`api_receipt`, `confirmed_facts`, `reason_code`. A confirmed fact must retain both
document citation and exact observation identity. No reviewer, public grant,
forecast, supplied comparison result or implicit source permission. Status is
confirmation of this tuple/binding, not whole-filing correctness or independence:
API and HTML are two representations of the same originating filing.

For eventual acquisition, prefer one configured companyconcept request for one
metric over downloading unbounded company history. Reuse shared SEC contact,
throttle, strict endpoint construction, bounded reads/deadline and explicit cache
freshness; do not add an arbitrary URL fetcher or parallel bulk downloader. A
response exceeding the chosen bound is unavailable. No requests on render.

## Reuse and integration boundaries

`FinancialContext` already limits6 facts/3 requests, actual currency/count facts,
quarter/year duration, explicit identities and exact role quotes. Binding retains
canonical SEC document citations, checks issuer/publication/numeric witnesses and
rederives `comparable_change(...year_over_year)`. The existing Decimal comparison
and native projection can be reused only after valid typed inputs exist. Positive
baseline, equal meaning/unit/scale/basis/scope, nonoverlap, fiscal-period agreement,
YoY distance and duration tolerances remain; no new ratio/instant guidance display.

However, it is currently **operator normalization**. Automatically confirmed values
must not silently masquerade as operator-entered financial context. The auto-policy
path explicitly refuses prefilled FinancialContext. API URLs also cannot replace
the comparison's canonical SEC archive document citations. A reviewed future bridge
must preserve API receipt/origin separately, keep the original document citation,
correct provenance language and include the new confirmation policy in immutable
plan identities. That is more than adding an API call.

First actual acceptance gate: one explicitly curated10-Q/10-K metric with two
same-accession comparative observations; exact document row/column/unit/basis
binding, deterministic Decimal confirmation/YoY, save/reopen/native equality,
unavailable-on-no-match and original privacy/publication/budget behavior. Include
wrong accession, conflicting duplicates, annual-versus-YTD, 52/53-week periods,
currency/scale mismatch, custom-concept absence, negative/zero baseline and API lag.
Only animate a financial number after that existing typed-comparison boundary
passes. No inferred metric hero or fallback price/trade/news connector is proposed.

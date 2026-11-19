# NVIDIA private draft: independent source-quality audit

Inspected November 19, 2026. Actual owner DTO: `/tmp/investment-owner-pilot13/nvda-private-01-owner-draft.json`; version `research:5f25aba495d45cb142734b99632d7e8da4f95d3689c770d6bc6dc4c20858a916`, packet `9357048db5a6a6b892f4f84edefec326d391fe83976f79d938c9dc1a72264913`. The DTO remains `review_required`, review `not_verified`, publication `unpublished`. This audit is AI QA, not authenticated human approval. No response was edited, no model called and no additional source crawled.

**Assessment:** materially useful first private draft, with one substantive citation gap and a weaker table-reading experience. Its main growth/capital-return facts are supported by the selected fresh disclosure. The interpretation's overall comparison agrees with the full selected source, but its own citations do not establish that comparison. Structural acceptance therefore does not establish adequate claim-level evidence.

## Findings

| Item | Evidence and judgment | Priority |
| --- | --- | --- |
| Revenue versus operating-expense growth interpretation | Full selected GAAP summary reports **103% revenue growth versus 57% operating-expense growth**, both Y/Y for the displayed fiscal third-quarter comparison. Thus the broad comparison is supported. Its actual citations supply the revenue headline and an **operating-income** row, with no expense row. Operating income is a different metric and cannot establish expense growth from this cited pair. This is incomplete/mismatched support, not evidence that the full-source comparison is false. | Correct before treating the interpretation as substantively reviewed. |
| Operating leverage wording | The qualified “consistent with” interpretation is plausible; it does not establish causality. Gross margin also improved in the selected GAAP table. “Remained” suggests persistence beyond the one explicitly cited Y/Y comparison; use a defined reported comparison instead of implying an established trend. | Narrow wording and cite both compared metrics/periods. |
| Fact 1 citation relevance | The first citation exactly supports its revenue text. Additional Data Center and net-income citations describe other metrics; they add inspection work without substantiating the stated revenue fact. They are real source quotes, not fabricated evidence. | Remove irrelevant citations in a newly generated draft, or give a distinct supported fact its own place. |
| Fact 3 readability/support | The operating-income row is exact, but shows **77,520 / 36,010 / 194,791 / 86,088** without units, dates or three-month versus nine-month headers. The extra net-income citation does not supply those headers or support operating income. A reader must open the source to identify the numbers. | Prefer a quote with enough table-heading context, or omit the bare row from the short summary. |
| Title | Revenue growth and current-quarter shareholder returns ground the qualitative title. “Surges” is editorial emphasis consistent with the issuer's reported growth. “Continue” is less precisely supported as a persistence claim by the displayed current-quarter return alone; neither price performance nor causation is established. | Minor improvement: a descriptive numeric-free title such as **Revenue Growth and Shareholder Returns**. |

The strongest useful reading is that the company reports substantial revenue growth alongside capital returned to shareholders, while the reader still needs to inspect expense/operating context and understand capital-allocation details. The draft does not establish that repurchases are attractive, that growth will persist or that the stock should outperform.

## Questions and factual checks

- **Data Center $107.6 billion:** matches the selected release headline exactly. Asking about product/customer concentration is a useful unresolved research question; the selected passages do not answer it. Do not turn that question into a supported concentration claim or attribute growth to a product solely from promotional language.
- **Returned $28.1 billion:** matches the current-quarter repurchases-plus-cash-dividends statement. **$227.3 billion remaining authorization:** matches the stated approximate end-quarter balance. The source also states a **$150 billion authorization increase**; the displayed values are not invented.
- The capital-return question is legitimate but broad. “Reconcile” must not imply that total cash returned, which includes dividends, can simply be subtracted from repurchase authorization. A more concrete follow-up would ask for the repurchase/dividend split and the authorization roll-forward; those details are not present in the selected input.
- All fact first-citation quotes and all cited versions/substrings match the actual saved source excerpts. The excerpts exactly match the independently acquired [final November 17 source windows](../research/drafts/NVDA-2026-11-19-latest-results-source-QA.md). The DTO's source clocks are its own later `2026-11-19T20:24:10Z` acquisition; the earlier inspection clock was not substituted.

The original source is [NVIDIA EX-99.1, November 17 results](https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm), bound to 8-K `0001045810-26-000088`, exact sequence 2. Retained unknowns carry raw SHA `d954ba76d916400abb4ff133fcc4984dc125c8172b6947b673e01959a8a5b9e7` and normalized SHA `580deea18d1a074c91535b0256a2dfd4f947b9f140a011a29145127f60e50555`. The 103% figure remains issuer-reported; `comparisons` is empty. No typed USD/start-date normalization or engine-calculated growth has been added.

## Small next task

For a **new separately identified generation**, add one focused citation instruction, keeping the source packet and existing validators bounded:

> When comparing metrics, cite the passages for both metrics and their period/unit headers. Operating income is not operating expense. Use only citations that support that claim; omit an unsupported interpretation. For a table fact, retain enough heading context to identify its values.

Acceptance for the new draft: the operating-expense interpretation either cites the GAAP summary header plus both revenue/expense rows, or is omitted; bare table values gain readable source context; unrelated citations do not pad the revenue/operating-income facts; unresolved concentration/authorization questions remain questions. A prompt change is not a guarantee of semantic correctness, so independently audit the resulting interpretation again.

Keep the saved response, provenance, packet hash and measured usage unchanged. Do not patch a citation into the existing model output or fabricate a new raw response. No retry or new paid call was performed here; root retains all spending and review decisions.

Checks completed: read-only actual DTO inspection; exact excerpt/version/quote comparisons against independently acquired windows; direct table-column/metric checks; question-figure witnesses; staged whitespace validation. No production code or App changes were made.

# First real research result: bounded acceptance run

Audit dated November 19, 2026. Inspected integrated main `792de66`, the explicit earlier-source change `4ec3001` and its bounded recent-submissions follow-up `0112d99`. This is an operator recipe and code audit, not a completed real-source run, user study or release approval.

**Snapshot note:** the bottleneck analysis below describes that earlier code snapshot. The morning integration subsequently added operator financial context, selected comparison export/reader support and actual Microsoft source acquisition. [BUILD-STATUS.md](BUILD-STATUS.md) and [the source QA](../research/drafts/MSFT-2026-11-19-source-QA.md) record current verification. A real model-generated, reviewed publication and live pilot are still open; source acquisition does not close those gates.

## The two remaining bottlenecks

**One actual content loop has not been demonstrated.** Source preview, bounded synthesis, immutable storage, separate substantive review and the read-only reader already exist. Their offline seams work. A configured operator must still acquire a useful permitted passage, make an authorized bounded model attempt, inspect its actual output and publish the exact reviewed version locally. A prior Markdown draft or a fixture cannot stand in for those receipts. The retained NVDA draft has an explicit source-integrity hold; this recipe does not clear it.

**The financial comparison and company-orientation product is not connected.** `generate_research.generate` constructs an event packet without normalized facts or calculations. `4ec3001` adds an earlier filing and source-role receipts, but still does not populate those fields. `reader_export.export_brief` deliberately omits typed calculations; the live Company Overview and Financials views have explicit unavailable states. Even a successful two-source brief therefore does not establish a working financial table, numerical comparison or sourced business overview. Keep the first acceptance run to one useful event finding. A complete company-first release needs a separately reviewed data/presentation seam after the real content has been evaluated.

For the first run, choose an event whose useful finding is stated clearly in an acquired primary document. A single new disclosure can be useful without a manufactured comparison. If interpreting a change across filings, explicitly acquire the earlier context. Chronological filing order does not establish comparable fiscal periods, units, accounting bases or independence of reporting.

## Inputs to prepare

Keep operator files outside the repository. Use real values, not fixture contacts, historical draft numbers or example accessions.

| Input | Required evidence |
|---|---|
| Supported company and exact filing ID | Verified issuer/CIK, canonical accession, accepted primary-document URL and publication clock/date. |
| Source-use and storage basis | Actual permission for the local acquisition, model use, excerpts, derivatives and retained artifacts at the intended times. Public access alone is insufficient. |
| Selection | A short useful passage plus surrounding context; exact normalized offsets, parser version, raw and normalized hashes retained. |
| Operator environment | `SEC_USER_AGENT` with the operator's real descriptive identity/contact. `OPENAI_API_KEY` only for the separately authorized paid execution. Do not print either value. |
| Model and economics | Exact available model, verified applicable rates, explicit per-attempt ceiling, aggregate ceiling/period and canonical cost database. A consumer subscription does not supply API credit. |
| Review | An authorized person who will inspect the actual saved version and source context; not an automatically generated approval. |

Presence-only check, from the intended operator shell:

```sh
python3 - <<'PY'
import os
for name in ('SEC_USER_AGENT', 'OPENAI_API_KEY'):
    print(name + ': ' + ('configured' if bool(os.environ.get(name)) else 'missing'))
PY
```

A missing setting is a concrete configuration dependency. It is not a reason to search unrelated files for credentials or invent an identity. Presence is not validation of source rights, API access or spending authorization.

## Commands and expected evidence

Run from the reviewed repository checkout. The variables below refer to operator-supplied files/values; set them locally before using a command. No key belongs in any argument or JSON file. `pilot_dir` is an existing private directory, `config_file` an authored configuration following GENERATE-RESEARCH.md, `current_filing_id` the verified canonical ID, and `inspection_basis` the reviewed local source-use basis.

1. Check the implementation boundary offline:

   ```sh
   python3 scripts/check_contracts.py
   python3 -m unittest discover -s tests -p test_generate_research.py -v
   python3 -m unittest discover -s tests -p test_pilot_roundtrip.py -v
   ```

   Passing fixtures prove shape/composition, not real research quality. In the separately tested `0112d99` CLI, each exact current/baseline ID must occur uniquely in one bounded recent-submissions snapshot; the public reader still shows only three. No historical archive is searched. If using `4ec3001` without that follow-up, the operator is still limited to the public latest-three window.

   On a reviewed checkout containing `0112d99`, inspect the metadata list before choosing an ID. This command is dry-run; separately authorized `--fetch` acquires metadata only, using the named SEC identity. See RECENT-FILING-SELECTION.md for limits and honest empty/error states:

   ```sh
   python3 -m backend.source_selection --symbol MSFT \
     --source-basis "$inspection_basis" --maximum-items 50
   ```

2. Validate one explicit source selection without fetching:

   ```sh
   python3 -m backend.source_preview --symbol MSFT \
     --filing-id "$current_filing_id" --source-basis "$inspection_basis" \
     --start-character 0 --maximum-characters 2000 --context-characters 1000
   ```

   MSFT is a supported-company example, not a chosen live event. Change symbol, exact ID and offsets together to the actual selection. Default output must say dry-run and must not contain a fabricated preview. After acquisition is authorized and configured, append `--fetch` to this same command. Inspect whether the selected passage is genuinely useful; a successful cover-page extraction does not pass. Adjust the selected window deliberately. Save a receipt only under the actual retention basis. Preview does not call a model or create a review/publication.

3. If a baseline is needed, repeat source preview for the independently verified earlier filing and its own window. Check issuer, actual fiscal period, measure definition, unit/scale, accounting basis and material qualifications. Retain both original publication and retrieval clocks. Add `baseline_source` only using TWO-SOURCE-GENERATION.md on a checkout containing `4ec3001` or its reviewed successor. Two filings of the same issuer event do not become independent corroboration.

4. Initialize an empty pilot store, then validate generation without spending:

   ```sh
   python3 -m backend.operator_cli init --db "$pilot_dir/research.sqlite3"
   python3 -m backend.generate_research --config "$config_file" \
     --research-db "$pilot_dir/research.sqlite3" --cost-db "$pilot_dir/costs.sqlite3"
   ```

   Initialization refuses an existing file; do not rerun it over an existing store. The second command is dry-run and must not create a cost database or acquire sources. An authorized live attempt is the same generation command with `--execute`. It can spend once under the configured ledger; this document is not itself approval for that spending. Expected success is **review_required**, with an actual version ID and packet hash, never approval/publication. Timeouts and unknown usage retain the reservation. Do not retry with a new cost database or call ID to escape that accounting.

5. Inspect the exact saved output:

   ```sh
   python3 -m backend.operator_cli show --db "$pilot_dir/research.sqlite3" --version "$version_id"
   ```

   Compare every saved source's raw/normalized hashes, parser and chosen range with the inspected preview. Execution refetches sources; matching offsets alone do not establish matching content. Check the complete title, summary, quotations, interpretations, questions and omitted context. Reject unsupported causes, metric/period mistakes, missing material qualifiers and claims of numerical verification without the actual deterministic inputs/result. An exact quotation may still be misleading outside its context. Confirm the summary's exact quote is understandable and that the title does not imply a conclusion absent from the source.

6. Only after the authorized reviewer completes that inspection, have them author the exact version/packet-bound review JSON described in OPERATOR-WORKFLOW.md. Do not seed true checkboxes or an invented reviewer. Then use the existing local publication action:

   ```sh
   python3 -m backend.operator_cli publish --db "$pilot_dir/research.sqlite3" \
     --version "$version_id" --review-json "$review_file"
   python3 -m backend.pilot_api --database "$pilot_dir/research.sqlite3" --port 8787
   ```

   The server is a local, read-only reader. It serves published permitted versions, performs no source/model work on refresh, and does not establish hosted HTTPS or physical-device access. Synthetic/test provenance must remain excluded even if a fixture was manually published. A generic build is separate from this runtime flow.

## Accept the useful result in the actual reader

Use the connected reviewed-research reader, not the separate SEC metadata service or fictional mode. Starting from the supported company, identify one correct event finding, open its deciding evidence and return to the same reading location. Save, terminate/relaunch, reopen the same version and inspect its original source clocks. Refresh after the source service is unavailable: the saved research remains intact and failures do not substitute samples. Try the path at the largest supported text size; record what was actually observed.

Have a source reviewer prepare a short answer key before testing a reader. Record factual correctness with time, not speed alone. A target of roughly one minute to a correct useful finding remains unmeasured until an actual participant completes it. A fictional first read does not count. This single run cannot establish company-overview completeness, forecasting skill, retention or willingness to pay. Use MVP-EVALUATION.md for the later counterbalanced participant and repeat-use experiment.

The run report should identify the exact app/backend commits, source/window receipts, model/usage and review IDs, the served artifact, observed reader outcome, errors and unavailable paths. Keep private source/participant records outside source control. The next implementation should fix the failure this run actually exposes; do not expand features merely because offline checks pass.

## Proposed numeric continuation — not implemented by this audit

A small comparison inside the existing brief would advance the same important-change job without inventing a complete company financials service. It is justified if bounded to real reviewed packet calculations, while the actual configured content run continues to be the acceptance gate. Root must approve the shared contract before Python and Swift implementations diverge.

The smallest lower-risk first case is relative percentage change in one positive-baseline, same-scale actual amount over verified year-over-year periods. Prior/current **fact** roles are independent of source-document roles: a current 10-Q may contain both current and prior-year comparative columns, including restated comparisons. Both facts may therefore cite the same acquired source; a second filing should not be mandatory for this case.

For an optional `financial_comparisons` projection, retain the reviewed calculation ID, kind, comparison basis, exact decimal result, result unit and formula. Previous/current facts need their immutable IDs and all comparison identity fields: entity, metric, definition, value, unit, currency, scale, period start/end/type, fiscal period, accounting basis, scope and actual/guidance/estimate kind. Include the exact bounded supporting quote and existing evidence references. Derive only from the reviewed packet's facts/calculations, and recompute with `comparable_change` before export. Never extract a comparison from model prose.

Keep a small bound such as three comparisons; legacy omission means empty, explicit null is invalid, metadata-only nonempty comparisons are invalid, and unknown/duplicate source references fail. A saved snapshot must preserve the complete nested object and its source links. One coordinated schema, validator, fixture, decoder, snapshot and presentation slice is needed; this is not only an extra Swift label.

Risks to resolve before display:

- Existing `comparable_change(..., comparison_basis='period_over_period')` checks order, nonoverlap and compatible duration but not adjacency. A synthetic annual 2020→2025 input is accepted. Do not label this generic basis “previous quarter” or “quarter-over-quarter” without an additional adjacency rule. The current year-over-year branch also checks matching fiscal labels and a 350–380-day separation.
- A number occurring in a quote does not establish its metric, unit, accounting basis or table-column meaning. Manual normalization and substantive context review remain necessary.
- A difference of inputs expressed in USD millions must retain that scale. Percentage change and percentage points require different labels/formulas. Never silently convert through binary floating point or accept native decimal precision loss.
- Calculated arithmetic is separate from the investment interpretation. Label the result as calculated from source figures, make its input periods/definitions and evidence reachable, and leave the broader live Company Overview/Financials coverage honest.

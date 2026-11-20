# Clarify the conditional empty-interpretation instruction

Root reports that its five-target evaluation succeeded through source→job→immediate
exact private GET for GOOG/AAPL/NVDA/TSM/ANT at less than $0.10 combined, but all five
results had zero interpretations. The first three had two facts, the last two one
fact, and each had one question. This lane did not read those actual receipts or
make source/model calls. The cause of the omissions is not established.

The compact prompt said “Return interpretations=[] without substantive reasoning.”
That can be read as an unconditional instruction. The approved tiny change says:

> Return interpretations=[] only if the selected excerpts cannot support a substantive qualified explanation. Otherwise give the one most useful supported explanation.

No shape, model, provider setting, source data, validator, policy version, wire,
spending cap or saved version changes. The new prompt hash intentionally changes
future job policy fingerprints; it does not reset costs/holds or retry old jobs.
Root plans one explicitly distinct GOOG prompt-quality comparison, not a five-target
retry loop. This is a suspected prompt ambiguity, not a proven causal explanation
for the five omissions; a future outcome must be reported with that limitation.

Root also reports ANT's new raw-byte hash differs while its full normalized-text
hash is unchanged. `changed_source_snapshot` describes that provenance change; it
does not establish new company news or a change in normalized financial content.

Focused existing provider/prompt/context/shape/capacity checks were used; no new
lexical mirror test was added for this one-sentence edit. No private cache,
credential, model, live source or app-container access occurred.

`python3 -W error::ResourceWarning -m unittest tests.test_focused_generation tests.test_interpretation_schema tests.test_generation_context tests.test_model_provider tests.test_indexed_selection tests.test_input_capacity -q`:
**42 passed**, including unchanged historical replay and the calibrated15K fixture.

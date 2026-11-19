# Explicit reasoning effort for one bounded attempt

November 19, 2026. This adds an optional operator setting, not a new model, a retry or evidence that more reasoning improves research quality. No paid call or key discovery was performed in this implementation lane.

`operator-generation-v1` accepts the optional top-level field:

```json
{
  "reasoning_effort": "low"
}
```

This is a fragment to add to an otherwise complete reviewed configuration. Accepted explicit values are exactly **`none`**, **`low`** and **`medium`**. JSON null, booleans, numbers, other spellings and higher efforts are refused. Omission preserves the existing request body: no `reasoning` field is sent, and no effort is inferred or discovered. For the current GPT-5.4 mini snapshot, the official [model documentation](https://developers.openai.com/api/docs/models/gpt-5.4-mini) identifies `none` as its default; other model defaults/support must be separately verified. The [Responses creation reference](https://developers.openai.com/api/reference/resources/responses/methods/create) supplies `reasoning.effort`. Documentation was checked November 19; no provider request was used to establish these facts.

An explicit setting is passed by keyword to `OpenAIResearchProvider(..., reasoning_effort=...)`, then included in the actual serialized request as `"reasoning":{"effort":"low"}` (or the other explicitly chosen value). The optional provider field follows `transport`, preserving the existing fourth positional injected-transport argument. `generate` refuses a provider/configuration effort mismatch before metadata, document, budget or storage access; an explicitly configured `none` cannot silently become an omitted request field. Legacy injected providers with no effort attribute remain compatible with omitted configuration.

No input, output-text, output-token, deadline, cost, aggregate-budget or call allowance changes. Defaults remain 12,000 input characters, 8,000 output characters, 2,000 output tokens and one attempt; the existing separately explicit input ceiling remains 16,000. An operator can already choose **4,000 total output tokens** through `execution.maximum_output_tokens`, within its unchanged upper bound. That is a separate explicit configuration, not an automatic consequence of `low`/`medium` effort.

Reported `output_tokens` already includes reasoning tokens. Existing rate-card accounting bills that total once and checks reasoning-token detail does not exceed it. Output above the configured ceiling is rejected after measured usage is settled; unreconciled usage retains the reservation. Incomplete output also retains verified usage and cannot publish an empty report or trigger a retry. The request-byte cost preflight includes the added reasoning field and the entire configured output-token allowance. The operator must still pass the per-attempt and aggregate spending limits; an effort setting authorizes no extra spend.

## Retain the comparison setting with the operator receipt

The effort setting is **not added to immutable research provenance or historical version IDs**. Preserve the exact operator configuration, call ID, implementation commit, requested effort and output-token limit alongside the private operator call receipt. For an actual comparison, retain a safe audit of the outgoing request's reasoning setting, selected source/packet hashes, actual model and measured token/cost receipt, and the source-quality findings. Exclude authorization headers/keys and keep acquired content under its existing permitted basis. The stored draft/owner DTO alone does not establish which effort was requested; do not infer an omitted historical setting or rewrite an old receipt.

Compare separately identified attempts rather than editing an earlier response or automatically repeating a failure. Source context, period/basis interpretation, citation completeness and investor usefulness still require independent assessment. A valid request field and more reasoning tokens are not proof of better analysis or authenticated human review.

Offline checks in `tests/test_reasoning_effort.py` verify exact legacy request bytes on omission; every allowed effort in actual serialized fixture HTTP requests; invalid config/provider values; early mismatch refusal; CLI keyword wiring; inclusive 4,000-token accounting; output/usage/incomplete rejection; and exact request-byte/output-ceiling cost refusal before transport. All sources, credentials, rates and HTTP responses in those checks are explicitly synthetic.

Completed validation: **432 Python tests**, including **nine focused reasoning-effort checks**, and **seven reader contract fixtures**. The newer source-instruction text had pushed the existing synthetic large-input fixture to 16,425 characters before this change. Only repeated fixture filler was reduced from four copies to three per limitation; all nine limitations, the 6,000-character source, six figures and three comparisons remain. It now exercises 15,930 characters under the unchanged explicit 16,000 ceiling. No actual packet, source limitation or production cap was reduced or widened.

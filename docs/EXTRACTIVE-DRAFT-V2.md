# Explicit quote selection for model drafts

Implemented November 19, 2026. This is an output-shape correction, not evidence of successful live generation or research quality. No paid call, real key access or operator-cache inspection was performed in this lane.

## Failure and decision

The integration owner reported that the second MSFT attempt reached the core and failed: “Fact prose must exactly equal a cited quotation; paraphrases require review outside this extractive schema.” No rejected raw output was retained, so the exact wording, whitespace, affected fact and intent cannot be reconstructed. The relevant implementation is `backend/research.py`, not a separate `backend/core.py`.

The old provider schema independently generated `facts[].text`, `facts[].citations[].quote` and `summary`. The prompt required equality, but the JSON schema permitted these strings to differ. Strict structured output only constrained their shape. A synthetic reproduction confirms that plausible paraphrasing triggers the reported core check after verified usage is settled; it never becomes a research version.

The chosen correction removes those redundant strings from the **explicitly versioned** new wire shape. It does not replace rejected v1 prose with a convenient source quote, reinterpret the failed attempt, synthesize a provider response or retry a model call.

## New wire shape

The model now receives and returns `schema: extractive-draft-v2`:

```json
{
  "schema": "extractive-draft-v2",
  "packet_hash": "EXACT_PACKET_FINGERPRINT",
  "title": "Source disclosure",
  "summary_fact_index": 0,
  "facts": [
    {"citations": [
      {"evidence_id": "EXACT_EVIDENCE_ID", "source_version": "EXACT_SOURCE_VERSION", "quote": "EXACT SOURCE SUBSTRING"}
    ]}
  ],
  "interpretations": [],
  "questions": []
}
```

This is an illustrative shape, not a provider response or real source quotation.

For each selected fact, the **first citation's exact quote** supplies its displayed text. Additional citations remain validated citations; their presence does not prove corroboration. The summary uses the selected fact at the zero-based `summary_fact_index`. The index must be a strict integer, excluding booleans, and in the actual fact array's bounds. `fact.text`, `summary` or other extra fields are refused in v2. There are still 1–12 facts, 1–8 citations per fact, at most eight interpretations and eight questions, with existing text/output limits.

All source ID/version/quote checks still run before a `ValidatedDraft` is accepted. Quotes remain byte-exact UTF-8 substrings of the cited evidence; no whitespace, Unicode, punctuation, arithmetic or missing context is repaired. Interpretations retain the same qualifier, uncertainty and narrative-number checks. Title/question numeric checks are unchanged. A selected quote remains an attributed source assertion; this design does not establish entailment or make management statements independently true.

The provider requests a closed root object with all fields required and no additional properties. Each citation uses nested `anyOf` branches that pair one exact evidence ID with its actual source version, preventing independent ID/version enum combinations. The source-quote string remains bounded, with substantive source membership enforced by the core. The summary index has schema bounds 0–11 and a stricter runtime check against the returned array length. These constructs are documented in the official [Responses Structured Outputs guide](https://developers.openai.com/api/docs/guides/structured-outputs?api-mode=responses), checked November 19. No actual model/schema acceptance request was made here.

The OpenAI adapter requires the returned schema to be v2. A provider response claiming v1 cannot downgrade the requested format; it yields a rejected invalid draft with verified usage retained for settlement. The generic callback protocol can still produce an explicit v1 draft, which must pass its unchanged strict validator.

## Provenance and backward compatibility

Current validation policy is **`research-core-v3`**. It adds v2 selection decoding while retaining the numeric guard from `research-core-v2`. Historical `research-core-v1` and `research-core-v2` remain supported for immutable replay; neither can accept the new v2 wire shape. V1 raw drafts retain exact fact-text/citation and summary/fact equality checks under every supporting policy. The old v1 numeric behavior also remains restricted to its named historical policy.

`SCHEMA_VERSION` remains the explicit legacy `extractive-draft-v1` constant for existing producers. `SELECTION_SCHEMA_VERSION` is the new model-payload/provider schema. No database version, `ValidatedDraft`, publication record, owner-reader DTO or public reader v1 field changes are needed. The packet fingerprint still binds the same immutable packet; a new version's identity includes its raw output and new policy.

The original parsed v2 response fields are retained in `GenerationProvenance.raw_output_json`, with the core's existing canonical JSON serialization. This is not a byte-for-byte HTTP response archive. The stored raw output contains the model's quotes, source references and summary index; it does **not** contain an invented `text` or `summary` field. Reader text is a deterministic projection of those validated model selections. Provider/model identity, test marker, measured usage, cost and timestamps remain the actual adapter/core receipts. Storage and publication replay the stored raw shape using its stored policy and verify the resulting reader draft and version identity.

Every accepted result still enters `review_required`. A separate substantive source/numeric-context review and full display permissions remain necessary for publication; private model-use permission does not grant display rights. Injected transports remain `is_test=true`, and synthetic tests do not create a live reader publication. One attempt, reservation/settlement behavior, missing-usage reconciliation, all input/output/cost/deadline caps and source permissions are unchanged. The new prompt/schema affect request size, so the existing complete-input and request-byte cost preflights still apply to every attempt.

## Verification

`tests/test_selection_draft.py` covers the synthetic legacy failure, v2 quote/index selection without mutation, exact Unicode/whitespace preservation, closed shape and index failures, altered/wrong-version quotes, retained numeric guards, paired-source provider schema, downgrade refusal, measured rejection billing, actual injected-HTTP/core/SQLite close-reopen composition, synthetic review/publication replay, tamper refusal, private display denial and both historical policy replays. Existing storage, operator, generation, provider, source and public-reader tests remain regression coverage. The provider HTTP fixtures now explicitly use v2; legacy callback fixtures still use v1.

Acceptance evidence is offline only. The authorized integration owner must assess any real returned draft and research usefulness separately; this implementation does not predict the success of another paid attempt or establish that the reported failed output would pass.

Completed checks: **359 Python tests**, **seven reader v1 contract fixtures**, **11 focused v2 tests** (rerun after additional rejection/replay assertions), and staged whitespace validation. The separately owned authenticated owner-reader route is not in this branch's baseline; its integration owner must verify that composed read after this commit is applied. No owner-route result is claimed by this lane.

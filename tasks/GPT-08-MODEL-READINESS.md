# GPT-08: documented pinned model option

Verified **November 19, 2026 (Los Angeles)** against current official OpenAI developer documentation. Public read-only documentation research and local serialization arithmetic only. No API key/model request, account check/change, source-use grant, budget authorization, purchase or code change.

## One concrete option

Use **`gpt-5.4-mini-2026-03-17`** as a candidate for the first bounded research-quality evaluation. Its official model page lists this dated snapshot, text output, Responses API and Structured Outputs support, 272,000 maximum input tokens, a 400,000-token context window and 128,000 maximum output tokens. Reasoning defaults to `none`, which fits the existing adapter's omission of a reasoning setting. These are documented capabilities, **not evidence that this account can call the snapshot or that its financial output is useful**. [Official model/snapshot page](https://developers.openai.com/api/docs/models/gpt-5.4-mini)

Standard, nonregional text prices per one million tokens are **$0.75 input, $0.075 cached input and $4.50 output**. The current pricing table gives this model one standard text row; do not borrow another model's long-context schedule. A conservative operator rate coverage ceiling of **100,000 input tokens** stays below the documented 272,000 input maximum. This proposed ceiling is an application bound, not a model capacity claim or spending allowance. [Official standard pricing](https://developers.openai.com/api/docs/pricing)

A rate-card fragment, not a complete executable generation configuration:

```json
{
  "model": "gpt-5.4-mini-2026-03-17",
  "rates": {
    "input_per_million": "0.75",
    "cached_input_per_million": "0.075",
    "output_per_million": "4.50",
    "maximum_input_tokens": 100000,
    "cache_write_30m_per_million": null,
    "cache_write_12h_per_million": null
  }
}
```

This pre-GPT-5.6 model has no additional cache-write charge under the documented earlier-model caching scheme. Positive unexpected write counters remain unpriced/refused by the existing adapter; null values do not authorize inventing write rates. No cache discount is assumed in the bound below. [Official caching/billing distinctions](https://developers.openai.com/api/docs/guides/prompt-caching)

The deprecation notice inspected for GPT-5.4 mini concerns **EU data residency with Fast/Priority** on January 11, 2027; the existing request uses Standard (`service_tier: default`). Recheck the catalog/deprecations and actual account eligibility immediately before any later authorized execution. [Official deprecations](https://developers.openai.com/api/docs/deprecations)

## Compatibility and measured local bound

The actual adapter in `backend/model_provider.py` sends `/v1/responses`, a `text.format` JSON schema with `strict: true`, all object properties required and `additionalProperties: false`. It uses standard service tier, no tools, no streaming/background, disabled truncation and `store: false`. Current documentation supports this structured text shape and these schema constraints for a base model. Refusals, incomplete output and business/financial meaning still require application handling. `store: false` is not a zero-retention guarantee. [Responses request reference](https://developers.openai.com/api/reference/resources/responses/methods/create), [Structured Outputs and supported schema subset](https://developers.openai.com/api/docs/guides/structured-outputs)

I reconstructed the actual local operating-income-only inspection packet (`c2ff3a89cb21a9b6d7f08c3acde6527e4082ff60419014a58fa35cbf09bd8bd6`) and serialized the request **in memory only**, using the existing schema builder and exact adapter body fields. No provider object, key or transport was constructed. Full source/prompt text was not committed or printed.

| Local implementation measurement | Value |
|---|---:|
| Full packet model payload | 10,987 characters |
| Adapter input text plus instructions | 10,962 characters |
| Request UTF-8 body, including strict schema and pinned model ID | 13,941 bytes |
| Adapter conservative input token proxy: body bytes + 8,192 | 22,133 |
| Proposed flat-rate coverage ceiling | 100,000 input tokens |
| Existing default maximum output | 2,000 tokens / 8,000 output characters |

The existing default output-token cap includes any reasoning usage as well as visible output. It is an application cap, not a promise that a complete useful draft will finish within the deadline/cap. The strict draft schema's seven root fields remain `schema`, `packet_hash`, `title`, `summary`, `facts`, `interpretations`, `questions`; financial changes are calculated separately from typed packet figures, never requested as model-authored arithmetic.

Using uncached input and the maximum output, the adapter's measured preflight calculation is:

`(22,133 × $0.75 + 2,000 × $4.50) / 1,000,000 = $0.02559975`

At the entire proposed 100,000-input-token coverage ceiling plus 2,000 output tokens, the corresponding arithmetic is **$0.084**. These are conservative local implementation estimates under the documented schedule, **not actual token counts, invoice guarantees or permission to spend either amount**. Regional processing adds a documented premium and is excluded from this calculation; the real operator must verify project billing/region. A new snapshot/permissions basis/receipt/schema changes request size, so recompute before executing. The bytes-plus-framing proxy is not an official tokenizer certificate.

## Proposed first evaluation limits — not authorization

For a later explicitly authorized single-attempt evaluation, propose **30 seconds** (the existing `ExecutionLimits` maximum), **2,000 output tokens**, **8,000 output characters**, **$0.05 per-attempt cap** and **$0.05 aggregate period cap**, with `maximum_calls: 1` and one canonical cost ledger. No budget period is invented here. These are a concrete proposal for review, not an active configuration or permission to spend. The measured $0.02559975 preflight estimate fits the proposed per-attempt cap; a changed actual request must be remeasured. The 100,000-token rate-card coverage ceiling is not a request allowance: a body whose cost bound exceeds $0.05 is refused before transport even if its usage would fall within known rates. The ledger retains unknown reservations and records actual overruns; it cannot impose a provider-side invoice hard stop.

## Subscription billing and API access

OpenAI documents separate ChatGPT and API billing systems. API credits belong to an API organization, including promotional grants, rather than the signed-in ChatGPT/Codex usage balance. [Official billing distinction](https://help.openai.com/en/articles/9039756-managing-billing-for-chatgpt-and-the-api-platform)

Current official documentation also says eligible paid Pro/Business owners can **claim and activate** subscription-linked credits for an API organization they own; those credits can fund Responses calls. Eligibility/activation, organization/project access and the actual balance must be checked by the authorized owner. A paid subscription alone is not proof of a configured API key or model access. This audit neither checked nor changed the user's account. [Official API-credit benefit and eligibility](https://developers.openai.com/api/docs/guides/chatgpt-api-credits)

## Still pending

An actual authorized server-side key and account access/billing; current source model/storage/display permission; explicit real budget period/aggregate/per-attempt cap and canonical ledger; existing research database; and later source/model/semantic quality evaluation. The saved inspection packet's downstream flags remain false. No live request, model-quality result, generated version, human receipt or publication exists from this audit. The provider already requires exact returned model identity and `default` service tier; unexpected identity/usage cannot silently receive this rate card.

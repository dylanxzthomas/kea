# Explicit server-side model adapter

`backend/model_provider.py` supplies `OpenAIResearchProvider`, compatible with the existing `ResearchProvider` protocol. It is a concrete HTTP integration behind the bounded research core, not a completed live research run. No SDK is required; local inspection found neither OpenAI nor httpx installed. Implementation was checked against the official [Responses API reference](https://developers.openai.com/api/reference/resources/responses/methods/create), [Structured Outputs guide](https://developers.openai.com/api/docs/guides/structured-outputs), and [prompt-caching guide](https://developers.openai.com/api/docs/guides/prompt-caching.md) on November 18, 2026.

The reference documents `instructions` separately from input, strict JSON-schema text output, a total output-token cap including reasoning, inclusive input usage with cache details, and separate output reasoning details. Those fields inform this adapter. API availability, schema support and the selected model's current pricing still require a separately authorized real integration check.

## Configuration and execution

The caller must explicitly supply an API key, exact model ID and a `RateCard`. There is no environment discovery, default model, hardcoded price schedule or network activity on import/construction. Credentials remain server-side and are excluded from the provider's repr; failures omit raw provider messages, headers and source content. Do not place this provider/key in Swift code or a public reader route.

`RateCard` contains the matching model, Decimal USD-per-million input, cached-input and output rates, an explicit maximum input-token count for which those flat rates apply, and optional separate 30-minute/12-hour cache-write rates. The operator must verify the applicable standard-tier schedule and bounded context range. Unknown rates are not inferred. This supports standard text requests, not tiered/priority pricing, tools, audio, images or arbitrary pricing modifiers.

Instantiate `OpenAIResearchProvider(api_key=..., model=..., rates=...)` and pass it to `run_research` with the existing explicit budget ledger, unique call ID and `ExecutionLimits`. The core reserves before invoking the adapter and remains responsible for deadline/result acceptance and substantive review. No publication, authorization policy or reviewer is created by the provider.

The optional [reasoning-effort control](REASONING-EFFORT.md) accepts explicit `none`, `low` or `medium`; omission leaves the old request unchanged. The generator passes the setting by keyword and refuses mismatched injected configuration before source/budget access. Reasoning remains inside the existing inclusive output-token accounting and cost preflights. Keep its requested setting alongside the private operator call receipt; immutable research provenance and historical IDs are unchanged.

The adapter posts only to `https://api.openai.com/v1/responses`, with redirects and environment proxies disabled. It requests strict structured JSON, no tools, no streaming/background execution, no automatic input truncation, standard service tier and `store:false`. These settings do not constitute a claim of zero provider retention. Fixed instructions are outside the JSON-serialized untrusted source data; a quoted instruction does not become a developer instruction or a tool call.

The provider now requests the explicit [extractive-draft-v2 selection shape](EXTRACTIVE-DRAFT-V2.md): citation-only facts and a bounded summary fact index remove independently generated duplicate fact/summary prose. Closed per-source citation branches pair exact evidence IDs/versions, and the packet fingerprint remains an enum. The core still validates actual source membership, exact excerpts, labels and review eligibility under versioned replay policies. A provider cannot downgrade the requested wire schema to v1; verified usage is retained on rejection. Structured output does not prove financial interpretation accuracy, defeat all prompt injection or eliminate human source review.

## Bounds and accounting

`ExecutionLimits.maximum_input_characters` still defaults to **12,000**; an operator can explicitly configure up to **16,000** for a reviewed enriched packet. Source/raw/normalized/excerpt/output/call limits do not expand with this setting. The complete packet and existing request-byte price preflight must both pass the same per-attempt authorization and aggregate ledger; a larger input setting does not authorize more spending or discard source context.

One `synthesize` call makes at most one HTTP attempt, without SDK/transport retries. Requests use the supplied deadline; response bodies are capped at 128 KB, with socket timeout and elapsed-time checks while reading. The existing core discards late results even if an external request finishes later. Neither layer can guarantee cancellation of already-running remote inference. Operators must limit worker concurrency and reconcile unknown charges.

A preflight bound prices request UTF-8 bytes plus a conservative framing allowance and the maximum output tokens, without assuming a cached discount. It refuses an insufficient call allowance or unsupported configured context range before transport. This is a conservative implementation check, not a tokenizer certificate or platform spending guarantee. If a preflight refusal occurs inside `run_research`, its current generic failure interface retains the reservation conservatively; the operator can reconcile the unsent attempt rather than treating it as spent. No budget interface is changed in this slice.

Response model identity must exactly match the configured model, and the returned tier must be `default`. An alias returning a different snapshot is not silently priced as the requested model. Use an appropriately verified exact model/rate configuration.

Cost is computed with Decimal from reported usage and caller-supplied rates:

`((input − cached − written) × input_rate + cached × cached_rate + output × output_rate + each retention-specific write count × its write rate) / 1,000,000`

Output usage already includes reasoning tokens; they are checked but not charged twice. Cache counters must reconcile, and positive writes require identified retention counts and configured corresponding rates. Unknown usage dimensions, unpriced writes, malformed counters, missing usage/model identity or unreadable responses throw sanitized errors; the core retains an unknown-cost reservation. A calculated amount is usage-based accounting under configured rates, not an independent invoice audit.

When usage is verified but the output is refused, incomplete, malformed or contains an unexpected tool call, the adapter returns an invalid empty draft **with the measured receipt**. The core settles that known usage and rejects the draft. It never turns the failure into an empty published report, zero-cost claim or fictional fallback.

## Offline validation and limits

Run:

```sh
python3 -m unittest discover -s tests -p test_model_provider.py -v
```

Tests use explicitly fictional packets, arbitrary fixture rates and injected HTTP responses. Injected transport automatically marks provider identity `is_test=true`; a fixture result cannot masquerade as production research. Tests cover strict payload/source separation, cache and reasoning accounting, retention-specific writes, identity/tier/usage mismatches, refusal/truncation settlement, unknown-cost failures, body/status/host bounds, secret-safe errors, preflight refusal, and the actual fixed-endpoint request builder through mocks.

No live OpenAI request, paid model call, API key discovery, model availability test or research-quality evaluation was performed. Hosting/service configuration, durable authorization, a real reviewed source packet and a separately authorized live run remain integration work.

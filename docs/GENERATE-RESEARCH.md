# Operator source-to-draft generation

`backend/generate_research.py` composes the existing source, evidence, model, budget and storage modules. It generates an **unpublished primary-filing-excerpt draft** for one explicitly selected supported filing, optionally with a second exact earlier source and explicitly normalized financial context. It never creates a review receipt, approves research, publishes, sends alerts or claims a complete company overview.

## Safe default and explicit execution

First initialize a separate research database with the existing operator tool, then author the configuration below. Validate without network requests, reading credentials or creating a cost database:

```sh
python3 -m backend.generate_research --config /absolute/operator-config.json --research-db /absolute/research.sqlite3 --cost-db /absolute/costs.sqlite3
```

Default behavior is dry-run. This validates the configuration shape and existing research database schema, **not** credentials, current filing availability, source permissions, actual model availability, live acquisition or research quality.

Only a later authorized operator invocation with `--execute` performs SEC requests and may make one paid model request. The CLI reads exactly the explicitly named `OPENAI_API_KEY` and `SEC_USER_AGENT` configuration environment variables. Supply the latter with a real descriptive operator identity/contact. Nothing searches credential files, guesses an identity/model/price, or prints keys. No paid model execution is established by the offline implementation checks. Later real source-only acquisition is a separate operation, described in the [Microsoft readiness runbook](../tasks/GPT-08-OPERATOR-READINESS.md); it did not generate or publish a research version.

The research database must already exist with the supported schema. The cost database has a separate explicit path and may be created on execution with the configured period/cap. Resolved-path, symlink and existing hard-link aliases to the research database are rejected. Keep reusing the same canonical cost database for the authorization; choosing new copies is not permission for repeated spending. Schema/cap conflicts are refused by the underlying ledger.

Private evaluation requires an explicit unexpired `model_use` grant; `excerpt_display` and `derivative_display` can remain false when public display is not authorized. These flags are retained unchanged in the source packet and stored unpublished version. The separate `storage_basis` still governs retention. A model-only generation cannot be published or exported to the public reader, even with an approving receipt: those operations retain the stricter combined display-permission checks and substantive version-bound review. This separation does not authorize a model request, storage, new paid provider or broader audience by itself.

## Strict operator configuration

The required base shape is shown below; optional `baseline_source` and `financial_context` are described after it. **Placeholder strings are deliberately not executable configuration.** Replace model/rates/periods/identifiers with verified explicit values, and set permission flags only after reviewing the intended uses. No credential belongs in this JSON. Unknown/missing/duplicate fields, numeric rather than exact-string prices, oversized values and files over 16 KB are rejected.

```json
{
  "schema": "operator-generation-v1",
  "company_symbol": "NVDA",
  "filing_id": "COPY_EXACT_CANONICAL_FILING_ID_FROM_CURRENT_VERIFIED_METADATA",
  "call_id": "YOUR_UNIQUE_OPERATOR_ATTEMPT_ID",
  "source_permissions": {
    "basis": "YOUR_REVIEWED_SOURCE_USE_BASIS",
    "model_use": false,
    "excerpt_display": false,
    "derivative_display": false,
    "expires_at": null
  },
  "storage_basis": "YOUR_SEPARATELY_REVIEWED_STORAGE_BASIS",
  "model": "YOUR_EXACT_VERIFIED_MODEL_ID",
  "rates": {
    "input_per_million": "YOUR_VERIFIED_DECIMAL_RATE",
    "cached_input_per_million": "YOUR_VERIFIED_DECIMAL_RATE",
    "output_per_million": "YOUR_VERIFIED_DECIMAL_RATE",
    "maximum_input_tokens": 100000,
    "cache_write_30m_per_million": null,
    "cache_write_12h_per_million": null
  },
  "execution": {
    "maximum_cost_usd": "YOUR_EXPLICIT_PER_ATTEMPT_CEILING",
    "deadline_seconds": 10,
    "maximum_input_characters": 12000,
    "maximum_output_characters": 8000,
    "maximum_output_tokens": 2000,
    "maximum_calls": 1
  },
  "budget": {
    "period_start": "YOUR_PERIOD_START_UTC_SECONDS_Z",
    "period_end": "YOUR_PERIOD_END_UTC_SECONDS_Z",
    "cap_usd": "YOUR_EXPLICIT_AGGREGATE_AUTHORIZATION"
  },
  "maximum_excerpt_characters": 6000,
  "start_character": 0
}
```

The example's input-token ceiling is a configurable capacity, **not** a claim that a model has that context limit or flat pricing through it. Verify it alongside the rates; null cache-write rates remain unpriced and cause unknown-cost handling if such writes occur. All money/rates are bounded finite nonnegative Decimal strings; execution cost and aggregate cap must be positive and consistent. Budget timestamps require ordered UTC boundaries at second precision. Primary excerpt size is explicitly bounded from 200 to 6,000 characters to leave room for packet provenance and coverage within the default 12,000-character model-input allowance. `execution.maximum_input_characters` may be explicitly configured up to 16,000; the default remains 12,000. The larger explicit allowance changes no source/excerpt/output/call bounds and still requires the unchanged request-byte cost preflight and authorized ledger. Optional `start_character` defaults to zero when omitted, preserving old configurations. If present it must be an integer from 0 through 2,999,999; null, booleans, floats, numeric strings, negative and larger values fail configuration validation. It counts Unicode code points in normalized primary text, not HTML bytes or rendered page positions. Dry-run validates these bounds without fetching text and cannot establish that the offset exists in the chosen filing.

## Optional acquired-source context

`baseline_source` optionally selects one distinct earlier same-company filing with its own `filing_id`, `start_character` and `maximum_excerpt_characters`; all three nested fields are required. It adds context, not automatic financial comparability or independent corroboration. See [TWO-SOURCE-GENERATION.md](TWO-SOURCE-GENERATION.md).

`financial_context` optionally supplies exactly `facts` and `comparisons`: up to six explicitly normalized actual currency/count figures and one through three YoY relative-percent requests. Its citations contain only `source_role` (`current` or `baseline`) and an exact quote from that actually acquired source window. Every figure must participate. Both comparative figures can cite `current`, so this field does not require `baseline_source`. A baseline citation does require that explicit earlier source to be acquired. The context is the JSON object, not a file path. Omit unused optional fields; explicit null/empty/malformed context is rejected without an untyped fallback or paid call.

[BRIEF-COMPARISONS.md](BRIEF-COMPARISONS.md) defines the complete closed figure/request shape and identity/Decimal/date/source rules. Code binds the quoted figures to actual evidence versions and derives arithmetic before the provider call; the model does not normalize them or supply a result. A cited number’s occurrence and valid arithmetic cannot establish header, period, unit, accounting or semantic meaning. Separate substantive source review remains required. The whole enriched serialized packet, including source text and limitations, must still fit the explicitly configured input bound (default 12,000, maximum 16,000 characters); selecting more figures never increases it automatically. The complete configuration file also remains capped at 16 KB.

The [exact Microsoft runbook](../tasks/GPT-08-OPERATOR-READINESS.md) identifies a real selected current-filing window and operating-income context. It supplies no model, rate, budget, storage/display grant, credential or review default. Its private source-only packet/hash is not an importable generation config, saved research version or publication token.

## Actual composition

`generate(config, *, metadata_service, document_client, provider, budget, store, now=...)` is the programmatic injected core; it reads no environment or paths. `parse_config`/`load_config` produce immutable `GenerationConfig`, and the outcome contains state, optional version/packet/reservation IDs and safe fixed reasons.

The CLI creates `SECClient` and `DocumentClient` with the **same throttle instance**. The CLI’s `RecentFilingService` requests metadata only for the configured supported company and resolves each requested canonical ID uniquely across its aligned recent-submissions arrays (at most 5,000 rows). It does not guess the latest filing, accept a pasted arbitrary URL, load historical archives or silently replace an absent older filing. The public metadata feed remains limited to three items; the operator resolver is separate. A configured current/baseline pair is resolved from one metadata snapshot before either primary document is acquired. See [RECENT-FILING-SELECTION.md](RECENT-FILING-SELECTION.md).

The selected descriptor must be a non-demo filing notice with the matching company. `DocumentClient` acquires its permitted primary document; the evidence adapter independently checks descriptor URL/company/accession/publication consistency. For model input, `DocumentClient` selects `[start_character, min(start_character + maximum_excerpt_characters, actual_normalized_length))` from the bounded normalized primary text before the extraction limit is applied. It can therefore select text beyond the old 12,000-character prefix. An offset outside the actual text or a whitespace-only window fails with no prefix fallback, provider call or model-budget reservation. A shorter actual tail is accepted without padding. The injected source-client interface receives both keyword arguments; an oversized returned window is refused rather than silently resliced.

The receipt retains the full acquired raw-byte hash and appends the exact selected range, full normalized length, full normalized-text UTF-8 SHA-256 and full acquired-byte SHA-256 to extraction limitations. The raw digest is repeated in these limitations so it remains inspectable after generation persists the packet, beyond its binding within the source-version hash. The adapter binds those limitations into the evidence source version and the packet retains them in unknowns. Selection does not identify an earnings section, verify table/metric meaning or establish that the chosen window contains important content. The default offset remains zero. Primary HTML is capped at 16,000,000 raw bytes independently of its 3,000,000 normalized-character cap; selection starts still end at 2,999,999, operator excerpts at 6,000 and full model input at its configured allowance (12,000 by default; up to 16,000 only when explicit). Existing network time, nesting, URL and throttle controls remain in force.

The packet uses the curated ten-digit CIK, exact current filing ID and `scope=event_brief`. It retains extraction/adapter limitations and explicit current/baseline roles when configured. Without `financial_context`, facts/calculations remain empty and missing comparison context is disclosed. With it, validated operator-normalized figures and deterministic YoY calculations populate the immutable packet, with an explicit substantive-review limitation. A separate prior filing is not needed when both periods appear in the current source. No earnings exhibit, transcript, financial figure or comparison is invented. An oversized/invalid packet fails or blocks without silently dropping limitations. `OpenAIResearchProvider` and the existing core enforce their own input/response/cost/deadline bounds. Accepted drafts remain `review_required` and are saved through `PilotStore.save_version` with the explicit storage basis.

The command prints only operation state, generated IDs and safe status messages. It does not print source text or automatically produce a review template. Inspect saved evidence using the separate `backend.operator_cli show` command, independently check source context/claims, and author any substantive review receipt separately. The existing publication command remains a distinct operator action.

## Failures and idempotency

- Missing/expired source permissions or model configuration block before source requests. Source acquisition/identity failures spend no model allowance and never substitute a demonstration.
- `PilotBudgetLedger` reserves before the provider call. A provider timeout/missing usage keeps unknown cost reserved. Known usage remains settled even if validation or storage later fails. The source excerpt may still be incomplete; a source quotation is an attributed source assertion, not independently established business truth.
- Reusing a call ID in the same canonical cost database cannot retry paid generation. It can repeat metadata/document acquisition before the ledger refuses the duplicate; this is paid-call protection, not an end-to-end cached job result. Start a genuinely new attempt only under a separately understood authorization, not to sample until a pleasing answer appears.
- If generation succeeds but saving the version fails, the cost stays recorded and nothing is published. This local composition has no durable worker/job-output recovery: do not claim the output was saved or blindly repeat the paid call. Durable acquisition/job recovery remains a later infrastructure step.
- A timeout discards late output but cannot necessarily cancel already-running remote inference. Operator execution is local/manual, without public generation routes, authentication claims or automatic monitoring.

## Offline verification

```sh
python3 -m unittest discover -s tests -p test_generate_research.py -v
```

Tests use synthetic SEC-shaped metadata, injected document transports, an explicitly marked fixture provider and temporary **real SQLite** budget/research stores. They exercise unpublished persistence, source scope/truncation, canonical issuer binding, denied permissions, missing filings, duplicate paid-call IDs, unknown/settled cost retention, storage failure, strict configuration, dry-run safety, explicit environment names and shared SEC throttle construction. No SEC or paid-model network request is made. These tests demonstrate composition and failure behavior, not live research usefulness or source-rights verification.

## Source-only selection review

The implemented [source-preview CLI](SOURCE-PREVIEW.md) validates an explicit company/filing/window plan without I/O by default. Its separate `--fetch` action resolves an exact supported filing in bounded recent-submissions metadata and acquires one bounded primary document with chosen and surrounding text, exact ranges and raw/normalized hashes. It makes no model call and creates no review/publication receipt. It has no local-file mode, automatic section finder, exhibit discovery or prior-period acquisition. The existing metadata cache can be used during fetching; primary text is not persisted by the command. Structural success does not establish that a selection is useful or reviewed.

Before approving any resulting draft, inspect the actual saved excerpt and surrounding primary-source context. Generation fetches the primary document again, so verify the saved source hash/range against any inspected preview snapshot. A character offset alone cannot prove the bytes match. No prior filing, linked earnings exhibit or complete financial statement has been added by selecting later text.

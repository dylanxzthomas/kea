# Operator source-to-draft generation

`backend/generate_research.py` composes the existing source, evidence, model, budget and storage modules. It generates an **unpublished primary-filing-excerpt draft** for one explicitly selected supported filing. It never creates a review receipt, approves research, publishes, sends alerts or claims a complete company overview.

## Safe default and explicit execution

First initialize a separate research database with the existing operator tool, then author the configuration below. Validate without network requests, reading credentials or creating a cost database:

```sh
python3 -m backend.generate_research --config /absolute/operator-config.json --research-db /absolute/research.sqlite3 --cost-db /absolute/costs.sqlite3
```

Default behavior is dry-run. This validates the configuration shape and existing research database schema, **not** credentials, current filing availability, source permissions, actual model availability, live acquisition or research quality.

Only a later authorized operator invocation with `--execute` performs SEC requests and may make one paid model request. The CLI reads exactly the explicitly named `OPENAI_API_KEY` and `SEC_USER_AGENT` configuration environment variables. Supply the latter with a real descriptive operator identity/contact. Nothing searches credential files, guesses an identity/model/price, or prints keys. No such live invocation was performed during development.

The research database must already exist with the supported schema. The cost database has a separate explicit path and may be created on execution with the configured period/cap. Resolved-path, symlink and existing hard-link aliases to the research database are rejected. Keep reusing the same canonical cost database for the authorization; choosing new copies is not permission for repeated spending. Schema/cap conflicts are refused by the underlying ledger.

## Strict operator configuration

The complete shape is shown below. **Placeholder strings are deliberately not executable configuration.** Replace model/rates/periods/identifiers with verified explicit values, and set permission flags only after reviewing the intended uses. No credential belongs in this JSON. Unknown/missing/duplicate fields, numeric rather than exact-string prices, oversized values and files over 16 KB are rejected.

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
  "maximum_excerpt_characters": 6000
}
```

The example's input-token ceiling is a configurable capacity, **not** a claim that a model has that context limit or flat pricing through it. Verify it alongside the rates; null cache-write rates remain unpriced and cause unknown-cost handling if such writes occur. All money/rates are bounded finite nonnegative Decimal strings; execution cost and aggregate cap must be positive and consistent. Budget timestamps require ordered UTC boundaries at second precision. Primary excerpt selection is explicitly bounded from 200 to 6,000 characters to leave room for packet provenance and coverage within the 12,000-character model-input ceiling.

## Actual composition

`generate(config, *, metadata_service, document_client, provider, budget, store, now=...)` is the programmatic injected core; it reads no environment or paths. `parse_config`/`load_config` produce immutable `GenerationConfig`, and the outcome contains state, optional version/packet/reservation IDs and safe fixed reasons.

The CLI creates `SECClient` and `DocumentClient` with the **same throttle instance**. It requests live SEC metadata only for the configured supported company, then requires the exact canonical filing ID to appear uniquely in that current window. It does not guess the latest filing, accept a pasted arbitrary URL or silently replace an absent older filing. The existing metadata window is limited to the latest three supported forms; selecting older filings requires a separately implemented verified-discovery path.

The selected descriptor must be a non-demo filing notice with the matching company. `DocumentClient` acquires its permitted primary document; the evidence adapter independently checks descriptor URL/company/accession/publication consistency. For model input, longer normalized text is reduced to the explicitly chosen prefix. Its truncation and selection limitation are bound into the evidence source version. This is not a claim that the prefix contains the important financial content.

The packet uses the curated ten-digit CIK, exact filing ID and `scope=event_brief`. It retains all extraction/adapter limitations plus the explicit absence of prior-period source and exhibits. No earnings exhibit, transcript, normalized financial fact or comparison is invented. An oversized/invalid packet fails or blocks without silently dropping limitations. `OpenAIResearchProvider` and the existing core enforce their own input/response/cost/deadline bounds. Accepted drafts remain `review_required` and are saved through `PilotStore.save_version` with the explicit storage basis.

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

# Explicit private assistant runtime

Implemented separately from `74ab904` in `gpt/assistant-runtime-20`. Only the new runtime, thin script, authored tests and this report changed. No operator configuration, credentials, source/model requests, real listener, remote exposure, deployment or app-container read occurred.

## Operator interface

- `python3 scripts/run_private_assistant.py --config /absolute/private/runtime.json` (or `python3 -m backend.assistant_runtime`) defaults to configuration/path-only dry-run. It reads only the explicit manifest and referenced generation JSON plus path metadata. It does not open database contents, read key/token environments or key files, create jobs/cache, start a worker or request sources/inference.
- Add **`--serve`** to explicitly assemble and start the authenticated server at `127.0.0.1:<port>`. It requires `OWNER_RESEARCH_TOKEN` from the selected process environment. Provider credentials come from exactly one explicit manifest `api_key_file` or `api_key_env`; there is no default key/model/contact discovery. Credential file reads are bounded and require an operator-owned private regular file. Constant-time comparison rejects an owner bearer reused as the provider credential before DB/provider assembly; no vendor key-prefix assumption is imposed. Errors omit private values and raw exceptions.
- `load_runtime_config(path) -> RuntimeConfig` freezes referenced `GenerationConfig` objects into `PreparedResearchPlan` tuples. Later config-file edits do not mutate this process's plans. `verify_runtime_state(config)` is the serve-only read-only initialized research/cost preflight. `build_runtime(config, *, api_key, token) -> AssistantRuntime` constructs capabilities and the separate job database; `start()`/`close()` own the worker/server lifecycle.

The closed manifest version is `private-assistant-runtime-v1`. Required top-level fields:

| Field | Exact content |
|---|---|
| `schema` | `private-assistant-runtime-v1` |
| `research_db`, `cost_db`, `job_db`, `sec_cache_dir` | Explicit path strings; relative paths resolve against the manifest directory |
| `budget` | `period_start`, `period_end` (UTC second precision), decimal strings `cap_usd`, `authorized_remaining_usd` |
| `sec` | Explicit `user_agent` operator/contact string and `source_basis` |
| `questions` | `null`, or closed `model`, `rates`, `execution`, optional `reasoning_effort` |
| `plans` | Up to32 entries, each closed `plan_id`, `config_path`, `raw_sha256`, `normalized_sha256` |
| `credentials` | Exactly `{"api_key_file":"explicit-path"}` or `{"api_key_env":"EXPLICIT_ENV_NAME"}` |

Optional fields: `port` (default8788, no host override) and `https_origins` (default empty; existing typed canonical HTTPS capability only). `rates` contains exactly the existing RateCard fields except model: `input_per_million`, `cached_input_per_million`, `output_per_million`, `maximum_input_tokens`, `cache_write_30m_per_million`, `cache_write_12h_per_million`; rates are verified decimal strings or the existing nullable optional cache-write rates. `execution` contains exactly all existing ExecutionLimits fields. Explicit reasoning supports only `none`, `low`, `medium`; omission preserves the provider default.

Research/cost databases must exist, be private operator-owned files, have private immediate parent directories and resolve to distinct files. Job DB is separate, may be absent, and requires a private parent. Hardlink aliases are rejected. No schema migration, missing-period initialization, cap change or implicit source grant occurs. An absent SEC cache directory is created0700 only during explicit serve assembly.

## Authorization and restart behavior

`cap_usd <= authorized_remaining_usd <=20`; every question/research attempt is capped at0.20 and must fit the same period cap. `authorized_remaining_usd` is the operator-declared **initial remaining grant ceiling**, not mutable ledger remaining. Its presence is not new authorization inferred from the generic20 ceiling. Root remains responsible for deriving that initial grant after all earlier committed/unknown spending.

Serve preflight requires the exact already-initialized canonical ledger period/cap and an active UTC period. Each worker budget context checks that period again before any new source/provider work; reserve remains the final paid-call time/cap gate. Configuration-only dry-run may validate a future prepared period. All questions and prepared plans share that ledger; plans with differing periods/caps fail. Restart after measured spending remains valid. Existing reservations, prior-period rows and unknown holds remain intact; reserve enforces current availability. No restart refunds or resets spending.

One SECClient/RequestThrottle is shared by explicit filing checks, PreparedMetadataService and DocumentClient. Budget/store contexts open inside the claimed worker thread, with separate SQLite connections. No provider is called merely by assembly/startup. **Previously admitted queued jobs can execute after explicit restart**; startup recovery fails interrupted running jobs without retrying them. Missing source plans stay blocked through the existing service.

The worker acquires its exclusive flock before startup recovery. HTTP runs on a separate thread; signal handlers only set an event, and shutdown never calls `server.shutdown()` from that serving thread. Shutdown stops HTTP admission, asks the worker to stop, and lets an active bounded attempt finish/record its state. If the existing35-second close wait expires, the process retains ownership and joins in at most1-second intervals until that worker ends; it does not claim more work, retry, refund or abruptly release the lock. External hard-kill/crash recovery remains the existing interrupted-job/unknown-spend mechanism.

A configured HTTPS origin only selects the previously reviewed Host/Origin policy. The launcher creates no TLS front end, account, tunnel, certificate or public bind. Normal bearer authentication remains required; forwarded headers do not prove TLS/identity. Root owns real bootstrap, configuration, credentials and any authorized execution.

## Checks and limits

16 focused authored tests passed: real default script/module entrypoints; no dry-run DB/key/env/network/artifact work; closed nested fields; frozen plans; canonical private paths/hardlink refusal; mismatched/missing ledger-period refusal before jobs/keys; restart after settled spend preserving current and old unknown holds; shared throttle/thread-local contexts; fake-server startup/shutdown; exclusive-worker refusal; active-job lock retention; signal cleanup, bounded/private authored credential files, owner/provider credential separation before DB/provider construction, cleanup after HTTP errors and static error messages. The full Python suite passed601 tests. The explicit-job test uses an authored fake provider and temporary existing research fixture, not a real model/source or human approval. Runtime HTTP transport/source/model integration and physical iPhone reachability remain untested in this lane.

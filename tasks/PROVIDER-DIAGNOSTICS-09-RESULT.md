# Provider diagnostics: sanitized failures without budget changes

November 19, 2026. Branch `gpt/provider-diagnostics-09`, based on root `9806c66`. Implementation and tests use only authored fixtures; no real credential location/file, source record, account, network request or billing state was accessed.

## Interface and behavior

`ProviderFailure(category, http_status=None)` is an immutable internal descriptor. It accepts only closed category/status values and supplies fixed text. `ModelProviderError.failure` carries that descriptor; `_provider_call` passes a reconstructed descriptor through the existing **thread/queue**, rather than serializing an exception or its message. `PipelineResult.provider_failure` is an optional appended internal field. Existing reasons contain the fixed safe message, so the unchanged generator/CLI formatting reports an actionable failure without a new public API/schema field.

The HTTP status whitelist is 400, 401, 403, 404, 408, 409, 413, 422, 429, 500, 502, 503 and 504. Categories distinguish authentication, access, rate-or-quota, request, not-found, service, timeout, transport, response validation/size and preflight failures. An unlisted HTTP status becomes an unclassified HTTP failure with no copied status. An unknown exception or malformed/forged descriptor becomes a generic provider failure. No exception string, API response message/body, request/source text, key, header, URL or credential path enters the descriptor/reasons.

`_post` captures only a whitelisted `HTTPError.code`, closes the error without reading its body and raises fixed safe text. Adapter catch boundaries preserve only the validated descriptor. Typed transport timeouts, queue deadlines and response size failures remain bounded; no retry, fallback, source/input/output/call/deadline expansion or permission change was added.

**Every unverified-usage failure still calls `retain_unknown`, including HTTP 401 and local preflight rejection.** The full reservation stays committed; no automatic settlement/refund/retry occurs. A status/category is not a provider invoice or evidence of zero usage. Actual reconciliation belongs to the authorized operator after the required billing confirmation.

## Verification

Seven new tests exercise:

- Actual `_post` mocked HTTP-error boundaries, including closed/unread error bodies and whitelisted/unlisted statuses.
- Actual OpenAI adapter → thread/queue → core diagnostic propagation; an authentication failure retains the full $0.05 fixture reservation and creates no version.
- Unknown raw exceptions and forged diagnostic fields without secret leakage.
- Typed URL timeouts, queue deadlines/late results and output bounds with unknown reservations.
- Invalid descriptor status/category rejection.
- Sanitizing an injected provider exception before it leaves the adapter.
- Actual generator with temporary SQLite and an HTTP 401 fixture, followed by the unchanged actual CLI formatter displaying only safe reasons. The formatter reuses the already-produced outcome; no second source/provider attempt is launched. No source, key, header, URL or error-body sentinel appears, no version is saved and the fixture ledger remains $0.05 committed after reopen.

The tests use explicit fixture keys/identities and mocked transports only. No subprocess was introduced to mimic an assumed architecture: this repository's provider isolation is a thread/queue.

## Historical attempt remains distinct

The original authorized POST lost its HTTP detail under the previous generic handler. This change cannot retrospectively classify that POST. Root separately observed a later models GET returning HTTP 401; that is a separate observation, not proof of the lost POST status or its invoice. This worker neither read the actual key nor modified/reconciled its real reservation, and launched no additional inference.

Files: `backend/model_provider.py`, `backend/research.py`, `tests/test_provider_diagnostics.py`, and this report. Generator, App/contracts, numeric policy, input capacity, permission and ledger code remain unchanged.

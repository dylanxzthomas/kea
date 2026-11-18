# Local backend security controls and audit scope

Reviewed November 18, 2026 against this repository. This is a scoped implementation review and regression-test record, **not** a penetration test, certification, complete vulnerability scan or permission to expose the local service publicly.

## HTTP admission now enforced

Both local reader entry points use `BoundedHTTPServer` and the same `make_handler` factory:

- `backend.research_api`: metadata/demo reader.
- `backend.pilot_api`: stored, reviewed-publication reader.

`backend/http_limits.py` adds one shared, lock-protected monotonic token-bucket limiter per handler factory/server. Requests are admitted before application routing: health, company directory, feed, unknown paths, malformed query/path errors and unsupported methods all consume the same capacity. Rotating endpoint paths or `X-Forwarded-For` does not create a new allowance. Identity comes only from the actual socket peer address; IPv4-mapped IPv6 normalizes to the same IPv4 bucket. No forwarded header is trusted.

| Pilot control | Default behavior |
|---|---|
| Per-peer request rate | Burst 12, then one token/second. |
| Aggregate process request rate | Burst 48, then eight tokens/second across peers. Per-peer-denied attempts also consume available global capacity. |
| Peer memory bound | At most 256 buckets. Idle expiry after 300 seconds; active buckets are not evicted to make room for rotating addresses. A full table refuses unknown peers. Configuration cannot expire a bucket sooner than full token recovery. |
| Rate rejection | Sanitized JSON `429`, positive integer `Retry-After`, connection closed; no database/source/provider dispatch. |
| Active worker bound | At most eight request threads. Worker slots release on normal completion or handler failure. |
| Pending behavior | Requested OS listen backlog 16; no unbounded application work queue. Accepted connections arriving at worker capacity receive a small JSON `503`/`Retry-After: 1` and close without starting another thread. The accept-loop rejection write has a 0.1-second socket timeout. |
| Connection behavior | Existing ten-second handler socket timeout; close after each response. Error bodies are generic JSON, with no reflected method/path, raw provider details or Python runtime version. Existing success JSON contracts are unchanged. |
| Bind boundary | Both CLIs retain only `127.0.0.1`/`localhost`; the bounded server also rejects a non-loopback constructor address. No production bind switch is introduced. |

Rate clocks are injectable for tests; limiter decisions never sleep. A regressing/invalid injected clock cannot refill capacity incorrectly. Peer IPs/counters are not exposed through an endpoint or logged by these handlers.

These are **process-local** controls. Restart resets the buckets; several deployed processes would each have their own allowance. All clients behind one actual peer address share a bucket. Kernel backlog behavior is operating-system dependent, and pre-parser oversized/malformed HTTP may be rejected by the standard library before normal dispatch. Active-worker limits still bound those connections. This is not distributed DDoS protection or a complete slow-client defense.

## Reader/operator separation and source/model limits

HTTP only exposes the existing GET health/company/feed reader routes. There is no HTTP generation, review, publish, authentication, account, file-upload or arbitrary-source-fetch route. Unsupported methods do not unlock operator functions. The reviewed-publication server opens its research database read-only per request and refreshes stored results; it cannot call the model or silently create research. Local operating-system access to operator commands/databases remains privileged; it is not authenticated by this HTTP service.

The separate explicit operator generator remains dry-run by default. Executing it requires supplied source permissions, model/rates, an existing research database and separate cost ledger. Model keys stay server-side. Existing `ExecutionLimits` permit one bounded provider attempt per generation without automatic retries; `PilotBudgetLedger` atomically reserves from the configured period cap, refuses duplicate call IDs and retains unknown costs. Missing configuration is not fictional research. These are existing controls, not new HTTP routes added here.

There is **no claim of a distributed requests-per-minute limiter for the LLM**. Paid generation is a local operator capability, not an internet endpoint. Before offering user-triggered generation or several workers, implement authenticated job admission, per-user/global model concurrency and time-based limits in addition to the durable spending cap. A cost ceiling is not the same as a time-based request limit. A timed-out model request may still finish remotely; its unknown reservation is not automatically refunded.

SEC acquisition retains the existing conservative request-start throttle and bounded response/time behavior. The operator composes metadata/document clients with the same throttle; this is per process, not a distributed SEC scheduler. The OpenAI transport uses its fixed official HTTPS endpoint, no redirects/proxies/retries, bounded bodies and explicit prices; it does not use a third-party SDK. Source permissions and manual substantive review remain separate from security admission.

## Residual review and fixes

A second review against canonical main `3050859` found and fixed these concrete gaps:

| Gap observed | Implemented behavior | Boundary |
|---|---|---|
| Binding to loopback did not restrict an attacker-controlled Host or foreign browser Origin. | Require one loopback Host authority matching the actual bound port, reject duplicate/malformed/foreign authorities, and accept Origin only when absent or the exact same HTTP authority. Reject browser cross-site metadata as well. Forwarded host headers cannot override this. | Helps constrain DNS-rebinding/cross-origin access; does not authenticate local applications or defend an already compromised machine. Native clients normally omit Origin and remain supported. |
| Read-only GET endpoints accepted body framing and absolute-form targets despite having no body/proxy API. | Reject Transfer-Encoding, duplicate/nonzero/invalid Content-Length, `Expect: 100-continue`, absolute-URL targets and URL fragments before service dispatch. No interim 100 response is sent. | The API still has no upload, proxy or write endpoint; no new auth system was added. |
| A model transport could return EOF after its elapsed deadline, and preflight arithmetic inherited ambient Decimal precision/rounding. | Check elapsed time immediately after reads and after an injected transport returns; reject late results. Compute the cost bound in a dedicated high-precision context rounded upward. | Remote inference may still finish and require billing reconciliation; these checks do not cancel it or promise exact provider invoices. |
| Stored snapshots were parsed before their existing 2 MB cap was applied, and publication listing fetched every matching ID before applying its result limit. | SQL projections withhold oversized/non-text snapshots and malformed digest sizes before Python retrieves/parses them. Strict JSON rejects duplicates/nonfinite constants/deep nesting with a storage error. Eligibility listing retrieves at most 101 bounded IDs and checks at most 100 versions. | If that window is exhausted, the reader reports unavailable coverage instead of an apparently complete empty result. SQL remains parameterized. This bounds deserialized records; it is not a claim of constant-time SQL over an arbitrarily large or malicious database. |

The residual regression run passed **233 tests**: the 223-test canonical baseline plus ten new tests covering the cases above. HTTP checks use memory transports; model checks use mocks/injected fixture responses; database checks use temporary synthetic SQLite records. No external SEC/model request, paid call, environment secret access, package installation, public listener or live penetration test occurred. The previous dependency inventory is unchanged; this adds only standard-library code. Production security and deployment requirements below remain open.

## SQL review

Inspected `backend/storage.py`, `backend/budget.py`, and `backend/operator_cli.py`:

- Research/evidence/review IDs, company IDs, timestamps, snapshots, storage bases, budget periods, call IDs and measured costs are passed as `?` parameters to SQLite operations. No caller data is assembled into SQL statement text.
- Initialization uses a fixed list of CREATE statements. The interpolated `PRAGMA user_version` values come from module schema constants, not request or operator strings. Transactions use constant BEGIN/COMMIT/ROLLBACK statements.
- The operator CLI delegates to the storage API rather than constructing SQL. The HTTP reader does not accept a database filename from its query. Database paths are local startup/operator configuration; the published reader uses SQLite read-only mode.

No SQL rewrite was necessary for these existing paths. Added tests submit an SQL-looking evidence lookup and a call ID containing a DROP statement: the lookup does not broaden, the reservation remains data and tables stay intact. This does not audit arbitrary future queries or malicious local modification of a database. Keep new data values parameterized, as recommended in Python's [SQLite placeholder guidance](https://docs.python.org/3/library/sqlite3.html#how-to-use-placeholders-to-bind-values-in-sql-queries).

## SDK/dependency inventory

Static imports and committed dependency/project configuration were reviewed. The current backend uses Python standard-library modules and the repository's own code; its OpenAI integration is a small HTTP adapter, without an installed/runtime OpenAI SDK dependency. No Python requirements/pyproject lockfile, npm package manifest, CocoaPods manifest, Swift package lockfile or remote Swift-package reference was found in this app checkout. Native imports observed are Apple frameworks (SwiftUI, Foundation, Combine, SafariServices and UIKit). No third-party advertising/analytics SDK was identified in this inventory.

That is an inventory, **not proof that the runtime or binaries have no vulnerabilities**. Python, its bundled SQLite/OpenSSL and Apple frameworks still depend on the installed runtime/OS/toolchain and their patch status. No package was installed/upgraded and no authenticated CVE scanner, binary dependency scanner, privacy-manifest audit or device traffic inspection was run by this change. Audit any future SDK/transitive dependencies and collection behavior when they are introduced; do not infer privacy compliance from an empty package list.

## Validation and production boundary

The original HTTP-hardening change passed its complete 220-test suite (207 existing plus 13 new HTTP/security regressions); the later residual review's 233-test result is recorded above. Admission tests include deterministic refill/global-cap/expiry behavior, simultaneous admission, all reader/error-path limits, forwarded-header spoofing, bounded local socket-pair saturation with thread creation forbidden, worker cleanup and SQL-value binding. They do not open a public listener or invoke SEC/model services. Python compilation and diff whitespace checks also pass.

This remains a **local pilot**. Python's official [`http.server` documentation](https://docs.python.org/3/library/http.server.html) expressly describes it as unsuitable for production use. Public release still requires the reviewed hosted architecture: HTTPS termination and hardened server deployment, explicit ingress/rate policy across processes, authenticated privileged operations, secret/storage isolation and observable recovery. No authentication, encrypted hosting, account authorization or external security assessment is asserted by this commit. No secret values, private databases, packet captures or audit credentials were read or committed.

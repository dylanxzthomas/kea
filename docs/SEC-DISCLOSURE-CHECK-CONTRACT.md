# Manual bounded SEC disclosure check

Implemented November 19, 2026 for the filing-scoped “what changed for my followed companies?” job. `backend/disclosure_check.py` is a model-free internal CLI/service, not a new app endpoint, scheduler, news service or research generator. Existing reader/private-owner GET contracts remain unchanged.

## Dry-run and explicit acquisition

This complete command validates the supported-symbol/argument plan without reading environment values, constructing a client, reading a baseline file, requesting metadata or writing files:

```sh
python3 -m backend.disclosure_check \
  --symbols NVDA,ANT,AAPL,TSM,GOOG \
  --source-basis 'Shape validation only; no source acquisition or rights claim'
```

After checking the actual local metadata-use basis and configuring the genuine descriptive `SEC_USER_AGENT` through existing operator setup, supply that basis and add `--fetch`. Only that named environment value is read. No provider key/configuration or credential file is accessed. The unchanged SEC client may read/write its existing five-minute bounded metadata cache; no filing body is fetched or persisted. No model, ledger, research database, review or publication is involved. No live acquisition was performed by the implementation lane; root owns the separate real-contact check.

The optional `--baseline-json` accepts a closed JSON value, **never a file path**, up to 65,536 serialized bytes. This illustrative baseline contains a fictional accession and is not an acquired source:

```json
{"schema":"sec-disclosure-baseline-v1","issuers":{"0001045810":["sec:0001045810:0001045810-26-999991"]}}
```

Use the preceding real receipt's `next_baseline` value for the next comparison. It is data, not a shell command. Duplicate JSON keys, wrong schema/issuer, explicit null, extra fields, malformed/duplicate IDs and more than100 IDs per issuer are refused before environment/client access. Omitting the option means first observation. Passing an issuer with an explicitly empty list means an existing empty baseline. No baseline is automatically saved; any operator retention of metadata/receipts is an explicit separate action.

The CLI returns0 for a validated dry-run or a fetch with at least one successful issuer,1 for an invalid plan or an all-failed fetch. A partial-success receipt still contains each failed issuer; callers must inspect per-issuer status rather than treating exit0 as full watchlist coverage. All-failed fetches print their sanitized structured receipt and return1.

## Interface and bounds

`check_disclosures(config: DisclosureCheckConfig, *, sec_client, now=utc_now, monotonic=time.monotonic) -> dict`

The config contains one through five distinct exact known symbols, a nonblank source basis of at most500 code points, and the optional closed baseline. Input baseline lists are copied to immutable tuples. Symbols are grouped by exact CIK; GOOG/GOOGL share one acquisition and one baseline while both requested symbols remain visible. Unsupported symbols/arbitrary URLs are refused. The API performs at most one existing submissions call per selected issuer, without retries, body/exhibit acquisition or automatic follow-on actions.

Reuse of `select_recent` and the existing `normalize_submissions` preserves current URL/date/form parsing. Aligned recent arrays are bounded to5000 rows; malformed/duplicate accession IDs, invalid supported rows or conflicting source/check clocks fail the issuer instead of becoming an empty successful day. At most100 supported recent descriptors are compared/returned per issuer; unsupported forms and historical archives remain outside scope. A present top-level metadata CIK must be a positive matching integer or 1–10 ASCII decimal digits normalized to the exact selected CIK. Malformed/mismatched claims fail before descriptors are normalized. Absent legacy CIK fields retain request/registry-bound compatibility rather than claiming an independently supplied issuer assertion. Accession prefixes may identify a filing agent, and are not required to equal the issuer CIK; share-class aliases/names are not used as issuer substitutes. A supported amendment with a distinct accession is distinct. Ordering changes alone do not invent new IDs.

The additive `SECClient.submissions_snapshot(company, *, deadline=None)` returns frozen `SubmissionsSnapshot(payload, retrieved_at, acquisition)` from the existing cache/transport code. `acquisition` is `network` on a cache-miss transport result, `cached_snapshot` on actual cache reuse. Injected adapters may explicitly identify origin as `unknown`; then no new source contact is claimed. Existing `submissions(company) -> (payload, retrieved_at)` remains compatible and shares the same acquisition path, throttle, TTL and cache. No new network stack or rate/body limit is introduced.

## Aggregate acquisition deadline

The explicit manual check shares one12-second absolute monotonic deadline across all selected issuers, including cache-lock admission, throttle wait, connection/socket reads and result validation. Each remaining issuer fails with `check_deadline_exceeded` after expiry without starting another retrieval; its prior baseline remains intact. A slow source cannot receive a fresh12 seconds per company. This is a bounded local operation, not a scheduler or a model budget.

Only calls supplying the optional deadline use the bounded path: timed lock admission, conservative throttle admission, and16,384-byte `read1` chunks with socket timeout reset to the smaller of5 seconds and remaining time. An unsupported response socket/read interface fails closed. Known length, streamed3MB limit, no redirects/compression and static errors remain enforced. Response operations are checked before/after; OS scheduling/file-system overhead is not a real-time completion guarantee. Root's separate owner route must still enforce one in-flight check and native request cancellation/session isolation.

A completed HTTPResponse is checked before resetting its possibly closed socket. A declared Content-Length must match received bytes exactly; early EOF is refused. Actual urllib complete/chunked/EOF/truncated-body scenarios were checked on temporary localhost data, separately from live SEC access.

Existing `submissions(company)` and deadline-omitted callers retain their prior default transport behavior. A custom fetcher used with an explicit deadline must accept `deadline=` and honor that absolute bound; controlled fixtures inject the same clock. The outer check also rejects a late returned result and prevents later issuers, but an arbitrary uncooperative custom transport cannot be forcibly stopped by a postcondition. Production uses the existing SEC network stack's bounded socket path. No new network client or retries are added.

## Closed internal receipt

Top-level fields are exactly `schema`, `scope`, `results`, `next_baseline`, `permissions`, `warnings`. Schema is `sec-disclosure-check-v1`; scope is `at_most_100_supported_recent_filings_per_issuer`. Results are ordered by the first selected symbol per issuer.

| Per-issuer field | Meaning |
| --- | --- |
| `company_cik`, `symbols` | Exact known issuer and its selected symbol aliases. |
| `status` | `unseen`, `new_to_baseline`, `no_new_within_window`, or `failed`. |
| `attempt_started_at`, `attempt_completed_at` | This manual operation's UTC clocks; never substituted for source publication or acquisition. Invalid completion clocks are not claimed as successful. |
| `metadata_retrieved_at` | Original valid metadata snapshot retrieval time, including on cache reuse; null on failed validation/acquisition. |
| `acquisition` | `network`, `cached_snapshot`, `unknown`, or `unavailable` on failure. It is not inferred from feed mode or the age of a timestamp. |
| `source_checked_at` | Original completed valid transport acquisition clock for this call only; null for cache/unknown/failure. A cached reload does not advance this field. |
| `cached_retrieved_at` | Original acquisition time on a proved cached snapshot; otherwise null. |
| `items` | Initial unseen/new-to-baseline descriptors, at most100; each exactly `filing_id`, `form`, `published_at`, `primary_url`. No source content or AI interpretation. Empty for quiet/failure. |
| `current_filing_ids` | At most100 exact IDs in this returned supported recent window; empty on failure. This is not a list of read articles or a global company event history. |
| `has_more` | True if more than100 valid supported rows exist, false otherwise; null on failure. A truncated window cannot imply complete recent coverage. |
| `error_code` | Null on success; fixed `metadata_unavailable_or_invalid` or `check_deadline_exceeded` on failure. No raw exception/body/contact is disclosed. |

`unseen` means there was no prior baseline for this CIK, even if its current window is empty. It is not a list of today's events. `new_to_baseline` means at least one ID was absent from that exact prior bounded ID set; an old/backdated filing keeps its actual publication time. `no_new_within_window` is limited to the selected valid supported-ID window. It does not mean no news/business/price movement. Existing-ID metadata revisions are explicitly **not** detected by this first ID-based slice.

`next_baseline` uses the same closed baseline schema. A successful issuer proposes its current bounded ID window, regardless of user reading state. Failed issuers retain their exact previous IDs; a newly selected failed issuer remains absent. One company failure does not erase another's success. The baseline is limited memory of a metadata window: an ID omitted from older windows and seen later can be new to this baseline without being historically new. It does not mark research read or preserve a complete lifetime seen set.

The permissions object retains the stated basis and false `model_use`, `excerpt_display`, `derivative_display`. Warnings disclose scope, first-observation, cached/unknown freshness, absent revision/news checking and non-persistence. Metadata has no claimed original-byte hash: the existing cache does not retain one, and reserializing JSON is not original acquired-byte provenance. HTML/exhibit hashes remain the receipts of their separate source acquisitions.

## Meaningful next use

Root can run one authorized real five-company check, retain its metadata receipt explicitly, then repeat with its `next_baseline` to verify a quiet cached/source result. No new AI run is necessary. Compare publication, attempt, original retrieval and new transport-check clocks before labeling freshness. A later selected filing still needs existing exact [passage discovery](SOURCE-DISCOVERY.md), [source preview](SOURCE-PREVIEW.md), rights and research-quality checks; a metadata check does not establish that the primary document was read.

Native display integration is a separate reviewed contract. The existing owner read-only session does not automatically authorize source execution. Quiet/error UI should offer the dated existing brief, saved reading or original company/SEC source; never silently replace absence with a fictional brief. Scheduler receipts, notifications, broader news coverage and commercial providers remain separate work.

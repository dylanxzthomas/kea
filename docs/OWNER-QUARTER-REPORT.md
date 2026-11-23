# TSM filed quarterly revenue route

The private owner server accepts authenticated `GET /owner/v1/quarter-report?symbol=TSM`. The private assistant runtime configures this read through the same SEC client and throttle used for other public sources. For the standalone owner server, enable it with `--enable-quarter-report` and configure the real server-side `SEC_USER_AGENT`.

The response has exactly `schema_version` (`tsm-quarter-report-v1`), `symbol` (`TSM`), `cik` (`0001046179`), `status` and `report`. When `status` is `available`, `report` contains these fields.

| Field | Value |
| --- | --- |
| `accession` | Exact parent SEC accession |
| `filing_url` | Exact SEC filing index ending in `-index.htm` |
| `exhibit_url` | Bound HTML exhibit in the same accession directory |
| `filed_at`, `retrieved_at` | SEC filing date and original report retrieval timestamp |
| `currency`, `accounting_basis` | `TWD` and `Taiwan-endorsed IAS 34` |
| `current`, `prior` | Each has exactly `period_start`, `period_end` and `value`, with ISO calendar dates and an exact whole-currency decimal string |
| Optional `diluted_eps` | `current` and `prior` are exact displayed decimal strings for the same two quarters. `unit` is `TWD per diluted ordinary share` and `source_sha256` identifies their original exhibit. The primary statement and EPS note must agree. |

The server considers at most the 100 recent supported submissions returned by the existing bounded SEC metadata checker. It selects the newest exact 6-K with the TSM financial-statements filename family and verifies one index and report. A verified recent window without a compatible candidate returns HTTP 200 with `status: unavailable` and `report: null`. A failed check, unverified or tied candidate, disabled capability or failed extraction returns HTTP 503. A concurrent request also returns HTTP 503 with `Retry-After: 1`.

One foreground acquisition at a time uses the shared SEC throttle and a six-second metadata deadline. The private assistant also keeps the last verified report in its private SEC cache. The filing-watch runtime checks for a newer quarterly exhibit in the background with a longer document deadline. A missing or unreadable upstream exhibit leaves the last verified report readable with its original filing and retrieval dates. The standalone owner server keeps its existing five-minute in-memory cache. This request uses no model, research or cost store. [Statement extraction rules](TSM-QUARTERLY-REPORT.md)

The private runtime also retains up to two earlier consolidated interim reports after its ordinary financial refresh. An available response can include these same report records in `quarter_history`. Financials plots each independently reported quarter and preserves its original 6-K exhibit link. Compare and the Earnings calendar use the exact exhibit for the current and prior-year EPS. Missing periods leave gaps and a failed acquisition leaves other verified periods available.

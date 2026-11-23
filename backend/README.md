# Local research API

The command below runs the **metadata development service**. The separate reviewed-research pilot is `python3 -m backend.pilot_api --database /absolute/path/to/existing.sqlite`; see [LOCAL-PILOT.md](../docs/LOCAL-PILOT.md). Operator inspection/publication is documented in [OPERATOR-WORKFLOW.md](../docs/OPERATOR-WORKFLOW.md). The bounded model adapter and durable budget ledger are implemented separately and are not called by reader refresh. Actual private model evaluations and their quality limits are recorded in [BUILD-STATUS](../docs/BUILD-STATUS.md); they are separate from reviewed public research.

Python 3.10+, standard library only. Run from the project root:

The optional private assistant is a **separate explicit entry point**: `python3 scripts/run_private_assistant.py --config /absolute/private/runtime.json`. Default is a configuration-only dry-run; only `--serve` starts the authenticated loopback service and durable worker. It requires existing initialized stores, a bounded authorized period, explicit source policies and server-side credentials. See [runtime assembly](../tasks/ASSISTANT-RUNTIME-20-RESULT.md), [curated layouts](../docs/CURATED-AUTO-RUNTIME.md) and the [closed question/research interface](../docs/PRIVATE-ASSISTANT-API.md). It does not change the metadata-service command below. Actual five-company inference/native-HTTP evidence and remaining device/UI limits are in the [live-loop checkpoint](../tasks/GPT-48-LIVE-ASSISTANT-LOOP.md).

Company screens can use an optional server-side [Alpaca IEX market connector](../docs/PRIVATE-MARKET-DATA.md) in the private assistant.

The optional private `analyst_data` runtime object accepts `provider: "financial_modeling_prep"`, a dedicated `key_env` and `private_display_permitted: true`. Enable it only with the provider's permission for the intended Kea display and a separate server-side key. The reader uses the provider's existing annual estimates and dated stock grades. Records are read on demand for an exact symbol and stay out of the public feed, historical SEC archive and model prompts. [Response contract](../docs/API-CONTRACT.md#private-company-analyst-data) · [FMP display terms](https://site.financialmodelingprep.com/terms-of-service)

The private TSMC quarterly reader can serve retained `tsm-quarter-report-v2.receipt` and `tsm-quarter-history-v2.receipt` files from the SEC cache directory. It can also read earlier revenue-only receipts. Install through `OwnerQuarterReport(sec, foreground_documents, receipt_dir=directory).prewarm(document_client=background_documents)`, using the same SEC throttle for both clients and the 75-second stream limit on the background client. Prewarm verifies the 6-K index and the exact consolidated exhibit. A cold reader serves the original filing and retrieval dates locally. The exact captured exhibit can add verified diluted EPS to a previously retained report with the same clocks and source hash.

The private owner reader can also restart independently of the AI allowance. Run `python3 -m backend.owner_api --database /absolute/private/research.sqlite3 --owner-inspection` with the existing `OWNER_RESEARCH_TOKEN` in the process environment. Behind an existing private TLS proxy, add `--https-origin https://your-exact-private-host` and bind to the proxy's loopback target port. This serves stored drafts without starting a worker, loading model credentials or opening the cost ledger. [Private pilot recovery](../docs/PRIVATE-TAILSCALE-PILOT.md#restart-the-reader-after-the-ai-allowance-ends).

```sh
python3 backend/research_api.py
```

The default is `http://127.0.0.1:8787`. Endpoints follow `docs/API-CONTRACT.md`:

- `GET /health`
- `GET /v1/companies`
- `GET /v1/feed?symbols=NVDA,MSFT&mode=demo`
- `GET /v1/feed?symbols=NVDA,MSFT&mode=live`

Demo is original fictional learning material, labeled on every card. Its reserved `example.invalid` links are intentionally not real external research sources. Selecting a real ticker does not make a fictional scenario about that company.

For live requests, explicitly set `SEC_USER_AGENT` to a descriptive operator name followed by **your real email address**. No contact identity is guessed or read from credentials. Only this named configuration environment variable is used. Demo and health work without it. Live errors return warnings and actual partial/empty results; they never substitute demo cards.

Live requests fetch official SEC submissions JSON for eleven curated symbols representing ten issuers. Supported notices are 8-K, 8-K/A, 10-Q, 10-Q/A, 10-K, 10-K/A, 20-F, 6-K, S-1, S-1/A, 424B4, FWP and 8-A12B, with at most three cards per selected issuer. GOOG and GOOGL retain their selected symbols but share one SEC issuer; a combined request shows each filing once under the first requested symbol and discloses that this is issuer-level coverage without share-class prices or performance. Catalog and notice coverage are described in [SOURCE-UNIVERSE.md](../docs/SOURCE-UNIVERSE.md). Each fact reports an exact metadata field. Evidence sources link to the original submissions JSON, with exact metadata field values as excerpts. A separate `filing_url` and a reading prompt link to the primary document and explicitly say its contents were not fetched; this unfetched document is not misrepresented as retrieved evidence. No company-specific bull/bear case is generated from metadata. Publication/acceptance and retrieval times stay separate. No older submissions archive is fetched, so this is not comprehensive company coverage.

This metadata-service entry point makes no model/LLM calls. Neither reader service supplies market prices, brokerage access, user accounts, server-side watchlist persistence, prediction-market connections, background polling or delivered alerts. `watch_next` is a reading prompt, not a running notification. This is a filing-feed foundation, **not a finished investment research engine**.

SEC request starts are throttled to at most one per second across this server's threads. Each metadata fetch has a five-second socket timeout and a 3,000,000-byte body limit. The separate operator primary-HTML adapter permits 16,000,000 raw bytes while still limiting normalized text to 3,000,000 Unicode code points; it does not widen this metadata endpoint or model/excerpt windows. The 5-minute cache preserves the original retrieval time; cache errors do not fabricate data. Invalid cache entries are discarded. Only the optional cache directory is written. Query values are bounded and restricted to supported symbols; no arbitrary URL is accepted. The server binds only to loopback. Production requires HTTPS, proper hosting, request limits and operational controls; do not expose this local server directly.

Run offline tests:

```sh
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

Tests use synthetic SEC-shaped fixtures and injected fetchers. They do not contact SEC or establish that live requests work on the current network. Cache throttle is per process; multiple production processes would need a shared upstream limiter.

## Separate operator research path

[Recent-filing selection](../docs/RECENT-FILING-SELECTION.md) resolves one or two exact filing IDs across one supported issuer’s recent-submissions arrays (at most 5,000 rows); it does not change the public feed’s three-item limit or load historical archives. [Literal source discovery](../docs/SOURCE-DISCOVERY.md) locates a bounded heading/phrase with exact normalized offsets and snapshot hashes before choosing a window. [Source preview](../docs/SOURCE-PREVIEW.md) inspects one selected primary window without a model. [Generation](../docs/GENERATE-RESEARCH.md) can add an explicit earlier source and/or operator-normalized `financial_context`; both comparative periods can cite one current filing. Typed figures and YoY arithmetic are validated before the existing single model attempt, then saved unpublished for separate substantive review. The [exact Microsoft readiness runbook](../tasks/GPT-08-OPERATOR-READINESS.md) records the earlier first-window/configuration stage; use current [BUILD-STATUS](../docs/BUILD-STATUS.md) for later private execution evidence and limitations. A private source-only inspection is not a generated/published research version or permission to display it.

The [three core jobs and connector inventory](../docs/CORE-JOBS-AND-CONNECTORS.md) distinguish current private research from daily source checks and saved-thesis follow-up. The [bounded SEC disclosure-check CLI/service](../docs/SEC-DISCLOSURE-CHECK-CONTRACT.md) now compares at most five companies against explicit metadata-ID baselines, retaining separate source/cache clocks. It defaults to dry-run; no new app execution endpoint, paid-provider connection or scheduler is enabled.

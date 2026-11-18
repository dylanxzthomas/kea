# Local research API

The command below runs the **metadata development service**. The separate reviewed-research pilot is `python3 -m backend.pilot_api --database /absolute/path/to/existing.sqlite`; see [LOCAL-PILOT.md](../docs/LOCAL-PILOT.md). Operator inspection/publication is documented in [OPERATOR-WORKFLOW.md](../docs/OPERATOR-WORKFLOW.md). The bounded model adapter and durable budget ledger are implemented separately and are not called by reader refresh. No live model or actual research-quality validation is claimed.

Python 3.10+, standard library only. Run from the project root:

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

Live requests fetch official SEC submissions JSON for the eight curated companies. Only 8-K, 8-K/A, 10-Q, 10-Q/A, 10-K and 10-K/A are included, with at most three cards per company. Each fact reports an exact metadata field. Evidence sources link to the original submissions JSON, with exact metadata field values as excerpts. A separate `filing_url` and a reading prompt link to the primary document and explicitly say its contents were not fetched; this unfetched document is not misrepresented as retrieved evidence. No company-specific bull/bear case is generated from metadata. Publication/acceptance and retrieval times stay separate. No older submissions archive is fetched, so this is not comprehensive company coverage.

This metadata-service entry point makes no model/LLM calls. Neither reader service supplies market prices, brokerage access, user accounts, server-side watchlist persistence, prediction-market connections, background polling or delivered alerts. `watch_next` is a reading prompt, not a running notification. This is a filing-feed foundation, **not a finished investment research engine**.

SEC request starts are throttled to at most one per second across this server's threads. Each fetch has a five-second socket timeout and a 3 MB body limit. The 5-minute cache preserves the original retrieval time; cache errors do not fabricate data. Invalid cache entries are discarded. Only the optional cache directory is written. Query values are bounded and restricted to supported symbols; no arbitrary URL is accepted. The server binds only to loopback. Production requires HTTPS, proper hosting, request limits and operational controls; do not expose this local server directly.

Run offline tests:

```sh
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

Tests use synthetic SEC-shaped fixtures and injected fetchers. They do not contact SEC or establish that live requests work on the current network. Cache throttle is per process; multiple production processes would need a shared upstream limiter.

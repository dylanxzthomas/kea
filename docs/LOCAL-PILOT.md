# Local reviewed-research pilot

This branch joins extracted SEC filing excerpts, immutable evidence/research, explicit operator review, durable local storage, and the existing native v1 reader. It does not establish a working hosted service, actual model quality, complete company research, or an App Store release.

## Run the reader

From this repository, against an already initialized pilot database:

```sh
python3 -m backend.pilot_api --database /absolute/path/to/pilot.sqlite --port 8787
```

The server opens a read-only connection per request, binds only to loopback, and exposes `/health`, `/v1/companies`, and `/v1/feed`. Choose connected mode in the native app for reviewed publications, or sample mode for explicitly fictional examples. A missing or incompatible database blocks startup; it is never created by a reader refresh. No account, provider key, review receipt or arbitrary URL is accepted by the reader API. Refresh never invokes AI or fetches sources.

The existing `python3 backend/research_api.py` remains a separate SEC filing-metadata development service. Its connected mode identifies filings, not analyzed documents. Do not mistake either local service for the deployed backend.

## Operator sequence

These are explicit Python interfaces, not a finished operator dashboard or authenticated remote API:

1. Acquire verified filing metadata and its primary document using `DocumentClient` with a real explicitly configured SEC operator contact. `extract_document` and `adapt_document` retain actual source identity, original clocks, raw hash, parser version, truncation and primary-only limitations.
2. Supply the documented source permissions and storage basis. The code does not grant redistribution/model rights. Keep `AdaptedEvidence.limitations` with `ResearchPacket.unknowns`; company identity is the verified zero-padded CIK.
3. Run `run_research` with an explicitly configured provider, execution limits and budget ledger. Unconfigured calls are blocked. The result remains `review_required`; successful quote/numeric checks do not establish semantic accuracy.
4. Save the immutable version using `PilotStore.save_version`. An authorized operator must inspect the original source, full output and qualifications, then supply an exact version/packet-bound `ReviewReceipt`. `PilotStore.publish` validates and stores that receipt transactionally. Never fabricate an approval to populate a feed.
5. The read-only server retrieves currently permitted publications and exports them through `export_brief`. It rejects wrong-company, expired, modified or synthetic/test outputs. Empty coverage stays empty; no fictional fallback appears in connected mode.

The v1 projection includes extractive source assertions, questions and optional neutral `analysis` claims from the same already reviewed immutable version. Each exported interpretation retains its evidence IDs and appends `Possible interpretation, not a forecast.`; the native section is labeled “Our analysis.” No bull/bear position is guessed. Deterministic calculations remain in the full research record and are omitted from this projection, with feed warnings. Summary and facts remain source quotations. This additive field makes reviewed reasoning available to the reader; it does not establish the accuracy or usefulness of an actual model run or complete company coverage.

Legacy payloads may omit `analysis` (equivalent to `[]`); explicit `null` is invalid. The contract caps analysis at 8 claims and 2000 Unicode code points per text including qualification, requires known unique evidence references, and forbids nonempty metadata-only analysis. If qualification would exceed the text bound, export fails without truncating the reviewed text or silently dropping that interpretation. Existing publications are revalidated at export, including review binding and current source permissions; no new approval is fabricated.

## Verified seam

`tests/test_pilot_roundtrip.py` runs a deliberately synthetic excerpt through extraction → evidence → injected provider → review-required version → persisted version → explicit test approval → reopened read-only database → native v1 payload validation, including a cited qualified analysis claim. Before approval the feed is empty. The synthetic record exists only in a temporary test directory and is never shipped as actual research. `contracts/fixtures/reviewed_analysis.json` is a separately labeled synthetic wire fixture, not a real publication. These are integration/contract tests, not live SEC/model calls or actual human review.

The API tests exercise the real HTTP handler with in-memory sockets, including absent generation/review routes and failure behavior. A network listener, physical phone and deployed HTTPS connection must be checked separately. Hosted PostgreSQL, worker leases, authentication, operational rate limits, production rights and App Store signing remain release work.

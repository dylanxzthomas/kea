# CLAUDE-82 — Follow listed companies and see new filings in Updates

Use this isolated branch only. Use included Claude Opus allowance only. Read AGENTS.md and the relevant listing, update and digest code first. Commit changed code and a short result file scoped to this task. No paid providers, deployment, signing or phone installs.

## Outcome

When I open a US-listed stock via Companies or Portfolio, I can follow its filings. A tap should tell me what server monitoring means and reflect its real saved status. Later I can open Updates and see the selected companies' checked filings, what triggered an item and the exact original filing. It should feel like a normal extension of Kea's existing reader, not a separate app.

## Scope and wire

Root owns every backend file. Yours are App/OwnerResearchAPIClient.swift, App/OwnerResearchStore.swift, App/OwnerResearchModels.swift, App/CompanyViews.swift around SECListingReader, and existing Updates/Digest view files as needed. Add focused native fixture tests. Avoid edits outside these controls. Do not generate fake news, analysis or notifications. Do not display private account information or data from sample mode in a connected view.

New optional authenticated GET `/owner/v1/listing-watch` with no query. A successful response is:
```json
{"schema_version":"sec-listing-watch-v1","results":[{"listing":{"symbol":"PLTR","cik":"0001321655","exchange":"Nasdaq","name":"Palantir Technologies Inc."},"followed_at":"2026-11-23T20:00:00Z","filings_retrieved_at":"2026-11-23T20:02:00Z","status":"watching","filings":[{"form":"8-K","accession":"0001321655-26-000064","filed_at":"2026-11-23","document_url":"https://www.sec.gov/Archives/edgar/data/1321655/000132165526000064/example.htm","notice_kind":"earnings_release"}]}]}
```
There are up to 20 exact listing rows, each up to 12 recent filing rows. Filings use existing SECListingDetailReceipt.Filing exactly, including optional notice_kind. Bind issuer and accession using listing.originalURL. Optional read 404 for old server. Validate schema, exact unique listing IDs, time order against now, supported forms, source links and accessions. A null retrieval means the first check is pending or failed and filings are empty. Status is starting (pending, no result yet), watching (verified at retrieved_at), unavailable (latest refresh could not verify; dated prior results may remain), or unconfirmed (listing no longer verified; dated prior results may remain). Never call the prior results fresh. first baseline is recent history; items with date only are not provably after the user's follow on that same calendar day.

POST `/owner/v1/listing-watch` with `{"symbol":"PLTR","cik":"0001321655","exchange":"Nasdaq","followed":true}` or false. Idempotent pair. It returns the whole updated receipt and never admits an AI job. Missing listing or old server 404, cap exceeded 409, failure 503. Store validates exact requested identity appears/disappears and session is unchanged. Keep existing fixture init source compatible using optional defaults. Older servers should not claim they started monitoring. Prevent stale tasks from revealing another session's watch or reversing a completed toggle. HTTP response can be up to existing owner response bound.

## UI

- Small Follow/Following control on listed company beside identity/About, alongside existing Finance, Compare and Filings. Do not interfere with curated watchlist. No auto-enrollment from opening this page, a sample, or connecting an account.
- In the connected Updates view place a clear existing-style entry to followed stock filings. Group by exact issuer and show latest useful filings with semantic label and date, row to open original, and a compact pending/error/prior check state. Tap row or company should preserve navigation and source context. Avoid repeating held filings within the same list if that UI already uses them. Show scope privately and keep no paid generation or notification changes.
- Prefer existing layouts and validated date/title/publisher components. Add at least tests for good receipt, stale/failure with prior records, wrong issuer URL, duplicate listing, row identity mismatch and old server. No screenshots of finances. If you use a simulator, use only the existing dedicated Kea simulator and do not change normal app data. Root will run the final combined simulator.

Report edited files, verification, commit, and anything unresolved. Do not stop for a routine implementation decision.

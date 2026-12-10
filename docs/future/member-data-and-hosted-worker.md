# Design: data for members and a hosted research worker

**Status:** proposed, not built. December 10, 2026.
**Why:** At launch, members get Kea's calls, memos, news and chat through Supabase. Everything else that makes a company page useful still lives behind the owner's Mac:
- prices and charts;
- most financial history beyond the bundled companies;
- filings, insider trades and earnings dates;
- brokerage linking.

The Mac is also the only research worker, so nothing new is researched while it sleeps. This design moves member-facing data and the research worker off the Mac.

## Goals

1. Members see a price, a chart and reported financials for any company Kea covers. Each comes from a source whose licence permits display.
2. New analyses run whether or not the Mac is awake.
3. The owner's private features keep working, and no inbound route to the Mac is needed.

## Design

| Piece | Today | Proposed |
|---|---|---|
| Daily prices and charts | Owner `market/*` (Alpaca IEX or personal-use Alpha Vantage) | A display-licensed end-of-day vendor. The worker writes `prices_daily` and a `quotes_latest` table in Supabase, readable by signed-in members. Intraday stays out of scope |
| Financial history | Bundled JSON for about a dozen companies; owner `financials` for the rest | The worker exports the same receipts (`OwnerFinancialHistory`) for every covered company into `company_financials` (JSON per company, versioned by `schemaVersion`). The app reads it like the bundled files |
| Filings and earnings dates | Owner routes | `company_filings` (latest 40 per company) and `company_calendar`, written by the worker from SEC and issuer pages |
| Research worker | `assistant_runtime` + analyst on the Mac, fed by the sync job | A container running `backend/analyst/pipeline` and the exporters. It drains `analysis_requests` directly with the service role, on a small cloud VM or container service with a persistent volume for the SEC cache |
| Brokerage for members | Not possible | SnapTrade commercial tier, one SnapTrade user per Kea user. A `brokerage-connect` Edge Function returns the portal link; the worker refreshes positions into `holdings` (RLS: own rows only). Read-only |

The app gains a `KeaCloudData` client alongside `KeaCloudAnalyst`. Existing views take the same models whatever the source, as they already do for the analyst desk.

## Migration

1. Stand up the worker with the analyst only. Run it in parallel with the Mac for a week; publish only from the Mac and compare the outputs.
2. Switch publishing to the worker. The Mac's sync job stops writing analyst tables.
3. Add prices, after the licence is signed.
4. Add financials, filings and calendar exports.
5. Brokerage for members, after the SnapTrade commercial agreement and a privacy review.

## Costs and decisions needed

- Price vendor and licence (about $300+ a month for display rights). [ANALYST-DATA-SOURCES.md](../ANALYST-DATA-SOURCES.md) compares options.
- Worker hosting (about $20–60 a month for a small VM with a disk).
- SnapTrade commercial pricing per connected user.
- Supabase plan limits on database size, once filings and financials for hundreds of companies are stored.

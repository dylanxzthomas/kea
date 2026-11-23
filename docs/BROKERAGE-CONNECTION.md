# Kea brokerage accounts

Kea’s **Linked accounts** view reads an optionally connected SnapTrade Personal account. It shows positions and balances grouped by brokerage account and lets the reader switch to an individual account. Manual portfolios and sample mode remain separate.

The first operator connects a supported brokerage from the SnapTrade Personal dashboard and selects read-only access. SnapTrade returns the holdings only after the operator has completed the provider's consent flow. Kea's server uses the Personal client ID and consumer key. Its iPhone client uses the existing Kea private session. Production multi-user enrollment will require separate per-user authorization and isolation. [SnapTrade Personal setup](https://docs.snaptrade.com/docs/personal-api-key)

## Private runtime

The optional manifest block names separate environment variables for server credentials.

```json
{
  "brokerage": {
    "provider": "snaptrade_personal",
    "client_id_env": "SNAPTRADE_CLIENT_ID",
    "consumer_key_env": "SNAPTRADE_CONSUMER_KEY"
  }
}
```

A server lacking this block or either credential returns `not_configured`. A linked read starts only when the reader opens Linked accounts. The adapter can make three types of signed reads: enumerate accounts, read one account's positions and read its balances. It caches successful results in memory for ten minutes to limit provider calls. A provider failure can affect one section without hiding the other sections or accounts. The backend uses the API’s canonical paths without the retired prefix and signs the exact transmitted query string. [Official request signing](https://docs.snaptrade.com/docs/request-signatures) · [SDK signing implementation](https://github.com/passiv/snaptrade-sdks/blob/master/sdks/python/snaptrade_client/request_after_hook.py)

## Account and freshness behavior

- The authenticated `GET /owner/v1/brokerage` returns a private, no-store response. It has no query parameters or mutation route. It returns an opaque account identifier and display name with mapped holdings and balances. Provider account numbers, provider account IDs, credentials, buying power, tax lots and transactions stay out of the response. Kea's models and source pipeline do not consume the data.
- Open, non-paper investment accounts are included. Matching stable institution and account identifiers let the server avoid counting a joint account twice. Distinct accounts remain separate even when they hold the same security.
- Stock, ADR and ETF coverage keeps the exact quantities, signed where applicable, and preserves missing cost basis as unavailable. Kea reports omitted or unsupported positions. Cash balances retain their reported currencies and amounts, including negative margin balances. No FX conversion is inferred.
- The portfolio retrieval time, the provider's holdings and balances clocks, and independent market quote time are separate. Null positions or cash mean unavailable for that account. Empty arrays mean the corresponding read succeeded without rows. Kea uses provider holdings timestamps when supplied and falls back to reported positions sync. Cash uses the provider's balances sync timestamp, when it is reported. Provider holding prices stay out of the quotes path. [Holdings schema](https://docs.snaptrade.com/reference/Account%20Information/AccountInformation_getAllAccountPositions) · [Account sync behavior](https://docs.snaptrade.com/docs/syncing)
- End-to-end provider activation needs a Personal key, provider consent for the specific brokerages and a live provider check. Existing production private configuration has brokerage reads disabled. Fixture checks cover the contract independently of live activation.

## Account value over time

The optional private history route reads one selected eligible account from SnapTrade's estimated balance-history endpoint. It is read only on request, keeps the provider's dated values and currency, and keeps gaps. Each update replaces the cached chart series. These values include cash and may move with deposits, withdrawals and other transfers. Kea labels the chart as estimated account value. SnapTrade lists the history endpoint as experimental and disabled by default. It does not run during an ordinary holdings read. [SnapTrade balance history](https://docs.snaptrade.com/reference/Experimental%20endpoints/AccountInformation_getAccountBalanceHistory)

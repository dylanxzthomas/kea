# Kea brokerage accounts

Kea’s **Linked accounts** view reads one optionally connected SnapTrade user. It shows positions and balances grouped by brokerage account and lets the reader switch to an individual account. Manual portfolios and sample mode remain separate.

The operator chooses a supported brokerage in Kea’s connection panel or connects it from the SnapTrade Personal dashboard. Kea explains the read-only data scope before opening the SnapTrade Connection Portal. Closing the chooser cancels the handoff. Selecting a brokerage opens the portal after the chooser closes. The portal requests read-only access and expires in five minutes. SnapTrade returns holdings after the operator completes its consent flow. Kea’s server supports Personal credentials or a Commercial key with one pre-registered user. Its iPhone client uses the existing Kea private session. Production multi-user enrollment requires separate per-user authorization and isolation. [SnapTrade Personal setup](https://docs.snaptrade.com/docs/personal-api-key) · [Commercial API guide](https://docs.snaptrade.com/docs/commercial-api-key)

Kea prioritizes Robinhood, Charles Schwab and Fidelity in the private connection chooser. SnapTrade documents support for reading account data from all three. The private backend verifies the configured key’s actual broker permissions before offering a direct connection. Fidelity holdings can be up to 24 hours behind even after a refresh. Schwab includes money market funds in cash, and some Schwab holdings arrive without a usable cost basis. The iPhone shows provider holdings dates separately from stock quote times. [Robinhood coverage](https://snaptrade.com/brokerage-integrations/robinhood-api) · [Schwab read-only coverage](https://support.snaptrade.com/Schwab-Read-Only-4a4feaa69a1c831b9dda0190145c6dd9) · [Fidelity sync notes](https://support.snaptrade.com/Fidelity-ad8feaa69a1c83eca04301cfac6e5071)

## Account privacy

A read-only connection exposes positions, balances, available history and recent transactions to SnapTrade and to the private Kea service when those views are opened. Kea does not collect brokerage usernames or passwords. The Personal API key can read data from the brokerages linked to the corresponding SnapTrade account. Enable two-factor authentication for that account and store the key on the private server. Revoke an unwanted brokerage connection in the SnapTrade dashboard and rotate a Personal key if it may have been exposed. [SnapTrade Personal key setup](https://docs.snaptrade.com/docs/personal-api-key) · [Connection management](https://docs.snaptrade.com/docs/connections)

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

For a Commercial key, set `provider` to `snaptrade_commercial` and add `user_id_env` and `user_secret_env` to the same block. They refer to dedicated server-side variables for one registered SnapTrade user. Register that user explicitly, then store its returned secret privately. The server verifies the exact configured identity when signing account reads and the read-only portal request. Launching Kea and opening Portfolio never register a user. [SnapTrade user registration](https://docs.snaptrade.com/reference/Authentication/Authentication_registerSnapTradeUser)

A server lacking this block or any required credential returns `not_configured`. A linked read starts only when the reader opens Linked accounts. The adapter signs requests to enumerate accounts, read positions and cash, fetch requested value history, and open the read-only connection portal. It caches successful reads with accounts in memory for up to ten minutes. Empty reads expire after 15 seconds so accounts added in the Personal dashboard can appear promptly. A shorter cache also applies while a Kea portal link may be active. A provider failure can affect one section without hiding the other sections or accounts. The backend uses the API’s current paths and signs the exact transmitted query string and request content. [Official request signing](https://docs.snaptrade.com/docs/request-signatures) · [SDK signing implementation](https://github.com/passiv/snaptrade-sdks/blob/master/sdks/python/snaptrade_client/request_after_hook.py)

## Account and freshness behavior

Portfolio home shows value history for the current account selection as soon as the provider makes it available. The chart keeps currencies separate and combines account estimates only on dates shared by the included accounts. Source and coverage appear with the graph. Below it, current positions and cash keep their separate sync times.

SnapTrade supports read-only connection for Robinhood, Fidelity and Charles Schwab. Its commercial access guide lists approval for Fidelity and Schwab. Personal keys use the broker choices offered in the Personal dashboard. Which holdings can refresh on request depends on the provider plan and institution. Daily plans return the last synced holdings. The estimate of historical total account value is a separate opt-in feature with up to one year of dated records. [Broker access](https://docs.snaptrade.com/docs/broker-access-guide) · [Data freshness](https://docs.snaptrade.com/docs/realtime-data) · [Value history](https://docs.snaptrade.com/reference/Account%20Information/AccountInformation_getAccountBalanceHistory)

- The authenticated `GET /owner/v1/brokerage` returns a private, no-store response. It has no query parameters. It returns an opaque account identifier and display name with mapped holdings and balances. Provider account numbers, provider account IDs, credentials, buying power, tax lots and transactions stay out of the response. Kea's models and source pipeline do not consume the data.
- An explicit authenticated `POST /owner/v1/brokerage-connect` opens the provider's website. The app supplies no login details or permissions. The link is short-lived and kept out of logs and persistent storage. Complete brokerage consent in SnapTrade, then return to Kea and refresh accounts. [SnapTrade Connection Portal guide](https://docs.snaptrade.com/docs/implement-connection-portal)
- Open, non-paper investment accounts are included. Matching stable institution and account identifiers let the server avoid counting a joint account twice. Distinct accounts remain separate even when they hold the same security.
- Stock, ADR and ETF coverage keeps the exact quantities, signed where applicable, and preserves missing cost basis as unavailable. Kea reports omitted or unsupported positions. Cash balances retain their reported currencies and amounts, including negative margin balances. No FX conversion is inferred.
- The portfolio retrieval time, the provider's holdings and balances clocks, and independent market quote time are separate. Null positions or cash mean unavailable for that account. Empty arrays mean the corresponding read succeeded without rows. Kea uses provider holdings timestamps when supplied and falls back to reported positions sync. Cash uses the provider's balances sync timestamp, when it is reported. Provider holding prices stay out of the quotes path. [Holdings schema](https://docs.snaptrade.com/reference/Account%20Information/AccountInformation_getAllAccountPositions) · [Account sync behavior](https://docs.snaptrade.com/docs/syncing)
- End-to-end provider activation needs the configured key, provider consent for the specific brokerages and a live provider check. Fixture checks cover the contract independently of live activation.

## Account value over time

The optional private history route reads one selected eligible account from SnapTrade's estimated balance-history endpoint. It is read only on request, keeps the provider's dated values and currency, and keeps gaps. Each update replaces the cached chart series. These values include cash and may move with deposits, withdrawals and other transfers. Kea labels the chart as estimated account value. SnapTrade lists the history endpoint as experimental and disabled by default. It does not run during an ordinary holdings read. [SnapTrade balance history](https://docs.snaptrade.com/reference/Experimental%20endpoints/AccountInformation_getAccountBalanceHistory)

Activity is a separate on-demand read. Kea sends the selected opaque account through `GET /owner/v1/brokerage-activity?account=…` on its private service and resolves it to the eligible provider account. The service reads one page of the newest 100 transactions from the past 90 days and indicates when the provider reports more. Transaction dates, currencies and signed amounts remain as reported. A missing date or amount stays unavailable. The response omits raw provider identifiers and transaction descriptions. Activity is held briefly in service memory and stays outside the research and model paths. SnapTrade refreshes its daily activity data on a brokerage-dependent schedule. [SnapTrade account activities](https://docs.snaptrade.com/reference/Account%20Information/AccountInformation_getAccountActivities)

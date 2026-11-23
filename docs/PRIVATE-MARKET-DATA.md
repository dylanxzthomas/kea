# Private company prices

Kea’s private company chart can use Alpaca Basic’s individual Market Data API. Its stock feed covers IEX alone. The quote shows the time of the last available trade, so a closed market or an inactive ticker can leave an older timestamp. [Alpaca Market Data plans](https://docs.alpaca.markets/us/docs/about-market-data-api) · [IEX and SIP coverage](https://docs.alpaca.markets/us/docs/market-data-faq)

Enable this feed for a private owner using their authorized Alpaca Market Data credentials. Alpaca’s terms restrict redistribution and commercial exploitation. Any app-wide release of market data requires rights covering its display and audience. This implementation makes authenticated read-only requests to the data API and retains prices only in short-lived server memory. [Alpaca customer agreement](https://files.alpaca.markets/disclosures/library/AcctAppMarginAndCustAgmt.pdf)

Add this optional object to the private assistant runtime manifest, and set the named credential variables in the private server’s process environment.

```json
{
  "market_data": {
    "provider": "alpaca_iex",
    "key_id_env": "KEA_ALPACA_KEY_ID",
    "secret_key_env": "KEA_ALPACA_SECRET_KEY"
  }
}
```

The keys stay server-side. The normal configuration dry-run validates the object and environment names without loading values or making a market data request. An absent object or unusable keys leave company screens in the unconfigured state. Kea’s research and financials remain readable.

## Owner API

`GET /owner/v1/market/{ticker}?range=1D` uses the private owner bearer session. Tickers come from the curated catalog. GOOG and GOOGL keep separate share-class prices, and TSM represents the US-listed ADR. ANT’s chart starts at its November 19, 2026 listing. [Anthropic IPO closing announcement](https://www.anthropic.com/news/ipo-close)

The response object has these fields.

| Field | Value |
|---|---|
| `ticker`, `currency`, `range` | Exact ticker, `USD`, and requested range |
| `status` | `available` if either a trade or bars is returned, `not_configured` without an active connector, or `unavailable` if a configured feed returns neither |
| `feed` | `Alpaca IEX` when configured, otherwise null |
| `as_of`, `price` | Last reported trade UTC timestamp and USD price, or null |
| `change`, `change_percent` | Arithmetic change and percentage from the unadjusted prior daily bar close on the same feed, when the daily bar and latest trade are aligned. These may differ from consolidated prices and may reflect corporate actions. |
| `session` | Null. The current connector does not infer an open market or session from a timestamp. |
| `points` | Ordered `{time, price}` entries for split-adjusted bar closes, with provider bar start times in UTC. Empty when no valid chart arrives. |

`1D` shows the latest observed exchange-local trading date and uses five-minute bars. The other charts are trailing windows: 7 days at 30-minute intervals for `1W`, then daily bars over 30, 90 and 365 days. Nontrading intervals and unobserved bars are not filled. The quote and chart are independently optional, and may end at different times. [Alpaca snapshots](https://docs.alpaca.markets/us/reference/stocksnapshots-1) · [Alpaca historical bars](https://docs.alpaca.markets/us/reference/stockbarsingle-1)

On a company price chart, **Compare with SPY** plots the stock and the State Street S&P 500 ETF against the first common bar close. Both lines use matching bar timestamps, the same feed, the same currency and the selected range. Scrubbing shows both percentage changes at a shared timestamp. The calculation uses split-adjusted price change and excludes dividends. The sample shows fictional prices for both lines. Live mode keeps the compact empty state if the quote connection is absent. [State Street SPY fund facts](https://www.ssga.com/us/en/institutional/etfs/state-street-spdr-sp-500-etf-trust-spy) · [Alpaca split-adjusted historical bars](https://docs.alpaca.markets/us/reference/stockbars)

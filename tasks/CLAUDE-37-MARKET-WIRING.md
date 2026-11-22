# Wire the chart to Kea's market read and verify the no-feed state

Continue CLAUDE-36 on `claude/kea-company-market-36`. Use included Claude allowance only. The user chose the compact market-data-unavailable state now. Do not connect a provider, sign into an account or spend on a data subscription. The chart should be ready when a feed is authorized.

## Confirmed API

`GET /owner/v1/market/{symbol}?range=1D|1W|1M|3M|1Y` is the ordinary private owner HTTPS origin and bearer authorization. Same client and trust as Financials. `ticker` is the exact uppercase symbol requested, currency is USD for the U.S. instrument, including TSM ADS. Successful responses use HTTP 200 with `status` equal to `available`, `unavailable`, or `not_configured`. No reason field. Transport and access errors are already handled by the existing private read client. `feed` is `Alpaca IEX` when configured, null in `not_configured`. `session` is null in v1, so never infer market state from it.

`price`, `change`, `change_percent` and point prices are JSON numbers. 1.25 means 1.25%. *The change is always the latest trade versus its prior daily close, independent of selected chart range.* Label it “vs. previous close”; do not use “1M” near percentage. `as_of` is last trade time as UTC ISO-8601 or null when there is no quote. A valid history-only response has null quote fields. `points` are UTC ISO-8601, ascending, unique, 0–650. Do not assume which sessions appear. A bar close is historical, split-adjusted data with its own time. Preserve chart date and genuine last-trade timestamp separately.

Examples below are authored fixture numbers only.
```json
{"ticker":"NVDA","currency":"USD","range":"1M","status":"available","feed":"Alpaca IEX","as_of":"2026-11-20T20:59:11Z","session":null,"price":125.5,"change":1.25,"change_percent":1.006,"points":[{"time":"2026-11-19T05:00:00Z","price":124.25},{"time":"2026-11-20T05:00:00Z","price":125.37}]}
{"ticker":"AAPL","currency":"USD","range":"1M","status":"not_configured","feed":null,"as_of":null,"session":null,"price":null,"change":null,"change_percent":null,"points":[]}
```

Implement the native client/store and UI wiring, allow null and history-only fields, and keep the unavailable state a compact line with a next action. Exact ticker/range response checks, cancellation/ignore across session switches, no retained price from other sessions. Avoid manually reading the private key/token or requiring a market credential. Test your existing chart fixture enhanced with these two states. Keep other app screens working. Own App/CompanyMarket*.swift and small new client/store/environment hooks; Root owns shared About, company navigation integration and Updates. Report commit and keep QA going through 7 PM Mexico City.

Reference for details: /Users/dylanszeto/Projects/kea-development/docs/PRIVATE-MARKET-DATA.md

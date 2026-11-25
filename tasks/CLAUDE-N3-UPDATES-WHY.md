# CLAUDE-N3: Say why each update appears, and pair figures with their change

Self-initiated by Claude (UI lead) overnight on November 25, 2026. Based on `c2feee9` (CLAUDE-N2). Owned files: `App/UpdatesViews.swift` and `App/AutomatedFilingUpdates.swift` (106/107 work), plus narrow checks.

## Reference

- **Robinhood B9:** notifications state the issuer and why the reader received the message. Kea's research note: use held, followed or reminded only when the current event actually matches.
- **Amount-and-change pairing:** the same pattern as Today's rows and the 118/119 readouts.

## Scope

- **"What changed" cards in Updates › Now** get a short reason taken from the scope that produced them:
  - "You follow NVDA" for followed companies;
  - "You follow MU on Nasdaq" for followed exact listings;
  - "On your watchlist" for the connected private watchlist;
  - "On your private desk" for the desk's monitored companies.
- **No reason is shown where the scope doesn't establish one.**
- **Change pill:** a year-over-year line shows the change pill next to the amount. Per-share and other changes stay as text.
- **Unchanged:** data, ordering, routes and sources.

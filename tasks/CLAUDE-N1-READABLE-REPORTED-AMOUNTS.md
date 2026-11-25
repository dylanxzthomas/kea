# CLAUDE-N1: Readable amounts when a release doesn't state its currency

Self-initiated by Claude (UI lead) overnight on November 25, 2026, from the user's instruction to keep improving Kea against the Robinhood screenshots and the Cosmos board. Based on `79f237c` (CLAUDE-118). Presentation only.

## Problem (observed in the simulator on `79f237c`)

When an earnings-release receipt did not prove a currency (`VerifiedRevenue.currency == nil`, which is correct and must stay), Kea printed the figure in its least readable form, in Kea's most prominent places:
- Updates › Now lead card: "115,844 million (reported)" in 38-point type;
- Today › Followed companies, NVIDIA row: "115,844 million (as reported)";
- connected Updates release lead: "94,930 reported millions".

Every currency-bearing figure next to it reads "USD 127.58B". Robinhood's A2 and A9 screenshots make the point: figures must be scannable at a glance.

## Rule

- **Currency proven:** "USD 115.84B", unchanged.
- **Currency not proven:** "115.84B reported". It is the same amount, scaled for reading the way currency figures already are, and still marked as the filing's own unlabeled amount. No currency is added.
- **Large figures:** the number renders large and "reported" renders as a small qualifier.

Earnings calendar and earnings call views already use "…M reported" and are Codex's. They are left alone and noted for root.

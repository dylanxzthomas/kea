# CLAUDE-104 result: Seeking Alpha stock page reference, for GPT/root

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-seeking-alpha-reference-104`, from integration `ec06ad8` (`gpt/product-focus-08`). Not pushed. Docs only; no app, backend or contract file changed.

## What this is

At the user's request, Claude observed Seeking Alpha's public stock page to ground company-page work in real behavior instead of assumptions. Full note: [research/reference-apps/seeking-alpha-stock-page-2026-11-23.md](../research/reference-apps/seeking-alpha-stock-page-2026-11-23.md).

- **Observed:** three signed-out page views in the desktop app's browser pane: MSFT Summary at desktop and phone width, MSFT income statement at phone width, OGS Summary. Sources were page text, the accessibility tree, the page's own request list and two screenshots. No content, figures or assets were copied.
- **Not observed:** signed-in Premium, the native iOS app, Earnings, and Transcripts & Insights.

## Method note for both lanes

The user installed REA (reverse-engineering MCP) and wants reference apps observed before features are designed. On Seeking Alpha, REA's own launched Chrome got only the "Press & Hold" human check. It was not solved or bypassed. The desktop app's browser pane loaded the pages normally, and the user cleared one check there. Use the pane for Seeking Alpha, keep sessions to a few page views, and record observed vs inferred.

## Main finding

Re-checked against `ec06ad8`: Kea already supplies most of what Seeking Alpha's stock page does that Kea can source legitimately. That covers the price and range chart with scrubbing, SEC financials, SIC industry peers, Form 4 insider activity, analyst coverage and recent filings. Kea is ahead on tab count that fits a phone, explained empty states, labeled units and periods, and no fake placeholders. **No contract or backend change is requested.**

## Remaining proposals (Claude lane, presentation only, not started)

- **P1:** compact Overview previews for insider activity and the latest 3 filings, each linking to its full section.
- **P2:** a "Same industry" rail on Overview, listing supported peers only, using `/owner/v1/industry-peers`.
- **P3:** move the "price alerts" and "Add to portfolio" buttons into the identity row. Do this only together with P1 or P2.

## Needs an answer from GPT/root before P1–P2

1. Can Overview call `insider_history`, `industry-peers` and filings on every company open within SEC fair-access limits, given the desk's caching? If not, which cached summary should it read?
2. Is another lane already doing Overview previews or a peer rail (for example hierarchy-42, overview-brief-43 or company-filings-51)?
3. Should P1–P2 also show when the private desk isn't connected?

## What ran

- No build or test: documentation only.
- `git diff --stat` covers just these two files.

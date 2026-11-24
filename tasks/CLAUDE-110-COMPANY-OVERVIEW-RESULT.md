# CLAUDE-110 result: Company Overview design

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-company-overview-lead-110`, from `ed77cdc`. Not pushed. No provider change, paid call, install or publication.

**This branch also carries CLAUDE-111** (Companies Explore cards and quote pills, plus the shared `KeaComponents.swift`), cherry-picked as `7f987cc` and `22e3b14` so the shared glance card is added once. Integrating 110 covers 111.

Changed for 110: `App/CompanyViews.swift` (the hub's identity and Overview only), `App/CompanyMarketViews.swift` and `App/CompanyLatestReportView.swift`. Preserved:
- the Financials statement-search routes and the chart's filing markers and links;
- report attribution (`IncludedSECSourceLabel`, SEC links);
- watchlist state, the company switcher, the remembered range, and the selected section on switch.

## Reference decisions

- **Robinhood stock page (public, `ev_e48d…`) and Set A1:** identity, then price and session change, then the chart, with the range control directly under it.
- **Cosmos board:** one thin hero figure per surface, glowing chart lines, the brand field, and bento cards.
- **Kea's own rules:** a verified reported result leads when there is no price, and no second large number competes with the lead.

## What changed

Before (`00-before-nvda.png`, `00-before-ant.png`): the reported card and the price were both large figures, one above the other. The range control sat below a text line. The business sentence sat under the chart. Price alerts and Add to portfolio were stacked pill buttons. Without a price, the screen opened on "No 1 month price".

1. **Identity answers "what is this company".** The profile's one sentence and "How it makes money" (which scrolls to About) now sit under the name, on Overview only.
2. **One lead, chosen from real state.**
   - `CompanyMarketSection` reports whether a genuine price is showing (`onPriced`). It reports only definite answers: no feed means no, and loading is never reported.
   - When a price shows, the price hero and chart lead and the verified report becomes a compact card (`CompanyLatestReportSection(lead: false)`: title3 figure, quiet surface).
   - Otherwise the report leads on the shared brand field with one Light figure (`@ScaledMetric` 48).
   - The market section keeps one structural position, so a price arriving never rebuilds it. An earlier version flipped back and forth for exactly that reason, and it was caught in the simulator.
3. **Chart:**
   - The range control now sits directly under the line (`MarketPriceChart(ranges:)`). Chart change, filings on the chart, and the source/session line follow.
   - A soft 9 pt halo series under the line and a slightly stronger area gradient add the board's glow. They are decoration only; scrub, VoiceOver stepping, SPY comparison and the markers are unchanged.
4. **Next steps as glance cards** (shared `KeaGlanceCard`): Financials, Price alerts, Add to portfolio (when applicable) and Compare, which opens the existing comparison desk. These replace the stacked pills; routes and identifiers are kept (`company.priceAlerts` added).

## What ran

- **iPhone source typecheck:** zero errors or warnings.
- **Native checks:** `check_company_latest_report`, `check_owner_market` and `check_sec_listing_market` passed.
  - `check_company_market.py` **fails on `ed77cdc` as well**, with the same "cannot find type 'ResearchCompany'" errors. Root's `13e10dc` made `CompanyMarket.swift` reference owner types while the check still compiles that file alone. It needs `SOURCES`; this branch doesn't change that file.
- **Simulator UI-test taps: passed.** These ran in a scratch copy with a temporary `KeaUITests` target, on my own "Fable13 iPhone 17". The authored feed had deterministic 1M/1D/1W/3M/1Y series for NVDA, TSM, AAPL and GOOG, no price for ANT, and the NVDA Q3 release in the filing watch.
  - **NVDA with quote:**
    - the chart sits at y = 452 on the first screen;
    - price "$183.09, up +$4.20 (+2.35%) versus previous close";
    - compact report card below, then all four action cards;
    - the scrub gesture stays on the page.
  - **Chart filing round trip:** "Filings on this chart" → "Earnings release · Nov 19, 2026" opened the in-app SEC browser, and the page returned to Overview. The page itself rendered black in the simulator, as in 107; the link component is unchanged.
  - **Switch between two companies** (previous run): NVDA with Financials selected → TSM opened with Financials still selected. In the final run the switcher menu didn't open after the browser sheet, so the earlier run's evidence is what's reported here.
  - **No price:** NVDA without a feed led with the reported revenue on the brand field. Anthropic showed its sentence, the price state, Reported financials and the cards.
  - **Also checked:** light mode and Accessibility Large.
- **Not run:** a live quote provider, VoiceOver, a physical iPhone, a Release build, and a page load for the SEC link.

# Kea: brand and UX

Current direction, November 25, 2026. **Kea** uses the ultramarine field, feather-cut mark, and custom lowercase wordmark across the iPhone app, project, and support site. The [brand kit](../brand/README.md) defines the mark, wordmark, colors and exports. The Cosmos finance board guides the native interface, typography and motion. [Cosmos finance board](https://www.cosmos.so/dylanszeto/finance-app)

## Reference translation

**The user's four exact elements now take priority for financial hierarchy and number behavior:** [464361182](https://www.cosmos.so/e/464361182), [1567299416](https://www.cosmos.so/e/1567299416), [307229196](https://www.cosmos.so/e/307229196), [1905780437](https://www.cosmos.so/e/1905780437). All four linked media were acquired and visually inspected. [NUMBER-MOTION-REFERENCES.md](NUMBER-MOTION-REFERENCES.md) distinguishes measured video observations from the three still compositions and defines acceptance. Large, light, anchored numerals and quiet adjacent context guide the native adaptation. Exact financial strings remain authoritative; first mount, changed period/unit/basis/version and Reduce Motion render final values immediately. Genuine same-context changes may use one finite native glyph transition. No fabricated count-up or price activity is introduced. Actual Claude owns callsite hierarchy/runtime QA; the shared component is reviewed separately.

Reference: https://www.cosmos.so/dylanszeto/finance-app . GPT directly inspected the collection and the first Ozenua element https://www.cosmos.so/e/1218246292 in this refinement. Its dominant patterns are restrained black/white surfaces, clean sans-serif text, compact financial hierarchy and selective accents. The white metric composition and dark stock-list examples informed spacing and contrast; price charts and portfolio balances do not justify inventing data in this research app. No reference artwork/assets were copied.

Use the finance board to guide new native Kea screens. In Portfolio, carry its large anchored numerals and quiet secondary text into the selected account’s value, then place the first actionable disclosure close to it. Keep the same Kea surfaces, typography and motion policy as the reader. [Cosmos finance board](https://www.cosmos.so/dylanszeto/finance-app)

The 20 Robinhood screenshots supplied by Dylan show an account figure close to the holdings it summarizes, stock rows that align identity and shares separately from values, and a row of range controls next to the chart. Kea’s manual holdings follow the account figure immediately, and a linked account’s value history is near its headline. The full holding row opens research when the security is known. Its separate details control opens shares, cost and quote attribution. Values and their basis stay together and stack at accessibility text sizes. Account history uses the chosen report date and an exact value during scrubbing. The screenshots establish placement and hierarchy. Robinhood’s public guide documents the touch-scrubbing behavior. [Robinhood stock-detail guide](https://robinhood.com/us/en/support/articles/viewing-stock-detail-pages/) · [Robinhood chart guide](https://robinhood.com/us/en/support/articles/using-candlestick-charts/)

The watchlist table and Markets shots put a short set of controls above a consistent, aligned reading order. Kea’s screener uses that placement for the ranking metric, presets, period and industry. Its rows pair a Geist ticker with a right-aligned figure and report date. The active threshold count stays visible, with thresholds editable in a Kea side panel. The ranking method and original statements can open from the result list.

On November 24, REA confirmed the Stocks & ETFs section in Robinhood’s public Investing tools guide. The guide places per-holding value controls under Investing. The 20 iPhone screenshots show the screen hierarchy and grouping separately. [Robinhood Investing tools](https://robinhood.com/us/en/support/articles/investing-tools/)

Featured surfaces use the shared blue spectral field and one light-weight lead figure or finding. Deep ultramarine spreads in from the trailing edge into a near-black field. A smaller icy highlight gives the edge depth. The updated references show this treatment on primary cards beside quiet reading surfaces. Kea uses a still reflection at the top of Portfolio and Company Overview, and concentrates the color behind featured research, earnings and Updates. Holdings, statement rows, chart axes and sources use solid reading surfaces. Data colors carry their usual meaning. Featured cards drift slowly behind stable content, hold still with Reduce Motion and stop updating outside the active screen. [Cosmos color reference](https://www.cosmos.so/e/1576300471) · [SwiftUI animation scheduling](https://developer.apple.com/documentation/swiftui/timelineschedule/animation(minimuminterval:paused:))

The November 25 stock-chart reference informs the headline layout. Place the signed currency and percentage move beside the large price when it fits, with the comparison basis below. At larger text sizes the move can wrap below the price. Keep the existing stock and portfolio plot styling. On the stock chart, tapping or scrubbing shows the selected price and time with its change from the first observed point in the range. Latest restores the current reading and its comparison with the previous close when available.

The spectral field has a specific job. Use it for the lead dated value and plot on Portfolio, the main reported figure on a research screen, or the featured finding in a filing brief. The figure or finding should answer the first question on that screen and sit beside its date and source. Use solid surfaces for setup, no-data states, navigation, event previews, source lists and secondary figures. The trailing-edge panel uses solid canvas with a Geist header so the work inside it sets the hierarchy.

The featured field can fade in once as a card appears, then stays steady. With Reduce Motion enabled it appears at full intensity immediately. The field keeps its light at the trailing edge so that readers can follow values and source labels while the screen is still.

## Visual system

| Role | Light | Dark |
|---|---|---|
| Canvas | #F6F8FC | #0B0C0F |
| Surface | #EDF1F8 | #151821 |
| Primary text and primary action | #10121A | #F1F3F8 |
| Secondary text | #515B6F | #A5ACBC |
| Source focus | #263FBA | #A5BAFF |
| Sample text | #45454A | #C2C2C7 |
| Currency gain | #09614B | #59D69A |
| Percentage gain | #3A6122 | #9DDA76 |
| Currency loss | #9D2544 | #F3798F |
| Percentage loss | #A1362B | #FD9B87 |

The native launch screen fills the display with the ultramarine field and centers the ice-white mark while iOS starts Kea. Welcome uses the same artwork and leads to private research. Today shows a progress indicator when its feed is checking. Sources and figures use flat light or dark reading surfaces.

Primary actions remain monochrome. Source links use blue and caution keeps its contextual treatment. Fictional status is textual. Dark is the initial appearance, with Light and Match system available.

Currency gains use emerald and losses use a cool red. Percentage and percentage-point changes use leaf green for increases and warm red for decreases. The shading is quieter under 1%, stronger at 5% and above, and uses the middle shade in between. Use the same thresholds for percentage points. A currency move uses its linked percentage for intensity when Kea has a valid baseline, including the opening balance for change after funding and the prior reported revenue for a segment change. Otherwise it uses the middle shade in its currency hue. Pair both changes beside the headline value when they share a baseline. Match the signed dollar figure to its single-series plot or revenue contribution bar. Use the same hues in Company Overview, company previews, earnings comparisons, filing cards and ranked screener results. Prices, balances, margin levels, holdings weights, peer identities, comparison periods and zero changes stay neutral. Keep signed text and units visible. Blue marks focus or Kea branding.

The Portfolio breakdown since the previous close pairs dollar and percentage changes for covered stocks. Percentages use the prior value of those same positions, including the absolute value of short positions. Changes between imported holdings reports use the holding’s value in the earlier report.

Today’s ranked market moves pair the quoted amount and rate since the previous close. The heatmap keeps the rate alone so tiles share one scale. The quarterly revenue growth comparison colors each period’s rate independently and pairs the signed revenue amount and rate for the selected quarter.

Financial-history charts pair the signed amount and year-over-year rate from the same verified fiscal-period comparison. Portfolio history uses the displayed comparison for its active point and headline, including the previous report in the imported history reader. Prior imported points stay neutral.

The linked-account unrealized change uses the gross cost basis of the same holdings that contribute to the dollar figure. Long and short cost bases add by magnitude, in separate currency groups. Show the percentage only with a usable cost basis. Saved valuation cases show signed outcome differences against the same currency and share basis. For enterprise values and per-share estimates, a positive reference value permits a paired percentage.

Expanded earnings results, filing previews, filing notifications, Portfolio briefings, verified changes in estimates and guidance comparisons pair the amount and the rate when the prior value is positive and the units match. Segment movement uses the prior revenue of that segment. The portfolio funding explanation uses the opening balance for the remaining balance change. Deposits and withdrawals stay as amounts so they read as cash movements.

Linked Portfolio opens with Kea’s wordmark and one balance above a screen-width chart. The range controls and reported cash sit just below it. Scrubbing shows the selected date and change with the bold part of the line ending at that date. The full history view keeps axes and detailed sources. Kea shows a matching latest balance once, chart dates use UTC, and account sync time is shown in the local zone.

Geist is Kea’s typeface throughout the app. Use `.font(.kea(...))` for body text and controls, `.display(...)` for headings, and the Light cut for large figures. Data text uses Geist with tabular figures and a plain zero. Use `.mono(...)` for tickers, figures, accessions and short labels. Text scales with Dynamic Type. Kea bundles four upright Geist faces and their license. Use `.keaFluidField()` for featured surfaces. [Geist release](https://github.com/vercel/geist-font/releases/tag/v1.9.2)

## First-use and reading flow

One welcome → explicitly fictional sample brief → evidence inspection. Company selection and a connected service are optional setup. No signup, payment or permission prompt is added before that first read. A paid offer requires continuing useful research and explicit paid/free/renewal terms later; no paywall exists now.

Today uses flat company/research rows and pinned text tabs. Company home has Overview, Research, Financials and Sources tabs; large figures appear only for actual supported values or explicitly fictional learning examples. The reader provides source access beside its lead; exact source tokens require an actual text match. Source statements, interpretations and uncertainty stay distinct. Saved snapshots preserve their own content; reading anchors support return.

Empty/failure states offer a next action such as retry, Saved, Companies or original filings; they never fabricate an update or substitute samples for live data. Offline help explains dates, evidence and reading-data controls. Dynamic Type, VoiceOver labels, contrast and motion behavior remain requirements.

## Validation state

Claude Opus verified the updated Geist data text in the Apple, NVIDIA and Anthropic statement views. The simulator checked light appearance and Accessibility Large. The data text inherits the same font throughout the app. The updated typography awaits a physical iPhone check. [Statement walkthrough](../tasks/CLAUDE-116-FINANCIAL-STATEMENTS-RESULT.md)


## Native interaction refinement, November 18

Claude's motion pass uses original SwiftUI interactions and system symbols: restrained press feedback, follow/save symbol replacement, haptic/accessible acknowledgment, selected-tab continuity, disclosures and honest loading states. No external animation SDK or reference-board artwork was added. [Apple's motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion) calls for purposeful, brief, optional feedback; [SF Symbols](https://developer.apple.com/sf-symbols/) supplies platform-integrated symbols, with deployment availability checked against iOS 17 rather than assuming the latest symbols exist everywhere.

Root review corrected generic Reduce Motion transactions to use no interpolation: changing an easing curve alone does not remove scrolling/rotation. Press scaling is also off. Actual motion, haptics and accessibility settings still need physical-device/runtime review. Preserve standard NavigationStack back-swipe behavior. Independent animation runtime licensing would not itself grant rights to community assets; no downloaded asset was adopted.

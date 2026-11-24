# CLAUDE-107 result: Updates · the first useful change

Actual Claude Opus 5.5, November 24, 2026, included allowance only. Branch `claude/kea-updates-now-feature-107`, from `5eb2b2b`. Not pushed. No paid call, live private write or model wait.

Changed: `App/AutomatedFilingUpdates.swift`, the Now presentation in `App/UpdatesViews.swift`, and the Upcoming card's surface. Not changed: `FilingPreviewSurface`, `FinancialNumberText`, `DesignSystem.swift`, the owner store or models, routes, Today, or Company.

## Cosmos board pass

I went through every element on the [finance-app board](https://www.cosmos.so/dylanszeto/finance-app) in the desktop browser pane. The user also sent screenshots of its top rows. Recurring language:
- fluid fields, with ice-cyan light on the leading edge, ultramarine through the middle and black in the far corner (STRM, the tall gradient fields, the swatch card, the blue-orb site);
- one large, thin hero number with tiny labels ($1,250,096, $53,380, 293.4 USD, 68%);
- glow under charts and the active bar;
- glass and bento cards;
- pill and range controls;
- monospaced "terminal" labels;
- the "Morning John" narrative card with highlighted tickers;
- an AI orb.

The user asked specifically for gradients and fluid backgrounds so the app "feels like it's flowing", and questioned the stock Apple font.

## What it does

**Featured change is now a hero on a fluid brand field.** `KeaFluidField` is a view modifier built from the brand kit's own colors: Blue shadow `#040525`, Ultramarine `#121F9B` and Ice cyan `#24C5FA`.
- Its light is arranged as on the board.
- It drifts slowly over 9 seconds; Reduce Motion holds it still.
- It forces the dark palette inside the card, so ink and source links keep their contrast in Light mode (verified).
- It is decoration only and never encodes data.

The Upcoming next-report card uses the same field.

**One focal figure.** A tested priority in `FilingHero.kind` picks it:
1. TSMC monthly revenue;
2. the brief's checked comparison;
3. the reported-revenue figure read for a brief;
4. the release's verified revenue.

It is drawn in thin, large numerals (`@ScaledMetric` 56 pt, thin weight) through `FinancialNumberText`, keeping its exact-string and motion policy. What it measures, the periods, and the exact amounts sit quietly underneath. Diluted EPS stays secondary. The figure choice and data rules are unchanged; only the presentation changed.

**Source date and review state are explicit.** A mono uppercase kicker shows the ticker and filing kind. Directly under the headline: "Filed … · Filing notice" (or the brief status). At the bottom of the card, either "Reported figures from the SEC filing · no AI interpretation" or "AI-generated Kea brief · review not verified".

**Mono kickers are a deliberate, contained reversal.** The Nov 18 monochrome system (`d3c9836`) replaced letterspaced mono kickers with sentence case. Mono now appears only on the two fluid feature cards, following the board's terminal labels. The shared `Kicker` is unchanged.

**Routes kept:** Open brief, Release exhibit, Original filing, the focused filing deep-link page (`FilingUpdatePage` with outlook), the update selection (`lead`/`filingUpdate`) and the figure request.

**States:**
- Problems with the check stay above the hero, so a stale figure is never read as current: check failed, starting, overdue, unverified issuers, AI budget exhausted.
- The neutral state moves into one line under the hero: for example "No new filings in the last SEC check · SEC filings last checked …", plus no companies, building coverage and no filings yet (`FilingHero.statusLine`).
- Unavailable, failed and loading are unchanged.

**Now order:** What changed, then the digest, news and price-alert rows, then private briefs and the research feed. The on-demand "Check SEC filings manually" is still there, below the automatic result it supplements.

## What ran

- **`tests/native/check_filing_hero.py`: passed.** It extracts `// BEGIN FOUNDATION FILING HERO` and covers the figure priority across all inputs plus every status line, with and without a check time.
- **`check_updates_upcoming.py` and `check_updates_reconnect.py`: passed.**
- **iPhone source typecheck:** zero errors or warnings.
- **Simulator UI-test taps: passed.** These ran from a scratch copy with a temporary `KeaUITests` target, on my own "Fable13 iPhone 17". Authored receipts: the NVDA Q3 release values from `calendar_results_check.swift`, an AAPL 10-K notice, and TSMC calendar events.
  - **Figure:** the featured card was hittable on the first screen. The hero label read "+62.5% reported revenue year over year" at y = 374 of 874 pt. EPS, Release exhibit and Original filing were present, with the review line "no AI interpretation" and the last-checked line. After scrolling, the AAPL recent filing and the manual check were present.
  - **Quiet:** the same hero, with "No new filings in the last SEC check · SEC filings last checked …".
  - **Light appearance:** the card stays on the brand field with legible text and links.
  - **Upcoming:** the fluid next-report card, plus Last reported showing the NVDA earnings release with its verified result.
  - **Original filing:** tapping it in the card presented the existing full-screen in-app browser, but the page rendered black in the simulator and the harness found no Done button within 10 seconds. The link component (`CompactSECFilingLink`) is unchanged, but this run doesn't prove the page loads.
- **Not run:** a live desk, a real network page load, VoiceOver, larger Dynamic Type, a physical iPhone and a Release build.

## For root / the user

- **Promote `KeaFluidField` to `DesignSystem.swift`** if other surfaces adopt it. It lives in `AutomatedFilingUpdates.swift` to stay within this task's files.
- **A typeface change is a brand decision, not made here.** The app uses Helvetica Neue titles and the system font elsewhere. Matching the board more closely would mean bundling an open-licensed grotesk and mono pair, with OFL license files, `Info.plist` font registration and a Dynamic Type mapping.

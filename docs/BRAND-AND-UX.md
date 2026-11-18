# Brand and UX: core product strategy

November 18, 2026. **Excellent branding and interaction design can be the primary differentiation; a novel feature is not required.** We can build familiar research capabilities into a more coherent daily experience. This is a strategy to validate, not evidence that the current prototype is already better.

Seeking Alpha's [documented company layout](https://help.seekingalpha.com/premium/how-to-assess-any-stock-using-premium-features-on-symbol-summary-pages) combines ratings, factor drill-downs, analysis filters and competing viewpoints; its [earnings workflow](https://help.seekingalpha.com/basic/what-is-the-earnings-tab-and-how-do-i-use-it) adds another set of data views. The parent agent's public NVDA-page inspection also observed primary tabs, Summary subtabs and Premium-locked Quant content. We have not audited paid mobile use. A bot-blocked financials page is an access limitation, **not a usability defect**. “Too much navigation” remains a task-specific hypothesis; power users may prefer dense data.

## Three original directions

User-supplied visual reference: https://www.cosmos.so/dylanszeto/finance-app . Claude is inspecting the collection. The descriptors below predate this reference and are provisional; use the collection to inform an original interface rather than copying assets.

Working descriptors, not cleared trademarks or final app names. Typography uses native system families initially; do not delay the build for branding purchases.

| Direction | Mood and typography | Palette | Voice example |
|---|---|---|---|
| **Field Notes** — recommended | Contemporary research journal. System serif for brief titles; SF Pro for data/navigation. Quiet confidence and generous editorial hierarchy. | Warm paper `#F6F3EC`, ink `#18252B`, forest `#285848`, muted rust `#A7583C` | “Revenue grew. Cash conversion weakened. Here is the disclosure behind both.” |
| **Signal Desk** | Crisp modern financial publication. SF Pro throughout, clear tabular numerals, compact secondary tables. | Chalk `#F7F8FA`, navy `#192C48`, blue `#285CD6`, slate `#697384` | “Three developments worth your attention.” |
| **Margins** | Independent investment magazine. Larger system-serif headlines, minimal rules, restrained accent. | Ivory `#FFF8ED`, charcoal `#272727`, burgundy `#793F50`, olive `#6D704C` | “The question behind this quarter's growth.” |

Recommend **Field Notes**: adult credibility with an approachable reading rhythm for 18–30-year-old investors. Personality comes from typography, pacing and precise writing—not neon gradients, glass panels, robots, meme charts or perpetual urgency. Verify contrast for actual text pairings; color never carries meaning alone. Support Dynamic Type and dark mode without simply inverting charts.

## Implemented native direction

The current design proof uses graphite with a lime accent, serif research headings and monospaced labels, informed by Dylan's Cosmos collection. Dark is the first-install default; Light and Match system remain available. The native refinement prioritizes research over a large date masthead or coverage dashboard. The descriptors above are historical options, not finalized consumer names or clearance claims. See tasks/CLAUDE-01-RESULT.md for actual simulator evidence and limits.

## Interaction principles

Portrait-native first. The feed prioritizes company, actual development and time; the detail prioritizes conclusion, evidence and uncertainty. Use one persistent three-destination navigation: **Today, Companies, Saved**. Search belongs within Companies, not a competing destination. Push notifications deep-link to an event and preserve the previous context.

Progressive disclosure preserves depth: a readable brief leads to an evidence sheet, full source, metric definition and comparable periods. Numeric tables may scroll horizontally with a pinned metric label. Avoid hiding financial depth merely to achieve sparse screenshots. A source sheet is not a license to invent traceability: exact passages appear only when actually extracted and permitted.

## Friction hypotheses and measurable improvements

| Existing documented workflow / hypothesis | New workflow | Testable goal |
|---|---|---|
| Portfolio → headlines → company/article; users may lose the original question | Event card opens a brief with company and saved question retained | 8/10 identify why the item matters without retracing navigation |
| Multiple ratings, factors and tabs may overwhelm occasional readers | One editorial lead, then expandable evidence/data | Faster correct comprehension; no reduction in source verification |
| Bulls/Bears and articles require synthesis across perspectives | Explicit disagreement about assumptions with attribution | 8/10 identify the central disagreement, not just sentiment |
| Notes and reading are separate entry points | Save a question directly from a claim or metric | Save/reopen the same question unaided in under 20 seconds |
| Alert settings span content and delivery options | Explain each trigger at opt-in and on the notification destination | Users correctly explain the trigger; measure mute/irrelevance feedback |

These targets are proposed evaluation criteria, not completed results.

## Five screens and state design

| Screen | First ten seconds and primary interaction | Empty / loading / error / read behavior |
|---|---|---|
| **Today** | See a small company-relevant set of event cards. Headline states the development; a short line states why it may deserve research. Tap opens brief. | Empty: follow companies or explain no new supported updates. Loading: stable skeletons without fake facts. Error: retry plus dated cached content. Read: subdued status and retained scroll position, not disappearing cards. |
| **Company** | Recognize identity, coverage and latest update. Follow/unfollow; open latest brief or saved question. Data and source history remain reachable. | No coverage: explicit scope. Loading: identity remains visible. Partial failure: section-specific message. Read state persists across switching companies; no invented quote fills a missing price. |
| **Event brief** | Understand what changed and its baseline. Separate source fact, management claim and app interpretation. Save a question or inspect evidence. | No comparison: disclose missing baseline. Loading: source metadata first. Generation failure: original link remains useful. Read progress and question draft survive backgrounding. |
| **Evidence sheet** | Inspect supporting passage, document date and claim reference. Expand metric definition or open original. | Missing passage: document link labeled as such. Offline: cached extract marked cached. Failure: report/retry. Returning restores the exact brief location. |
| **Saved research** | Reopen a question with its evidence snapshot; see subsequent supported updates separately. | Empty: one concrete save example. Loading: local records first. Sync failure: retain local draft. Read history is versioned; new evidence never silently rewrites an old conclusion. |

Every screen exposes freshness where relevant: source publication time, retrieval time and cached status are different facts. Offline mode permits saved reading and notes; it cannot claim fresh coverage. Motion is restrained and interruptible. Charts show axes, units and meaningful periods rather than decoration.

Relevant official references: [mobile headlines](https://help.seekingalpha.com/how-to-view-portfolio-related-headlines-articles-on-mobile), [stock notes](https://help.seekingalpha.com/basic/how-do-i-add-notes-to-my-portfolio-on-the-app), [iOS alerts](https://help.seekingalpha.com/iphone-app/how-do-i-enable-notifications-on-my-iphone-or-ipad). Their documented workflows inform the comparison; a paid-app timing audit remains outstanding.

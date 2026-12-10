# UI and UX specifications

Each page describes what a screen looks like and how every interactive element responds. Where a decision was made but not yet fully built, each page ends with an **Intended versus actual** table.

Code is the source of truth for exact values. If a spec and the code disagree, fix one of them in the same change.

| Spec | Covers |
|---|---|
| [Design system](design-system.md) | Colour, rating hues, surfaces (fluid field, glass, aurora), type, layout, controls and their press feedback, motion, haptics, accessibility |
| [Navigation](navigation.md) | Tab bar, tabs and stacks, side panels, sheets, deep links, state restoration |
| [Onboarding](onboarding.md) | The value-first funnel, every step and control |
| [Kea tab](kea-analyst.md) | Calls rail, lenses, all calls, the memo, sources, developer trace, chat |
| [Today and Updates](today-and-updates.md) | Today page, feed, heatmap, watchlist, Updates, digest and audio briefing, News & alerts |
| [Companies and company page](company.md) | Search, Overview (chart, Kea, news, about), Research, Financials, Sources, notebook |
| [Portfolio](portfolio.md) | Mode chooser, linked accounts, value chart, holdings, recovery states |
| [Settings](settings.md) | Every group, account deletion, feedback |
| [Tools](tools.md) | Screener, earnings calendar, price alerts, brief reader, Saved (legacy) |

## Rules every screen follows

1. **Analysis first.** Kea's view leads; sources are one tap away and never removed. ([decision, Dec 3](../design/analyst.md))
2. **Kea-styled everywhere.** No default system list or sheet styling left on screen. Every screen is checked against the Cosmos references in [BRAND-AND-UX.md](../BRAND-AND-UX.md).
3. **Real data or a labelled sample.** A failed live read shows a recovery action, never sample data in its place.
4. **Every state is designed:** loading (static skeletons), empty (what to do next), error (what happened and how to retry), offline, and sample.
5. **44 pt targets, Dynamic Type to the largest accessibility size, VoiceOver labels on every control, a Reduce Motion path for every animation.**
6. **Every screen and key tap is instrumented** ([event catalog](../design/accounts-analytics-growth.md#event-catalog)).

## How to verify a screen

- Build to the simulator and take screenshots in dark and light, at default text size and at AX5.
- Walk the screen with VoiceOver and with Reduce Motion on.
- Compare against this spec and the reference board.
- Keep the screenshots with the task's result note in `tasks/`.

# Design system

**Status:** current as of December 10, 2026. The source of truth is the code: `App/DesignSystem.swift`, `App/KeaAurora.swift`, `App/KeaBird.swift`, `App/KeaComponents.swift`, and the fonts in `App/Fonts/`.
**Brand assets:** [brand/README.md](../../brand/README.md). Its type note (Helvetica Neue) is out of date; the app uses Geist.
**Principles and references:** [BRAND-AND-UX.md](../BRAND-AND-UX.md)

## Principles

1. **Analysis first, sources one tap away.** The call, the implied return, the conviction and the reasoning lead. Quotes, filings and links sit behind a sources link, a sheet or a footnote, but they are never dropped.
2. **Never a stock Apple screen.** Every list, sheet and empty state uses Kea's surfaces, type and colour. Plain row stacks are not finished work.
3. **One green, one red.** Gains and losses use a single green and a single red at every magnitude.
4. **Colour never carries meaning alone.** A rating always shows its word; a change always shows its sign.
5. **Motion explains, then gets out of the way.** Motion is short and physical, and every animation has a Reduce Motion path.
6. **Every number is honest.** Tabular digits; values animate only when they change in place, never when the context changes.

## Colour

All tokens are light/dark pairs (`Palette`). **The default appearance is Dark**; users can choose Dark, Light or Match system in Settings.

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | F6F8FC | 0B0C0F | Page background |
| `surface` | EDF1F8 | 151821 | Cards |
| `raised` | E4E9F2 | 222634 | Raised tiles, user chat bubble, icon tiles |
| `hairline` | DADFEA | 333640 | Dividers, strokes |
| `ink` | 10121A | F1F3F8 | Primary text; also the accent (primary buttons) |
| `muted` | 515B6F | A5ACBC | Secondary text |
| `faint` | B7BFCD | 565C69 | Decorative only, **never body text** |
| `focus` | 263FBA | A5BAFF | Focus rings, selection, links |
| `caution` / `cautionWash` | 9A5800 / FBF4E8 | F0B357 / 1C1710 | Warnings, single-source labels |
| `sample` | 45454A | C2C2C7 | Fictional-sample labels |
| Gain (`ChangeTint`) | 0A7A4E | 3DDC97 | Every positive change |
| Loss | B3261E | FF6B6B | Every negative change; zero or NaN is `muted` |

**Rating colours (`KeaSignal`):**

| Rating | Light | Dark | Symbol |
|---|---|---|---|
| Strong Buy | 0A7A4E | 3DDC97 | `arrow.up.right.circle.fill` |
| Buy | 0B6FA8 | 4CC9F0 | `arrow.up.right.circle` |
| Hold | 515B6F | A5ACBC | `equal.circle` |
| Avoid | 9A5800 | F0B357 | `arrow.down.right.circle` |
| Strong Avoid | B3261E | FF6B6B | `arrow.down.right.circle.fill` |

**Brand and analyst colours:** ultramarine 121F9B, ice cyan 24C5FA, edge 7C9EFF, ice white F1F8FF, ink 0B0C0F. Chart range selection uses `MarketTint.line` (1D45D8 / 6FC6FF).

## Surfaces

| Surface | Modifier | Spec | Where |
|---|---|---|---|
| Card | `surfaceCard` | 16 pt padding, radius 16 continuous, `surface` fill | Most content |
| **Fluid field** ("Cosmos") | `keaFluidField(cornerRadius: 22)` | Forced dark over 080A16. Two radial "spectral" gradients (deep blue from the bottom right, a cold highlight), a diagonal darkening, a 1 pt stroke of 7C9EFF at 24%. Fades in from 0.72 to 1 over 0.6 s ease-out; no fade under Reduce Motion | Featured content: call cards, memo hero, Kea's take, analyst entry on company pages |
| Overview backdrop | `overviewBackground` | The spectral field dimmed (55% dark, 19% light), up to 430 pt tall, masked to fade out at the data | Company overview, Portfolio |
| Glass | `keaGlass(cornerRadius: 20, lit:)` | Ultra-thin material, forced dark, white 4% (cyan 16% when lit), gradient stroke 1 pt (1.5 lit), cyan glow r18 when lit | Onboarding only |
| Pinned bar | `OverviewBarBackground` | Ultra-thin material plus canvas at 26% | Pinned tab bars over the backdrop |
| Aurora | `KeaAurora` | Animated 3×3 mesh gradient (night → navy → violet → ultramarine → electric → cyan → ice). Each mood blends over 1.6 s; orbits of 12–20 s never visibly loop. Frozen under Reduce Motion | Onboarding background |

## Type

Geist (Light, Regular, SemiBold, Bold) for everything. It scales with Dynamic Type through `relativeTo`.

| Role | API | Spec |
|---|---|---|
| Body styles | `Font.kea(.body)` etc. | iOS text-style sizes: largeTitle 34, title 28, title2 22, title3 20, headline/body 17, callout 16, subheadline 15, footnote 13, caption 12, caption2 11 |
| Display | `Font.display(size:weight:)` | Screen titles 34 Light ("Today", "Kea", "Settings"); rating heroes 46 Light; onboarding headline 54 Light |
| Figures, tickers, kickers | `Font.mono` | Geist with `.monospacedDigit()`. Plain zero, never slashed; no other monospaced faces |
| Kicker | `Kicker` | Mono caption, medium, muted, uppercase ("KEA'S TAKE · 6 CALLS") |
| Section header | `SectionHeader` | Display title3, `isHeader` trait, optional trailing action (44 pt min) |
| UIKit chrome | Appearance proxies | Large title Geist Light 34; inline title SemiBold 17; segmented SemiBold 13 |

## Layout

- Page horizontal padding 20 pt (18 on the Kea tab). Readable width at most 700 pt (680 for briefs, 560 for onboarding).
- Radii: card 16, settings group 18, call card 22, composer 22, search field 16, ticker chip 6, sheets 28.
- **Every tappable control has at least a 44 × 44 pt hit area.**

## Controls and how they respond

| Control | Look | On press / change |
|---|---|---|
| `PrimaryButtonStyle` | Ink fill, canvas text, body semibold, min height 50, full width, radius 25 | Opacity 0.8 and scale 0.97 (`Motion.press`); no scale under Reduce Motion |
| `SecondaryButtonStyle` | Hairline stroke, subheadline semibold, min height 44, radius 22 | Surface fill and scale 0.97 |
| `RowPressStyle` | Plain row | Surface wash behind the row (radius 12); no scale |
| `FollowButton` | Ink capsule "+ Follow" ↔ raised "✓ Following" | Symbol replace transition, selection haptic, VoiceOver announcement ("Following NVDA") |
| `FilterChip` | Mono capsule, 34 pt; selected = ink fill | Selection haptic |
| `TextTabs` | Text tabs, 22 pt spacing, 2 pt ink underline | Underline slides (matched geometry); selection haptic; the selected tab scrolls into view; scrolls horizontally at accessibility sizes |
| `EvidenceToken` | Focus capsule "E1 ↗" | Opens the evidence sheet; afterwards shows a muted "✓" |
| `KeaChangePill` | Green or red capsule with a sign | Tap cycles % ↔ $ and the period, where offered |
| `KeaSearchField` | Radius 16, 46 pt, focus stroke when active | Clear button appears with text |
| `KeaPanelBar` | Round 44 pt back arrow plus title3 | Closes the side panel |

## Motion

| Name | Curve | Use |
|---|---|---|
| `Motion.press` | snappy 0.16 s | Button press |
| `Motion.select` | snappy 0.24 s | Selection changes, tab pills |
| `Motion.disclose` | easeInOut 0.22 s | Expand/collapse, new chat messages |
| `Motion.fade` | easeInOut 0.18 s | Cross-fades |
| `Motion.financialNumber` | easeOut 0.5 s | `FinancialNumberText` (numeric-text transition, real value changes only) |
| Tab lens | spring(0.42, 0.78) | Tab selection lens |
| Onboarding step | spring(0.62, 0.88) with `keaRise` / `keaFall` (rise 28 pt with blur 14) | Step transitions |
| Staggered entrance | spring(0.5, 0.86), delay 0.08 + n × 0.06 | Onboarding content |

**Reduce Motion:** `withMotion` returns no animation, disclosure becomes opacity only, the aurora and fluid-field fades freeze, the tab lens jumps, and the thinking dots stop. Skeleton placeholders are static and never pulse.

## Haptics

All use SwiftUI `.sensoryFeedback`:
- **`.selection`:** follow, tabs, chart scrub index changes, onboarding choices, memo case and target chips, calendar days.
- **`.success`:** saving a brief.
- **`.selection`:** unsaving.

There are no other haptics. Don't add impact haptics for routine taps.

## Dynamic Type and accessibility

- At accessibility sizes, horizontal stacks become vertical (settings rows, status rows, identity blocks). Segmented pickers become menus. The company switcher becomes a sheet. `ViewThatFits` picks button layouts.
- Composite cards combine into one VoiceOver element with a full label ("NVDA, Strong Buy, high conviction, priced to return 9.2% against 7.3% required").
- Charts are a single **adjustable** element: swipe up or down to step through points.
- Decorative images are hidden; headers carry `isHeader`; selections carry `isSelected`.
- Tickers are spoken letter by letter ("N V D A").
- Side panels are modal, support the escape gesture, and announce screen changes.
- Hints describe outcomes ("Opens the full memo"). Identifiers use dotted names (`company.market.pricePlot`).

## The Kea bird

`KeaBird.swift` draws the mark and the character used as the analyst's avatar. Moods: idle, thinking, working, listening, sleeping (offline). It appears in the centre tab, the Kea header, chat messages and onboarding. `scripts/render_kea_character.py` exports the moods as SVG for brand use.

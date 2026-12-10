# Navigation

**Status:** current as of December 10, 2026. Code: `App/KeaApp.swift` (tabs, router, route map), `App/KeaBird.swift` (`KeaTabBar`), `App/SettingsViews.swift` (`keaSidePanel`).

## App structure

```
Launch
 └─ Account gate (onboarding funnel)      ← until signed in and onboarded
     └─ Tabs
         ├─ Portfolio
         ├─ Today ── page switch ── Updates
         ├─ Kea   (centre, the analyst)
         ├─ Companies
         └─ Settings
```

The root cross-fades (0.35 s) from the account gate to the tabs. Finishing onboarding always lands on the **Kea** tab.

## Tab bar

A floating glass capsule replaces the system tab bar.

| Position | Tab | Icon | Label |
|---|---|---|---|
| 1 | Portfolio | `chart.pie` | Portfolio |
| 2 | Today | `newspaper` | Today |
| 3 (centre) | **Kea** | Animated Kea bird, 46 pt, raised 10 pt | Kea |
| 4 | Companies | `list.bullet` | Companies |
| 5 | Settings | `gearshape` | Settings |

The Companies icon is a list, never a building. The full spec:

- **Bar:** inset 14 pt from the sides and 4 pt from the bottom. iOS 26 uses `.glassEffect(.regular)`; earlier versions use regular material with a 0.5 pt hairline. Shadow black 25%, radius 18, y 8. Content reserves 74 pt, plus 62 pt when the briefing mini-player shows.
- **Unselected item:** muted 19 pt symbol and caption label.
- **Selected item:** filled symbol variant, semibold, ink, and a one-time bounce (`.bounce.down.byLayer`, speed 1.4).
- **Selection lens:** a soft glass capsule (white 16→6% gradient, gradient stroke, faint ice glow) that slides to the selected tab (spring 0.42/0.78). It jumps under Reduce Motion.
- **Centre tab:** scales to 1.05 when selected. The bird's mood shows state: working during a run, thinking while a reply is pending, sleeping when the analyst is offline, idle otherwise.
- **Press:** any item squeezes to 0.92 (spring 0.25/0.7).
- **Re-tap the current tab:** pops its navigation stack to the root.
- **Keyboard up:** the bar hides.
- **VoiceOver:** the centre tab reads "Kea, your analyst". The selected tab has the selected trait.

## Within a tab

- Each tab has its own `NavigationStack` and keeps its own path. Switching tabs never loses your place in another tab.
- Tab roots draw their own large display title (34 Light) and hide the navigation bar. Pushed screens use an inline title.
- **Today ⇄ Updates:** a pinned segmented capsule at the top of the Today tab with a sliding ink pill (`Motion.select`).
- **Deep links and notifications** route through `AppRouter` to the right tab and path. Filing notifications open Updates.
- **State restoration:** the per-tab paths persist (`@SceneStorage`). Relaunching returns to the same screen. A route whose data is gone shows `RouteUnavailableView` with "Go to Today" and "Companies".

## Side panels

Secondary tools open as a full-height panel from the trailing edge, not a sheet (`keaSidePanel`). Used for Settings opened from elsewhere, the compare desk, the price-alert editor, screener filters, calendar scope, brokerage connection and holding details.

- Slides in over 0.32 s (snappy) with a 1 pt leading hairline. Under Reduce Motion it fades in over 0.18 s.
- The content behind is disabled and hidden from VoiceOver. The panel is modal to VoiceOver and supports the two-finger escape gesture.
- Header: `KeaPanelBar`, a round back arrow plus the title.

## Sheets

Used for content that belongs to the current screen:

| Sheet | Detents | Notes |
|---|---|---|
| Memo sources | medium, large | Radius 28, custom grabber |
| Evidence (briefs) | medium, large | "Done" button |
| Company switcher | — | A menu at standard sizes, a sheet at accessibility sizes |
| News & alerts | large | Own navigation stack with "Done" |
| Playing briefing | large | Opened from the mini-player |
| Report a problem | large | Also opened by shaking the device |

Web pages (sources, filings) open in an in-app Safari view, full screen. Destructive confirmations use an alert with an explicit Cancel, never a popover.

## Intended versus actual

| Decided Dec 3 | Status |
|---|---|
| Centre tab is the analyst | Done |
| Today and Updates merge into one tab | Done as two pages of the Today tab |
| Saved tab deleted | Done. The `SavedView` code remains unused |
| Settings enters from the right | Done for the side panel. Settings is also a tab |

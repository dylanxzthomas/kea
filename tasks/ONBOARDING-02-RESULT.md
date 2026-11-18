# First read before setup

Branch: `gpt/first-win-onboarding`, based on main `cc1af81`.

## Changed behavior

- Replaced the three-screen welcome → choose companies → choose source sequence with one welcome.
- The single primary **Explore sample research** action calls the existing sample configuration and completion APIs, then routes Today directly to the first existing fictional brief. It does not require company selection, server configuration, login, payment or permissions first.
- Company choice remains an optional sheet. Connecting an existing research source remains a separate optional sheet using the existing `ConnectionView`.
- If a returning/incomplete setup has no company supported by the bundled samples, the explicit sample action adds one starter company before opening the brief. It avoids an empty first feed while preserving other selections.
- Sample disclosure is textual before the action and throughout the existing reading flow. The welcome preview describes an invented learning scenario; it introduces no prices, portfolio figures, charts, real-company claims or new datasets.

## Presentation and boundaries

One clear headline, a compact reading preview and a persistent primary action replace the numbered checklist. Optional actions have lower emphasis and 44-point minimum heights; they move to a vertical stack when horizontal intrinsic sizing does not fit. Content scrolls independently of the primary action and text is allowed to grow vertically.

New typography uses system sans-serif styles. Color, wordmark, surfaces and primary controls use the existing shared `Palette`, `Wordmark`, `surface`, `readableWidth` and button-style APIs so the separately owned neutral palette redesign applies automatically. No shared design system, other native files, assets, store logic, data contracts or backend code were edited.

Accessibility identifiers:

- `onboarding.exploreSampleResearch`
- `onboarding.chooseCompanies`
- `onboarding.connectResearch`

## Verification

The full unsigned generic iOS **Debug build succeeds** using Xcode 27 / iOS 27 SDK with deployment target iOS 17. The command was:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/research-onboarding-02 CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build
```

`git diff --check` passes. The compiler flag only addresses this host's nested SwiftUI macro sandbox issue; it is not an application entitlement or signing change.

This is compilation and source-flow inspection, **not a simulator or physical-device usability pass**. The host reports unavailable CoreSimulator services. Direct first-brief navigation, optional sheet behavior, Dynamic Type, VoiceOver and compact-device visual layout should be exercised after integration with the separately owned palette/native refinements. No screenshot or runtime verification is claimed here.

## Integration acceptance

On a fresh install: open welcome → tap Explore sample research → reach a fictional brief with its sample disclosure, without a setup question. Back returns to Today with sample research available. Verify optional company selection can be dismissed without choosing, clearing all follows still produces one starter sample after the primary action, and the connection sheet still preserves honest connected errors without substituting sample data.

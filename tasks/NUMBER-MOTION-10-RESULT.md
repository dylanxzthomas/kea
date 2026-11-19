# Exact financial-number motion primitive

November 19, 2026. Branch `gpt/number-motion-10`, isolated worktree `/Users/dylanszeto/Projects/investment-research-number-motion-10`, base `f0990d8`. Owned implementation: `App/DesignSystem.swift` only. No company/brief/evidence view, model, store, API, project or live data changes.

## API and behavior

```swift
FinancialNumberText(text: String, value: Decimal?, contextID: String)
    .font(/* caller's existing font */)
    .foregroundStyle(/* caller's existing color */)
```

`text` is the authoritative final display string. The helper does not parse, round, reformat, convert through `Double`, generate prices or count through invented numeric observations. `value` supplies only exact comparison/direction metadata; nil/NaN disables numeric motion. Font/color/accessibility context remain at the caller. The complete supplied string is also the accessibility label unless the caller supplies a richer metric/period/unit label.

The outer view keys its inner renderer by `contextID`. A new company, mode, version, metric, unit, scale, period or accounting context rebuilds with its final text immediately. This avoids retaining the previous brief's value until a change callback. There is no on-appear count or delayed first paint. Same-context updates animate only when both the exact display text and valid Decimal value actually change. Unchanged refresh/re-render and formatting-only changes are static.

Eligible updates synchronously replace old with new text inside a finite 0.5-second ease-out native `.numericText(countsDown:)` transition. Direction uses Decimal ordering. There are no timers, tasks, intermediate value strings, looping strips or transition queues. SwiftUI retargets interruptions to the newest supplied final value. Native visual interruption behavior still needs runtime verification.

The Reduce Motion environment disables numeric transitions and uses a transaction with animations disabled. A preference change also replaces the text layer's identity with an identity transition, cancelling its prior glyph layer and rendering the final value statically. The preference-before/during-transition logic is implemented; actual system-setting behavior needs simulator/device verification.

## Why this is an adaptation

The exact-reference audit inspected `/tmp/cosmos-number-motion-10/464361182.mp4` and three JPEGs. The video shows in-place integer count-ups with a visible easing-like settle; it does not show a vertical odometer. The three other references support financial hierarchy/composition only. This helper uses a shorter native glyph replacement to preserve exact financial strings. Its 0.5-second curve is our intentional response-time choice, not a measured reproduction of the source video. No third-party asset/font was added.

## Debug runtime handoff

`FinancialNumberMotionPreview()` is compiled under `#if DEBUG` only. Root may add a Debug-only navigation destination separately. This file does not expose any new shipping feature/control. The preview has clear fictional/local labels and isolated state; it does not touch application research, saves, settings, OS preferences or network.

Controls exercise increases, decreases, unchanged refreshes, simultaneous period/value replacement and negative/zero/large precise values. The local Reduce Motion toggle uses a private Debug-only environment key and cannot disable the actual system preference. Toggle it during motion to inspect cancellation, then test the system preference independently. Leave and reopen the preview to inspect immediate final first mounting; scrolling/re-rendering must not trigger replay.

Actual Claude should record increase/decrease, an unchanged refresh, a context replacement, mid-transition Reduce Motion, large type/long precision and rapid interruptions. Check exact final text, no suffix/sign clipping, no delayed old-context text, no perpetual activity and no stale transition queue. A still frame proves a value/layout, not motion or easing.

For approved caller usage, context IDs normally include full financial identity and viewed version. Root may deliberately use a stable selector context for the clearly labeled fictional Quarter/Year preview while changing its period labels alongside values. That explicit sample interaction must never be represented as a real-time quote or as comparing a quarter with a full year. No call sites were changed here.

## Verification

- Actual extracted Foundation policy source passed 16 logical checks: exact increase/decrease beyond binary floating-point integer precision; Reduce Motion; context replacement; unchanged refresh; formatting-only text; nil-to-value and value-to-unavailable; NaN endpoints; negative/zero direction; unchanged formatted text despite hidden precision; exact final string; NaN snapshot reflexivity and nil-versus-NaN distinction.
- Custom NaN snapshot equality prevents repeated `onChange` invalidation because Decimal NaN otherwise differs from itself.
- Unsigned generic iOS Debug build passed after correcting an initial compile failure: Apple's Reduce Motion environment key is read-only, so the preview now uses its own private Debug key. CoreSimulator service warnings from this shell did not prevent the generic build. This is not simulator motion evidence.
- Final-source unsigned generic iOS **Debug and Release builds both passed**. Final Debug log: `/tmp/number-motion-10-debug-final-build.log`; Release log: `/tmp/number-motion-10-release-build.log`.
- The built Release executable contains none of four unique Debug preview labels (fictional motion title, QA navigation title, local override toggle and unchanged-refresh diagnostic). This supports the compile-time exclusion; no shipping route was added.
- `git diff --check` passed. No backend test rerun is needed for this presentation-only helper.

Build invocation uses the existing project and host's documented macro flag:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/number-motion-10-build CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build
```

Use `-configuration Release` for the shipping compile. Temporary build logs and policy checker are `/tmp/number-motion-10-{debug,release}-build.log` and `/tmp/number-motion-10-policy-check.swift`. Physical-device, VoiceOver, live-data, model-quality and actual in-app motion checks are not claimed by this implementation lane.

# Native prototype validation

Validated November 18, 2026 with installed Xcode 27 / iOS 27 SDK. Deployment target: iOS 17.0, iPhone and iPad. No third-party packages.

## Current refinement — neutral Cosmos system

The user rejected the earlier colors. COSMOS-02 replaces lime/violet/paper with neutral charcoal, cool whites and restrained source focus; headings use system sans-serif. One welcome opens a fictional brief immediately, optional setup follows; reader sources are reachable beside the lead. Settings now has local inspection/export/confirmed reset, and offline help offers recovery actions. The original icon was recolored consistently.

- Integrated backend suite: **223 passing tests** (207 prior, 13 HTTP hardening checks and 3 rejected-response resource cleanup checks).
- Native checks independently pass: 56 fixture/validation/state checks and **38 temporary-store export/reset checks**. Actual user data was not touched.
- Generic unsigned Debug and integrated Release builds pass for the neutral visual/first-use/data-control slice. The built Release privacy manifest remains present and valid. New native screenshots/runtime interaction checks are still pending.
- The support/privacy/cookie/terms website is a **private, incomplete preview**, with offline structure checks passing and public publication deliberately blocked by unresolved operator/hosting/legal prerequisites. No legal policy or site was published.
- New simulator rendering is blocked by the locked Mac. Do not use CLAUDE-01 screenshots to claim the new neutral design was rendered. The prepared Claude COSMOS-02 restart was not confirmed running.
- No wake-up was confirmed: the desktop heartbeat request failed again. No unattended continuation is claimed.

## Previous integrated build — November 18, 2026

- GPT backend branches and actual Claude native commits `42981bd` and `c21b4cc` are integrated. The old analyst repository remains unchanged.
- **207 offline backend tests pass** and all five v1 contract fixtures pass. No SEC/model requests or actual research publication occurred during these tests. Two existing mocked-HTTPError cleanup warnings remain non-failing.
- Native Foundation contract/state checker independently passes: five fixture wrappers, mode/claim rejections, embedded copies, fictional samples, state migration and unreadable-file preservation.
- Claude's iPhone 17 / iOS 27 simulator walkthrough verified onboarding → follow → company → reader → evidence → save → terminate/relaunch → reopen with reading/evidence state preserved. Real local HTTP empty/error flows were exercised without SEC credentials. See `tasks/CLAUDE-01-RESULT.md` for exact tested and untested cases.
- Claude's simulator-verified refinement compresses Today and sample notices, prioritizes business/latest research, folds coverage details, and uses dark by default with Light/Match system choices. The **integrated unsigned Release build passes** at `/tmp/first-app-final-build`. The built `Research.app/PrivacyInfo.xcprivacy` passes plist validation and contains UserDefaults reason CA92.1. This does not replace an App Store privacy/archive audit.
- Claude's second simulator pass verified the compact Today/sample label, company/coverage panel, connected failure copy, dark/light and accessibility-XL states. Current screenshots and exact limits are in its task report. GPT's own UI controls were blocked by a locked Mac; the final integrated Release compilation and manifest checks ran independently.
- CI now includes native contract/state checking and built-manifest verification, but GitHub CI has not run; no remote repository was successfully created from this host.

The product is still a **local pilot/design proof**. Live overview/financial research, hosted HTTPS service and operating configuration, source-rights review, actual model-quality evaluation, physical-device checks, Apple enrollment/signing and App Store submission are unfinished. V1 live research export deliberately omits unclassified interpretations/calculations; it does not invent bull/bear stances. Sample overview/financials are fictional.

## Earlier scaffold validation

- Swift typecheck for an `arm64-apple-ios17.0` target.
- Generic iOS unsigned **Debug** build: `BUILD SUCCEEDED`.
- Generic iOS unsigned **Release** build: `BUILD SUCCEEDED`.
- Native Swift Codable fixture smoke check using actual Python backend output: explicit demo flags/coverage, live-without-configuration empty results and warnings, and rejection of remote HTTP server addresses.
- Original 1024px opaque app icon rendered from the repository's own geometric vector mark; visually inspected. No copied logo, stock image or external typeface.

The fixture check imported the backend service directly and made no SEC, model-provider or market-data calls. It confirms data-shape compatibility, not actual HTTP transport or research quality.

## Reproduce builds

From the repository root:

```sh
python3 scripts/generate_project.py
xcrun swift scripts/render_icon.swift App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/investmentresearchbuild CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/investmentresearchbuild CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build
```

The compiler flag permits the Xcode 27 SwiftUI macro subprocess to run under this host's existing outer sandbox. Without it, even `@State` macro expansion fails with the nested `sandbox_apply` error. Normal developer machines may not need the flag.

## Scope and unverified behavior

This is a working native **reader scaffold**, not a completed investing research engine. It includes feed, watchlist, company research view, source-linked brief detail, local saved briefs, configuration, explicit fictional sample mode and honest connected-feed failures. It has no buy/sell ratings, prices, prediction-market connection, active alerts or implemented AI research generation. Live source coverage is currently SEC filing metadata as described by the backend contract.

No simulator runtime is available on this host, so the UI has not been run or screenshot-tested. Xcode emitted CoreSimulator service diagnostics but completed both generic-device builds. AppIntents metadata extraction was skipped because the target does not use AppIntents.

The sandbox refused binding a local test HTTP server (`PermissionError: Operation not permitted`), so the native network smoke test could not run here. The fixture variant passed. Real-device connection behavior, App Transport Security behavior for local addresses, accessibility, device layouts, local persistence under real lifecycle conditions, and backend deployment remain to be tested.

These are unsigned builds. No developer team, provisioning profile, App Store Connect record, TestFlight upload or App Store submission was configured. A physical iPhone needs a hosted HTTPS backend; the default `127.0.0.1:8787` address is for a simulator running on the backend Mac.

## File interfaces

- `App/ResearchApp.swift`: `@main ResearchApp`, shared `ResearchStore`.
- `App/ResearchModels.swift`: Codable API models, explicit fictional local sample factory.
- `App/ResearchAPI.swift`: configurable URLSession client, feed mode/data validation, HTTPS except loopback.
- `App/ResearchStore.swift`: Combine observable state, async refresh/cancellation, watchlist/saved JSON persistence.
- `App/ResearchViews.swift`: feed, brief card/detail, source links, coverage/fact/interpretation labels.
- `App/ResearchLibraryViews.swift`: watchlist/company, saved, settings and connection screens.
- `ResearchApp.xcodeproj`: one application target and shared `ResearchApp` scheme.
- `scripts/generate_project.py`: deterministic project/Info.plist/asset metadata generation.
- `scripts/render_icon.swift`: original icon renderer; vector source is in the icon asset folder.
- `scripts/native_api_smoke.swift`: optional native HTTP or offline fixture compatibility check.

Implementation has resumed after the workflow teardown. GPT source/research/storage branches and actual Claude native work are running. Claude reports simulator access in its desktop execution environment; the earlier unavailable-runtime result above describes the GPT execution environment. New implementation and simulator results must be recorded after verification.

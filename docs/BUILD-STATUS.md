# Native prototype validation

Updated November 19, 2026 with installed Xcode 27 / iOS 27 SDK. Deployment target: iOS 17.0, iPhone and iPad. No third-party packages.

## Current integration — private research and explicit filing checks

Updated November19,2026. Integration remains on `gpt/product-focus-08` in private [draftPR1](https://github.com/dylanxzthomas/investment-research-app/pull/1). The user extended work through **7PM Pacific**, within a **$20 total API cap**. Main and the old analyst remain untouched. Sections below are historical snapshots.

- **Product:** [three investor jobs](PRODUCT.md) are company attention, an inspectable company brief and saved research continuity. [Connector inventory](CORE-JOBS-AND-CONNECTORS.md) distinguishes required SEC/model access from optional permitted news/calls/prices.150 written Apple reviews plus30 cross-platform observations are convenience evidence, not paid demand or retention for our app. The client is SwiftUI; the support site is static. A React companion remains a separate scope question.
- **Actual research:** private drafts exist for MSFT and NVDA,ANT,AAPL,TSM,GOOG. ANT07 has a complete short business-delivery quotation and supported like-duration loss analysis; AAPL03 fixes its own metric-citation gap. NVDA08 adds supported qualified operating-versus-net-income reasoning and a useful driver question; its shipment-to-completed-quarter revenue question has an unproved chronology premise. GOOG04 now includes issuer-attributed investment-valuation drivers alongside the preserved29.93% comparison and accounting evidence. TSM03 adds supported margin/cost-share reasoning and useful questions; one quoted fragment remains an editorial limitation. GOOG04 nested quotations are grouped losslessly for display without editing the stored draft. These are private candidates, not approved research or investment-performance evidence. Rejected outputs were not repaired into accepted drafts.
- **Money and execution:** one-call generation retains30-second deadlines, bounded input/output, literal indexed source selection and immutable validation. Mini attempts use explicit$0.05 caps; named stronger-model comparisons used$0.20 caps. Confirmed OpenAI spend is$0.26655350, with the unresolved NVDA07$0.20 hold and older$0.05 hold: **$0.51655350 committed**. Zero-token incomplete receipts were recorded as reported, and a timeout was not refunded. The original window ended5PM. A separate$1 evening sub-cap through7PM retains all prior spend/holds under the same$20 task ceiling. Claude reached its included allowance and was paused after “Now using usage credits”; no Claude-credit amount is included in this OpenAI ledger. Provider credentials stay server-side and uncommitted.
- **Sources:** exact filings/exhibits retain hashes, clocks and selected ranges. Limits remain16MB rawHTML,3M normalized characters and6K selected generation text. Typed comparisons require compatible periods, units, scale and basis. Literal passage discovery has passed its actual executable-module fetch. Optional supporting_context now adds a third disjoint passage from the same acquired snapshot, keeping all facts, accounting citations, receipts and permissions; identical shared restrictions are losslessly grouped only in the new path. Old one-/two-window packets/hashes remain unchanged. Same-filing passages are not independent corroboration.
- **Manual filing check:** the optional authenticated owner route now performs an explicit bounded SEC metadata check, independently of reloading stored drafts. It uses at most five selected symbols, issuer deduplication, one in-flight operation, shared throttle/cache and a12-second acquisition budget. Wrong declared issuer identities and incomplete HTTP bodies are rejected. No filing body, model, research writer, review or publication is invoked. Native state compares successful bounded ID windows in memory, preserves failed-company baselines, and clears session-bound results on disconnect. Source-contact clocks stay distinct from original cache clocks. This is neither a daily news feed nor monitoring.
- **Actual filing proof:** real CLI check succeeded for all five; an immediate cached repeat preserved original clocks. The real authenticated GET returned375 descriptors (NVDA88,ANT13,AAPL100,TSM100,GOOG74), with truncation flags on AAPL/TSM. Its exact114225-byte receipt passed strict native decoding. Actual Swift URLSession then exercised catalog+filings, the independent Store bridge, first/quiet comparisons and disconnect clearing against the real service. The filing button has passed explicit synthetic outcome gestures, with labels and links kept separate from real data. Its final normal-build real-data walkthrough remains pending.
- **Native usability:** normal-app simulator taps cover session-file import, real desk, reader, evidence/Done with position retained, save/relaunch and disconnected resume. Controlled real outage retained all five rows/figures and original read time, showed one notice, and recovered without reconnecting. Filing baselines now belong to the owner connection, survive desk Close/reopen, and clear synchronously on disconnect. Checker readiness publishes without an unrelated refresh. Private comparison readers now reveal exact input pairs/method on demand and put qualified interpretation before long tables; public defaults are unchanged. The held-draft cache is keyed by requested symbol+version, bounded, eligibility-aware and session-bound; foreground requests also track symbol+version. Settings now enters/leaves from the right in the app's own styling, with pinned Back and interaction shielding. Actual child navigation, reset alert, export picker, theme and ReduceMotion checks pass. AX5 collisions in settings/Today were corrected. VoiceOver focus notifications exist but have not been listened to.
- **Motion:** actual81-frame AAPL row-to-reader recording shows direct content without the placeholder; only final supplied+18.80%,133050 and158063 appear, with opacity/small-position motion. A preceding ANT recording exposed the placeholder that was fixed. Settings recordings show rightward entrance/exit and stationary ReduceMotion fading. No third-party artwork was copied. These are simulator recordings, not physical-device performance proof.
- **Verification:** Root independently passed **507 backend tests** with ResourceWarnings promoted to errors, including22 authored quote-grouping cases, and seven public fixtures. **377 native Foundation checks** run in the latest passed CI (67models/transport,70Store,16expiry,16desk,99cache,22refresh,87filings). Actual HTTP/Swift/source/model/UI evidence is recorded separately from authored fixtures. Both CI jobs passed pushed85cdbba and the final native usability commit e4f0230 (run44659858942). Combined unsigned Release and dedicated-simulator Debug builds pass; the normal Debug product is installed/launched on Fable13 iPhone17e. Only test-built Debug has temporary session-import file visibility; source/Release plists remain unchanged. The latest normal Debug build includes the final filing recovery, accurate quiet-window wording and hero accessibility fixes; these also passed both CI jobs. Current reader disclosure/quote grouping and real filing-button gestures still need final runtime verification.

The [personal pilot guide](PERSONAL-PILOT.md) describes the real private workflow. Root independently recompiled current Foundation sources and rechecked the exact newest NVDA08/ANT07/AAPL03/TSM03/GOOG04 versions through actual authenticated HTTP and temporary save/restart; all passed. Details are in [final acceptance checkpoint](../tasks/GPT-35-FINAL-PRIVATE-ACCEPTANCE.md).

Remaining work: complete the real filing-button/current-reader walkthrough, update/push the final private draft and verify its exact head, and leave the normal simulator ready for private use. A6:40PM included-allowance resumption is planned if no earlier Claude-credit permission arrives; the desktop click interface has also returned noWindowsAvailable despite updating simulator images. Public HTTPS, physical-device signing/use, alerts, paid demand, broad news coverage and distribution remain unfinished. No paid source purchase, broker connection, human approval receipt, public deployment, main merge or AppStore submission was created.

## Latest integration 06 — source selection and analysis QA

Follow-up 07 adds an explicit model-free source-preview CLI, with dry-run default and separately authorized source-only `--fetch`. It displays one bounded chosen window and surrounding text with unambiguous ranges/hashes; no model, review receipt or publication is produced. GPT's scoped implementation passed 13 focused tests, all 259 Python tests and six fixtures; lead independently reran the focused checks. No live request ran. The first real reviewed company package and complete financial-comparison reader path remain open. Actual Claude's next accessibility task is prepared on `claude/accessibility-qa-07`, but the locked Mac prevented starting it. See SOURCE-PREVIEW.md and MVP-EVALUATION.md. The earlier no-preview limitation below records the prior stage and is now superseded.

GPT `c8eb7b6` and actual Claude `8a81eee` are integrated. Backend source selection now supports a validated explicit normalized-text window, including passages beyond the former 12,000-character prefix, with exact range plus full raw/normalized hashes retained in the evidence receipt. Old zero-offset configuration works; invalid/outside/blank selection fails without model cost or prefix fallback. The reviewed branch passed **246** offline Python tests and all six contract fixtures. This does not discover exhibits/prior periods, prove that a passage is useful or implement the remaining source-only preview command.

Claude observed Our analysis -> evidence -> Cited by -> return at the same position in the synthetic Debug preview, with saving/tracking/external links disabled. It verified legacy no-analysis behavior and AX5 analysis wrapping, then fixed summary labeling, scaled number columns and FlowLayout width proposals. The exact previously overflowing Source statement label was not re-captured after the FlowLayout fix; narrow-phone analysis, VoiceOver, Reduce Motion runtime, haptics and physical devices remain open. See CLAUDE-06-RESULT.md for the exact frames/builds.

Root added an explicit AI-assisted label to the evidence backlink and the integrated generic unsigned Release build passed. No Foundation/store/API fields changed after their prior verification. The newest live configuration check found neither SEC_USER_AGENT nor OPENAI_API_KEY present; no secret values were printed or searched. No live source/model request or real corpus publication was performed. Final privacy/support identity, HTTPS hosting and Apple distribution remain open.

GitHub is private with code and separate working branches pushed. Integrated main `7a605fd` Offline checks passed in run [44475876310](https://github.com/dylanxzthomas/investment-research-app/actions/runs/44475876310), read directly from GitHub. No recurring heartbeat was registered. The old analyst worktree remains separate.

## Previous integrated work — research and motion pass

November 18, 2026. Actual Claude's `9779dc0` integrated-QA corrections and `2c8d00c` motion/accessibility pass are integrated with GPT reader-state/API validation, transport-policy checks and the additive neutral-analysis contract. The lead GPT completed the pending analysis presentation after desktop input stopped accepting Claude's follow-up task. The failed analysis-reader-05 follow-up was superseded: actual Claude is now executing `CLAUDE-06-RESEARCH-QA.md` on `claude/research-qa-06`, observed Running with the correct prompt and new analysis body at runtime. It subsequently completed `8a81eee`; see the latest integration above. No GPT work is called Claude work.

- Backend: **237 offline tests** pass on the coordinated analysis branch; all **6** synthetic contract fixtures pass. No real SEC/model call or published real research corpus is established.
- Native: combined fixture/state, **43** data-control, **15** asynchronous lifecycle, **96** response-boundary and **10** shipping-policy/in-memory transport checks pass. The transport stub does not prove normal HTTP cookie/cache behavior.
- The integrated unsigned generic iOS Release build passes. Manifest validation is recorded in the integration task report. Compilation does not establish runtime analysis layout, physical-device behavior or source/model quality.
- The reader now displays optional cited neutral interpretations as **Our analysis**, separately from source statements and explicitly classified constructive/cautious readings. Saved versions preserve their own analysis. Metadata notices have none; legacy omission stays empty. A lead equal to a source claim is labeled as a source statement.
- Claude verified narrow-phone AX5 onboarding, Undo removal/restoration (with simulator disk trace), missing-route recovery, light AX5 wordmark/date wrapping and selected-tab visibility. See `tasks/CLAUDE-04-RESULT.md`. Static screenshots do not verify motion curves or haptics; VoiceOver/Reduce Motion runtime and physical devices remain unverified.
- Root corrected a review finding: a short animation curve still animates scroll/rotation; generic Reduce Motion transactions now disable interpolation. Opacity-only state changes may become immediate. The earlier Claude report describes its pre-correction behavior.
- Real source evidence selection remains a product gap: current operator generation only takes the first bounded primary-document excerpt, with no acquired prior-period/exhibit comparison. A key alone will not make it a useful earnings brief. No document, price, holdings, prediction feed or news license is fabricated to fill the gap.
- GitHub creation and push subsequently succeeded: the independent private repository is https://github.com/dylanxzthomas/investment-research-app; main `46188d4` and separate GPT/Claude branches are present. GitHub Offline checks passed on that main commit (run 44473430209). The analyst repository remains untouched. Another desktop heartbeat request failed, so no background wake-up is confirmed.

## Previous refinement — neutral Cosmos system

The user rejected the earlier colors. COSMOS-02 replaces lime/violet/paper with neutral charcoal, cool whites and restrained source focus; headings use system sans-serif. One welcome opens a fictional brief immediately, optional setup follows; reader sources are reachable beside the lead. Settings now has local inspection/export/confirmed reset, and offline help offers recovery actions. The original icon was recolored consistently.

- Integrated backend suite: **233 passing tests**, including HTTP authority/origin/framing, model deadline and bounded storage-read regressions. No live source/model calls occurred.
- Native checks independently pass: 56 fixture/validation/state checks and **38 temporary-store export/reset checks**. Actual user data was not touched.
- The combined Claude redesign, first-read/data-control and accessibility slice passes generic unsigned Debug and Release builds, both native checkers and built-Release-manifest validation. Do not infer the combined runtime journey from compilation.
- The support/privacy/cookie/terms website is a **private, incomplete preview**, with offline structure checks passing and public publication deliberately blocked by unresolved operator/hosting/legal prerequisites. No legal policy or site was published.
- Actual Claude completed `d3c9836` on the older `cc1af81` base: monochrome flat rows, pinned text tabs, financial columns and 13 simulator screenshots. Root verified the commit, report, screenshot and desktop response, then integrated it with the newer GPT lanes. See `tasks/COSMOS-02-RESULT.md`, including the evidence corrections. These images predate the integrated first-read/data-control changes. The combined QA task is `tasks/CLAUDE-03-INTEGRATED-QA.md`; its branch is prepared but execution is not yet confirmed because the Mac locked again.
- No wake-up was confirmed: the desktop heartbeat request failed again. No unattended continuation is claimed.

## Previous integrated build — November 18, 2026

- GPT backend branches and actual Claude native commits `42981bd` and `c21b4cc` are integrated. The old analyst repository remains unchanged.
- **207 offline backend tests pass** and all five v1 contract fixtures pass. No SEC/model requests or actual research publication occurred during these tests. Two existing mocked-HTTPError cleanup warnings remain non-failing.
- Native Foundation contract/state checker independently passes: five fixture wrappers, mode/claim rejections, embedded copies, fictional samples, state migration and unreadable-file preservation.
- Claude's iPhone 17 / iOS 27 simulator walkthrough verified onboarding → follow → company → reader → evidence → save → terminate/relaunch → reopen with reading/evidence state preserved. Real local HTTP empty/error flows were exercised without SEC credentials. See `tasks/CLAUDE-01-RESULT.md` for exact tested and untested cases.
- Claude's simulator-verified refinement compresses Today and sample notices, prioritizes business/latest research, folds coverage details, and uses dark by default with Light/Match system choices. The **integrated unsigned Release build passes** at `/tmp/first-app-final-build`. The built `Research.app/PrivacyInfo.xcprivacy` passes plist validation and contains UserDefaults reason CA92.1. This does not replace an App Store privacy/archive audit.
- Claude's second simulator pass verified the compact Today/sample label, company/coverage panel, connected failure copy, dark/light and accessibility-XL states. Current screenshots and exact limits are in its task report. GPT's own UI controls were blocked by a locked Mac; the final integrated Release compilation and manifest checks ran independently.
- CI now includes native contract/state checking and built-manifest verification, but GitHub CI has not run; no remote repository was successfully created from this host.

The product is still a **local pilot/design proof**. Live overview/financial research, hosted HTTPS service and operating configuration, source-rights review, actual model-quality evaluation, physical-device checks, Apple enrollment/signing and App Store submission are unfinished. V1 live export now includes qualified neutral interpretations in its optional analysis field; typed calculations remain omitted, and bull/bear stances are not inferred. Sample overview/financials are fictional.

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

## Original scaffold limitations (historical)

The initial scaffold contained feed, watchlist, source-linked brief detail, saved briefs and explicit fictional sample mode. The subsequent backend now has bounded operator-only generation, durable cost reservations, reviewer receipts and reviewed reader export. No real model call or reviewed live corpus has been published. Buy/sell ratings, prices, prediction-market connection and active alerts remain absent.

The GPT shell cannot access CoreSimulator services. Actual Claude's desktop environment did run the earlier and COSMOS-02 simulator passes; that evidence is distinct from generic-device builds in this shell. AppIntents metadata extraction is skipped because the target does not use AppIntents.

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

Current worker/branch status is recorded in TEAM.md. Do not infer an active worker, timer or successful runtime test from a prepared task file.

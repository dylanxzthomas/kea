# Native prototype validation

Updated November 19, 2026 with installed Xcode 27 / iOS 27 SDK. Deployment target: iOS 17.0, iPhone and iPad. No third-party packages.

## Current integration 08–20 — private company research

Updated November 19, 2026. Integration is on `gpt/product-focus-08` in private [draft PR1](https://github.com/dylanxzthomas/investment-research-app/pull/1); main and the old analyst repository remain untouched. Work is authorized through 5 PM Pacific with a hard $20 total API cap. Historical sections below describe earlier snapshots.

- **Product evidence:** [30 cross-platform observations](DEMAND-EVIDENCE-2026-11-19.md) and 150 written Apple reviews support three immediate jobs: understand a company/material development, inspect reasoning and comparisons, and reliably follow/resume. Convenience samples establish neither our willingness to pay nor retention. Priority companies are NVDA, ANT/Anthropic, AAPL, TSM and GOOG; GOOGL remains supported.
- **Real acquisition:** primary filings and exact same-filing EX-99.1 exhibits are acquired with immutable hashes/clocks. A single body can supply two explicit bounded windows. Raw HTML is capped at 16 MB, normalized text at 3M characters, and selected generation text at 6K. Typed comparisons require proved currency, scale, exact fiscal duration and compatible basis; attributed issuer statements remain distinct. ANT annual versus interim columns must not be compared as equivalent durations. [Source universe](SOURCE-UNIVERSE.md) records identity and limitations.
- **Real model drafts:** private, unpublished versions exist for MSFT and all five priority companies. Their usefulness varies. Follow-up GOOG/AAPL drafts offer more substantive analysis, but independent review found citation-scope gaps; ANT remains weak in business explanation and table labeling. New indexed source selection avoids the model retyping quotations. Its first real ANT attempt was rejected because its interpretation cited values without the date headers it named. ANT07 now supplies a complete short business-delivery summary and supported like-duration operating/net-loss analysis. TSM02 retains the verified +75.05% comparison but adds no substantive model interpretation. Rejected responses are retained for diagnosis and never silently repaired into accepted versions. Mechanical validation is not substantive review.
- **Bounded execution:** default input/output are 12K characters/2K tokens; explicit reviewed attempts allow 16K input/4K output tokens, still 8K resolved response characters, one call, 30 seconds and $0.05 per attempt. Optional low reasoning is explicit. The new ledger settled $0.11904975 through ANT07/TSM02, plus the unresolved old $0.05 hold: $0.16904975 committed within the $20 total. The new ledger cap is $19.95 and expires at 5 PM; no cost hold is fabricated as refunded. Provider credentials stay server-side and are not committed.
- **Private native workflow:** actual Fable 5.2 High delivered a dedicated desk, company page, exact-comparison hero, draft reader, full acquired excerpt with highlighted quotes, independent saves/resume, connection/recovery and direct Welcome entry. Saving retains the current reader and position. Session changes drop unsaved pins; source expiry withdraws text in reader/hero/evidence. The technical record stays folded after research content. Source rights and unpublished/unverified labels remain intact. The authenticated loopback service is read-only and cannot generate, approve or publish.
- **Research-agent tooling:** bounded literal passage discovery now locates source snippets with exact offsets, snapshot hashes and optional same-filing exhibit binding, replacing ad-hoc full-filing offset scripts. It performs no generation. Root caught and fixed an executable-module identity defect beyond the initial API tests; the actual `python -m ... --fetch` entry then found three NVIDIA passages/3,600 characters with the original release hash and zero model calls. Literal matches are not relevance ranking or financial proof.
- **Motion direction:** the exact [Cosmos references](NUMBER-MOTION-REFERENCES.md), [additional stills](NUMBER-MOTION-REFERENCES-ADDITIONS.md) and [secondary video](NUMBER-MOTION-REFERENCE-SECONDARY.md) are inspected. Current private-flow motion carries/reveals the same supplied value; it does not invent changing prices or count through fictitious values. Fable captured a real synthetic-flow transition midpoint and Reduce Motion end state, but no reliable full motion recording, VoiceOver or physical-device proof. No third-party artwork was copied into the app.
- **Verification:** root independently passes **465 offline Python tests**, seven public fixtures and **281 native owner checks** (67 models/transport, 61 Store/persistence, 16 expiry, 16 desk concurrency, 99 cache and 22 refresh). Root exercised all five actual private drafts through SQLite → authenticated HTTP → actual Swift client/Store → temporary private save/restart; ANT/TSM used current policy v4. Actual Fable's normal-app gestures passed system session-file importer → real HTTP desk → Apple source/Done with position/viewed marks retained → save → process relaunch → disconnected private resume. Fable subsequently retested the separate desk-read path and source/save/resume on root's rebuilt normal product. The returning-owner, ordinary-sample, cancellation and explicit-Close cases also pass by real taps on the integrated overlay; new deep-Close and sample-label ordering were checked on-device. Awaited refresh works by a live pull gesture; controlled server-failure recovery and final motion recording are underway. Combined unsigned Release and Debug builds through the prose/table fix pass, and the bundled privacy manifest validates. The latest integrated refresh/deep-Close/scroll correction requires its final combined build. The earlier authored-data HTTP acceptance also passed 14 Swift and nine Python checks. Builds, offline fixtures, actual generation, actual HTTP, simulator gestures and substantive quality remain separate evidence.

Controlled refresh recovery, final combined build, source/analysis quality across all five companies, reachable HTTPS/physical-device use and distribution remain open. No paid source purchase, public deployment, broker connection, human approval receipt, main merge or App Store submission was created.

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

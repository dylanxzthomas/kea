# App Store readiness

> **Stale (December 10, 2026).** Written for an account-free reader. Accounts, analytics and AI chat (see [accounts, analytics and growth](design/accounts-analytics-growth.md)) are not yet covered here. Status of every doc: [docs index](README.md).

Verified November 18, 2026. Updated after GPT backend and Claude native integration. This is a release plan for the new first-app repository, not a public-release claim. See BUILD-STATUS.md and tasks/CLAUDE-01-RESULT.md for actual build and simulator evidence.

## What we can release first

A free, account-free research reader with a small, explicitly supported company universe is the recommended first release. It must contain useful permitted research and a complete company → brief → evidence → save/reopen workflow. A metadata feed or attractive sample demonstration alone does not satisfy our product promise. Prediction-market data, push alerts and paid research are outside the current implemented slice.

Use TestFlight for the pilot, then submit the finished reader. Apple distinguishes beta distribution from public App Store releases; its [Review Guidelines, 2.1–2.3](https://developer.apple.com/app-store/review/guidelines/) require completeness and accurate metadata. A simulator build does not establish signed distribution, backend availability or research quality.

## Release gates and evidence

All rows remain open unless an explicit receipt is linked. “Owner” identifies responsibility, not a claim that work is assigned in another agent's branch.

| Gate | Owner | Concrete acceptance evidence | Baseline status |
|---|---|---|---|
| Developer enrollment | Dylan | Active Apple Developer Program membership and chosen seller identity | Active enrollment and seller identity not verified |
| App identity/signing | Dylan + integration | Final cleared name, bundle ID, team, distribution signing, validated archive and App Store Connect app record | No signing or app record configured |
| Working service | GPT backend + integration | Hosted HTTPS reader works from physical iPhone over cellular; source configuration, bounded jobs, restart/restore and failure behavior recorded | Current service is local stdlib prototype; no hosted endpoint verified |
| Credible content | Research owner + GPT | Initial supported corpus acquired through permitted paths, correct issuer/date/units/periods, review receipt for each published research version | Pipeline, review storage and reader export are implemented/tested; no real reviewed corpus or live model run yet |
| Complete reading journey | Claude + integration | Device/OS, build hash and recording of follow → company → brief → evidence → back → save → terminate → reopen | Claude simulator journey verified; physical-device and hosted-service path remain open |
| Error and accessibility pass | Claude + integration | Offline/partial/source failure, large Dynamic Type, VoiceOver, contrast and small-screen/iPad review; source return preserves context | Native report includes failure/large-type tests; physical VoiceOver/iPad/source-return checks remain open |
| Privacy and support | Dylan + integration | Deployed real privacy/support URLs, valid contact, final data map and verified deletion/retention behavior | Data map in PRIVACY-DATA-MAP.md; public policy/contact not configured |
| Binary privacy audit | Integration + Claude | Final archive privacy report; justified required-reason API entries in bundled manifest where applicable; SDK inventory agrees with disclosure | Required-reason manifest verified in unsigned Release bundle; signed archive/privacy report still open |
| Store metadata | Dylan + product | Real screenshots from final build; precise description, category, age-rating questionnaire, content rights response and review notes | Kea is the app display name in the new build. The App Store listing is pending. |
| TestFlight | Dylan + integration | Signed processed build, test instructions and feedback contact; internal install and external approval if used | Not uploaded |
| Public review | Dylan + integration | Above gates closed, production service on, release notes and reviewer access checked, submit actual build | Not submitted; approval date unknown |

Apple's [enrollment guidance](https://developer.apple.com/help/account/membership/program-enrollment/) requires an Apple Account with two-factor authentication and legal age of majority; individual enrollment displays the individual's legal name as seller. Organization enrollment has separate requirements. Choose the actual enrollment path rather than treating a working business name as an incorporated seller. Enrollment, payments and agreements are Dylan-owned actions; no account creation or purchase has been performed here.

The [TestFlight guide](https://developer.apple.com/testflight/) describes internal testing and external beta distribution. External testing requires beta review and test information; it is not instant public approval. The [external tester instructions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/) explain the first-build review and group setup. Do not make ten pilot readers App Store Connect staff merely to avoid external beta review.

## Submission-specific checks

Before archiving, remove developer-only server entry from the consumer onboarding path or supply a functioning production default. Preserve a deliberate developer configuration path in internal builds if useful. A physical iPhone's loopback address points to that phone, not the developer's Mac. Do not submit an app whose ordinary connected workflow requires the reviewer to discover or run our backend.

Capture screenshots from the actual integrated build. No fake live prices, ratings, current alerts, AI performance claims or simulated investor returns in screenshots. Demonstration content, if retained as an optional tutorial, must stay labeled and must not be the only useful content. Make company coverage and content age visible. “Filing notice” remains the correct description for metadata-only output.

The current app does not create accounts, so account deletion is not an existing feature requirement. If accounts are later introduced, [Guideline 5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage) requires in-app initiation of account deletion. Do not add login just for a launch checklist.

The current product is research/education, without execution, portfolio custody or wagering. Describe implemented behavior accurately in review notes. If execution, paid personalized advice or prediction-market participation enters scope, revisit applicable rules for that actual feature and distribution region before implementing its release path. A disclaimer alone is not a substitute for that analysis.

## Future paid release

Use Apple's StoreKit in-app subscription path for premium digital research as the baseline design, then review any storefront-specific alternatives separately. Do not assume a research reader qualifies for every reader-app or external-purchase exception. No paywall, StoreKit entitlement or payment capability exists in the baseline.

Apple's [subscription guidance](https://developer.apple.com/app-store/subscriptions/) emphasizes recurring value, subscription configuration, clear duration/renewal pricing, restoration and policy links. Our proposal is a free useful reader, followed by one simple paid plan only after repeat use demonstrates demand for broader or deeper supported research. Never charge for a roadmap promise.

Before enabling payment, implement and verify purchase, pending/cancelled/failed purchase, restore, expiry/revocation and billing-state recovery. Keep entitled access server-validated where backend costs are incurred. A local Boolean or hidden button is not an entitlement. Provide clear localized terms, subscription management, privacy and Terms of Use links. Test real StoreKit flows in appropriate test environments; sandbox success is not paid revenue. See PILOT-VALIDATION.md for the value experiment before this engineering work.

## Source rights and affiliation

This product may use Seeking Alpha's publicly documented workflows as research inspiration. It does not acquire rights to its articles, contributor identities, transcripts, scores, marks or designs. Use original branding and content. Review source-by-source acquisition, storage, excerpt, model-processing and derived-output permissions. SEC public access is an access path, not a blanket conclusion about every third-party item embedded in filings. Keep a source register and provide relevant authorization when needed; see Apple's [review preparation guidance](https://developer.apple.com/app-store/review/).

Store and support copy should state our own operator identity without implying affiliation with Seeking Alpha, any covered issuer, Apple, or prediction-market venues. Do not invent a legal entity, customer-support email or rights clearance. These documents are implementation planning, not a published legal policy or legal opinion.

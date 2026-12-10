# Inputs needed before public policies are written

> **Stale (December 10, 2026).** Does not yet cover Supabase, PostHog or AI chat. See [Supabase](design/supabase-and-launch-serving.md) and [accounts, analytics and growth](design/accounts-analytics-growth.md). Status of every doc: [docs index](README.md).

November 18, 2026; baseline `cc1af81`. This is an internal fact-gathering worksheet, not ready-to-publish privacy/Terms text. Use LAUNCH-COMPLIANCE.md for verified rules and scope distinctions. Never fill unknown facts with plausible company names, contacts, addresses, vendors or arbitrary retention periods.

## Policy packet

| Input | What must be established | Responsible owner | Present state |
|---|---|---|---|
| Operator | Actual legal person/entity, seller/controller role, responsible location and reachable support/privacy contact | Dylan | Not finalized for publication |
| Release footprint | Storefronts, intended adult audience, actual marketing targets and relevant establishment/processing locations | Dylan + reviewer | Audience in PRODUCT.md; storefront list not fixed |
| Product scope | What a real user can do at this build; distinguish current reader, optional sample/tutorial, source coverage and future features | Product + integration | Native reader and local pilot exist; live reviewed corpus/host not verified |
| Public URLs | Working privacy, support and any applicable Terms/EULA pages, readable on mobile without unnecessary login | Dylan + integration | Not deployed by this task |
| Processing purposes | Purpose and applicable basis for each dataset; necessity versus optional collection | Privacy reviewer + engineering | Data map exists; deployed factual choices incomplete |
| Vendors/recipients | Actual legal provider names, functions, agreements, data fields, region, access/retention settings and onward processors | Operator + integration | OpenAI adapter available for explicit source-packet generation; production host/CDN/support/analytics not selected |
| Retention | Enforceable duration or justified criteria, event starting clock, deletion mechanism, backup handling and legal exceptions | Dataset owner | Do not invent “30 days” or “forever” |
| Rights | Request route, verification, access/correction/export/deletion/restriction/withdrawal as applicable; exception and appeal process where required | Operator + reviewer | Not operationally rehearsed |
| Security | Measures that actually exist and their limits; roles, permissions, TLS, backups and incident contact | GPT + integration | Offline local checks and scoped source controls; not a production audit |
| Source rights | Access/storage/excerpts/model processing/derived publication grants, terms limits, expiry and attribution | Research owner | Module permission objects do not independently establish permission |
| Name/assets | Final cleared app/name/logo, original asset provenance, third-party licenses and non-affiliation wording | Dylan + design | Kea name and original K monogram are in the app. Name clearance and any third-party rights still require review. |
| Paid terms | Exact available benefits, product IDs, price/duration/trial/renewal/cancellation/refund route, storefront and notice responsibilities | Product + StoreKit reviewer | No paid product or trial exists |
| Updates | Version/effective date, material-change workflow, consent/basis reassessment and owner | Operator | Define before publication; avoid retroactive policy claims |

## Dataset worksheet based on actual code

| Dataset / flow | Baseline facts | Decisions to supply before hosting or disclosure |
|---|---|---|
| Local preferences | Followed symbols, mode/server, onboarding, appearance, navigation/filter state | Reset behavior; OS backup expectations; avoid promising deletion from unknown backup systems |
| Local saved/read data | Immutable saved brief snapshots, save/open times, reading anchors and viewed evidence | Complete reset versus individual unsave; unreadable-file recovery copies; app uninstall/backup/restore behavior |
| Connected feed cache | Server-keyed local JSON of last connected response and fetch time | Stale/clear rules, request source matching and cleanup of protected recovery copies |
| Reader requests | Selected symbols/mode go to backend through query parameters; normal network information is observable | Hosting/proxy/CDN logs, IP/request retention, access, purpose and region; identify what is retained beyond serving request |
| Primary-source artifacts | SEC metadata, extracted text/hash/parser version and acquisition times | Permitted retention/display/model use, source corrections/expiry, access and backup |
| Research/review store | SQLite local pilot records contain source evidence, generated output, provenance and operator reviewer receipts | Operator identity privacy, retention/corrections, read/export permissions and eventual PostgreSQL migration |
| Cost store | Call IDs, periods/caps, reservations/actual usage and unknown charges | Retention/access/reconciliation; no model key or private reader state in record |
| OpenAI generation | Explicit server operator action sends selected permitted primary-source packet; adapter requests store:false | Actual account/data-processing terms, retention and transfer settings; store:false is not a zero-retention warranty. No private user question upload exists |
| Original-source browsing | In-app Safari view visits cited original URL | External site practices are distinct; never append local private notes; clarify link destination |
| Support correspondence | Not configured | Contact provider, fields, optionality, access and retention; tell users not to send passwords/portfolio credentials |
| Website | No deployed website inventory in this task | Cookies/local storage, scripts, forms, hosting/CDN logs and consent/withdrawal where needed |
| Analytics, push, accounts, payments, uploads | Not implemented | Add inventory and scope gates before feature ships; do not predeclare vendors or collection that do not exist |

## Questions for the operator, in decision order

1. Who is publishing the app, and through which actual seller/enrollment path? Which countries will receive the initial release?
2. Which HTTPS backend, domain, support channel and processors will actually be used? What data do their default logs retain, and can those settings be changed?
3. Which source documents can we acquire, retain, show and send for model processing? Who verifies and records that basis?
4. What data must remain for research integrity/financial accounting, what user-related data can be minimized, and what deletion/reset can we test end to end?
5. Are accounts, optional telemetry, user uploads or notifications in this release? If not, keep them out of the public promises and onboarding permissions.
6. If a future paid plan is approved, what real recurring value exists and who owns regional notice/cancellation obligations alongside Apple's billing flow?

Useful development can continue without inventing these answers. The signed public release needs factual answers for its actual footprint; a complete local pilot and a deployed legal/policy packet are different milestones.

## Prepublication verification

The writer drafts only after the inputs above are resolved. Engineering checks the draft against the release commit, actual outbound traffic, final archive privacy report and hosting settings. A reviewer checks applicability, substantive disclosures and rights/terms wording. Dylan supplies or approves real operator/contact facts. Then verify every public link and user-facing control from a physical device before submission.

Keep public policies separate from internal security details and private participant/reviewer records. Do not publish secrets, internal database paths, private contact data collected for another purpose or raw pilot interview notes. Claims such as “anonymous,” “never leaves your device,” “we collect nothing,” “deleted instantly,” “fully secure,” or “compliant worldwide” require evidence and usually need narrower wording.

A privacy policy, a cookie notice/consent interface, an EULA/Terms of Use, the Apple privacy label and the bundled privacy manifest serve different purposes. One copied template does not complete all five. This worksheet intentionally supplies no legal shield, made-up facts or ready-to-publish contract.

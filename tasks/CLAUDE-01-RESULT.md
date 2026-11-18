# NATIVE-01 result — Claude native experience

Executed November 18, 2026 in `/Users/dylanszeto/Projects/investment-research-claude` on branch `claude/native-experience` (base `315c9f3`). Not merged; nothing published to Apple; no subscriptions, accounts, prices or trading added. `backend/`, `contracts/` and the v1 API contract are unchanged.

This is a **native design proof** (WORKFLOWS.md release stage 2): the original Today / Companies / Saved experience with full company, reader, evidence and Saved states. Company overview and financial evidence are shown **only as fictional demonstrations** in sample mode and as explicit "not available yet" sections in connected mode. No company research, prices, ratings or forecasts are implied.

## Hierarchy refinement (second commit, after integration design review)

Requested by the user after reviewing the first screenshots: research must start in the upper third, and the company page should lead with understanding the business, not pipeline coverage.

- **Today:** the giant date numeral, separate masthead and large sample banner are replaced by a compact editorial header (wordmark + Settings, serif "Today", mono dateline with item/company counts). Root nav bar hidden. Sample mode is a **permanent compact label "Sample mode · fictional"** that expands to the full explanation; every fictional card still carries its own "Fictional sample" badge. Connected status is the same compact expandable pattern ("Connected · manual refresh" / "refresh failed"). On iPhone 17 the first card now starts at ~33% of screen height (was ~55%).
- **Company hub:** identity is one row + name. Order is now business orientation → latest research (sample mode), or latest research → business (connected mode, where the overview isn't available yet so real loaded items lead). Latest research uses compact rows (kind, age, title, coverage) with "Show all". The six-tile coverage bento is now a **one-line expandable "Coverage" row** after those sections; expanded, it lists each section's status with jump targets. Unavailable states are shorter and contextual; the EDGAR route is a secondary button.
- **Truthfulness fix found during this pass:** with the connected server down, Latest research said "the service returned nothing"; it now says the refresh failed and that this isn't the same as no new filings.
- **Brand presentation:** **dark is the default first impression** (graphite + phosphor lime, from the Cosmos reference); Settings keeps Dark (default) / Light / Match system. Light remains fully supported and was captured.
- **Companies:** the duplicate large title/paragraph was reduced to one line under the search field.
- At accessibility-XL text, the sample label wraps instead of truncating "fictional", and the dateline stacks under the title.

## What was built (App/ only)

| Area | Implemented |
|---|---|
| Navigation | Three tabs — Today, Companies, Saved — each with its own `NavigationStack`; Settings is a toolbar sheet. Codable logical routes `company(symbol)`, `brief(id)`, `savedBrief(id)` resolved against the store (independent of Today's filter). Unknown/missing routes get a recoverable screen with Today/Companies actions. |
| Onboarding | Welcome → choose companies (follow toggles) → choose source (fictional samples, or development-only connected server). |
| Today | Compact editorial header (see refinement above), compact expandable sample/connected label, filter chips (All/Unread/Filings/Earnings/Company updates), cards with separate company and brief tap targets, kind + coverage badges, age, read/saved marks (subdued, never hidden). States: no companies, loading skeletons (no fake text), failure with retry + "no sample substituted", empty-with-warnings ("No items returned" — not "no change"), clean empty check, filter-empty with clear action, retained/cached copy with its load time. Pull-to-refresh awaits the request. |
| Companies | Bounded supported directory with search; "not currently supported" for no match; Following/Supported sections; 44 pt follow toggles; live directory load/failure/retry states. |
| Company hub | Identity (ticker, CIK, follow) → business orientation and latest research (order depends on mode, see above) → compact expandable **coverage** row (per-section status with jump targets) → financials & earnings → where readings disagree → source history. **Connected:** business/financials are "not available yet" with an SEC EDGAR original-filings route. **Sample:** an imaginary "Segment A/B" company with fictional figures, quarter/year comparison (never mixed), metric rows → metric sheet with definition, period, unit, basis, formula, inputs; values computed in code with `Decimal`. |
| Reader | Kind/coverage, company link, serif title, published + retrieved, coverage explanation, "The lead", **facts** (each labeled Fact, with evidence tokens), **readings** (constructive and cautious blocks; asymmetric/empty sides stated explicitly rather than forced symmetry; metadata-only notice gets no interpretation), open questions, original filing card (filing_url, "not analyzed"), sources. Progressive disclosure for >4 facts / >3 sources. Saved snapshot banner + "feed has a different version" path. Reading anchor tracked with `scrollPosition(id:)`, persisted per brief, restored on reopen with a "Resumed where you left off · Top" control. |
| Evidence sheet | Over the reader (dismissal returns to the exact claim). Source switcher, title, owner from URL host, published/retrieved, supplied excerpt (mono for metadata field values), coverage-specific scope note (no invented page/paragraph anchors), "Cited by" claims, original link via `SFSafariViewController` (disabled for fictional and synthetic-fixture evidence). Viewed evidence is recorded and marked. |
| Saved | Full snapshots with save time and original publication; swipe/context/VoiceOver remove with 8 s Undo; open company; "different version is in Today" indicator; empty state. |
| Settings | Source (samples / connected dev server), appearance (system/light/dark), coverage, not-in-this-build list, privacy, **Debug-only contract state gallery**. |
| Design system | "Field Notes on graphite": serif reading voice, SF Pro data, SF Mono labels/tickers; light = warm paper + forest, dark = graphite + phosphor lime (mood from Dylan's Cosmos board — dark bento, big numerals, single accent — without its price charts). Fictional content always carries a violet dashed "Sample" treatment **plus text and a flask icon**. Adaptive colors, Dynamic Type text styles, `@ScaledMetric` numerals, 44 pt targets, VoiceOver labels/hints/header traits, combined card labels, Reduce Motion respected. |

### State and persistence (`App/ResearchPersistence.swift`, `App/ResearchStore.swift`)

- Local state v2: follows, saved **snapshots** (`brief` + `savedAt`), read records (first/last opened, reading anchor, viewed evidence), onboarding, Today anchor. v1 files migrate without inventing save dates.
- **Unreadable state is never overwritten**: the file is moved aside (`reading-state.unreadable-<time>.json`) before any write; if it cannot be moved, persistence is blocked for the session and the user is told. (The previous scaffold overwrote it with defaults on the next save.)
- Connected feed cache (live only, never samples) keyed to server; shown at launch and after a failed refresh as "Showing items loaded <time>", replaced on success. Mode/server switches cancel requests and clear datasets so samples and live never mix. Request IDs prevent stale responses winning a race.
- Saves are debounced and flushed when the scene leaves `.active`.

## Networking / contract compatibility

v1 wire models unchanged. Additive, schema-permitted decode of optional `filing_url`. Validation moved to `ResearchFeedValidator` (shared by client and checks) with two stricter, schema-consistent rules: `kind` must be a v1 enum value and `filing_url`, when present, must be HTTPS. New client errors `.offline` / `.timedOut` map URLError. Contract fixtures are decoded through their `{fixture_description, payload}` wrapper and are never loaded as feed content.

## Checks actually run (this host, Xcode 27.0 / iOS 27 SDK)

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 16 Swift sources |
| Generic iOS unsigned **Debug** build (BUILD-STATUS command) | BUILD SUCCEEDED, no App warnings |
| Generic iOS unsigned **Release** build | BUILD SUCCEEDED, no App warnings |
| `tests/native/native_fixture_check.swift` (command below) | **PASS, 56 checks**: all 5 contract fixtures decode via wrapper and pass the app validator; wrapper rejected as a feed; cross-mode rejection; Debug gallery copies byte-identical to `contracts/fixtures`; 7 validator rejection cases + duplicate IDs; remote-HTTP rejection; every sample `is_demo`/illustrative/labeled with no real host; sample margin/growth computed in code; v1→v2 migration without invented dates; v2 round trip; unreadable file preserved byte-for-byte and moved aside |
| `scripts/native_api_smoke.swift` over **real HTTP** against `backend/research_api.py` on 127.0.0.1 (SEC_USER_AGENT unset → no SEC calls) | PASS (BUILD-STATUS previously recorded this as blocked by the sandbox; it ran here) |
| `python3 scripts/check_contracts.py` | 5 responses checked, no network |
| `python3 -m unittest discover -s tests` | 45 tests OK (backend/contracts untouched) |

```sh
xcrun swiftc -swift-version 5 -parse-as-library -D DEBUG App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ContractFixtures.swift tests/native/native_fixture_check.swift -o /tmp/native_check && /tmp/native_check "$PWD"
```

After contract fixtures change: `python3 tests/native/embed_contract_fixtures.py`, then rerun the check.

## Simulator walkthrough (UI, not just compilation)

Device: **iPhone 17 simulator, iOS 27.0** (UDID 170270D6-…), Debug build, driven by taps/swipes with screenshots. Not a physical device.

1. First launch → onboarding → followed Costco in addition to the NVDA/MSFT defaults → **Explore fictional samples** → Today showed 9 sample items across 3 companies with the sample banner.
2. Card company row → **NVIDIA hub** (coverage map) → Latest item → **reader**.
3. Fact evidence token **E1 → evidence sheet** (source switcher E1/E2, fictional label, excerpt) → Done → **same scroll position**; E1 now marked viewed.
4. Bookmark → Saved badge 1.
5. **Terminated the process and relaunched**: state file inspected (`version 2`, 3 follows, saved snapshot with `savedAt`, read anchor `lead`, viewed `["E1"]`); Today showed Read + Saved marks; **Saved → reopened the same snapshot**, resumed at the saved anchor with E1 still marked viewed.
6. Coverage-map tile → jumped to fictional Financials; quarter metrics +12.0% / −5.0% / −3.0 pts.
7. Settings → Connected server `http://127.0.0.1:8787` with the **local backend running (no SEC_USER_AGENT)** → Today showed real server warnings and "No items returned" (no samples). Stopped the server → pull-to-refresh → "Today couldn't be refreshed · Could not connect to the server · No sample content was substituted", status "The latest refresh failed. Last successful check: …".
8. Dark mode → Debug **contract state gallery**: all 5 fixtures "Passes app validation"; `source_excerpt.json` feed with synthetic banner and warning → reader (two readings) → evidence sheet (supplied excerpt, no locator, Cited by, link disabled).
9. Dynamic Type **accessibility-extra-large**: Today masthead/cards reflow without clipping.

Bugs found by this walkthrough and fixed before commit: toolbar wordmark truncated in the iOS 27 glass bar (moved into masthead); ticker chip wrapping/truncating; **date-only `published_at` displayed one day early** west of UTC (now parsed as a local calendar day); duplicated fictional notice in the reader; card/saved footers wrapping; stacked metric rows centered; connect flow not closing Settings; stale previous-response warnings shown under a failure; empty-with-warnings shown as a success; card header squeezing the company name at XL text. Re-verified on the simulator after fixing: all of these except the connect-closes-Settings change, which compiled but was not re-walked.

Refinement pass (same simulator): Today in dark (default) and light, the sample label expanded/collapsed, sample hub (business first, compact latest rows, coverage row collapsed and expanded, metric rows), connected-mode hub with the server down (latest-research failure copy, contextual business state, secondary EDGAR button), Companies, and Today at accessibility-XL.

Screenshots (`tasks/CLAUDE-01-screenshots/`, 1206×2622, iPhone 17 simulator):

| File | Shows |
|---|---|
| `01-today-sample-dark.png` | Default dark Today: compact header, compact sample label, first card in upper third |
| `01-today-sample-light.png` | Same screen with the Light appearance choice |
| `11-sample-label-expanded-dark.png` | Sample label expanded to its explanation |
| `02-company-hub-dark.png` | Sample hub: identity, sample label, business orientation first |
| `03-company-latest-and-coverage-dark.png` | Compact latest-research rows, collapsed coverage row |
| `12-coverage-panel-expanded-dark.png` | Coverage row expanded |
| `13-company-hub-connected-dark.png` | Connected hub, server down: failed-refresh copy, contextual unavailable overview, EDGAR route |
| `14-companies-connected-dark.png` | Companies with directory-load failure notice |
| `04-today-connected-local-server.png` | Connected Today against the real local server (light, before the header refinement) |
| `05-today-connected-server-down.png` | Connected refresh failure (light, before the header refinement) |
| `06-contract-state-gallery-dark.png` | Debug contract gallery, all fixtures pass app validation |
| `07-reader-two-readings-dark.png` | Reader: cautious reading, open questions, sources |
| `08-evidence-sheet-source-excerpt-dark.png` | Evidence sheet: supplied excerpt, scope note, cited-by, link disabled |
| `09-today-accessibility-xl.png` | Today at accessibility-XL text after the refinement |
| `10-card-accessibility-xl.png` | Card header/footer reflow at accessibility-XL |

## Known gaps / not verified

- **No physical device.** Real-device lifecycle, SFSafariViewController return on device, VoiceOver navigation order (labels were written, not audited with VoiceOver running), iPad layouts, landscape, and Reduce Motion were not exercised. Original-link opening was not tapped in the walkthrough (sample/fixture links are disabled by design; connected items had none).
- **Connected content was never non-empty in a live run**: the local server had no SEC_USER_AGENT, so metadata-only cards were reviewed only via the synthetic contract gallery. GPT's new `backend.pilot_api` (source_excerpt facts, no bull/bear when unclassified) was not run against this client; the reader's "one/zero supported readings" states are built for it.
- `SceneStorage` navigation restoration is not restored after a forced terminate (system behavior); durable continuity relies on the state file (saved snapshots, read anchors, Today anchor).
- Debug cold launch on the simulator showed 2–8 s of blank launch screen right after install/appearance changes; not profiled. Release launch time unmeasured.
- Company "Latest research" is loaded feed + saved items only; a following-independent company history and authoritative overview need the v2 resources below.
- Contrast ratios were computed for the core text pairs, not measured with Accessibility Inspector.

## For the integration owner

**Shared-file changes:** `ResearchApp.xcodeproj/project.pbxproj` regenerated by the unchanged `scripts/generate_project.py` (new/removed App sources). `scripts/` untouched. New native-owned files under `tests/native/`.

**Privacy manifest audit (before any release; root owns the manifest/generator integration on gpt/pilot-integration, so none was added here):** the app uses `@AppStorage` (appearance) → `UserDefaults`, a required-reason API (`NSPrivacyAccessedAPICategoryUserDefaults`, likely reason `CA92.1`, app-only access). `@SceneStorage` (tab/navigation restoration) is system state restoration; confirm it needs no declaration. File I/O is limited to Application Support JSON (`fileExists`, `moveItem`, atomic writes with file protection) — no file-timestamp APIs are read, but please confirm in the audit. No tracking, analytics, or third-party SDKs.

**Requested additive contract fields/resources (no Swift was written against guessed shapes):**
1. `/v2/companies/{symbol}/overview` with per-section status (business, drivers/risks, financial facts with period/unit/basis, open questions) — replaces the fictional demo sections.
2. `/v2/companies/{symbol}/briefs` — company history independent of following.
3. `/v2/briefs/{id}` with immutable `version` — lets Saved distinguish "newer version" precisely instead of comparing whole payloads.
4. Evidence `locator` (page/section/paragraph) + availability state — the sheet currently states that no location was supplied.
5. Claim attribution (`app_interpretation` / `management_statement` / `external_author`) and an explicit "interpretation omitted: unclassified" signal, matching the pilot API's behavior.

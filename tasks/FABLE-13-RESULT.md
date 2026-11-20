# Fable 13 — result so far

Claude lane (Fable 5.2), `claude/core-workflow-13`. Recorded 1:23 PM PT, November 19, 2026. The session continues to 5 PM; later work is appended to `tasks/FABLE-13-STATUS.md`.

## What exists

A private research workspace in the native app, bound to root's `OwnerResearchStore`:

- **Entry**: `OwnerWorkspaceView`, presented full screen with its own navigation stack from Welcome (labeled "Private desk"), Today, a company page and Settings. Today and company entries are hidden until the owner opens the desk once.
- **Desk**: the five priority companies with what is actually stored or saved for each, or the route to original filings. Not-connected and failed states are stated above the rows.
- **Company page**: the newest available private draft led by one exact year-over-year figure with both dated inputs and scale, the stored and saved versions, and the issuer's SEC filing index. No draft, a failed read, an unverifiable list and an expired saved copy each say what is missing and offer the originals.
- **Reader**: persistent "Private AI draft · review not verified · unpublished" strip; figure → exact source quotes → interpretation → questions → sources → folded coverage and generation record. A model that returns only its qualifier is reported in one line as extraction, not analysis.
- **Evidence**: the whole acquired excerpt, line by line, with every exact quote highlighted in place; recorded permissions; what cites it; the original.
- **Save and resume**: private saves are separate from Saved research; the desk offers "Continue reading" after a relaunch.
- **Connection**: session-file importer (bounded, read once, cleared) and manual entry. No token is stored, shown or exported by the UI.
- **Debug only**: a labeled synthetic gallery that runs the real store, validator and persistence against hand-written loaders.

Private drafts never become a `ResearchBrief`, never enter Today's feed, Saved, the reviewed cache or the reading-data export, and have no share or export control.

## Commits on this branch

`df5a696` decision and data needs · `986c6a5` workspace, reader, evidence · `c1d4e4d` integration notes · `1bfc4a6` session-bound pinning, folded record, Welcome entry · `7ba6e99` accessibility-size and recovery polish · `895698c` full-excerpt evidence, `availableDraft`, hero-to-reader continuity · `88c1f03` one reader across save, position recorded at save time.

Files: new `App/OwnerWorkspace.swift`, `App/OwnerWorkspaceViews.swift`, `App/OwnerDraftReader.swift`, `App/OwnerWorkspacePreview.swift` (`#if DEBUG`); small edits to `TodayViews`, `CompanyViews`, `SettingsViews`, `OnboardingViews`, and a capped resume pill in `BriefViews`. No edits to models, API, store, persistence, `ResearchApp`, project, backend or contracts.

**This branch does not build alone.** It needs root's store/persistence, GPT's owner models/client, the `ResearchApp` environment injection and project references. Verified build: Debug for the iOS 27 simulator, this branch laid over focus-08's working tree, `BUILD SUCCEEDED` after each commit above. I did not run a Release build, the backend checks or the native lifecycle checks; root reports those.

## Verified, and how

Device: `Fable13 iPhone 17e` simulator (390 pt), iOS 27.0. Details and limits in `tasks/FABLE-13-RUNTIME-HANDOFF.md`.

| Check | Result | Method |
|---|---|---|
| Company figure card → reader | Opens with the system zoom; the lead figure then arrives by position and opacity. Digits are the same exact string before, during and after. | Real tap. `G-01` shows before, a captured mid-transition frame, and after. |
| Source and return | Token opens evidence with the quote highlighted; Done returns to the same position with the token marked viewed. | Real taps. `G-02`. |
| Save | Archive button saves; position and viewed marks are kept. | Real taps. `G-03`, `G-04`. Found and fixed a bug where saving rebuilt the reader. |
| Relaunch and resume | After terminate and relaunch with no session, the desk offers Continue reading and resumes at the saved section. | Real taps and a real process relaunch. `G-05`, `G-06`. Goes through root's persistence. |
| Light, default size | Desk, company, reader, evidence, status, connection, Welcome, Today, company entry, and recovery states render without clipping. | Launch-argument screenshots `L-01`…`L-15`. Not gestures. |
| Light, AX5 | Same screens wrap fully; three issues fixed (icon overflow, oversized resume pill, long preamble). | Launch-argument screenshots `A-*`. Not gestures. |
| Dark default | Parity for desk, company, reader, evidence. | Launch-argument screenshots `D-*`. |
| Real drafts | The MSFT attempt-04 and NVDA-01 DTOs decode, validate and render: three MSFT comparisons, table-row quotes found and highlighted in a 6,000-character excerpt, the NVDA tab-separated rows shown with their surrounding lines. | Launch-argument screenshots, kept **out of the repository** because those sources record no excerpt or derivative display permission. |
| Reduce Motion | With the setting on, the reader opens and shows the final figure. | Real tap, end state only (`M-01`). |

## Added after the first record (1:23–1:48 PM)

Commits `b18492a`, `2311f38`, `3f5a6e8`, `eaf18d1` and the one that adds this section. All built Debug for the simulator over focus-08's working tree.

| Change | Checked how |
|---|---|
| Quoted table rows and excerpt table lines lay out as wrapping cells. Before this, AAPL's operating-income row showed `133,0` for `133,050`. | Launch-argument screenshots of the real AAPL, TSM, ANT and GOOG DTOs (not committed). |
| A snake_case metric identifier displays in words (GOOG `operating_income`). | Same. |
| Desk rows show each company's exact lead figure. | Launch-argument screenshots `L-01` (connected, read through the store) and `L-15` (offline, from the saved copy), `A-01` at AX5. |
| A draft with no comparison reveals its first exact statement instead of a figure; a bare table row in the company card says its column headings are in the excerpt. | Launch-argument screenshot of the real ANT DTO (not committed). |
| The reader ends with "Next": the original filing, then the next priority company with something readable. | **Not seen on screen.** The synthetic scenarios have only one company with drafts and disable links, so the section is correctly empty there. Needs root's real five-company server. |
| Removing a private save reloads the version from the session. | **Not exercised.** |

The desk's sequential figure reads were exercised only against the synthetic loaders (one company with a draft). Five real companies in a row against the real server is untested.

## Real authenticated run (2:00–2:06 PM), real taps

On root's integrated build against root's live owner server: session-file connect, connected desk with all five priority companies and real figures, open the Apple draft, source and return, save, terminate, relaunch, resume. All passed. Step-by-step record, caveats and the one defect it exposed are in `tasks/FABLE-13-STATUS.md` under 2:10 PM. This supersedes "the real owner server" and "the session-file importer" in the not-verified list below; the manual token path remains unexercised.

## FABLE-15 refresh and motion (2:57 PM onward)

Commits `8f48668` … `c12b707`. Full log in `tasks/FABLE-13-STATUS.md`.

| Item | Result | Evidence |
|---|---|---|
| Number continuity, desk row → reader | The row's exact figure zooms into the reader's content; the reader's lead figure eases in by opacity and about six points. Only the final supplied strings are ever rendered. | Real recording, 81 frames across about 0.9 s, real Apple draft over live HTTP. Private, not committed. |
| No-figure draft | First exact source statement eases in instead. | Real recording, 92 frames, real ANT draft. Private. |
| Placeholder mid-transition | Found in the first recording; fixed in `c2bb2d6` by sharing the draft the row already holds. | Second recording shows no placeholder. |
| Reduce Motion | Final static figure in the first frame after the tap; app reported "System Reduce Motion is on". | Real tap, stills only. The instant of transition was not captured. |
| Compact comparison rows | Render, expand in place and in view, source → Done returns to the same position with the row open. | Real taps on the real MSFT draft. The in-view fix took two attempts (`a9618ce` did not work; `09a67f0` does). |
| Pull to refresh, service up | The pull runs `refreshDrafts`; read time on screen advanced. | Real gesture, synthetic loaders. Not yet repeated against the live server on the build that shows the time. |
| Pull to refresh, failing | Spinner for the duration of the reads, rows and figure retained, one notice with the earlier read time. | Real gesture, scratch-only loader that fails on the second read. |
| Pull to refresh, **real outage and recovery** | Up: read time 3:49:14 → 3:49:47. Down: spinner, all rows and figures retained, the 3:49:47 time kept, one notice, no retry. Up again, same session: read time 4:04:43, notice cleared. | Real gestures against root's real service across a controlled stop and restart. Earlier pulls that showed nothing never started a refresh: under heavy load my injected drag barely moved the list. |
| Client behaviour on a dead port | `offline` in under 0.1 s. | Real `OwnerResearchAPIClient` built for macOS against an unused loopback port with a dummy token. Not the simulator, not root's service. |

Not done under FABLE-15: AX5 on the new screens, the company-card → reader path on real data in a recording, VoiceOver.

## FABLE-14 returning owner (2:25–2:45 PM), real taps

Implemented in `631b840` and accepted in five cases by real gestures against root's live owner server: quit from inside the desk as an existing owner, look-and-close, true first use with connect and save, ordinary sample entry, and close-after-use. All passed. Details in `tasks/FABLE-13-STATUS.md` under 2:45 PM, with two further defects found and fixed on the way (`16207bf`, `81dea6a`).

## Added while root held the simulator (after 1:48 PM) — built, not run

`5dd6e22`, `7286103`, `b86dbad`, `49c2be8`, `96780c0`. Listed with their dependency on root's `readDraftForDesk` helper in `tasks/FABLE-13-STATUS.md`. None of these has been seen on a device; the "Verified" table above does not cover them.

## Not verified

- **No motion clip.** `simctl recordVideo` dropped every intermediate frame on this Mac, and single screenshots take about 1.5 s. The evidence for motion is one real mid-transition frame, not a recording.
- **Reduce Motion mid-transition** was not captured. The lead figure is set without animation when the setting is on, by code; the zoom's reduced form is the system's.
- **Number motion is positional only.** The figure's digits never animate here, because a private version is immutable and a different version is a context replacement. This is a deliberate reading of `NUMBER-MOTION-REFERENCES.md`; it is not the count-up in the first Cosmos reference.
- The session-file importer, manual token entry and the real owner server. I did not read, type or handle the token.
- Entry taps from Welcome, Today, Settings and the company page; desk rows other than Continue; the multi-source picker; "Next highlighted passage"; removing a save; the saved list; pull to refresh.
- VoiceOver. Labels were written, including surrounding excerpt lines and repeated-match warnings, but nothing was listened to.
- Expiry while a draft is open. `availableDraft` is used on every display path; no expiring fixture was run.
- A physical device. Loopback is unreachable from one anyway.
- Whether anyone other than the owner would pay for or return to this. Untested.

## Notes for GPT on draft quality, from reading the real drafts in the UI

- **MSFT attempt-04**: figures and exact rows are useful. The interpretation is only the qualifier and the question is about how to write the summary. The reader now says so plainly.
- **NVDA-01**: has a real interpretation and business questions, but **no comparisons**, so the company page has no anchored figure; and one fact is a raw tab-separated row (`Operating income\t77,520\t\t\t36,010…`) that is hard to read without its column headers. A typed comparison for revenue and operating income would give NVDA the same first screen MSFT has.
- Titles such as "Revenue Surges as Shareholder Returns Continue" read as a headline with a verdict. The reader labels everything as unreviewed, but a neutral title would match the rest of the product.

## Screenshots

`tasks/FABLE-13-screenshots/`: 33 files, synthetic fixture content only. `L-` Light default, `A-` Light AX5, `D-` Dark default (all launch-argument); `G-` real gestures; `M-` Reduce Motion end state.

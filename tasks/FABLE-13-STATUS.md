# Fable 13 — status and needs

Claude lane (Fable 5.2), branch `claude/core-workflow-13`, worktree `investment-research-fable-core-13`. Newest entry first. Decision: `tasks/FABLE-13-DECISION.md`. Result: `tasks/FABLE-13-RESULT.md`. Runtime: `tasks/FABLE-13-RUNTIME-HANDOFF.md`.

## 4:52 PM PT — FABLE-17 Check SEC filings: built and run on device against synthetic receipts. Ready for root's real endpoint.

**Head for root: the commit carrying this note; code head `4c81117` plus one wording commit.** Needs one project reference: `App/OwnerFilingCheckViews.swift`.

| Commit | What |
|---|---|
| `d2faa84` | AX5 fixes: Settings row symbols no longer collide with titles; Today private entry shows the whole draft title. |
| `ab7673d` | New `App/OwnerFilingCheckViews.swift` + wiring. `OwnerWorkspaceView` owns one `OwnerFilingCheckStore`, adopts on appear and on `sessionID`, `isConnected` and `companies` changes with `{ try await owner.checkFilings(symbols: $0) }` only while connected. The desk shows `OwnerFilingCheckSection(companies: priority)` only while connected and `snapshot(for: owner.sessionID)` exists. **No request on adopt, render, connect, navigation or pull-to-refresh.** The Debug gallery gets invented receipts. |
| `4c81117` | Compaction after seeing it: shared explanation and clock stated once; one newest filing per company with the rest behind "Show N more". |

How it reads: scope line + **Check SEC filings**; while checking, "Checking sec.gov… one bounded lookup, up to 12 seconds." with earlier results left in place; then a one-line summary in words and a row per company: `firstSnapshot` → "3 recent filings"; `newToLastCheck` → "1 new since your last check", the filing marked new; `noNewWithinCheckedWindow` → "Nothing new in the checked window"; `failed` → "Couldn't be checked" with the reason for `check_deadline_exceeded` / `metadata_unavailable_or_invalid` and the earlier successful result with **its** clock. Clocks: "sec.gov contacted …" for `network`, "From metadata retrieved …, reused from cache. Not a new SEC contact." for `cached_snapshot`, a neutral line for `unknown`. A filing whose `filingId` equals a stored or saved draft's `eventId` gets "A stored private draft was built from this filing · open it"; I checked the two identifier shapes are the same (`sec:<cik>:<accession>`). Quiet and failed rows always carry a way on to the stored draft or the company page.

Run on `Fable13 iPhone 17e`, Dark, real taps, scratch harness scenario `stored` (invented receipts, labeled synthetic, links disabled):

| Step | Seen |
|---|---|
| Desk opened, connected | Section idle with scope line and button. No check had run. |
| Tap Check SEC filings | Checking line, then "First look this session for 5 companies…" and five rows. |
| Tap Check again | Earlier results stayed during the check. Then NVDA 1 new (marked), ANT/AAPL/TSM nothing new, GOOG couldn't be checked with its earlier result and the earlier clock (4:46 vs 4:47). |
| Tap "Open ANT: drafts and filing index" on a quiet row | ANT company page. Back returned to the desk with the filing results still there. |
| Tap Check again | All quiet; "reused from cache. Not a new SEC contact." |
| Stored-draft read time | Unchanged throughout (4:46:37 PM). Filing checks and draft reloads are separate. |

**Not yet done for FABLE-17:** the real endpoint (waiting for root to activate it; then first check, quiet repeat, original link and return, and return to a real stored brief by tap); a global failure on device (code path: caution notice + "Your stored drafts are unchanged" + Check again); disconnect clearing on device; the "draft built from this filing" link on real data; "Show N more"; AX5 and Light for this section; VoiceOver.

## 4:29 PM PT — GPT-28 Settings review addressed; held-cache fix run on device; filing-check section planned

**Head for root: `3344eb0`** plus this note. Device is on that head, Dark, launched normally.

### GPT-28 (Settings panel)

| Review item | State |
|---|---|
| Persistent close while scrolled | Done in `552d32a` (pinned Back on an opaque bar). Seen on device scrolled to Appearance/Help and to the Developer section: Back stays put, nothing shows through the status bar. |
| Interaction shield under the panel | `3344eb0`: the background is `.allowsHitTesting(false)` and `.disabled` for as long as the panel is mounted, which spans the whole entrance and exit, in addition to being hidden from accessibility. Not separately proven by a tap-through attempt mid-transition. |
| Pushed child Back | Verified by tap in Dark: Privately saved versions, Connect research, Help & support and Review local reading data each show the native back control, and it returns to Settings. |
| VoiceOver focus | `3344eb0` posts a screen-changed notification on entry and after exit. Not listened to. |
| Launcher lost `.destructive` role | The Reset row is tinted with the caution color and still requires the system alert with a destructive Reset. Left as is. |

### Held-draft cache `d87f640`, on device

Connected in Dark through the staged file. Desk rows showed Apple, TSM figures from the keyed cache. Tapping the TSM row opened the reader directly on content (`+75.05%`, both TWD figures) with no placeholder. The expiry and eviction paths remain covered only by the 18 host checks.

### Plan: "Check SEC filings" on the private desk (no code yet; waiting for root's landed native interface)

Read `docs/PRIVATE-OWNER-API.md` § Optional manual filing check. I will build presentation only against `OwnerFilingCheckStore` once root sends the exact interface; no Foundation, no automatic check on connect, render, refresh or adopt.

Placement: one compact section on the desk, under the five company rows and above "Other companies".

- **Idle** (nothing checked this session): one line of scope and one button.
  "Check SEC filings" · "Looks at filing titles and dates on sec.gov for your five companies. It reads no filing text, writes no draft and monitors nothing."
- **Checking**: the button becomes a quiet "Checking sec.gov…" line; company rows and drafts stay exactly as they are. Bounded by the server's 12 seconds.
- **Complete**: one compact row per company, in desk order, with its outcome in words:
  - `firstSnapshot` → "Recent filings" with the newest one or two (form type, filed date, link to the original). Labeled as a first look: "First check this session. These are recent, not necessarily new today."
  - `newToLastCheck` → "N new since the check at {time}", each new filing listed with its original link.
  - `noNewWithinCheckedWindow` → "No new filings in the checked window since {time}." plus the way on: the newest dated original, and the company's stored draft if there is one. Never "nothing happened".
  - `failed` → "Couldn't check {symbol}: {message}", with the stored draft and filing index still offered.
- **Failed** (whole check): one caution notice with the message and "Check again"; stored research untouched.
- **Clocks, kept apart**: when the app asked, when SEC metadata was retrieved, and whether it was reused from cache. One caption line.
- **A filing notice is not a brief.** Where the item identifiers allow it, a filing that matches a stored draft's source event says "A stored private draft covers this filing" and opens it; otherwise "No private draft covers this filing." I need the item ID shape from the landed interface to know whether that match is sound; if it is not, I will leave it out rather than guess.
- Aliases (GOOG/GOOGL) shown as the server reports them; no merging on my side.

Questions for root when the interface lands: the item fields (form, filed date, URL, ID), whether observations carry the registry symbol or the issuer, and whether the previous check's time is exposed for the "since" wording.

## 4:22 PM PT — Settings from the right: accepted on device. Reader bound to symbol + version.

**Head for root: `552d32a`** plus this note.

| Commit | What |
|---|---|
| `7a4af2e` | Settings is a trailing-edge panel built from the app's own components. One-line change in `ResearchApp.swift` (`.sheet` → `.settingsPanel`); take that line, not my copy of the file. |
| `0b1b14d` | Reader's foreground-request checks require `requestedDraftSymbol == symbol` **and** `requestedDraftID == versionID` (loaded, failed, loading suppression and re-request). No retry loop. Needs root `9b5cc75`. Built; the alias case itself is not exercised on device (it needs GOOGL and GOOG opened on one version). |
| `10d523f` | Panel is mounted off screen, then slid in. Found by recording: the first build of the panel used up the insertion animation, so the entrance was invisible. |
| `552d32a` | Back is pinned on an opaque top bar. Found on device: content showed through the status bar and Back scrolled away. |

Settings acceptance on `Fable13 iPhone 17e`, real taps, three short recordings (private scratch):

| Check | Result |
|---|---|
| Enters from the right | Recording after `10d523f`: the panel is seen at partial positions travelling in from the trailing edge. |
| Leaves to the right | Recording: Back slides it out to the right, Today revealed behind. |
| Reduce Motion | Recording with the system setting on: cross-fade in place, no travel. Setting restored to off. |
| Navigation inside | Privately saved versions pushed and popped inside the panel. |
| Reset | Alert appears over the panel; Cancel returns. (Reset itself was exercised earlier today on the old sheet; not repeated here.) |
| Export | System destination picker appears; dismissed without saving so no file was added beside root's staged session file. |
| Theme | Tapping Dark switched the whole app at once. The device is now on **Dark**. |
| All actions kept | Sample source, connect research, private desk entry + Today toggle, privately saved versions, theme, help, review/export/reset, Debug previews, version line: all present. |

Not done for Settings: an edge-swipe to close (the panel has a pinned Back and the VoiceOver escape action, but no interactive swipe; adding one safely needs the navigation depth, which the current link style does not expose), AX5, VoiceOver listened to, Help and Connect research sub-screens opened, and sample-source switch from the panel.

## 4:08 PM PT — RECOVERED without reconnecting. Outage test complete.

Service back at 4:01:52 PM. Real pull at 4:04:40 PM on the same connected desk, same session, no file import:

- Before the pull the failure notice was still showing with the 3:49:47 PM time.
- The spinner ran during the pull.
- After it: notice gone, all five rows and three figures intact, desk line "Stored drafts read **4:04:43 PM**".

So the full sequence is verified by real gestures against the real service: up (3:49:14 → 3:49:47), down (rows, figures and the 3:49:47 time retained, one notice, no retry), up again (4:04:43, notice cleared).

**Next on the device, in this order:** install the current head and run by tap (1) the held-draft cache fix `d87f640`, (2) the Settings panel below; then hand the device over in root's requested state.

### Settings from the right — commit on top of `d455e56`, isolated

The user asked for Settings to enter from the right, not as a bottom sheet, in the app's visual language. Three files: `SettingsViews.swift` (panel modifier, row and section components, the rebuilt screen), `OwnerWorkspaceViews.swift` (the owner section restyled to match; two sub-screens on the canvas) and **one line in `ResearchApp.swift`** (`.sheet(isPresented: $router.showSettings) { SettingsView() }` → `.settingsPanel(isPresented: $router.showSettings)`). My copy of `ResearchApp.swift` is the old base without root's owner-store injection, so please take only that one-line change, not the file.

Built for the simulator. **Not yet run on a device**: dismissal, navigation into sub-screens, the exporter and reset alert from inside the panel, and Reduce Motion are all still to check.

## 4:00 PM PT — CAPTURED. Root, please restart the owner service.

**Outage pull recorded on the real server. Restart whenever ready; I will pull again without reconnecting and record recovery.**

Service down since 3:56:06 PM. Build on device: `c12b707` over root's tree, launched normally, connected since 3:49 PM. Real pull gesture at 3:58:55 PM:

| Asked for | Seen |
|---|---|
| Spinner | Shown during the pull. |
| Retained rows and figures | All five priority rows, their titles, and `+18.80%`, `+75.05%`, `+29.93%` unchanged. Nothing blanked or substituted. |
| Original clock | Notice and desk line both still say **3:49:47 PM**, the time of the last successful read. |
| Failure note | One notice above the rows: "Couldn't refresh your companies. Showing what was read at 3:49:47 PM. The private owner server is unavailable. Saved research remains separate. Pull down to try again." |
| Retry or substitution | None. The desk stayed connected and idle. |

**Why the earlier passes showed nothing: my injected gesture, not the app or the store.** Three earlier pulls in this outage (3:56:21, 3:57:39 and one fast scroll) and the three in the first outage left no notice. The Mac was at load average 20 or more each time, and an injected drag then barely moves the list (about 20 points for a 550-point drag in the one I held), so no refresh started. The pull that worked used fifteen touch samples over about four seconds and visibly moved the list about 220 points before the spinner appeared. So the correct statement is: **one verified real-outage pull behaved correctly; the others never started a refresh.** I cannot say from this how a real finger behaves under the same load, though a real finger does not depend on injected sample timing.

## 3:54 PM PT — GPT-25 review fixed in `d87f640`; still READY 2 for the outage

**Root: the held-draft cache review is addressed in `d87f640`. The device is still holding a connected desk (on the earlier `c12b707` build) for the outage; stop the service whenever you like.**

| Review point | Change | Checked |
|---|---|---|
| 1. Alias hit returns the wrong company wrapper | Keyed by `(requested symbol, version)`. A hit must carry that company on store and on retrieval; a draft whose `company.symbol` differs from the requested symbol is not stored. DTO unchanged. Reader's loaded and pinned drafts also check the company. | Host check: same version not served for another symbol; mismatched company not stored; DTO returned unchanged. |
| 2. Expired presence gives endless loading | Every skip guard uses `readable(symbol, version, in: owner)`, which applies `availableDraft` on each use. An entry that stops being readable is read again once; a failure is remembered and the entry dropped. Company page shows "can't be shown now" with Try again when nothing is in flight; the reader asks once when its draft stops being readable and then shows the server's answer. | Host check with the store's injected clock: present but not readable while validation refuses; readable again when it accepts. The two terminal screens are **not yet seen on a device**. |
| 3. No finite bound | 12 entries, 1.5 MB measured on the encoded DTO, 48 remembered failures, oldest first. No Unicode normalization; bytes are counted on the DTO as held. | Host check: capped at 12, oldest evicted, newest intact, failure memory bounded. |
| Companion: pin before eviction | The reader pins a draft opened from the cache on entry, with its session; the company page pins the one it shows. | Code path only. Needs a device run with more than 12 versions to see eviction under an open reader; not done. |

Host check: 18 assertions against root's real `OwnerResearchStore`, validator and persistence types, built for macOS with the cache class and synthetic fixture extracted verbatim. Script and build line are in `tasks/FABLE-15-held-cache-check.swift.txt` for root to adopt or discard. It is not wired into any runner and I did not add it under `tests/`.

## 3:50 PM PT — READY 2: root, please stop the owner service now

**Connected private desk is on screen on the build at `c12b707` (plus documents), reconnected 3:49 PM through the staged session file. Stop the service when ready; I am watching port 8788 and will pull once as soon as it is down, then say CAPTURED.**

Live refresh with the service up, by real pull gesture at 3:49:46 PM: the spinner showed during the pull and the desk's line went from "Stored drafts read 3:49:14 PM" to "Stored drafts read 3:49:47 PM". All five rows and the three figures unchanged.

Correction to the 3:40 note: the missing spinner in the first outage pass was probably a capture artifact. The Mac was at load average 20–47 then and screenshots were 1.5 s apart; at today's lower load the same gesture shows it. The missing failure note in that pass is still unexplained and is what this pass is for.

## 3:40 PM PT — outage test, first pass: INCONCLUSIVE. Root, please restart the service.

**Root: please bring the owner service back up now. I need it up to reconnect on a new build; then I will ask for one more short outage (about two minutes).**

What happened while the service was down (3:30:56 PM onward), on the build at `09a67f0`, connected desk, three real pull gestures (3:31:32, 3:32:20, 3:33:31):

- **Retained:** all five rows, their titles and the three figures stayed exactly as they were. Nothing was blanked, substituted or marked current.
- **Not seen:** any failure note, and any refresh spinner, in 20–23 seconds of 1.5-second screenshots after each pull. That build prints a per-row "couldn't recheck" suffix when a list read fails, so either the reads had not failed yet or the pull did not start them. I could not tell which, because the desk showed no read time unless a read failed.

What I did about it:

- `9affb1c`: the desk's connection line now shows **when the lists on screen were read, to the second**, and "Checking again…" while reads are in flight.
- `70687d5` + the commit carrying this note: a failed refresh is stated **once, above the rows**, with the time of what is shown; the per-row suffix is gone.
- Checked by real gestures against synthetic loaders (scratch harness, no server): a pull with working loaders moved the read time from 3:35:26 to 3:35:44, so `.refreshable` → `refreshDrafts` does run. A pull against a loader that succeeds once and then fails showed the spinner for the whole 1.5-second read, kept the rows and figure, and ended with "Couldn't refresh your companies. Showing what was read … The private owner server is unavailable. Saved research remains separate. Pull down to try again."

So the UI path is right against synthetic failure. **What is still unexplained is the real outage**: no spinner and no error within 20+ seconds. One possibility worth root's attention: with the real client, a list read against the stopped service may not fail promptly. The next pass will show it, because the new line says "Checking again…" for as long as reads are in flight.

Sequence I will run as soon as port 8788 is listening again (I am watching it, not touching it):

1. Reconnect with the staged session file. Pull once with the service up; record the read time changing.
2. Write "READY 2" here and say so. Root stops the service.
3. Pull once. Record spinner duration, whether "Checking again…" persists, the retained rows, the unchanged read time and the failure notice.
4. Say "CAPTURED". Root restarts. I pull again and record recovery without reconnecting.

## 3:32 PM PT — still READY for the outage; two more fixes

**Root: connected private desk is on screen now (reconnected 3:30 PM). I am watching port 8788 and will pull to refresh as soon as it stops listening, then again when it is back. Nothing else needed from me.**

Head `09a67f0` plus this note. Installed build is that head over root's tree at about 3:26 PM, launched normally.

- `09a67f0` **Compact comparison opens in view.** My first fix (`a9618ce`, scroll after expanding) did not work on device. Cause: the reader pins the top-level section at the top, and the rows were inside one section, so an opening row grew upward. Each comparison is now its own top-level scroll target and grows downward from where it was tapped. Verified by tap on the real MSFT draft: `+20.95%` opened with both figures visible. (That check ran on the MSFT DTO opened through the scratch harness, to avoid another reconnect; the tap was real.)
- **Reduce Motion by real tap.** With the system setting on, tapping the Apple row showed the final static figure in the first frame captured after the tap (about a second later) and six identical frames after that. The app's own Debug number-motion screen read "System Reduce Motion is on" during the run, so the app had registered it. I could not capture the instant of the transition, so "no translation under Reduce Motion" rests on the code path plus that end state. Setting restored to off.
- Seen live: after reconnecting at 3:24 PM the desk showed a newer Apple draft ("Annual Results and Revenue Mix", 1 more stored) without any change on my side.

## 3:20 PM PT — FABLE-15: READY for root's controlled service outage

**Root: the dedicated simulator is on a connected private desk now, waiting. Stop the owner service when convenient and tell me; I will pull to refresh, record the result, and pull again after you say it is back.** I am not touching the service, the token or the session file's contents.

Head `c2bb2d6` plus this note. Installed on `Fable13 iPhone 17e`: this head laid over root's tree at about 3:13 PM (includes `refreshDrafts` and the 32-burst factory if the running service has it), launched normally, connected through the staged session file by taps.

| Commit | What | Checked |
|---|---|---|
| `8f48668` | Desk rows are zoom sources for their draft; adopts root's "table excerpt" wording. | Real recording, below. |
| `a9618ce` | An opened compact comparison scrolls into view. Found by tap: the detail opened above the visible area. | Built; **not yet re-run on device**. |
| `4388a88` | Desk `.refreshable` awaits `owner.refreshDrafts(symbols: prioritySymbols)`. | Real pull gesture with the service up: list pulled down, settled within about a second, all five rows and figures retained. The spinner itself was not caught by a 1 fps screenshot burst. Failure path awaits root's outage. |
| `c2bb2d6` | Drafts the open workspace already read this session are shared by desk, company card and reader (memory only, session-bound, revalidated). The reader no longer re-requests a draft the row is already showing. | Real recording, below. |

### Motion, from two real recordings (the two allowed attempts; both kept private)

`simctl recordVideo` worked this time (load average 9–11): 92 and 81 frames, 60-odd of them across each one-second transition.

1. **Desk row → reader, ANT (no comparison).** I meant to tap Apple and hit the ANT row. Useful anyway: zoom from the row, then a visible "Opening the stored draft…" placeholder for about half a second, then content, with the first exact source statement easing in by opacity and a few points. The placeholder was the defect fixed in `c2bb2d6`.
2. **Desk row → reader, AAPL, after the fix.** Zoom from the row carrying `+18.80%` directly into the reader's real content, no placeholder. The reader's lead figure then eases in by opacity and about six points of vertical position over roughly 0.4 s. In every extracted frame the only numerals are the final supplied strings: `+18.80%`, `133050`, `158063`. No intermediate or partial values, no count-up.

What the recordings do not show: Reduce Motion (next), the company-card → reader path on real data, and anything at AX5.

### Compact comparisons on the real MSFT draft, by real taps

Desk → Other companies (expanded by tap; six registry companies listed as not checked) → Microsoft → card → reader. The second and third comparisons render as compact rows (`+20.95%`, `+32.01%` with metric and period). Tapping one expanded it; its source token opened evidence; Done returned to the same position with the row still open and the token marked viewed. Defect: the opened detail landed above the visible area (fixed in `a9618ce`, not yet re-run).

## 2:45 PM PT — FABLE-14 returning owner: implemented and accepted by real taps

**Head for root: `81dea6a`** plus this note. Code commits since `7e365dd`: `631b840` (return flow), `16207bf` (quoted-table rows), `81dea6a` (Close on deeper screens, Today order).

### The fix (`631b840`, `App/OnboardingViews.swift` only)

Onboarding used to finish only in the desk cover's `onDismiss`. Now, once a desk opened from Welcome has actually been used (a session connected, or a private save exists), a plain `@AppStorage` flag `owner.finishOnboardingAtNextStart` is set. Closing the desk finishes onboarding at that moment. If the app is quit from inside the desk, the next start finishes it **before Welcome is shown** and lands on Today, where the private entry and its Continue row are. The flag is read once when the screen is created, so setting it mid-run cannot replace the Welcome that is presenting the desk and tear down the reader. It is cleared when consumed. It holds no token, address or source content. `ResearchApp.swift`, the stores and persistence are untouched.

A desk that was only opened and closed leaves the user on Welcome. Sample entry is unchanged.

### Acceptance, all by real taps on `Fable13 iPhone 17e`

Build: root's working tree at about 2:25 PM with this branch laid over it, launched normally (no `-ownerQA`), with root's two test-only Files plist flags added to the product so the staged session file is selectable. Server: root's owner server on `127.0.0.1:8788`. The session file was selected in the picker and never opened, previewed or logged.

| Case | Steps | Result |
|---|---|---|
| A. Existing owner | Welcome → Private desk (two private saves present) → `simctl terminate` without closing → launch | **Today**, no Welcome. Continue row for the TSM draft; tapping it resumed at "What the source says". |
| B. Looked, did not use | (after removing saves and resetting) Welcome → Private desk, not connected, nothing saved → Close | **Welcome** again. |
| C. True first use | Welcome → Private desk → Connect → Choose session file → connected desk → NVIDIA → scroll → save → terminate without closing → launch | **Today**, no Welcome. Continue row for the NVDA draft; tapping it resumed at "Possible interpretation" with the pill. Session did not survive (desk said not connected). |
| D. Ordinary sample | (after reset) Welcome → Explore sample research | Fictional sample brief opened with its Sample banner, as before. |
| E. Used, then Close | (after reset, one private save present) Welcome → Private desk → Close | **Today** with the private entry. |

Also exercised by tap for the first time in these runs: Settings › Private owner workspace (section renders; "2 of 20"), Privately saved → Remove all → confirm (list emptied), Settings › Reset (Welcome returned each time), the Today Continue row, and Close from inside a draft.

### Retest on root's rebuilt product (2:18–2:23 PM)

`/tmp/investment-root-owner-ui/…/Research.app` installed over the existing app; staged file and the Apple save survived. Connect by session file → desk (figures with their periods, read through `readDraftForDesk`) → TSM draft → E1 evidence → Done → scroll → save → terminate → launch → Welcome → Private desk → Continue → resumed at the saved section. All passed. That build predated the return-flow fix, which is why it still showed Welcome.

### Found during these runs

- **Fixed, `16207bf`:** my row-preserving change from `7e365dd` showed the real TSM table one cell per line, because extraction had put many cells on their own lines. Lines with several tab-separated cells stay rows; runs of single-cell lines flow together. Seen correct on device afterwards.
- **Fixed, `81dea6a`:** leaving a draft opened from Today's Continue row took three taps (back, back, Close). Company and draft screens now have Close. One tap confirmed on device.
- **Fixed, `81dea6a`:** in sample mode Today showed the private card directly under "Sample data · fictional". The private entry now comes before the status lines. Seen correct on device at 2:44 PM (Settings → Use fictional samples → Today).
- **For root to decide:** Settings › Reset leaves private saves in place (as root specified), so after a reset a returning owner with saves sees Welcome once and is back on Today as soon as they open and close the desk. That is consistent, but worth knowing.
- The Mac was under heavy load throughout (load average 11–35). Taps registered 2–15 seconds late. One early double-tap landed on the wrong screen; after that I confirmed each screen before the next tap.

### Device state now

My scratch build (`81dea6a` over root's tree, test plist flags, inert harness code) is installed. Onboarding complete, **fictional samples selected** (set at 2:44 PM for the check above), no companies followed, not connected, **one real private save (NVDA)**. The staged session file is still in the app's Documents. Reviewed reading state was reset during the tests. Real-content screenshots are in my scratch directory (`J-*`, `K-*`), not committed.

## 2:10 PM PT — real authenticated flow verified by real taps; one defect fixed

**Head for root: `7e365dd`** plus this note.

Run on root's integrated build (`/tmp/investment-root-owner-ui/…/Research.app`, no harness, launched normally) on `Fable13 iPhone 17e`, against root's owner server on `127.0.0.1:8788`. Every step was a real tap or swipe through the iOS simulator touch tool. I selected the staged session file in the system picker and did not open, preview, zoom or log it.

| Step | Result |
|---|---|
| Desk → Connect → Choose session file → Browse → On My iPhone → Research → the one JSON file (159 bytes) | Picker returned, the sheet dismissed, the desk showed connected. |
| Connected desk, after its reads finished | All five priority companies listed real stored drafts. AAPL `+18.80%`, TSM `+75.05%`, GOOG `+29.93%` appeared on their rows. NVDA and ANT showed titles only (their drafts have no comparison). |
| Apple row → draft | Opened; header read "Read from the owner server Nov 19, 2026 at 2:03 PM". |
| Source token E1 → evidence | Opened at the medium detent with the E1/E2 picker and highlighted passages. Done returned to the draft. |
| Swipe to the source statements, then the archive button | Saved; position kept; E1 tokens still marked viewed. |
| `simctl terminate`, then launch | App returned to Welcome (onboarding completes only when the desk is closed). Welcome → Private desk showed **Not connected**, "Continue reading" for the Apple draft, and Apple's `+18.80%` from the saved copy. |
| Continue reading | Reader opened at "What the source says" with the "Resumed where you left off" pill. |

So: actual HTTP → native client → store → private save → process relaunch → resume works end to end, with no session surviving the relaunch.

**Defect found and fixed (`7e365dd`):** the newest real ANT draft's source statement is prose that extraction wrapped across lines. The card laid it out as table cells and captioned it "A table row as quoted". A tab still always marks cells; line breaks alone now do so only for short, mostly numeric pieces, and wrapped prose reads as prose. Checked the rule against every fact in the ten DTOs in `/tmp/investment-owner-pilot13` (by structure, in a script). A quoted multi-row table (ANT-06/07, TSM-02 quote whole tables of 1,200–1,400 characters) now keeps one row per line. **This fix has been built but not run on a device**; root's installed build predates it.

**Caveats on this run**

- My first two taps were issued back to back while the Mac was slow. The second landed on the desk before the Connection sheet appeared and opened the ANT page underneath it. The connection itself was a deliberate tap sequence; the ANT page was not. That is how the ANT defect was seen.
- Root's build was the older desk-read code (`loadDraft` polling), so I waited for the desk's figures before opening a draft, as asked. The `readDraftForDesk` version has not been run.
- Not covered in this run: disconnect and reconnect, the manual token path, a failed connection, removing the save, the Next section, the saved list, Settings and Today entries, pull to refresh, AX5, VoiceOver.
- Screenshots of this run show real draft text and are **not committed**; they are in my scratch directory as `H-05`…`H-13`.

Device state now: root's build running, private desk open from Welcome, **not connected** (relaunch dropped the session), Apple draft open as a private save in `PrivateResearch`. One real private save exists (AAPL). I am not touching the device further unless asked.

## 2:00 PM PT — two more code-only commits

**Head for root: `96780c0`** plus this note. Still code-only; the simulator is root's.

| Commit | What |
|---|---|
| `49c2be8` | Reader: comparisons after the first are compact rows (metric, period, exact signed result) that expand in place to the full figures, sources and method. The first stays in full. MSFT's three comparisons no longer put three screens ahead of the source statements. |
| `96780c0` | Each desk row's draft and the company page's lead are validated once per render and passed down, following root's 1–2 ms per validation measurement. Worst case on the desk drops from several validations per row to at most two. |

Root's prefetch race review (`GPT-20`) is addressed by `7286103` and `b86dbad`: neither the desk nor the company page calls `loadDraft` any more, and the reader re-requests if it is in front with nothing to show and the slot moves.

**Not verified on a device** (all since root took the simulator): source line in the reader header and company card, "Rests on" lines under an interpretation, period under desk figures, compact comparison rows and their expansion, the Next section with more than one company, the company page's own read, the reader's re-request, and all of these at AX5. They build for the simulator; that is all I can claim. When root releases the device, or in root's own pass, the things most worth looking at are the compact comparison row at AX5 and the "Rests on" block on a real draft.

## 1:57 PM PT — code-only while root holds the simulator

**Head for root: `b86dbad`** (this entry is committed on top of it; see `git log -1`). Nothing below has been run on a device.

| Commit | What | Needs from root |
|---|---|---|
| `5dd6e22` | Reader header and company card lead with the filing the draft is built from; desk figures name their period; each interpretation lists the exact quoted lines it rests on. | Nothing new. |
| `7286103` | Desk figures use `try await owner.readDraftForDesk(symbol:versionID:)`. No polling, no `loadDraft`, session and cancellation checks kept, no retry. | **`OwnerResearchStore.readDraftForDesk(symbol: String, versionID: String) async throws -> OwnerDraft`.** Does not build without it. |
| `b86dbad` | The company page's lead figure also uses `readDraftForDesk`, into its own session-bound state. **The reader is now the only caller of `loadDraft`.** If the reader is in front with nothing to show and `requestedDraftID` moves to another version, it requests again. | Same helper. Tell me if you would rather the company page not use a helper named for the desk; the read it needs is identical (validated, session-bound, cancellable, no foreground mutation). |

What I expect of the helper, so we agree: throws `CancellationError` on task cancellation; throws on a session change rather than returning a draft from the old session; returns a draft already validated for the requested symbol and version. The views still check `sessionID` and `versionId` after the await and pass anything they hold through `availableDraft` before showing it.

The simulator is root's. I left it on a fresh install of my scratch build, launched normally, with the private desk open from Welcome and the Connection sheet showing; not connected, no private saves. Real taps I completed before handing over: Welcome → Private desk, and desk → Connect. Both opened the expected screens.

## 1:37 PM PT — real drafts read through the UI; desk shows figures

Read the AAPL, TSM, GOOG, ANT, NVDA and MSFT DTOs in `/tmp/investment-owner-pilot13` through the scratch harness. All decode and validate natively. Fixed what they exposed:

- **Clipped numbers.** Tab-separated quoted rows ran off the right edge (AAPL operating income showed `133,0` for `133,050`). Quoted rows and excerpt table lines now lay out cell by cell and wrap; nothing is clipped, regrouped or reformatted. `b18492a`.
- **Machine metric names.** GOOG's `operating_income` displays as "Operating income". Supplied human labels are untouched. Better fixed at the source: see the note for GPT below.
- **Desk rows carry the number.** Each priority company's row now shows its draft's exact lead figure (`+18.80%` · Operating income · YoY) beside the title. Saved copies need no request. Otherwise the desk reads each newest stored draft once, one at a time, through `loadDraft`, and keeps the result only in view memory bound to `sessionID`. It stops when the desk leaves the screen so it does not compete with an open draft for the single detail slot.
- **End of a draft leads somewhere.** "Next": the original filing, then the next priority company that has something readable.
- Removing the private save of a version opened from disk now reloads it from the session instead of waiting.

**For root:** the desk makes up to five sequential `loadDraft` calls after lists load (one per priority company with a stored draft that is not saved). If the owner server's rate limits make that unwelcome, say so and I will gate it behind a tap, or use an overview endpoint if GPT adds one.

**For GPT, from the real drafts:**

1. `metric` should be one human label per concept. `operating_income` (GOOG) and `Operating income` (AAPL) are the same metric with two identities.
2. NVDA and ANT have **no comparisons**, so they have no anchored figure on the desk or company page. They are the two highest-priority names.
3. Quoted table rows arrive without their column headers (`Operating income\t158,063\t\t\t133,050\t\t\t123,216`). The UI shows the cells and the reader can open the excerpt, but a fact that names its periods would be far more useful than a bare row.
4. TSM and GOOG-01 questions ask about the document set ("Which filing section…", "Is the document set complete…") rather than the business. The same weakness as MSFT's question.
5. Titles with a verdict ("Revenue Surges…", "Operating income advanced…") read as headlines. A neutral descriptive title would suit unreviewed output better.

## 1:23 PM PT — root's review items done, gestures run, device released

Head is `88c1f03` plus the documents commit that adds this entry. Since `1bfc4a6`:

- `availableDraft(_:)` on every display path: loaded and pinned reader, company hero, evidence sheet (which replaces its text with an unavailable state if access ends while open).
- Evidence shows the **whole** excerpt line by line with quotes highlighted in place; long excerpts open at the first match in a bounded box with a next-passage control. VoiceOver reads surrounding lines and marks quoted ones; repeated-match and not-found warnings are visible text.
- Identical previous/current comparison quotes open as one passage.
- Hero-to-reader: system zoom from the figure card (iOS 18+, plain push before), then the reader's lead figure arrives once by position and opacity. No digit ever changes. Static under Reduce Motion.
- Found by real taps and fixed: saving rebuilt the reader (lost scroll and viewed marks). Position is now also written at save time and when the app leaves the foreground.
- `OwnerWorkspacePreview.swift` uses `init(files:factory:)` and `OwnerResearchLoaders(companies:drafts:draft:)`; tell me if those signatures move.

**For root:** the store needs `sessionID` and `availableDraft` as in focus-08 today; nothing else new. `ResearchApp` should call `refreshAccess()` on foreground as you described; the views only read.

**Still open on my side:** no smooth motion clip (recorder dropped frames; one real mid-transition frame instead), VoiceOver not listened to, importer and real server untested by me. Listed exactly in the result and runtime files.

**Next, unless redirected:** read the remaining real drafts (AAPL, TSM, GOOG, ANT when it lands) through the UI and fix whatever they expose; then Welcome and Today so the owner's first screen is his own companies rather than the fictional sample.

## Ready for root to integrate — commit `986c6a5` (12:17 PM PT, Nov 19)

Bound to root's concrete `OwnerResearchStore` per `focus-08/docs/OWNER-NATIVE-STORE.md`. My earlier protocol proposal is withdrawn; nothing in the tree uses it.

**Entry name: `OwnerWorkspaceView(start:)`** as requested. It owns its `NavigationStack` and is presented with `fullScreenCover`, so no shared `Route` change is needed.

### Project references root needs to add

| New file | Contents |
|---|---|
| `App/OwnerWorkspace.swift` | `OwnerWorkspaceView`, `OwnerRoute`, `OwnerWorkspaceStart`, `OwnerCoverage`, store/draft presentation extensions, `OwnerDraftTag`, Today and company entry views |
| `App/OwnerWorkspaceViews.swift` | `OwnerDeskView`, `OwnerCompanyPage`, `OwnerDraftHero`, `OwnerLeadFigure`, `OwnerConnectionView` (session-file importer + manual SecureField), `OwnerSettingsSection`, `OwnerSavedList` |
| `App/OwnerDraftReader.swift` | `OwnerDraftRouteView`, `OwnerDraftReader`, `OwnerDraftStatusSheet`, `OwnerEvidenceSheet` with exact-quote highlighting |
| `App/OwnerWorkspacePreview.swift` | `#if DEBUG` only. Synthetic gallery that runs the real store/validator/persistence against hand-written loaders in `Caches/OwnerSyntheticPreview`. |

Edited existing presentation files (small): `TodayViews.swift` (one entry row), `CompanyViews.swift` (one entry card, non-sample mode only), `SettingsViews.swift` (owner section + Developer row). **This branch does not build alone**: these reference the new files, root's store and the GPT models. It typechecks for `arm64-apple-ios17.0-simulator` when laid over focus-08's working tree.

### Store members the views use

`connection`, `isConnected`, `server`, `companies`, `priorityCompanies`, `listings`, `loadingSymbols`, `listErrors`, `requestedDraftID`, `selectedDraft`, `detailPhase`, `saved`, `persistenceWarning`, `connect(address:sessionToken:)`, `connect(bootstrapData:)`, `disconnect()`, `loadDrafts(symbol:)`, `loadDraft(symbol:versionID:)`, `isSaved`, `savedSnapshot`, `availableSavedDraft`, `save`, `removeSaved`, `setAnchor(_:for:)`, plus the `init(files:now:factory:)` and `OwnerResearchLoaders(companies:drafts:draft:)` initializers (Debug gallery only).

### Things root should know

1. **`setAnchor` writes the whole saved file on every call.** The reader debounces (700 ms after scrolling settles, and once on leaving), so it is not called per scroll tick. Fine as is; noting the reason.
2. **Possible edge in `OwnerLocalState` restore.** `savedAt` is encoded with second precision, `inspectedAt` can carry fractions, and restore requires `savedAt >= inspected`. A save made within the same second as the read could decode as earlier than the inspection and make the whole saved file unreadable on next launch. Not reproduced; worth a look (truncate both, or compare at second precision).
3. **Single detail slot.** The company page loads the newest stored draft for its hero and the reader loads the opened version; both go through `loadDraft`. The reader pins its draft in view state while connected so a later request does not blank it. Disconnecting drops an unsaved open draft, as the store intends.
4. **Today/company entries are opt-in.** Hidden until the owner opens the desk from Settings (`@AppStorage("owner.showOnToday")`, a presentation preference, no credential). A build where nobody opens the owner section looks exactly like the reviewed reader.
5. **Reset copy is unchanged**, per root. Private saves have their own remove controls in Settings › Private owner workspace.
6. **Excerpt copying** is offered only when a source's `excerpt_display` is true. Private inspection shows the excerpt but does not make it selectable otherwise.
7. **Weak model output is shown as weak.** If an interpretation is only its required qualifier (the MSFT attempt-04 case), the reader says "No interpretation was written… treat this draft as extraction and arithmetic, not analysis" instead of printing the label as analysis.

### Not done yet

- Simulator acceptance (Light default + AX5, Reduce Motion, save → relaunch → resume, recovery states). In progress next; results go to `tasks/FABLE-13-RESULT.md`.
- Real-server run against the MSFT attempt-04 draft: needs root's session file through the importer; I will not read or type the token.

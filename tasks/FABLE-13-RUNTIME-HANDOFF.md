# Fable 13 — runtime handoff for root

Written 1:23 PM PT, November 19, 2026; build line updated 1:48 PM. No token, session file or credential is recorded here or was read by this lane. **Simulator control is released**: I am not driving the device below unless root asks.

## Device and app

| | |
|---|---|
| Simulator | `Fable13 iPhone 17e`, UDID `DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`, iOS 27.0, 390 pt wide. Created by this lane so other installs were not overwritten. |
| Unused spare | `Fable13 iPhone 17`, UDID `CB5B5379-148B-41DE-8558-8563FA2E26CD`. Created, never booted. Safe to delete. |
| Bundle ID | `com.dylanszeto.research` |
| App | `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-9MWTl1/8de39c70-1241-426d-8cfd-e96c5fd99e90/scratchpad/dd/Build/Products/Debug-iphonesimulator/Research.app` |
| What it is | Debug build of focus-08's working tree (as of about 1:46 PM) + this branch's head after `eaf18d1` (desk figures, table-row cells, Next section) + a **scratch-only** launch-argument harness. The harness is not in any commit. |
| Rebuild | `…/scratchpad/sync.sh [UDID]` recopies focus-08 `App/` + project, overlays this worktree's presentation files, appends the harness and builds. |

Scratch paths can be cleared by a reboot. Root's own integrated build is the durable one; it simply lacks the `-ownerQA` harness.

### State I left on the device

- App preference `appearance = light` and `owner.showOnToday = YES`, written with `simctl spawn … defaults write com.dylanszeto.research …`. These live in the simulator's preferences and survive reinstall. Delete with `defaults delete com.dylanszeto.research appearance` (and `owner.showOnToday`) to return to the Dark default and hidden entries.
- Content size `large`, Reduce Motion off, simulator appearance light: restored after testing.
- No private saves in the real `PrivateResearch` directory. Synthetic saves, if any, are in the app's `Caches/OwnerSyntheticPreview`.

## Real server path (root only)

Launch normally, with no `-ownerQA` argument:

```sh
xcrun simctl launch DD07BAC2-827A-40BA-ABA9-0890BC11B0CE com.dylanszeto.research
```

Welcome → **Private desk** → lock button (top right) or **Connect** → **Choose session file**. The importer reads at most 4,097 bytes through the security-scoped URL, hands them to `owner.connect(bootstrapData:)` and clears its copy. The manual address + `SecureField` path is below it. I have not exercised either against the real server, and the session file has to be somewhere the simulator's document picker can reach; that placement is root's.

Then: desk row → draft, or company page → figure card → reader → source token → Done → archive button (save privately) → relaunch → **Continue reading**.

## Harness scenarios (scratch build only)

```sh
xcrun simctl launch <UDID> com.dylanszeto.research -ownerQA <scenario>:<screen>[:<arg>]
```

| Scenario | Data |
|---|---|
| `stored` | Synthetic, connected. NVDA has two invented versions (one with two figures, one without); others empty. |
| `noCoverage` | Synthetic, connected, every list empty. |
| `notConnected` | Synthetic, no session. Shows whatever was saved in the synthetic directory. |
| `serverUnavailable` | Synthetic, connection fails. |
| `unverifiable` | Synthetic, NVDA list fails verification. |
| `msft` / `msftoff` | A real credential-free DTO from `/tmp/investment-owner-pilot13`, connected / not connected, saved under `Caches/OwnerQAReal`. Choose the file with `SIMCTL_CHILD_OWNERQA_FILE=nvda-private-01-owner-draft.json` (default is the MSFT file). Not labeled synthetic, because it is not. |
| `app` | The normal app root with real stores. |

| Screen | Opens |
|---|---|
| `desk` | `OwnerWorkspaceView()` |
| `company`, `companyOther:<SYM>` | Company page for the draft's company, or the named symbol |
| `reader` | Company page with the draft pushed on top |
| `resume` | First saved version, opened as saved |
| `evidence[:figure]` | Evidence sheet alone, focused on the first fact's or first figure's quotes |
| `status`, `connection`, `savedlist` | Those screens alone |
| `save:<anchor>`, `clear` | Programmatic save with an anchor / remove all saves, then a text confirmation. Store calls, not gestures. |
| `app:welcome`, `app:today`, `app:settings`, `app:company:<SYM>` | Normal root; all but `welcome` complete onboarding first |

The first launch after an install can show a blank white frame for 5–15 seconds on this Mac while it is busy. Wait for content before judging a screen.

## What is and is not gesture-verified

Verified with real taps and swipes through the simulator touch tool (after access was granted at about 12:58 PM), on the `stored` and `notConnected` synthetic scenarios:

- Company figure card tap → reader opens (zoom transition; a mid-transition frame was captured).
- Swipe scrolling in the reader, including the negative figure.
- Source token tap → evidence sheet at the medium detent with the quote highlighted → Done → same scroll position, token marked viewed.
- Archive button tap → saved; position and viewed marks kept (this found and fixed a rebuild bug, `88c1f03`).
- Terminate → relaunch not connected → desk shows **Continue reading** → tap → reader resumes at the saved section with the "Resumed" pill.

Launch-argument or programmatic only, **not** gesture acceptance: every `L-`, `A-` and `D-` screenshot; all AX5 screens; Dark screens; the real MSFT and NVDA drafts; `save:` / `clear`.

Not exercised at all: the session-file importer and manual token entry, the real owner server, Welcome/Today/Settings/company-page entry taps, desk rows other than Continue, the multi-source picker and "Next highlighted passage" by tap, removing a private save, the saved list, pull to refresh, VoiceOver, a physical device.

Root's CUA pass is welcome on any of these. The device is free.

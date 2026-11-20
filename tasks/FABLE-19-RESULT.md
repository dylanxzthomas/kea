# FABLE-19 result: reader evidence order and section resume

Status at 10:25 PM PT, November 19, 2026: **real gestures were made on Root's combined normal Debug build; the one defect they showed was fixed in `0fb55bf`, and that fix was then checked on the installed app (final section below).**

- Branch `claude/reader-usability-19`, worktree `/Users/dylanszeto/Projects/investment-research-reader-19`, base `e54431b`.
- Code commits, both only `App/OwnerDraftReader.swift`:
  - `eb48f2268bee9d5e6f5d7c2986196eaf27ee83c2`: chips before folded quotes, section checkpoint, restoration. **This is what the real gestures below ran on** (Root's cherry-pick `22f9228`, same file content).
  - `0fb55bf01c11d2528f3b44163126d540686627a2`: the quote disclosure opens in one step. Installed by Root as `983070e` and checked in the final acceptance section.
- No model or provider call, no key or token read, no billing change. Included allowance was 13% used when checked at the start. I did not build for, install on or relaunch-with-arguments the dedicated simulator; Root did the install.

## Real acceptance, 10:05 to 10:23 PM PT

Device `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`). App binary built 10:03:29 PM, running without arguments as PID 47238 when I started, then 47836 after my relaunch. Owner service on `127.0.0.1:8788`. Every row is a real tap or swipe through the simulator touch tool on real stored drafts. Nothing here is synthetic.

| # | Gesture | Result |
|---|---|---|
| 1 | Today (not connected) → Continue | Today showed Continue · GOOG, 2 saved privately. The tap opened the private desk; a second tap on the desk's Continue reading row opened the saved GOOG draft at the top. On later tries the Today row went through to the reader. Seen once, not reproduced. |
| 2 | Read the header of the saved copy while disconnected | "From GOOG: Form 10-Q filed 2026-10-29", "AI draft generated Nov 19, 2026 at 5:38 PM PST", "Saved privately Nov 19, 2026 at 6:48 PM." The original clocks FABLE-18 could not confirm are there. |
| 3 | Swipe to Possible interpretation | Sentence, "Possible interpretation, not a forecast.", then Interpretation · E1 · E3, then "Show the 2 quoted lines it rests on", then the standing line, then What the source says. The whole section fits one screen. |
| 4 | E3 → Done | Sheet opens on E3: "Published Oct 28, 2026 at 5:29 PM PDT · Retrieved Nov 19, 2026 at 5:37 PM PST" and the new caption about the filed date. After Done the E3 chip shows a check mark and nothing has moved. |
| 5 | Show the 2 quoted lines | Label becomes "Hide the 2 quoted lines it rests on". "From E1" and the full income statement, then "From E3 · viewed" and the full OI&E passage, then the standing line. The section heading and sentence above stay where they were. |
| 6 | With the quotes open and What the source says mid-screen (the FABLE-18 position), `simctl terminate` and `launch`, then Today → Continue | Opens with **Possible interpretation at the top** and the pill "Resumed this section · Back to top". Not the following section. Launch screen was dark. |
| 7 | Back, then Continue the private draft, without relaunching | Same section again. No drift. |
| 8 | Back to top (pill), then back | Reader goes to its top. The company page button changes from "Continue the private draft" to "Read the private draft". |
| 9 | Back to the desk | Continue reading is still GOOG with its position cleared. NVDA's older save is still listed. |
| 10 | Connect → Choose session file → the 159-byte file | Connected; five real rows; "Stored drafts read 10:11:47 PM." |
| 11 | AAPL row → swipe | AAPL draft generated 6:31 PM PST, +18.80%. Two interpretations, each with its chip then "Show the quoted line it rests on". |
| 12 | Swipe to the end → Read the original filing → close | The real Form 10-K for the year ended September 26, 2026 loads on sec.gov in the in-app browser, about 25 seconds after the tap. Closing it returns to the same place at the end of the draft. |
| 13 | Back → Check SEC filings | "First check: recent filings for 5 companies." NVDA 88 recent filings, 8-K published Nov 17, 2026, "A stored private draft was built from this filing · open it". Only the NVDA rows were read. |
| 14 | open it | The stored NVDA draft "From NVDA: Form 8-K filed 2026-11-17", generated 4:23 PM PST. Back returns to the desk at the same scroll position with the filing result still shown. |
| 15 | GOOG row → swipe → Show the 2 quoted lines, under a screen recording | Start and end frames have the heading and sentence in the same place. **The six frames between do not: see the defect below.** |

Not gestures: one `simctl terminate` and `launch` without arguments; `sample` on the app process; `simctl io` screenshots and one recording; reading process lists.

## Defect found and fixed in code

In the recording for row 15, for the 0.2 seconds the disclosure animated, the sentence, qualifier and chips were drawn 70 to 120 points lower than their place and the two-screen quote slid across them. Before and after are correct, which is why still screenshots in row 5 looked fine. `0fb55bf` makes this one disclosure change state without animation (the label and chevron still change), and makes its closing line singular when one line is quoted. That commit is compiled and has had no gesture.

## Measurements

- **Picker delay is outside the app.** Tap on Choose session file at 10:10:44. A 3-second `sample` of the app from 10:10:55 found its main thread idle in the run loop for 2536 of 2536 samples, at 0.1% CPU. The picker frame was on screen but empty at 10:11:12 and listed the file by 10:11:29. This shows the app was not working during the wait; it does not show what the system was doing.
- **Opening a reader.** A 25-second `sample` that contained opening AAPL from the desk shows 881 ms of main-thread work in total, about 156 ms of it sizing the scroll content. Debug build in the simulator, one run, not a device figure. Taps through the tool took 1 to 3 seconds to show, which this does not explain.

## Other observations

1. On resume the section heading sits flush under the status strip, with no gap. Back to top does the same to the header. Cosmetic; unchanged for Back to top.
2. The pill lasts 5 seconds. Through the tool that was too short twice; a person has enough time, but it is brief.
3. Viewed marks and open disclosures do not survive leaving the reader. Not new.
4. The system picker again drew a thumbnail of the session file with unreadable hairline text. I did not zoom it and deleted that capture from my session cache.
5. Root's zoned clocks are on the header and the evidence sheet. The Sources list still shows "Published Nov 3, 2026" as a date only.

## Not done

- Reduce Motion: not toggled. With `0fb55bf` the quote disclosure does not animate in either setting; the pill fade and Back to top scroll use the existing reduced-motion helpers and were not observed with the setting on.
- `0fb55bf` on a device.
- TSM and ANT readers. Show all source context. E1 and E2 sheets. A second comparison row. Accessibility text sizes.
- Older stored anchors (`fact-N` and the like) and a section that can no longer reach the top: covered by authored cases only.
- Restoration behind a sheet or while inactive: code and authored cases only.
- VoiceOver has not been listened to.

## Screenshot

One clean capture of the real GOOG reader (interpretation, chips, closed disclosure), not in Git:
`/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/accept/fable19-goog-interpretation-chips.png`
It is in a session scratch folder that a reboot can clear.

## Handoff state at 10:23 PM

Root's build (with `eb48f22`, without `0fb55bf`), Dark, connected private desk, fictional samples off, filing check result on screen, two private saves (GOOG and NVDA). GOOG was last read at the interpretation; I did not recheck what position that left stored.

## Final acceptance on `0fb55bf`, 10:35 to 10:42 PM PT

Root's combined build with `0fb55bf` (Root `983070e`, same reader file), launched normally as PID 53271; PID 54908 after my relaunch. All real taps and swipes on the real saved GOOG draft, disconnected until the last row. Neither private save was removed or re-saved. No code change in this pass.

| # | Gesture | Result |
|---|---|---|
| 1 | Today → Continue (first open after Root's reinstall) | Opened at Possible interpretation, the position left at 10:18 PM. The first tap on the row did nothing visible; the second opened the reader. |
| 2 | Show the 2 quoted lines, recorded at 60 fps | The change is one frame. Frames before, at and after it have the heading, sentence, qualifier and chips in the same place; the quotes are simply present in the next frame. In the two frames after, only the label cross-fades from Show to Hide. Measured change above the disclosure in the changing frame is under 1% of the change below it. |
| 3 | Hide the 2 quoted lines, recorded | One frame, with no measurable change above the disclosure. The earlier displacement and overlap do not occur in either direction. |
| 4 | Swipe down to What the source says, hold 3 s, swipe back so the end of the interpretation is at the top and the next heading is in view, hold 3 s | The same position that stored the wrong section in FABLE-18. |
| 5 | `simctl terminate` and `launch` without arguments, then Today → Continue | Opens with **Possible interpretation at the top** and "Resumed this section · Back to top". The first tap, made while the launch screen was still up, did nothing; the tap after Today appeared opened the reader. |
| 6 | Close → Private desk → Connect → Choose session file → the 159-byte file | Connected at 10:41 PM. Continue reading is GOOG; NVDA, ANT, AAPL +18.80% and TSM +75.05% rows shown. |

Not gestures: one terminate and launch; two `simctl io recordVideo` recordings; `ffmpeg` frame extraction.

Not done in this pass: Reduce Motion (the quote disclosure no longer animates in either setting), other readers, VoiceOver. I did not read the save file, so "both saves kept" rests on Today showing "2 saved privately" and the desk showing GOOG as Continue.

The picker again showed the unreadable thumbnail of the session file; not zoomed, capture deleted.

**Handoff state at 10:42 PM:** Root's `983070e` build, Dark, connected private desk at its top, fictional samples off (Today shows "Research server · refresh manually"), two private saves.

**Clean screenshot (not in Git, session scratch folder a reboot can clear):**
`/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/accept/fable19-goog-resumed-interpretation.png`

## What changed

**Evidence order.** For an interpretation the order is now: sentence, its qualifier, the kind label with the E1 / E3 chips, then a disclosure "Show the N quoted lines it rests on", then the standing line "If these lines don't support it, the interpretation doesn't hold." (singular for one line from `0fb55bf`). The disclosure is closed by default and, from `0fb55bf`, opens without animation. Open, it shows every cited quote in full and unchanged, each under "From E1" (with "· viewed" once that source has been opened). The count is the same count of distinct quotes as before. Nothing in a stored draft is edited. The comparison disclosure, the facts section, containment grouping and Show all source context are untouched.

**Why resume was one section late.** The saved position came from the scroll view's `scrollPosition` binding. With a top anchor that binding names the next heading whose top is on screen, not the section that still fills the screen above it. Saving with the interpretation chips mid-screen stored `facts`, and restoring scrolled to `facts`.

**Section checkpoint.** The position is now the section spanning a line 24 pt under the pinned status strip, or the nearest section above it in a gap, read from measured frames. The frames are measured in a coordinate space that moves with the reader, so presenting or dismissing the screen changes nothing. Restoring a section and reading it back gives the same section. The `scrollPosition` binding and `scrollTargetLayout` are removed; the content is a `VStack` instead of a `LazyVStack` so positions are measured, not estimated.

**Restoration.** One structured `.task(id: versionId)` per appearance. It scrolls with `ScrollViewReader` when the saved section's position has been measured and confirms from geometry that the section arrived, or that the draft's end is on screen. There is no sleep. It does not scroll behind the evidence or status sheet or while the app is not active, and those two changes wake it. An unconfirmed scroll is repeated on the next layout change, three at most. Leaving the screen cancels it. Positions are bound to one version and reset if the view is handed another.

**What gets written.** Only three things write a position: reading a different non-top section while the reader is in front (after 700 ms, or at once on leaving), saving, and the explicit Back to top button. Reaching the top by scrolling does not clear a stored section. Restoration, teardown, a covered or inactive reader and a failed restore write nothing. The resumed section itself is not rewritten, so an older stored string survives until the reader moves to another section.

**Older stored strings.** Not a whitelist. `fact-N` resumes `facts`, `interpretation-N` resumes `interpretation`, `source-<id>` and `source:<id>` resume `sources`. Anything this draft has no section for opens at the top and the stored string is left alone.

**Other.** The pill reads "Resumed this section · Back to top" and appears only on a confirmed arrival; its 5-second timeout is a cancellable task. The evidence sheet adds one caption when a source title contains `filed YYYY-MM-DD`: "The filed date in the title is the filing's calendar date. Published is the recorded publication time on your clock, so its day can differ." The stored title is shown as it is.

## Checks that are not UI passes

| Check | Result |
|---|---|
| Generic Debug simulator build, Xcode 27.0, private derived data, at `eb48f22` and again at `0fb55bf` | BUILD SUCCEEDED, no Swift warnings |
| `python3 -m unittest tests.test_owner_quote_display` at both commits | OK (22 authored cases) |
| `python3 scripts/check_owner_native.py` (before the review-note edits; it does not compile the reader file) | 382 Foundation checks passed |
| Ad hoc, not committed: the `OwnerReaderLayout` class compiled alone with authored geometry | 27 cases passed |

## Requests for Root

- No other file is needed. `tests/` could take the 27 layout cases as a committed test if wanted; I did not add a file outside my ownership.
- Root's zoned `ownerClock` is used as is by the evidence sheet line.

## Next

After Root installs `0fb55bf`: record the quote disclosure opening and closing once, and repeat the save → relaunch → resume once.

## Root integration note after final report

The final acceptance section supersedes the earlier compiled-only/disclosure recheck requests and the old Next instruction. Physical-device gestures, Reduce Motion, VoiceOver and other explicitly untested coverage remain open. Root retained the27 geometry cases in the automated macOS runner, independently confirmed original saved versions/times after final relaunch and verified GOOG anchor `interpretation`. Source code is unchanged after the installed983070e reader.

# CLAUDE-24 result: combined normal-app free QA

Run 11:13–11:21 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance) on Root's installed normal Debug app on `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`).

- **Build:** binary 11:10 AM, PID 22996, Root-stated source through `5b13f8e`.
- **Gestures:** all real taps through the simulator touch tool. No synthetic harness and no code changed.
- **Lifecycle:** no reinstall, relaunch or reset.
- **Picker:** the session file was selected only through the app's file picker. One picker capture showed the file icon; I deleted it from my session cache without zooming.
- **Not read:** no Keychain, credential, cache or app-container data.

## Paid actions: none

The inner **Ask** / **Explain this brief** submit was never pressed, and nothing was filled. I made no Create research, no Check SEC filings, and no Remember or Forget action. Saves were not toggled and reading data was not reset.

## Actual results

| # | Gesture | Result |
|---|---|---|
| 1 | Today → gear → Settings → Help & support | Settings opened. Help shows "Private desk · 3 saved · not connected" first, then "Sample and public feed" with Saved public research / Feed companies, the private save/Continue answer, and the memory-only reconnect answer. |
| 2 | Help → **Open private desk** → Close | The actual private workspace opened full-screen: Private desk, Connect, Continue reading (GOOG), NVDA saved Yesterday, other rows "Not checked · original filings". Close returned to Help, not to the public Saved tab. Recorded in `help-route.mp4`. |
| 3 | Desk → Connect sheet | No Remember toggle and no remembered-connection warning. The session-file footer says "On this device the connection is kept in memory only: after the app restarts, choose the file again." |
| 4 | Choose session file → the 180-byte "Private research session.json" | **Review HTTPS server** shows exactly `https://desktop.taila0950a.ts.net`, the token/origin warning, Connect and Cancel. The footer ends "This connection is kept in memory only on this device." |
| 5 | Connect | Connected about 10 s later. The desk shows Continue, then **Research ready** with NVDA, ANT and AAPL, and "2 more companies have stored research in the company list below" (Root's hidden-count fix, seen live). |
| 6 | Continue reading → GOOG | Resumed with "Resumed this section · Back to top". The top bar shows Back, **GOOG**, then **Close ✕**, **Ask (bubble)** and **Save (box)** together on this narrow phone. |
| 7 | Top-bar **Ask** | The question sheet opened: title, version clock, scope, "Your question", **Explain this brief**, one stored suggestion, an empty field, 0 of 500, and Ask disabled. Nothing was sent. |
| 8 | Done | Back at exactly the same reading place (the GOOG fact 1 card). |
| 9 | **E3** chip → evidence sheet → Done | Source E3 with zoned Published/Retrieved times and the filed-date caption. Done returned to the same place, and the E3 chip now shows ✓ (viewed). |
| 10 | Text size **accessibility-extra-large** (`simctl ui content_size`, was `large`) | **Reader top bar:** Back, GOOG, Close, Ask and Save all fit; the status strip shortens to "Private AI draft · not reviewed". **Today:** wraps. **Help card:** the status stacks under "Private desk" ("3 saved · connected"), and the Open private desk button wraps with nothing clipped. Restored to `large` and confirmed. |
| 11 | Today → **Continue** | Reopened the GOOG 9:29 save in the reader at "What the source says". |

**Saves:** "3 saved" before and after. The GOOG 9:29 and NVDA saves are visible, and the GOOG Nov 19 save is unchanged in the list from task 21. I did not inspect save files; the read anchor may have changed by reading.

**Settings direction:** it enters from the right (recording). Settings' exit and rapid reopen were not re-recorded this pass; they were recorded in tasks 20 and 21.

## Observations (no code changed)

1. **At accessibility-extra-large, Help's "Saved public research" button sits indented** relative to the section heading in the stacked public buttons. It's readable and not clipped. Minor, in `SupportHelpView.swift` (my file from task 23): the vertical `AnyLayout` uses the default center alignment. **Fix:** `VStackLayout(alignment: .leading, spacing: 12)`.
2. **At default size, "Saved public research" wraps to two lines** beside "Feed companies". It's not clipped. Same file.
3. **Picker timing:** the system picker listed the file only after about 25 s; my first tap landed before it was ready. This is system latency, as before.
4. **Stored quote artifact:** the fact still begins "Google Cloud Google Cloud". That is stored source text, not a UI fault.

## Not verified

- VoiceOver was not listened to, and Reduce Motion was not changed.
- Settings exit and rapid close/reopen were not re-recorded.
- Help's Remember wording on a device with Remember (physical iPhone) and anything on the phone itself are not covered.

## Captures (not in Git; session scratch folder, a reboot can clear it)

`/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/qa24/` contains:
- `help-default.png`
- `help-opened-desk.png`
- `https-review.png` (origin only, no token)
- `goog-topbar-default.png`
- `topbar-ask-sheet.png`
- `goog-topbar-axl.png`
- `help-axl.png`
- `help-route.mp4` (the first 80 s: Settings → Help → private desk → Close)

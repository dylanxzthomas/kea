# CLAUDE-25 result: final free label checks

Run 11:28–11:32 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance) on Root's installed normal Debug app from `247666e` (binary 11:24 AM, PID 26419) on `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`).

- **Gestures:** all real taps through the simulator touch tool. No synthetic harness and no code changed.
- **Lifecycle:** no reinstall, relaunch or reset.
- **Picker:** the session file was chosen only through the app's picker. No picker capture was taken this time.
- **Not read:** no Keychain, credential, cache or app-container data.

## Paid actions: none

I didn't fill or press the sheet's Ask or Explain this brief, and didn't use Create or Check SEC filings. No Remember or Forget, no save toggles and no reset. Fictional samples stayed off.

## Actual results

| # | Check | Result |
|---|---|---|
| 1 | Connect after install | Today showed "3 saved privately · not connected". Desk → Connect → Choose session file (the first tap landed just above the button and did nothing; the second opened the picker) → file. **Review HTTPS server** showed exactly `https://desktop.taila0950a.ts.net`, with the memory-only footer. Connect worked at 11:29. The desk shows Research ready for NVDA, ANT and AAPL, then "1 more company has stored research in the company list below" (singular). |
| 2 | GOOG top bar (Continue → GOOG 9:28 version) | The top bar reads **Back · GOOG · ✕ · Ask · Save (box)**. Ask is a visible word in the same group as Close and Save. |
| 3 | Top-bar Ask → sheet | The scope paragraph is followed by the new caption: "Questions and answers stay in memory for this connection. Saving keeps the brief and its evidence, not this conversation." **Explain this brief** and the stored suggestion are reachable, the field is empty, it shows 0 of 500, and Ask is disabled. |
| 4 | Done | At normal size, Done returned to the same section ("What the source says", fact 1 at top), checked on a second open/Done at 11:32. |
| 5 | `content_size accessibility-extra-large` (was `large`) | **Reader:** the top bar still shows ✕ · **Ask** · Save in one group with nothing clipped; the status strip shortens to "Private AI draft · not reviewed". **Help:** "Saved public research" and "Feed companies" now stack **left-aligned** with the "Sample and public feed" heading, which fixes my task 24 note. The Save and continue answer includes "Saving doesn't keep its question conversation, which stays in memory for the connection." Restored to `large` and confirmed. |
| 6 | Saves | The count stayed at 3 throughout, and Continue still opens the GOOG 9:29 save. I did not inspect save files. |

The text-size change itself reflows the reader, so the extra-large capture shows a different scroll position. That is not a Done result.

## Not verified

- **Remote-connection failure hint:** not exercised. I had no safe authored harness for this build, and I didn't disrupt the server or network.
- **VoiceOver and Reduce Motion:** `simctl ui` on this Xcode offers only appearance, content size and Increase Contrast. I found no VoiceOver or Reduce Motion control in the authorized tooling, so both remain open, and VoiceOver was not listened to.
- **Signed physical-phone update:** not installed and not checked.

## Defects

None new. The repeated first tap on Choose session file landing just above the button is my coordinate, not the app.

## Captures (not in Git; session scratch folder, a reboot can clear it)

`/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/qa25/` contains:
- `goog-topbar-ask-word.png`
- `ask-sheet-memory-caption.png`
- `goog-topbar-axl.png`
- `help-public-actions-axl.png`
- `help-save-conversation-axl.png`

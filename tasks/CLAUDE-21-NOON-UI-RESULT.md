# CLAUDE-21 noon combined-build QA

Run 10:02–10:11 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance) through the iOS simulator touch tool. Branch `claude/noon-ui-fixes-20`; no code changed.

- **Device:** `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`).
- **App:** Root's combined build `603a58f`, normal Debug, binary 9:53 AM, PID 3886. I did not install, terminate or relaunch it.
- **Service:** `127.0.0.1:8788`.
- **Session:** imported through the normal file picker without opening the file. One picker capture showing its thumbnail was deleted from my session cache.
- **Not read:** no key, token, Keychain item, operator cache or app-container file.

## Paid action: one Ask, sent at 10:10:03

- **First attempt (10:06:57).** My tap was refused by this session's Claude Code permission classifier, so nothing reached the app. The sheet kept its prefilled text, and the reader entry still said "Ask a question" with no turn.
- **Retry (10:10:03).** The user then allowed the action. I sent the same question once from the editable **Explain this brief** starter, unedited: "What is the main supported contrast in these excerpts, and what should I avoid concluding from them?" It was about the current GOOG version, generated 9:28 AM PST.
- **No other requests:** no Create, no other request and no retry. Cost was not shown in the views I opened, so I don't state it.

### Result

- **States:** "Sending" → "Reading this version's sources…" with "You can close this sheet and keep reading" and "Resolve the request above before asking another" → answered by 10:10:34.
- **Answer heading:** "Answer from this exact version" → **Possible interpretation**, qualified ("Possible interpretation, not a forecast."). In substance, operating income rose while net income fell. The answer says the filing ties this mainly to unrealized investment marks while Cloud operating income improved. It warns against concluding weaker core operations, or that Cloud alone sets net income.
- **Corrected chips:** they now read **E1 · E2 · E3**, no longer "Source". The fix is verified on real data.
- **E3 → evidence sheet:** "Source E3 · acquired excerpt", with picker E1/E2/E3 and E3 selected; GOOG Form 10-Q filed 2026-10-29; Published Oct 28, 2026 5:29 PM PDT · Retrieved Nov 20, 2026 9:28 AM PST; filed-date caption.
- **Done:** it returned to the answer. "Cited from" lists E2, E1, E3 with the same labels and both clocks, and E3 is now muted as viewed. Three fixed limitations, the private/AI-written/unreviewed line "Completed Nov 20, 2026 at 10:10 AM PST" and "How this answer was made" follow.
- **Sheet closed:** the reader was at the same place, and its entry reads "Answered · AI-written, not reviewed".

## Actual gestures and results

1. **Start.** Today: Dark; "Continue · Operating gains and investment-related pressure · GOOG · saved privately Today"; "Private desk · … · 3 saved privately · not connected"; "Research server · refresh manually" (fictional samples off).
2. **Connection sheet, before connecting.**
   - Heading "Research your companies", status Not connected.
   - "Remember new connection on this iPhone" is **off** by default; I did not touch it.
   - Its explanation fits without clipping.
   - A caution box reads "The remembered connection could not be read. Unlock this iPhone, choose a current session file, or forget the remembered connection", with "Forget remembered connection" in red. I did not press Forget.
3. **Connect.** Choose session file → the 159-byte "Private research session.json" → connected at 10:05.
4. **Connection sheet, after connecting.** It now reads: **"Connected for this session, but the previous remembered connection could not be removed and may remain. Use Forget to try again."** I left it as it is. See defect 1.
5. **Desk.** Continue (GOOG 9:29 save), five rows "Private draft · generated Today · 2 more stored". The return section is **absent**. That is correct: the newest version of all five was opened in the 9:20 pass, and nothing newer is stored. I did not reset read markers.
6. **GOOG reader.** It opened the current version (generated 9:28 AM PST, the 9:29 save) at its saved interpretation section, with chips E1 and E2. The Sources list shows E1/E2/E3 with publication dates. The Ask entry sits after Open questions.
7. **Ask sheet.** It shows title and generation time, a scope sentence, **Explain this brief**, one stored suggested question, "0 of 500" and Ask disabled. Explain this brief only filled the field (100 of 500); nothing was sent until Ask. The Ask is described above.
8. **Settings** (recorded, 75 s, `settings.mp4`).
   - Gear → Settings enters from the right.
   - "Privately saved versions 3 of 20" → the child **Privately saved** pushes from the right and lists the three saves:
     - GOOG "Operating gains and investment-related pressure", saved Nov 20 9:29 AM
     - GOOG "Quarterly operating and net income contrast", saved Nov 19 6:48 PM
     - NVDA "Revenue Surges as Shareholder Returns Continue", saved Nov 19 2:34 PM
   - "Remove all privately saved versions" was not touched. Back returns to Settings.
   - After Settings had settled, **Open private desk** opened the private desk on the first tap. The 9:20 wrong route did not reproduce; I attribute it to my taps overlapping slow transitions, not to an app route.
9. **Handoff.** Connected private desk / GOOG reader, Dark, samples off, three saves unchanged as listed. Remember is off.

## Defects for Root (not fixed)

1. **A remembered connection exists that can't be read or removed.** Before connecting: "could not be read… Unlock this iPhone". After a memory-only connect with Remember off: "previous remembered connection could not be removed and may remain."
   - On this simulator the app never offers a working remembered connection, yet keeps warning that one may remain.
   - Likely an item from an earlier test, or Keychain access failing without a simulator passcode.
   - This needs Root to check the item's origin and what Forget does; I was told not to remove credentials.
   - For a person, two orange warnings on every connect is alarming and unexplained.
2. **Minor: order mismatch.** The answer's "Cited from" list orders sources E2, E1, E3 (citation order), while the chips above read E1, E2, E3. The labels match; only the order differs. Consider listing in label order.

## Not tested

- **Reduce Motion:** I did not change the OS accessibility setting.
- **Rapid Settings close/reopen:** not repeated this pass.
- **Remember on:** not enabled, by instruction.
- **Physical iPhone, VoiceOver, accessibility sizes:** not covered.

## Read-only UX evaluation and one supported next improvement

- **What works:** the path from Today to a cited finding is short: Continue → interpretation with E1/E2 → the quotes it rests on → evidence sheet → Done back in place. Saves and positions survived this install. Labels for private, AI-written and unreviewed are consistent.
- **Main weak point today:** the connection sheet. On every connect, a person sees two orange warnings about a remembered connection they never chose, next to a red destructive button. That is the first screen of every session.
- **Proposed next improvement:** when no remembered connection was created by this app on this device, or it can't be read, show one neutral line instead of the caution box. For example: "No remembered connection is in use. This session is memory-only." Offer "Forget" only when a readable item exists. This needs Root to confirm how the item's existence and readability are detected; it adds no feature and no paid call.

## Captures (not in Git; session scratch folder, a reboot can clear it)

- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/connection-remembered-warning.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/privately-saved-three.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/ask-prefilled-not-sent.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/answer-chips-e1-e2-e3.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/answer-e3-evidence.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/answer-cited-from.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/settings-strip.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/noon21/settings.mp4`

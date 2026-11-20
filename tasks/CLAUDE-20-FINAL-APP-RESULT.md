# CLAUDE-20 final app acceptance: actual gestures on the installed app

Run 9:20–9:35 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance) through the iOS simulator touch tool. Branch `claude/assistant-final-20`; no code changed.

- **Device:** `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`).
- **App:** the normal Debug build Root installed (binary 4:58 AM, running from 5:03 AM as PID 45103). Relaunched once by me with `simctl terminate` / `simctl launch` and no arguments (PID 95264).
- **Service:** `127.0.0.1:8788`.
- **Session:** imported twice through the normal file picker, selecting "Private research session.json" without opening it. One picker capture showing the file thumbnail was deleted from my session cache; the second import was done without a picker capture.
- **Not done:** no key, token, operator cache or app-container file was read.

## Paid actions (one of each, as authorized)

| When | Action | Outcome seen in the app |
|---|---|---|
| 9:25:10 | **Ask**: GOOG version "Cloud profit growth and investment income swing" (generated 5:20 AM PST). Text from the **Explain this brief** starter, unedited. | Answered in about 30 s. Sending → "Reading this version's sources…" → answer. |
| 9:28:23 | **Create**: GOOG, "Research this filing" for Form 10-Q filed 2026-10-29. | Completed in about 20 s: "New draft from the same filing · This draft uses the same filing as your earlier version · Private · AI-written · not reviewed · unpublished · Source evaluated Nov 20, 2026 at 9:28 AM PST". |

No retry and no second request of either kind. I did not see cost figures, so the spend is not stated here.

## Actual gestures and results

1. **Start state.** Settings showed Dark, current source "Connected research" (fictional samples off), private desk "Not connected", 2 private saves.
2. **Connect.** Desk → Connect → Choose session file → the 159-byte file. The picker was blank about 20 s, then listed the file. Connected at 9:22. Desk: Continue (original GOOG save), "Research ready" (NVDA, ANT, AAPL), five rows with "2 more stored" each, stored-drafts clock.
3. **GOOG reader (current).** Title, "From GOOG: Form 10-Q filed 2026-10-29", generated 5:20 AM PST. Possible interpretation (AI-written · not reviewed · not a forecast) with its qualifier, then E1 and E2 chips, then "Show the 2 quoted lines it rests on", all before any table. There is no figure hero on this version.
   - **E1 and Done.** E1 opened the evidence sheet (Published Oct 28 5:29 PM PDT · Retrieved Nov 20 5:20 AM PST, filed-date caption). Done returned to the same place, with E1 marked viewed.
   - **Quotes.** The disclosure opened in place: "From E1 · viewed", the full income statement with three-month and nine-month columns for 2025 and 2026. The sentence and chips stayed put.
4. **Ask sheet.** It shows version and generation clock, a scope sentence, the **Explain this brief** starter, one stored suggested question, and 0 of 500 with Ask disabled.
   - **Starter.** Tapping Explain this brief only filled the field (100 of 500); nothing was sent.
   - **Send.** Ask was tapped once, followed by the running state, "You can close this sheet and keep reading" and "Resolve the request above before asking another".
   - **Answer.** "Answer from this exact version" → Possible interpretation (qualified; says the excerpts do not support blaming weaker core operations or Google Cloud) → three source chips → "Show the 3 source quotations it rests on" → quoted source support, with three fixed limitations → Cited from E1/E2/E3 with Published and Retrieved clocks.
   - **Quotations.** "Show the 3 source quotations" opened "From E1 · viewed" and the full table.
   - **Second chip.** It opened E2 over the answer. Done returned to the same place with the disclosure still open.
   - **Done.** The reader is at the same place, and its entry reads "Answered · AI-written, not reviewed".
5. **Create.** Companies → GOOG → private card → back to the private company page. Versions are listed with zoned clocks, and the original save is marked "Saved privately Yesterday · On this device".
   - **Expand.** Expanding "Research this filing" showed the filing, its source date and "Uses your private research allowance…", and sent nothing.
   - **Create.** One tap gave "Preparing your private brief…", then the result above. "Read the private brief" opened the returned version: "Operating gains and investment-related pressure", generated 9:28 AM PST, same 10-Q, qualified issuer-attributed interpretation, E1 and E2.
6. **Other readers.** NVDA (8-K, 4:27 AM), ANT (424B4, 4:29 AM, nine-month context), AAPL (10-K, 4:27 AM, fiscal year) and TSM (6-K, 4:28 AM) each lead with a labelled, qualified interpretation, one chip and "Show the quoted line it rests on", before tables. I saw no clipping in these first screens; I read only the first screen of each.
7. **New save, relaunch, offline.**
   - **Save.** I saved the new GOOG version: the archive icon filled, and the header reads "Saved privately Nov 20, 2026 at 9:29 AM…". I scrolled to its interpretation and held it there.
   - **Desk card.** The desk's Continue switched to the new save. As NVDA, ANT and AAPL were opened, each left "Research ready" and TSM moved up.
   - **Relaunch.** Today: Continue → "Operating gains and investment-related pressure · GOOG · saved privately Today", and "Private desk · … · 3 saved privately · not connected", Dark, "Research server · refresh manually".
   - **Offline resume.** Continue opened the saved copy while disconnected at Possible interpretation. The disconnected desk lists the NVDA original save (Yesterday) and the new GOOG save. Settings shows "Privately saved versions 3 of 20".
8. **Settings.** A 30-second recording (`settings.mp4`) shows Settings entering from the right and leaving to the right.
   - **Rapid taps.** After rapid Back → gear → Back, the app ended on Today with one exit transition. The middle taps landed during the transition and had no effect, and there was no stuck half state.
   - **Child navigation.** Not exercised this run.
9. **Handoff.** Reconnected at 9:34 through the file picker. The app is on a connected private desk, Dark, fictional samples off, with three private saves.

## Original-save preservation

The two original saves were never removed, replaced or re-saved. The NVDA original (saved yesterday) opened and was listed while disconnected. The GOOG original ("Quarterly operating and net income contrast", generated Nov 19 5:38 PM, saved yesterday) is listed in the GOOG versions with "Saved privately Yesterday · On this device". One additional save was made: the new GOOG version from Create, at 9:29 AM. I did not read the save file; this rests on what the screens show.

## Defects and observations (reported, not fixed)

1. **Answer chips read "Source", not E1/E2/E3.** In the Ask sheet, the answer's chips say "Source ✓ / Source ↗", while its own "Cited from" list and the evidence sheet use E1–E3. The ask sheet does not set the evidence-label environment. Small fix in `OwnerQuestionViews.swift`, for Root to schedule; my earlier branch had it as `98b7920`.
2. **Create has no separate confirmation.** Expanding the panel shows the allowance warning, and one tap on "Create a private brief from this filing" starts a paid job. This is acceptable if intended; flagged because Ask and Create are the only paid taps.
3. **"Research ready" shows at most three companies, with no "more".** TSM's unopened research was not listed until three others had been opened.
4. **Settings → Open private desk did not open the desk** on the first try (the screen changed to Today, then to the ANT company page). It was not reproduced, and my taps may have overlapped slow transitions; taps took up to about 6 s to show this run.
5. **Resume pill not observed** on the disconnected resume. The capture was about 8 s after the tap, and the pill lasts 5 s.
6. **Quoted fact begins "Google Cloud Google Cloud operating income…".** This is a stored-quotation extraction artifact in the GOOG source text, not a UI fault; it is shown as quoted.
7. **Slowness.** The system file picker stayed blank about 20 s before listing the file, and the app showed most screens 2–6 s after a tap.

## Not tested

- Reduce Motion: no in-app control was found, and the system setting was not changed.
- Settings child navigation.
- Accessibility text sizes and VoiceOver; VoiceOver was not listened to.
- Original filing in Safari this run.
- Failed, blocked, insufficient-evidence and unknown question/research states live (none occurred).
- Physical iPhone.

The answer's semantic correctness was not reviewed beyond its visible citations; citation checks are not human approval.

## Clean captures (not in Git; session scratch folder, a reboot can clear it)

- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/final20/goog-live-answer.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/final20/goog-answer-sources.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/final20/goog-create-result.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/final20/settings.mp4`

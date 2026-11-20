# FABLE-18 result: final real UI walkthrough

Run 6:43 PM to 6:54 PM PT, November 19, 2026, on `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`). The app was the one root had already installed (stated as normal Root Debug `e4f0230`; I did not rebuild it and did not verify the head from the binary). It was running as PID 12842 with no harness arguments when I started. Owner service on `127.0.0.1:8788`. No native edits, no model or provider calls, no billing change. The session file was selected in the system picker and never opened, zoomed or logged.

Everything below marked **actual** was a real tap or swipe through the iOS simulator touch tool against the real service and real stored drafts. Nothing in this run was synthetic. The earlier synthetic partial / new / failure filing branches were not rerun and are not real SEC events.

## Actual gestures and what the screen showed

| # | Gesture | Result |
|---|---|---|
| 1 | Today (not connected, fictional samples) → gear → Settings → Open private desk → Connect → Choose session file → the one 159-byte JSON in Research | "Connecting…", then connected desk. "Stored drafts read 6:45:03 PM." |
| 2 | Scroll the desk | Five real rows. NVDA "Product shipment and quarterly results update" and ANT "Product delivery and results" (no lead figure). AAPL **+18.80%** operating income YoY, year to Sep 26, 2026. TSM **+75.05%** income from operations YoY, quarter to Sep 30, 2026. GOOG **+29.93%** operating income YoY, quarter to Sep 30, 2026. Each "Private draft · generated Today", with 1 / 2 / 2 / 2 / 2 more stored. |
| 3 | **Check SEC filings** (about 6:45:30) | "Checking SEC filings…" then "First check: recent filings for 5 companies." NVDA 88 recent filings, 8-K published Nov 17, 2026, exact-match draft link. ANT 13, 424B4 published Nov 19, 2026, draft link. AAPL 100 (window full), 8-K published Nov 9, 2026, no exact-match line, company route only. TSM 100 (window full), 6-K published Nov 13, 2026, draft link. GOOG 74, 8-K published Nov 5, 2026, no exact-match line, company route only. Footer "sec.gov contacted Nov 19, 2026 at 6:45 PM." Nothing was called new. The stored-drafts clock stayed 6:45:03. |
| 4 | **Check again** (about 6:46:35) | "5 companies with nothing new in the checked window." NVDA: "This window contains 88 filings, with none new since your last check (metadata from Nov 19, 2026 at 6:45 PM)." ANT the same with 13. I read only the NVDA and ANT rows of the repeat; the headline covers all five. |
| 5 | Close (returned to Settings, which showed "Connected") → Open private desk, no disconnect | Same quiet result, same counts, same 6:45 PM metadata clock. Baseline kept. |
| 6 | GOOG row | Reader: "From GOOG: Form 10-Q filed 2026-10-29", "AI draft generated Nov 19, 2026 at 5:38 PM", +29.93%, Jul 1 – Sep 30, 2026 compared with Jul 1 – Sep 30, 2025, "USD millions · GAAP". Inputs and method collapsed by default. |
| 7 | **Source figures and method** (one tap) | Previous 31228 and current 40576 USD millions, each with E1 and E2, then definition, accounting basis, scope, unit and scale, formula `(current − previous) / previous * 100`, rounding. (40576 − 31228) / 31228 = 29.93%, matches. |
| 8 | Scroll to Possible interpretation | The qualified sentence comes first ("may have improved… the issuer separately attributes the decline in OI&E, net primarily to…"). Then "Rests on these 2 quoted lines": the whole income-statement quote, then the OI&E passage, then chips E1 and E3. |
| 9 | **E3** → **Done** | Evidence sheet with E3 selected: "Source E3 · acquired excerpt", U.S. SEC · www.sec.gov, "Published Oct 28, 2026 at 5:29 PM · Retrieved Nov 19, 2026 at 5:37 PM", passage highlighted in place. After Done the E3 chip shows a check mark and the scroll position is unchanged. |
| 10 | Save (archive button) | Icon filled. |
| 11 | Tap Continue on Today after relaunch (see below), still disconnected | Today showed "Continue · GOOG · Quarterly operating and net income contrast · saved privately Today" and "2 saved privately · not connected" (the older NVDA save is kept). The reader opened the saved GOOG draft at "What the source says". |
| 12 | Private desk → Connect → Choose session file → the same file (6:51–6:52) | Connected desk again, rows as in step 2 (top four seen). |
| 13 | Close → gear → Connect research → Load connected research (address `127.0.0.1:8787`) | Today shows "Research server · refresh manually" instead of the fictional-sample chip; private desk "connected". |

## Not gestures

- Quit and relaunch was `simctl terminate` then `simctl launch` with no arguments (new PID 18146), not a swipe-up quit.
- Two shell probes without credentials: `8788/health` returned 401, `8787/health` did not answer.

## Problems seen

1. **Continue row changed company.** After resuming GOOG and leaving the reader, Today and the desk both showed the NVDA save as Continue, not GOOG. Both saves still exist. Cause not investigated.
2. **Resume position is one section late.** I saved with the interpretation chips mid-screen; the resume opened at the next heading, "What the source says".
3. **Clocks on the resumed copy were not confirmed.** A status-bar tap did not scroll to top. Three fast downward swipes then dismissed the reader to Today, which I did not intend, so I never saw the header of the disconnected copy.
4. **White launch screen** for roughly 10 seconds or more after relaunch in an app whose default is Dark (two captures, then the app at 6:49:33). The simulator may be slow; not measured further.
5. **Date wording on the evidence sheet:** title says "filed 2026-10-29", the line under it says "Published Oct 28, 2026 at 5:29 PM". Looks like filing date versus local time of the same instant; a reader sees two dates.
6. **Long table under the interpretation.** The full income statement sits between the interpretation sentence and its E1 / E3 chips, about two fast screens.
7. **Picker and tap latency.** The system document picker stayed blank for about 25 seconds each time; several taps took 1–2 seconds to show.
8. **Connected research is empty.** Nothing answers on 8787, so sample mode is off but the public feed has no server. No error was visible on Today in the one capture I took.
9. **Picker thumbnail.** On the second import the system picker drew a document thumbnail with unreadable hairline text. I did not zoom it and deleted that one capture from my session cache.

## Not done in this run

- Pull-to-reload of stored drafts after a filing check (I only saw that the drafts clock did not move during the two checks).
- Opening a real original filing and Done; opening a stored draft from an exact-match filing line.
- Show all source context on GOOG; E1 and E2.
- AAPL06 reader, NVDA08 / ANT07 / TSM03 readers.
- Filing results after relaunch and reconnect were not looked at.
- ReduceMotion, accessibility sizes, MSFT secondary comparison. VoiceOver was not listened to.
- I could not confirm from the screen that the GOOG draft shown is version 04; it is the latest listed, generated 5:38 PM.

## Handoff state

Normal Root build, Dark, private owner workspace connected through the staged file at 6:52 PM, fictional samples off (research server mode, 8787 not running), two private saves (NVDA, GOOG). Last tap opened the private desk from Today. Screenshots are in my session cache only; none are committed.

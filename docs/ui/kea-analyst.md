# The Kea tab: calls, memos and chat

**Status:** current as of December 10, 2026.
**Code:**
- Tab and chat: `App/AnalystTabViews.swift`
- Desk store: `App/AnalystDesk.swift`
- Memo: `App/AnalystMemoViews.swift`
- All calls: `App/AnalystLedgerViews.swift`
- Developer trace: `App/AnalystTraceViews.swift`
- News: `App/AnalystNewsViews.swift`
- Company entry card: `App/AnalystCoverageViews.swift`

**Data:** [analyst design](../design/analyst.md) · **Future:** [Analyst v2 §7.7 and §9.6](../future/analyst-v2.md)

The Kea tab is the centre of the app. Kea is presented as **your own analyst**: a warm, knowledgeable character who greets you with today's calls, explains them, and runs new analyses when asked. It never acts as a cold tool, and it never tells you what to do with your money.

## Kea tab, top to bottom

1. **Header:** the 52 pt bird (mood follows state: working, thinking, listening while you type, idle), "Kea" in display 34 Light, and a status line. The status reads "Working on Amazon · reading filings" during a run, otherwise "Your analyst · 13 calls · latest Dec 10".
2. **Today's calls**, with an **All calls ›** link in ice.
   - Tapping the link pushes the ledger and logs `open_all_calls`.
   - Calls show as a horizontal rail of **call cards**: 248 × 232 pt fluid-field cards. Each card shows the ticker, conviction, the rating word in display 30 in its rating colour, "priced to return X% · Y% required", and a three-line summary.
   - Tapping a card pushes the memo and logs `open_memo`. VoiceOver reads each card as one element.
3. **Lens row**, "LOOK THROUGH A LENS": capsules for Quality compounders, Dividend growers and Deep value, each with the number of companies that pass. Tapping one pushes the lens screen and logs `open_lens`.
4. **Chat** follows below, with the composer pinned at the bottom.

**States:**
- **Loading:** a card reading "Pulling up today's calls…".
- **Unavailable:** a "Kea is offline" card. The bird is asleep and chat answers from the stored desk.
- **Pull to refresh:** reloads the desk.

## Lens screen

- Title and the lens's rule in plain words.
- **PASSES** and **NEAR MISSES** sections. Each company card has a rating pill and figure chips (for example "ROIC 31% · 7 of 7 years").
- Tapping a card opens the memo if one exists. Otherwise it seeds the chat with "Analyze {ticker}".

## All calls (ledger)

- A fluid tally of Buy, Hold and Avoid counts.
- Filter chips **All / Buy / Hold / Avoid**, and a menu to order by **Best value** or **Newest**.
- Rows show the call and a price band: buy-below, about-right and avoid-above, with today's price marked.
- Empty filter: "No calls in this group yet."

## Memo

Order is fixed: the call first, then the reasoning, then the evidence.

1. **Hero** on the fluid field:
   - the kicker "NVDA · ANALYST VIEW";
   - the rating word in display 46 Light with its symbol;
   - "Ranked 3 of 61 · high conviction";
   - the **price ladder**: a loss-red track, a green→cyan fill up to fair value, and an ice marker with a glow at today's price;
   - two figures: the implied annual return and the required return.
   - **Your target return** chips (6, 8, 10, 12, 15%). Tapping one fades in a ✓ or ✗ line in green or red ("At $149, NVDA is priced to clear 8% a year"), with a selection haptic.
2. **What the price assumes**, one paragraph.
3. **The reasoning:** one card per driver, showing name, latest reading, direction and a sparkline of its history. Tap to expand (`Motion.disclose`, chevron rotates). Below, a note on cross-checks and whether the separate runs agree.
4. **Why:** up to three large numbered reason cards.
5. **What could make this wrong:** risks.
6. **The call changes if:** date tiles for each change condition, with days left.
7. **The three cases:** three selectable tiles (bear, base, bull). The selected tile gets a focus stroke and a haptic, and its detail (revenue, margin, share count, arithmetic, implied return) cross-fades in.
8. **Holding periods:** 1, 3, 5 and 10-year expected returns. The 1-year figure carries a caution.
9. **Competitors** and **Against consensus** (a badge when Kea differs, with how).
10. **How this was checked:** quotes, figures and citations counts, plus the documents read.
11. **How this call was built ›** pushes the developer trace and logs `open_trace`.
12. Disclosure text.

- **Sources stay secondary.** Each point ends with a quiet link, "4 company document quotes, 2 news items". Single-source items show a caution-coloured "single-source" tag. Tapping the link opens the **sources sheet** and logs `open_sources`. News items carry a single- or multi-source badge and links; document items show the verbatim quote with its document and date.
- **Bottom capsule** "Ask Kea about Nvidia": switches to the Kea tab with the chat focused on this company.
- **States:** a spinner while loading; on failure, "Memo unavailable" with ways back.

## Developer trace

- Cost, wall time and runs averaged.
- Pipeline steps, each with its model, time and cost.
- Driver verdicts from the history test.
- Each role's output, expandable.
- The calculation and the check counts.
- Empty state: "No trace is stored for this call."

## Chat

**Composer** (pinned above the tab bar on canvas at 94%):
- Up to three suggestion capsules, hidden while typing and disabled while Kea is thinking.
- Text field: placeholder "Ask Kea, or “analyze AMZN”"; 1–5 lines; radius 22; the stroke turns the analyst edge colour when focused. Return sends.
- Send button: a 44 pt circle with an up arrow. Ice fill when there's text, surface with a faint arrow otherwise.

**Conversation:**
- **Your messages:** right-aligned raised bubbles (radius 18, callout, selectable).
- **Kea's messages:** a 30 pt bird avatar in the current mood, then selectable text with 4 pt line spacing. A reply may contain:
  - **inline call rows** (rating stripe, implied versus required) that open the memo;
  - **action capsules**: **Analyze X** (ice) starts a run and logs `analyze`, and changes to "Analyzing X…" while busy; "Open memo" opens the memo;
  - a **run card** listing the pipeline stages with check, dotted and empty circles as they progress;
  - an "answering from stored calls" footnote when offline.
- **While waiting:** three dots cycle every 320 ms ("Kea is thinking"). Under Reduce Motion they are static.
- New messages appear with the disclosure transition, and the list scrolls to the bottom.
- **Once a day:** Kea posts a greeting with today's calls, and suggests holdings to analyze if any aren't covered.
- **When a run finishes:** Kea posts "Done with Amazon: Buy, medium conviction" with an Open memo action, or explains why it stopped.
- **Limits:** when a daily limit is reached, Kea replies in its own voice ("I've hit today's limit for questions; I'll be back tomorrow"), never with a raw error.
- **Persistence:** the last 40 messages are stored on the device. Settings › Clear conversation asks for confirmation first.
- Sending logs `ask_kea` with `has_focus` and `ask_length`.

**Known gaps** (addressed in [Analyst v2 §9.6](../future/analyst-v2.md#96-the-conversational-analyst-chat-v2)): replies arrive whole rather than streamed; there are no inline citations in chat; the focused company is sometimes guessed wrongly from the message.

## Company page entry

On each company's Overview, `AnalystCompanyEntry` shows one of two things:
- a fluid card with the rating, the implied return, **Read the memo** (ice) and **Ask Kea**;
- if Kea hasn't covered the company, **Analyze with Kea**, which queues a request and shows its status ("Queued", "Kea is on it", "Ready").

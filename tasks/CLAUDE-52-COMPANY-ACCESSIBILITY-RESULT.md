# CLAUDE-52 result: company switching and Financials at the largest text size

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-company-accessibility-52` at `7edecc4`. **No code change:** the pass found no problem in Company navigation or `TextTabs` to fix. No paid calls, credentials, private service, model calls or backend change. No release build, as the task allowed.

## The pass

One full run by real taps, at the largest text size (AX5) with Reduce Motion on, in Dark. Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27, 402 points wide), from a temporary copy outside the repository. Injected loaders returned authored, invented financial histories for NVDA and AAPL (four metrics, annual and quarterly) and logged every call. Fresh install; connected through the real connection sheet.

| Step | Result |
|---|---|
| Companies > NVIDIA. Section tabs on arrival | Overview whole, Research clipped at the right edge (152 of 201 points showing), Financials and Sources off screen. The clipped label is the hint that the row continues |
| Reach Financials | One drag of the tab row, then a tap |
| Selected label | Financials whole and centred (x 91 to 311), 78 points tall, with Research and Sources each showing about 68 points at the edges |
| Metric | The menu (269 × 63 points) lists all four; chose Net income |
| Interval | "Fiscal period" is a menu at this size (243 × 77 points); chose Quarterly |
| History reads | One for NVIDIA |
| Company chooser | Opened from a tap near the corner of the control. Apple's row is 370 × 126 points; a tap at its far right end, away from the text, switched company |
| After the switch | Apple, still on Financials, the tab again whole and centred, metric still Net income, interval still Quarterly, different figures. One history read for Apple, one connection in total, so no restart |
| Another tab from there | Sources was already partly on screen and tappable without dragging |
| Back | The Back button (44 × 44, named "Companies") returned to the Companies list |

I looked at the screenshots for each step. They are in my scratchpad, not the repository.

## Things to know

1. **The Switch company control reports 48 × 36 points.** That is this iOS version's standard navigation-bar button size; the Private desk's toolbar buttons report the same height. It responded to a tap near its corner. I did not change it.
2. **The chooser is the system menu and scrolls at this size.** With eleven companies, about four rows fit. Apple needed three drags to reach. It works; it is long.
3. **Outside this task's files, seen in passing at AX5:**
   - Overview's "Reported revenue" amount broke mid-number across two lines ("1,077,000,0" then "00") with my fixture's nine-zero amount.
   - In the Companies list, "Microsoft" hyphenated as "Mi-crosoft".
   Neither is in Company navigation or `TextTabs`, so I left both for the integration owner.
4. **Earlier attempts failed in my script, not the app.** Its taps on Connect landed on the on-screen keyboard at this size, it tapped Apple's row before scrolling it into the menu, and my fixture's old timestamp defeated the store's five-minute history cache. The run above is the first complete one after correcting those.

## Not verified

- The private HTTPS service. Root proved the default-size path there.
- VoiceOver speech and Switch Control.
- Light appearance, iPad and the physical iPhone.
- A second full pass. The task asked for one.

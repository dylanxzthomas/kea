# CLAUDE-49 result: exact brief history from Company Research

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-company-brief-list-49`. Reviewed the route in `89a5e05` and added one fix commit, `1f1b199`. No paid calls, credentials, model calls, private bridge, physical iPhone or external source acquisition.

## Verdict on the route in `89a5e05`

It does what the task asks, with one gap, now fixed.

- The latest brief action is kept. Earlier entries come from the company's already validated listing, each with a "Generated …" date.
- Each readable entry opens its exact version and Close returns to the same Company > Research screen.
- A redacted listing entry reads "Brief unavailable", is not a control, and never shows the server's title.
- Disconnected, only this device's readable saves are listed, and opening one requests nothing.
- Switching company keeps the Research section and carries no other company's history.
- A company with no readable version offers "Original sources", which opens the Sources section.

## What I changed (`1f1b199`, `App/OwnerWorkspace.swift` only)

1. **An expired device save vanished silently.** Once a saved version's source access ended, it disappeared from Company Research. Disconnected, the page went to "Open private desk to connect" with no sign a save existed. No title leaked and nothing was substituted, but the entry was not stated.
   - It now stays in Brief history as "Saved version unavailable" with "Saved <date and time>", the time it was saved on this device.
   - It shows no saved title or text and opens nothing. This is the same wording and rule as Settings > Privately saved versions.
   - The unavailable rows also wrap at large text sizes.
2. **The latest-brief entry was not exposed as a button.** It replaces its children for accessibility, which drops the button role. I added the role back. The history rows already had it.

Nothing else changed: no store, route, access rule, backend contract or project file.

## Checks

**Real taps.** The simulator-control tool was not granted, so I used Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27). The harness is a temporary copy outside the repository. It injects `OwnerResearchLoaders` over the app's own invented Debug drafts: NVDA with a newer and an earlier version plus one redacted entry, AAPL with only a redacted entry, and the other companies with none. Every loader call is logged. Each run starts from a fresh install. Connecting and disconnecting went through the real connection sheet. I reused one build directory and deleted the others.

| Flow, by taps | Dark, default text | Light, largest text (AX5), Reduce Motion |
|---|---|---|
| **Online exact versions.** Research names the newest brief; history lists the earlier one and "Brief unavailable"; the earlier row opens the earlier version (its own title, no figure from the newer one); Close returns to Research with the section still selected; the latest entry opens the newer version; the earlier brief was requested exactly once | Passed | Passed |
| **Offline.** Save both versions by taps, disconnect by taps: the entry is the newest save, history holds the other with "Saved on this device", it opens the exact saved version, Close returns to Research, and the call log is unchanged while disconnected. Then a cold start with no connection: the same, with an empty call log | Passed | Passed |
| **Company switch and no versions.** NVDA → TSMC keeps Research, shows no NVIDIA rows and no history header, offers "Original sources", which selects Sources. → Apple: "Brief unavailable" is stated and is not a control. → NVDA: its own history returns | Passed | Passed |
| **Expired save.** Save the earlier version, disconnect, wait for the fixture's source grant to end: the title disappears, the row is not a control, and "Saved version unavailable · Saved …" is shown with "Original sources" | Failed on `89a5e05` at the last step, as described above. Passed after the fix | Passed after the fix |

I looked at the screenshots for each row. At AX5 the entry, the history titles, the dates and both kinds of unavailable row wrap in full.

**Off-device:** `python3 tests/native/check_company_brief_entry.py`: 15 passed after the change.

**Builds from the committed code:** Debug simulator and unsigned Release `generic/platform=iOS` both succeeded. The Release binary contains no harness identifier and none of the invented draft text. It does contain the existing "synthetic fixtures" label copy from production views, which predates this task.

## Things to know

1. **Two next actions when nothing is readable.** The entry reads "No brief yet · open company sources" and opens the company in the private desk, and "Original sources" below it opens the Sources section. The task asked for one. I left it, because the task also says to keep the latest brief action and its routing. Changing the entry's wording or target is the integration owner's call.
2. **Apple's page says it twice.** With only a redacted entry, the entry reads "Latest brief unavailable" and history then lists the same entry as "Brief unavailable". Accurate, slightly repetitive. Not changed.
3. **A listed version whose local save expired, while connected.** It falls back to the listing's own title and a network read, as before. I did not test that combination by taps; the fixture's listing does not redact on expiry the way the real service would.
4. **Script-only failures at AX5.** Three first attempts failed in my test script, not the app: the Disconnect control and a switcher option were below the fold until scrolled to, and one test reused saves left by another. All passed once the script scrolled and each ran from a fresh install.

## Not verified

- The real private service. The integration owner covered the online AAPL and TSMC scenario.
- VoiceOver speech. Labels and roles were checked through the accessibility hierarchy.
- An expiry that happens while the reader is open.
- iPad, and the physical iPhone.

# CLAUDE-23 result: first use and Help lead to real research

Branch `claude/noon-first-use-23`, worktree `/Users/dylanszeto/Projects/investment-research-claude-first-use-23`, base `d12e34d`. Done 10:54–11:05 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance). Only `App/OnboardingViews.swift`, `App/SupportHelpView.swift` and this file changed.

- No paid call and no network or runtime change.
- No credential, Keychain, cache or app-container reads.
- I did not touch Root's dedicated Fable13 simulator, the physical phone, or the localhost session.

## Onboarding (`OnboardingViews.swift`)

The bottom actions now read, top to bottom:

1. **Explore sample research** (primary, unchanged).
2. **Private desk**: the existing entry, moved directly under the sample button.
3. **Feed companies** · **Connect public feed**: the optional public-feed actions, on one row. They were "Choose companies" and "Connect research"; the old "Connect research" wording was the ambiguous one. Hints added:
   - Feed companies: "Chooses companies for the sample and public research feed. Your private desk keeps its own companies."
   - Connect public feed: "Connects the separate public research feed. To open your own private research, use Private desk."
4. **Caption:** "Sample research is fictional and needs no account or connection. The public feed is separate from your private desk." It was "Fictional examples. No account or connection needed.", sitting just above the private desk.

The scrolling hint line now says "Open a fictional sample to see how a brief works, or your private desk for your own research."

Unchanged:
- Accessibility identifiers `onboarding.chooseCompanies`, `onboarding.connectResearch`, `onboarding.privateDesk` and `onboarding.exploreSampleResearch`.
- The private desk presentation and its onboarding-finish logic (`noteOwnerUse`, `finishForOwner`, the flag).
- The sample action.
- The accessibility-size behavior: only the primary button is pinned, and the rest scrolls.
- The fictional learning example card.

I first tried the longer labels "Choose feed companies" and "Connect public research feed". They fell back to a vertical stack, and the taller bottom bar covered the sample card's "not real company research" sentence. The shorter labels keep one row, and that sentence is visible again.

## Help (`SupportHelpView.swift`)

- **Private desk card at the top.** It shows the title, status (saves count · connection) and a description, plus an **Open private desk** primary button with identifier `help.openPrivateDesk`.
  - The button presents the existing `OwnerWorkspaceView(start: .desk)` full-screen with the owner store this screen inherits. It sets the same `owner.showOnToday` entry that Settings › Open private desk sets.
  - No new router, backend or global state.
  - At accessibility sizes, the status moves under the title.
- **Public routes kept and labeled:** "Sample and public feed" heading, with **Saved public research** and **Feed companies** buttons (same `open(_:)` routing). Hints say private saves are on the private desk and in Settings.
- **New answers:**
  - *Save and continue private research:* box icon, Continue on Today and the desk while offline, Settings › Privately saved versions, kept apart from Saved public research.
  - *Reconnect after the app restarts:* depends on `owner.canRememberConnection`. Where Remember is available, it can be turned on before connecting, is off by default, and reconnecting is a tap. Otherwise the connection is memory-only and saves stay readable.
  - *What's free and what's paid:* reading, saving, Continue and Check SEC filings are free. Check SEC filings is filing metadata only (form, date, link) and doesn't analyze the filing. Ask and Create each send one request, only on a tap, and nothing retries.
- **Dates rewritten:** the SEC filing date in a title is a calendar day. Published is a recorded instant shown in your time zone, so its day can differ. Retrieved is when it was obtained. None of them changes on reading or checking, and a filing date says nothing about the contents.
- **Other answers:** small scope fixes ("saved public research", source chips "such as E1", private saves not part of the reading-data export). The remaining answers are unchanged.

## Checks

| Check | Result |
|---|---|
| Generic Debug simulator build, Xcode 27.0, my own derived data | BUILD SUCCEEDED, no Swift warnings |
| Synthetic harness on my own simulator `Fable20 Assistant iPhone 17e` (`C0A78C2B-…`): renders `OnboardingView` and `SupportHelpView` with an empty, unconnected owner store in a temporary directory; local-only, never committed | screenshots below |

**Synthetic, seen in screenshots:**
- Onboarding shows the order above, the actions on one row, the caption under them, and the fictional note visible on the sample card.
- Help shows the private desk card first with "not connected", the public buttons labeled, and the memory-only reconnect text (the simulator has no Remember).
- Help at accessibility size 2 stacks the status under the title, with nothing clipped.

**Not verified:**
- **The Help → Open private desk tap.** The simulator tool's access to my separate device has never been granted, so I could not tap. The route is checked by code and compilation only. It uses the same `fullScreenCover(item:) { OwnerWorkspaceView(start:) }` pattern as Settings › Open private desk and the Today entry, which were tapped live in tasks 20 and 21.
- **Physical-iPhone text:** the Remember wording in Help appears only where `canRememberConnection` is true, which is not the case on the simulator.
- Onboarding at accessibility sizes.
- VoiceOver order.
- Reduce Motion.
- Anything on the real installed app or on the phone.

Screenshots (not in Git; session scratch folder, a reboot can clear it):
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/qa/first23-onboarding.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/qa/first23-help.png`
- `/private/tmp/claude-501/-Users-dylanszeto--claude-spares-spare-SLGI9d/f14bea48-5ca0-4c58-8b70-d2ce1608c4d4/scratchpad/qa/first23-help-large.png`

## Read-only first-value review (11:06 AM)

These come from reading source only, plus the live screens from tasks 20 and 21. No files edited.

1. **A failed phone connection doesn't point to the likely cause.** When the HTTPS owner server can't be reached, the desk shows "The private owner server is unavailable. Saved research remains separate. Nothing was substituted." (`OwnerResearchError.offline` in `OwnerResearchAPIClient.swift`, plus the desk's connect prompt). On the phone, the most likely cause is that Tailscale is off on the iPhone or the Mac, or the Mac is asleep, and the message says neither. Suggestion: for a reviewed remote origin only, add one line such as "Check that this iPhone and your Mac are both on your private network and the Mac is awake." Don't name hosts.
2. **First screen on a new phone with nothing saved.** Until it connects, the desk can only offer original filings: every row reads "Not checked yet · original filings", and Check SEC filings and Ask are hidden. That is honest. The not-connected line ("Not connected, so nothing has been checked…") already names Connect, so I have nothing to fix here. The quickstart already explains the order.
3. **Ask placement:** the reader already has an `askNearHeader` placement path (Root's). I didn't review when it applies. Live in task 21, GOOG's Ask sat after Open questions, three screens down. If the near-header placement isn't on for comparison-free briefs like current GOOG, Ask is hard to find on a first read.
4. **Help's public buttons:** at the default size, "Saved public research" wraps to two lines beside "Feed companies". It's readable and not clipped, but the row looks uneven; a shorter label such as "Public saves" would fix it. Minor, and in my file. I left it so the label stays explicit.

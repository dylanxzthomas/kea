# CLAUDE-39 result: Browse companies from Welcome

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-real-company-first-look-39` from `f41399b`. CLAUDE-38 was reported first (`caf4a42` on `claude/kea-combined-acceptance-38`).

## Change (`App/OnboardingViews.swift` only)

- **New button.** "Browse companies" (building icon, outlined on the brand field) sits directly under the primary "Open private desk" in the bottom action bar. That bar stays visible at every text size, so the real route stays one tap away at accessibility sizes too.
- **What it does.** It calls the existing `store.completeOnboarding()`, clears the Companies stack and opens the normal Companies tab.
  - It doesn't configure a feed, connect or create a session, or load samples.
  - Each company page there shows the compact market state, then **About** with the issuer's sourced profile and its original-filing link, followed by EDGAR and investor-relations links.
- **Unchanged.**
  - "Open private desk" stays the primary button.
  - Private connection, saved return and finish-at-next-start flows.
  - "Explore a fictional sample", "Feed companies" and "Connect public feed". They now follow Browse companies; at accessibility sizes they stay in the scrolling content as before.

## Checks actually run

**Builds**
- Debug simulator and unsigned Release `generic/platform=iOS`: both succeeded.

**Temporary store check** (outside the project, deleted afterwards; 5 passed). With a fresh store, `completeOnboarding()`:
- finishes Welcome with `mode == nil` (no feed);
- loads no items;
- keeps the real issuers listed;
- after a relaunch, still lands in the app with no feed.

**On screen** (headless `simctl io` screenshots on the Claude-owned "Claude38 Kea Combined" simulator, fresh install)
- Default text: the Welcome bottom bar reads Open private desk → Browse companies → Explore a fictional sample → Feed companies · Connect public feed.
- Accessibility Medium (AX2): both actions in the bar; the sample and feed routes are in the scrolling content above, with nothing clipped.
- AX5: both actions stay in the bar.
  - First capture: the icon split the label as "compa-nies".
  - Fixed by dropping the icon at accessibility sizes. Recaptured: "Browse / companies" wraps whole.
- Note: an earlier `simctl … defaults write` of `owner.finishOnboardingAtNextStart` lives in the simulator's preferences and survives reinstall. I deleted it before this capture.

## Not verified

- **Gestures:** no taps on Browse companies, the Companies tab, a company page or About links, and no repeated-launch taps. Simulator tool access to Claude38 was never granted; the earlier approved simulator was deleted.
- VoiceOver listening.

## Follow-up outside this file's scope

Today with no feed offers only "Choose a research source" (Settings). A second action there, "Browse companies", would keep the real route reachable after Welcome (`App/TodayViews.swift`).

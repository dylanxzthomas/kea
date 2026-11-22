# CLAUDE-38 result: combined Kea build walkthrough

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Worktree `kea-claude-combined-acceptance-38` at `7ccc447`. No paid call, provider key, phone or original saved data touched.

## Blocker: no gesture walkthrough

- The tap walkthrough was not run. The dedicated simulator "Claude38 Kea Combined" (`E4065EE7…`) was created for this task, but its access request went unanswered, and the tool refuses to re-prompt for a while after that.
- The previously approved CLAUDE-36 simulator no longer exists. I deleted it when I created the dedicated one. That was my mistake, given that its approval would have carried over.
- **Not done on screen:** NVDA, TSM and ANT Overviews; the About filing link; the Reported financials jump; company switching while keeping Overview or Financials; Financials at large text; Reduce Motion; light and dark taps.

## What was verified

**Builds and launch**
- The Debug simulator build succeeded, in its own build folder.
- I installed it on Claude38 and reached the regular app shell using the documented app preference `owner.finishOnboardingAtNextStart`, set with `simctl … defaults write` (see FABLE-13). The app's onboarding code is unchanged.
- Headless `simctl io` screenshots: Today shows "Private desk · not connected" and "Choose a research source". At the largest accessibility text size Today wraps with nothing clipped.

**Automated checks on this worktree**
- `check_company_market.py`: 47 passed.
- `check_owner_market.py`: 25 passed.
- `scripts/check_owner_native.py`, the full private-owner suite: passed.

**Code review of the integrated paths**
- **Company Overview:** compact market state → About → Kea research → Latest. `onChange(of: tab)` scrolls to the tabs (or the identity for Overview), so in-page routes land at the section start. This replaced my earlier mechanism cleanly; there is one mechanism.
- **Company switching:** `router.switchCompany` keeps the current section through `.companySection(symbol:section:)`. Financials is keyed by `company.symbol`, so its Annual/Quarterly and metric choice resets on a switch (noted in CLAUDE-35).
- **About:** `CompanyAboutProfile.lookup` requires a match on the issuer number. At `7ccc447` its filing link was a SwiftUI `Link`, which leaves Kea for Safari, while other source links open in Kea. Root's newer `59ddc39` touched About; check it there.
- **Updates, disconnected:** shows "Connect your private desk to see filing updates and Kea briefs" and "Open Private desk". Connected content is keyed by session and refreshes only while visible. Codex separately verified connected rendering and caught a tall source table covering the brief actions; the fix is being retested by Codex.

## Remaining

Everything listed under the blocker, run on whichever simulator Dylan grants access to.

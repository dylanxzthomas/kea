# FABLE-19 result: reader evidence order and section resume

Status at 10:01 PM PT, November 19, 2026: **code committed and compiled; no UI gesture has been made on this change.** Real acceptance waits for Root's combined normal Debug install on `Fable13 iPhone 17e` (`DD07BAC2-827A-40BA-ABA9-0890BC11B0CE`). I did not install, launch or touch that simulator, any other simulator, or any harness.

- Branch `claude/reader-usability-19`, worktree `/Users/dylanszeto/Projects/investment-research-reader-19`, base `e54431b`.
- Code commit: `eb48f2268bee9d5e6f5d7c2986196eaf27ee83c2`. One file changed: `App/OwnerDraftReader.swift`.
- No model or provider call, no key or token read, no billing change. Included allowance was 13% used when checked at the start.

## What changed

**Evidence order.** For an interpretation the order is now: sentence, its qualifier, the kind label with the E1 / E3 chips, then a disclosure "Show the N quoted lines it rests on", then the standing line "If these lines don't support it, the interpretation doesn't hold." The disclosure is closed by default. Open, it shows every cited quote in full and unchanged, each under "From E1" (with "· viewed" once that source has been opened). The count is the same count of distinct quotes as before. Nothing in a stored draft is edited. The comparison disclosure, the facts section, containment grouping and Show all source context are untouched.

**Why resume was one section late.** The saved position came from the scroll view's `scrollPosition` binding. With a top anchor that binding names the next heading whose top is on screen, not the section that still fills the screen above it. Saving with the interpretation chips mid-screen stored `facts`, and restoring scrolled to `facts`.

**Section checkpoint.** The position is now the section spanning a line 24 pt under the pinned status strip, or the nearest section above it in a gap, read from measured frames. The frames are measured in a coordinate space that moves with the reader, so presenting or dismissing the screen changes nothing. Restoring a section and reading it back gives the same section. The `scrollPosition` binding and `scrollTargetLayout` are removed; the content is a `VStack` instead of a `LazyVStack` so positions are measured, not estimated.

**Restoration.** One structured `.task(id: versionId)` per appearance. It scrolls with `ScrollViewReader` when the saved section's position has been measured and confirms from geometry that the section arrived, or that the draft's end is on screen. There is no sleep. It does not scroll behind the evidence or status sheet or while the app is not active, and those two changes wake it. An unconfirmed scroll is repeated on the next layout change, three at most. Leaving the screen cancels it. Positions are bound to one version and reset if the view is handed another.

**What gets written.** Only three things write a position: reading a different non-top section while the reader is in front (after 700 ms, or at once on leaving), saving, and the explicit Back to top button. Reaching the top by scrolling does not clear a stored section. Restoration, teardown, a covered or inactive reader and a failed restore write nothing. The resumed section itself is not rewritten, so an older stored string survives until the reader moves to another section.

**Older stored strings.** Not a whitelist. `fact-N` resumes `facts`, `interpretation-N` resumes `interpretation`, `source-<id>` and `source:<id>` resume `sources`. Anything this draft has no section for opens at the top and the stored string is left alone.

**Other.** The pill reads "Resumed this section · Back to top" and appears only on a confirmed arrival; its 5-second timeout is a cancellable task. The evidence sheet adds one caption when a source title contains `filed YYYY-MM-DD`: "The filed date in the title is the filing's calendar date. Published is the recorded publication time on your clock, so its day can differ." The stored title is shown as it is.

## Checks run (none is a UI pass)

| Check | Result |
|---|---|
| `xcodebuild -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`, Xcode 27.0, private derived data in my session scratchpad | BUILD SUCCEEDED, no Swift warnings |
| `python3 -m unittest tests.test_owner_quote_display` | OK (22 authored cases) |
| `python3 scripts/check_owner_native.py` (run before the review-note edits, which changed only the reader file it does not compile) | 382 Foundation checks passed |
| Ad hoc, not committed: the `OwnerReaderLayout` class extracted from the reader and compiled alone with authored geometry | 27 cases passed, including the FABLE-18 case, read-back of every section, end of draft, version reset, event coalescing |

## Not verified

- Nothing on a device or simulator. Unproven until real gestures: that `scrollTo` lands the section under the strip, that `onGeometryChange` reports during scrolling as assumed, opening speed with the non-lazy stack, the disclosure with Reduce Motion, and scroll stability when a long quote disclosure opens and closes.
- If a geometry callback never arrives, the reader opens at the top, records nothing and keeps the stored section. That path is by design but unobserved.
- Collapsing a long open quote disclosure needs its header on screen; there is no second control at the bottom.
- VoiceOver has not been listened to.

## Requests for Root

- No other file is needed. `tests/` could take the 27 layout cases as a committed test if wanted; I did not add a file outside my ownership.
- Root's zoned `ownerClock` is used as is by the evidence sheet line.

## Next, after Root's install

GOOG04: comparison → interpretation → chips → E3 → Done → same section → save → relaunch → resume at the interpretation; Continue stays GOOG at the top; quote disclosure open and closed; original filing Safari → Done; one other reader; Reduce Motion. Results will be added here with actual, synthetic and untested kept apart.

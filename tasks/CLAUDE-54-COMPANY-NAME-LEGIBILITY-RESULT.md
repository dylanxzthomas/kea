# CLAUDE-54 result: company names stay whole at the largest text size

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-company-name-legibility-54` from `31ad655`. Fix commit `79198a9`, `CompanyRow` in `App/CompanyViews.swift` only. No private service, upstream requests, credentials or model calls.

## The problem and the fix

At the largest text size (AX5) the Companies row gave the name too little width beside the chevron and the follow control, so "Microsoft" was hyphenated as "Mi-crosoft".

At accessibility text sizes the follow control now sits under the name, so the name has the row's width. The text is not shrunk. Tickers, names, the chevron and the follow control are all kept; no logo or circle was added. Ordinary sizes keep the side-by-side row.

## Checks, by real taps

Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27, 402 points wide), from a temporary copy outside the repository, with the built-in registry of eleven companies and no connection. The test scrolled the whole list, recorded each name's frame, and opened Microsoft's row.

| Check | Largest text (AX5), Reduce Motion, Dark | Default text, Dark |
|---|---|---|
| Microsoft | One line, whole (63 points tall, the same as NVIDIA) | One line, as before |
| Anthropic | One line, whole | One line |
| Alphabet Class A, Alphabet Class C, Meta Platforms | Two lines, broken at a space | One line |
| Layout | Follow control under the name | Unchanged: name, chevron and follow control side by side |
| Tapping Microsoft's row | Opens the company | Opens the company |

I looked at the screenshots at both sizes. They are in my scratchpad, not the repository.

## Not verified

- The follow control tapped in its new position. It is the same control, moved; I did not toggle it in this run.
- The accessibility sizes below AX5. They use the same stacked layout; I only ran AX5.
- A Release build. The Debug build compiled; disk space is about 1.4 GB.
- A company name longer than the registry's, VoiceOver speech, Light appearance, iPad and the physical iPhone.
